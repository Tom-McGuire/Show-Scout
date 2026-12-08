import '../../core/constants.dart';
import 'switch_port_telemetry.dart';

/// IGMP snooping & querier summary for a VLAN on a monitored switch.
class IgmpVlanInfo {
  const IgmpVlanInfo({
    required this.vlanId,
    required this.snoopingEnabled,
    this.activeQuerierIp,
    this.isLocalSwitchQuerier = false,
  });

  final int vlanId;
  final bool snoopingEnabled;
  final String? activeQuerierIp;
  final bool isLocalSwitchQuerier;
}

/// Configuration for a switch target polled over SNMP.
class SwitchTargetConfig {
  const SwitchTargetConfig({
    required this.ipAddress,
    this.community = AppConstants.defaultCommunity,
    this.snmpPort = AppConstants.defaultSnmpPort,
    this.customName,
  });

  final String ipAddress;
  final String community;
  final int snmpPort;
  final String? customName;

  SwitchTargetConfig copyWith({
    String? ipAddress,
    String? community,
    int? snmpPort,
    String? customName,
  }) {
    return SwitchTargetConfig(
      ipAddress: ipAddress ?? this.ipAddress,
      community: community ?? this.community,
      snmpPort: snmpPort ?? this.snmpPort,
      customName: customName ?? this.customName,
    );
  }
}

/// Complete live telemetry snapshot for a monitored network switch.
class MonitoredSwitch {
  const MonitoredSwitch({
    required this.ipAddress,
    required this.friendlyName,
    this.community = AppConstants.defaultCommunity,
    this.snmpPort = AppConstants.defaultSnmpPort,
    this.sysName,
    this.sysDescr,
    this.vendorModel = 'Managed Switch',
    this.isOnline = true,
    this.isPending = false,
    this.lastError,
    this.uptimeTicks,
    this.previousUptimeTicks,
    this.temperatureC,
    this.poeBudgetWatts = 0,
    this.poeConsumedWatts = 0,
    this.stpBridgeMac,
    this.stpPriority,
    this.stpDesignatedRootMac,
    this.stpDesignatedRootId,
    this.stpRootCost,
    this.stpRootPort,
    this.stpTopologyChanges = 0,
    this.stpTopologyChangesDelta = 0,
    this.igmpSnoopingEnabled = false,
    this.igmpQuerierMibSupported = true,
    this.igmpVlans = const [],
    this.vlanNames = const {},
    this.ports = const [],
    this.uplinkBandwidthHistory = const [],
    this.lastPolledAt,
    this.pollLatencyMs,
  });

  final String ipAddress;
  final String friendlyName;
  final String community;
  final int snmpPort;
  final String? sysName;
  final String? sysDescr;
  final String vendorModel;
  final bool isOnline;
  /// True when the switch target was restored from disk and has not yet
  /// completed its first SNMP poll.
  final bool isPending;
  final String? lastError;

  /// SNMP `sysUpTime` in hundredths of a second (TimeTicks).
  final int? uptimeTicks;
  final int? previousUptimeTicks;
  final double? temperatureC;

  final int poeBudgetWatts;
  final int poeConsumedWatts;

  final String? stpBridgeMac;
  final int? stpPriority;
  final String? stpDesignatedRootMac;
  final String? stpDesignatedRootId;
  final int? stpRootCost;
  final int? stpRootPort;
  final int stpTopologyChanges;
  final int stpTopologyChangesDelta;

  final bool igmpSnoopingEnabled;
  /// False when SNMP polling returned zero rows from both `IGMP-STD-MIB` and
  /// vendor IGMP querier tables, preventing false "No IGMP Querier" alarms on
  /// switches that do not expose those OIDs.
  final bool igmpQuerierMibSupported;
  final List<IgmpVlanInfo> igmpVlans;
  final Map<int, String> vlanNames;
  final List<SwitchPortTelemetry> ports;

  /// Rolling history of peak uplink Mbps for the faceplate sparkline.
  final List<double> uplinkBandwidthHistory;
  final DateTime? lastPolledAt;
  final int? pollLatencyMs;

  bool get isStpRoot {
    if (stpRootCost != null && stpRootCost == 0) return true;
    if (stpBridgeMac != null &&
        stpDesignatedRootMac != null &&
        stpBridgeMac!.toUpperCase() == stpDesignatedRootMac!.toUpperCase()) {
      return true;
    }
    return false;
  }

  bool get isIgmpQuerier => igmpVlans.any((v) => v.isLocalSwitchQuerier);

  bool get hasPoe => poeBudgetWatts > 0 || ports.any((p) => p.poeWatts != null);

  double get poeUtilizationPercent {
    if (poeBudgetWatts <= 0) return 0.0;
    return (poeConsumedWatts / poeBudgetWatts * 100.0).clamp(0.0, 100.0);
  }

  /// True when `sysUpTime` decreased between polls, excluding a normal
  /// 32-bit unsigned TimeTicks wraparound (~497.1 days at 4,294,967,296 ticks).
  bool get didReboot {
    if (uptimeTicks == null || previousUptimeTicks == null) return false;
    if (uptimeTicks! >= previousUptimeTicks!) return false;
    const wrapHighThreshold = 4000000000; // ~463 days
    const wrapLowThreshold = 259200000; // 30 days
    if (previousUptimeTicks! >= wrapHighThreshold &&
        uptimeTicks! < wrapLowThreshold) {
      return false;
    }
    return true;
  }

  int get activePortsCount => ports.where((p) => p.isOperUp).length;
  int get warningPortsCount =>
      ports.where((p) => p.healthState == PortHealthState.warning).length;
  int get criticalPortsCount =>
      ports.where((p) => p.healthState == PortHealthState.critical).length;

  bool get hasCriticalIssue =>
      !isOnline ||
      didReboot ||
      criticalPortsCount > 0 ||
      stpTopologyChangesDelta > 0 ||
      poeUtilizationPercent >= AppConstants.poeCriticalPercent ||
      (temperatureC != null && temperatureC! >= AppConstants.switchTempCriticalC);

  bool get hasWarningIssue =>
      warningPortsCount > 0 ||
      poeUtilizationPercent >= AppConstants.poeWarningPercent ||
      (isStpRoot && stpPriority == AppConstants.defaultStpPriority) ||
      (temperatureC != null && temperatureC! >= AppConstants.switchTempWarningC);

  double get peakUplinkMbps {
    double peak = 0;
    for (final p in ports) {
      if (p.isTrunk && p.totalMbps > peak) {
        peak = p.totalMbps;
      }
    }
    if (peak == 0) {
      for (final p in ports) {
        if (p.totalMbps > peak) peak = p.totalMbps;
      }
    }
    return peak;
  }

  String get formattedUptime {
    if (uptimeTicks == null) return '—';
    final totalSeconds = uptimeTicks! ~/ 100;
    final days = totalSeconds ~/ 86400;
    final hours = (totalSeconds % 86400) ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    if (days > 0) return '${days}d ${hours}h ${minutes}m';
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes}m ${totalSeconds % 60}s';
  }

  MonitoredSwitch copyWith({
    String? ipAddress,
    String? friendlyName,
    String? community,
    int? snmpPort,
    String? sysName,
    String? sysDescr,
    String? vendorModel,
    bool? isOnline,
    bool? isPending,
    String? lastError,
    bool clearLastError = false,
    int? uptimeTicks,
    int? previousUptimeTicks,
    double? temperatureC,
    int? poeBudgetWatts,
    int? poeConsumedWatts,
    String? stpBridgeMac,
    int? stpPriority,
    String? stpDesignatedRootMac,
    String? stpDesignatedRootId,
    int? stpRootCost,
    int? stpRootPort,
    int? stpTopologyChanges,
    int? stpTopologyChangesDelta,
    bool? igmpSnoopingEnabled,
    bool? igmpQuerierMibSupported,
    List<IgmpVlanInfo>? igmpVlans,
    Map<int, String>? vlanNames,
    List<SwitchPortTelemetry>? ports,
    List<double>? uplinkBandwidthHistory,
    DateTime? lastPolledAt,
    int? pollLatencyMs,
  }) {
    return MonitoredSwitch(
      ipAddress: ipAddress ?? this.ipAddress,
      friendlyName: friendlyName ?? this.friendlyName,
      community: community ?? this.community,
      snmpPort: snmpPort ?? this.snmpPort,
      sysName: sysName ?? this.sysName,
      sysDescr: sysDescr ?? this.sysDescr,
      vendorModel: vendorModel ?? this.vendorModel,
      isOnline: isOnline ?? this.isOnline,
      isPending: isPending ?? this.isPending,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      uptimeTicks: uptimeTicks ?? this.uptimeTicks,
      previousUptimeTicks: previousUptimeTicks ?? this.previousUptimeTicks,
      temperatureC: temperatureC ?? this.temperatureC,
      poeBudgetWatts: poeBudgetWatts ?? this.poeBudgetWatts,
      poeConsumedWatts: poeConsumedWatts ?? this.poeConsumedWatts,
      stpBridgeMac: stpBridgeMac ?? this.stpBridgeMac,
      stpPriority: stpPriority ?? this.stpPriority,
      stpDesignatedRootMac: stpDesignatedRootMac ?? this.stpDesignatedRootMac,
      stpDesignatedRootId: stpDesignatedRootId ?? this.stpDesignatedRootId,
      stpRootCost: stpRootCost ?? this.stpRootCost,
      stpRootPort: stpRootPort ?? this.stpRootPort,
      stpTopologyChanges: stpTopologyChanges ?? this.stpTopologyChanges,
      stpTopologyChangesDelta:
          stpTopologyChangesDelta ?? this.stpTopologyChangesDelta,
      igmpSnoopingEnabled: igmpSnoopingEnabled ?? this.igmpSnoopingEnabled,
      igmpQuerierMibSupported:
          igmpQuerierMibSupported ?? this.igmpQuerierMibSupported,
      igmpVlans: igmpVlans ?? this.igmpVlans,
      vlanNames: vlanNames ?? this.vlanNames,
      ports: ports ?? this.ports,
      uplinkBandwidthHistory:
          uplinkBandwidthHistory ?? this.uplinkBandwidthHistory,
      lastPolledAt: lastPolledAt ?? this.lastPolledAt,
      pollLatencyMs: pollLatencyMs ?? this.pollLatencyMs,
    );
  }
}
