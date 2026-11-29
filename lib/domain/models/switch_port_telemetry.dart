import '../../core/constants.dart';
import 'connected_port_device.dart';

/// Ethernet duplex negotiation state (EtherLike-MIB `dot3StatsDuplexStatus`).
enum DuplexMode {
  unknown,
  half,
  full;

  static DuplexMode fromSnmpCode(int code) {
    return switch (code) {
      2 => DuplexMode.half,
      3 => DuplexMode.full,
      _ => DuplexMode.unknown,
    };
  }

  String get label => switch (this) {
    DuplexMode.full => 'Full',
    DuplexMode.half => 'Half',
    DuplexMode.unknown => 'Auto/Unknown',
  };
}

/// PoE port detection status (POWER-ETHERNET-MIB `pethPsePortDetectionStatus`).
enum PoePortState {
  unknown,
  disabled,
  searching,
  delivering,
  fault,
  test,
  otherFault;

  static PoePortState fromSnmpCode(int code) {
    return switch (code) {
      1 => PoePortState.disabled,
      2 => PoePortState.searching,
      3 => PoePortState.delivering,
      4 => PoePortState.fault,
      5 => PoePortState.test,
      6 => PoePortState.otherFault,
      _ => PoePortState.unknown,
    };
  }

  bool get isFault =>
      this == PoePortState.fault || this == PoePortState.otherFault;

  String get label => switch (this) {
    PoePortState.delivering => 'Delivering',
    PoePortState.searching => 'Searching',
    PoePortState.disabled => 'Disabled',
    PoePortState.fault => 'Fault',
    PoePortState.otherFault => 'Overload/Fault',
    PoePortState.test => 'Test',
    PoePortState.unknown => 'N/A',
  };
}

/// Spanning Tree port state (BRIDGE-MIB `dot1dStpPortState`).
enum StpPortState {
  unknown,
  disabled,
  blocking,
  listening,
  learning,
  forwarding,
  broken;

  static StpPortState fromSnmpCode(int code) {
    return switch (code) {
      1 => StpPortState.disabled,
      2 => StpPortState.blocking,
      3 => StpPortState.listening,
      4 => StpPortState.learning,
      5 => StpPortState.forwarding,
      6 => StpPortState.broken,
      _ => StpPortState.unknown,
    };
  }

  String get label => switch (this) {
    StpPortState.disabled => 'Disabled',
    StpPortState.blocking => 'Blocking (Ring Split)',
    StpPortState.listening => 'Listening',
    StpPortState.learning => 'Learning',
    StpPortState.forwarding => 'Forwarding',
    StpPortState.broken => 'Broken',
    StpPortState.unknown => 'N/A',
  };
}

/// Derived health state for faceplate LED color coding.
enum PortHealthState {
  healthy,
  warning,
  critical,
  stpBlocked,
  down,
  disabled,
}

/// Telemetry for a single physical switch port (RJ45 or SFP/SFP+).
class SwitchPortTelemetry {
  const SwitchPortTelemetry({
    required this.portNumber,
    required this.ifIndex,
    required this.portName,
    this.portAlias,
    this.isSfp = false,
    this.isAdminUp = true,
    this.isOperUp = false,
    this.speedMbps = 0,
    this.duplex = DuplexMode.unknown,
    this.inOctets = 0,
    this.outOctets = 0,
    this.rxMbps = 0.0,
    this.txMbps = 0.0,
    this.inErrors = 0,
    this.outErrors = 0,
    this.inErrorsDelta = 0,
    this.outErrorsDelta = 0,
    this.inDiscards = 0,
    this.outDiscards = 0,
    this.inDiscardsDelta = 0,
    this.outDiscardsDelta = 0,
    this.poeState = PoePortState.unknown,
    this.poeClass,
    this.poeWatts,
    this.stpState = StpPortState.unknown,
    this.isStpRootPort = false,
    this.nativeVlan = 1,
    this.taggedVlans = const {},
    this.opticalRxDbm,
    this.opticalTxDbm,
    this.sfpTempC,
    this.connectedDevices = const [],
    this.lldpNeighborName,
    this.lldpNeighborPort,
  });

  final int portNumber;
  final int ifIndex;
  final String portName;
  final String? portAlias;
  final bool isSfp;
  final bool isAdminUp;
  final bool isOperUp;
  final int speedMbps;
  final DuplexMode duplex;

  final int inOctets;
  final int outOctets;
  final double rxMbps;
  final double txMbps;

  final int inErrors;
  final int outErrors;
  final int inErrorsDelta;
  final int outErrorsDelta;
  final int inDiscards;
  final int outDiscards;
  final int inDiscardsDelta;
  final int outDiscardsDelta;

  final PoePortState poeState;
  final String? poeClass;
  final double? poeWatts;

  final StpPortState stpState;
  final bool isStpRootPort;

  final int nativeVlan;
  final Set<int> taggedVlans;

  final double? opticalRxDbm;
  final double? opticalTxDbm;
  final double? sfpTempC;

  final List<ConnectedPortDevice> connectedDevices;
  final String? lldpNeighborName;
  final String? lldpNeighborPort;

  bool get isTrunk => taggedVlans.length > 1 || lldpNeighborName != null;

  double get totalMbps => rxMbps + txMbps;

  double get maxDirectionalMbps => rxMbps > txMbps ? rxMbps : txMbps;

  double get bandwidthUtilizationPercent {
    if (!isOperUp || speedMbps <= 0) return 0.0;
    return (maxDirectionalMbps / speedMbps * 100.0).clamp(0.0, 100.0);
  }

  int get totalErrorDelta => inErrorsDelta + outErrorsDelta;
  int get totalDiscardDelta => inDiscardsDelta + outDiscardsDelta;

  bool get isSlowTrunk => isOperUp && isTrunk && speedMbps > 0 && speedMbps < 1000;
  bool get isHalfDuplex => isOperUp && duplex == DuplexMode.half;
  bool get hasWeakOpticalRx =>
      opticalRxDbm != null && opticalRxDbm! < AppConstants.opticalRxWarningDbm;
  bool get hasCriticalOpticalRx =>
      opticalRxDbm != null && opticalRxDbm! < AppConstants.opticalRxCriticalDbm;

  String get speedLabel {
    if (!isOperUp || speedMbps <= 0) return 'Down';
    if (speedMbps >= 1000) {
      final gbps = speedMbps / 1000.0;
      return gbps == gbps.roundToDouble() ? '${gbps.round()}G' : '${gbps.toStringAsFixed(1)}G';
    }
    return '${speedMbps}M';
  }

  String get primaryDeviceLabel {
    if (lldpNeighborName != null && lldpNeighborName!.isNotEmpty) {
      return lldpNeighborName!;
    }
    if (connectedDevices.isNotEmpty) {
      return connectedDevices.first.displayName;
    }
    if (portAlias != null && portAlias!.isNotEmpty) {
      return portAlias!;
    }
    return isOperUp ? 'Connected Device' : 'Unused';
  }

  PortHealthState get healthState {
    if (!isAdminUp) return PortHealthState.disabled;
    if (poeState.isFault || stpState == StpPortState.broken || hasCriticalOpticalRx) {
      return PortHealthState.critical;
    }
    if (!isOperUp) return PortHealthState.down;
    if (stpState == StpPortState.blocking) return PortHealthState.stpBlocked;
    if (isSlowTrunk ||
        isHalfDuplex ||
        totalErrorDelta > 0 ||
        hasWeakOpticalRx ||
        bandwidthUtilizationPercent >= AppConstants.bandwidthWarningPercent) {
      return PortHealthState.warning;
    }
    return PortHealthState.healthy;
  }

  SwitchPortTelemetry copyWith({
    int? portNumber,
    int? ifIndex,
    String? portName,
    String? portAlias,
    bool? isSfp,
    bool? isAdminUp,
    bool? isOperUp,
    int? speedMbps,
    DuplexMode? duplex,
    int? inOctets,
    int? outOctets,
    double? rxMbps,
    double? txMbps,
    int? inErrors,
    int? outErrors,
    int? inErrorsDelta,
    int? outErrorsDelta,
    int? inDiscards,
    int? outDiscards,
    int? inDiscardsDelta,
    int? outDiscardsDelta,
    PoePortState? poeState,
    String? poeClass,
    double? poeWatts,
    StpPortState? stpState,
    bool? isStpRootPort,
    int? nativeVlan,
    Set<int>? taggedVlans,
    double? opticalRxDbm,
    double? opticalTxDbm,
    double? sfpTempC,
    List<ConnectedPortDevice>? connectedDevices,
    String? lldpNeighborName,
    String? lldpNeighborPort,
  }) {
    return SwitchPortTelemetry(
      portNumber: portNumber ?? this.portNumber,
      ifIndex: ifIndex ?? this.ifIndex,
      portName: portName ?? this.portName,
      portAlias: portAlias ?? this.portAlias,
      isSfp: isSfp ?? this.isSfp,
      isAdminUp: isAdminUp ?? this.isAdminUp,
      isOperUp: isOperUp ?? this.isOperUp,
      speedMbps: speedMbps ?? this.speedMbps,
      duplex: duplex ?? this.duplex,
      inOctets: inOctets ?? this.inOctets,
      outOctets: outOctets ?? this.outOctets,
      rxMbps: rxMbps ?? this.rxMbps,
      txMbps: txMbps ?? this.txMbps,
      inErrors: inErrors ?? this.inErrors,
      outErrors: outErrors ?? this.outErrors,
      inErrorsDelta: inErrorsDelta ?? this.inErrorsDelta,
      outErrorsDelta: outErrorsDelta ?? this.outErrorsDelta,
      inDiscards: inDiscards ?? this.inDiscards,
      outDiscards: outDiscards ?? this.outDiscards,
      inDiscardsDelta: inDiscardsDelta ?? this.inDiscardsDelta,
      outDiscardsDelta: outDiscardsDelta ?? this.outDiscardsDelta,
      poeState: poeState ?? this.poeState,
      poeClass: poeClass ?? this.poeClass,
      poeWatts: poeWatts ?? this.poeWatts,
      stpState: stpState ?? this.stpState,
      isStpRootPort: isStpRootPort ?? this.isStpRootPort,
      nativeVlan: nativeVlan ?? this.nativeVlan,
      taggedVlans: taggedVlans ?? this.taggedVlans,
      opticalRxDbm: opticalRxDbm ?? this.opticalRxDbm,
      opticalTxDbm: opticalTxDbm ?? this.opticalTxDbm,
      sfpTempC: sfpTempC ?? this.sfpTempC,
      connectedDevices: connectedDevices ?? this.connectedDevices,
      lldpNeighborName: lldpNeighborName ?? this.lldpNeighborName,
      lldpNeighborPort: lldpNeighborPort ?? this.lldpNeighborPort,
    );
  }
}
