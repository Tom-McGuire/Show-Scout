import 'monitored_switch.dart';

/// Baseline snapshot of a single port for Lock Show Baseline diffing.
class PortBaselineEntry {
  const PortBaselineEntry({
    required this.portNumber,
    required this.portName,
    required this.isOperUp,
    required this.speedMbps,
    required this.connectedMacs,
    required this.deviceLabelsByMac,
    required this.nativeVlan,
  });

  final int portNumber;
  final String portName;
  final bool isOperUp;
  final int speedMbps;
  final Set<String> connectedMacs;
  final Map<String, String> deviceLabelsByMac;
  final int nativeVlan;

  Map<String, dynamic> toJson() => {
    'portNumber': portNumber,
    'portName': portName,
    'isOperUp': isOperUp,
    'speedMbps': speedMbps,
    'connectedMacs': connectedMacs.toList(),
    'deviceLabelsByMac': deviceLabelsByMac,
    'nativeVlan': nativeVlan,
  };

  factory PortBaselineEntry.fromJson(Map<String, dynamic> json) {
    final macs = (json['connectedMacs'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toSet();
    final rawLabels = json['deviceLabelsByMac'] as Map<String, dynamic>? ?? const {};
    return PortBaselineEntry(
      portNumber: (json['portNumber'] as num?)?.toInt() ?? 0,
      portName: json['portName']?.toString() ?? 'Port',
      isOperUp: json['isOperUp'] == true,
      speedMbps: (json['speedMbps'] as num?)?.toInt() ?? 0,
      connectedMacs: macs,
      deviceLabelsByMac: rawLabels.map((k, v) => MapEntry(k, v.toString())),
      nativeVlan: (json['nativeVlan'] as num?)?.toInt() ?? 1,
    );
  }
}

/// Baseline snapshot of a switch and its ports.
class SwitchBaselineEntry {
  const SwitchBaselineEntry({
    required this.switchIp,
    required this.switchName,
    required this.isStpRoot,
    this.uptimeTicks,
    required this.ports,
  });

  final String switchIp;
  final String switchName;
  final bool isStpRoot;
  final int? uptimeTicks;
  final Map<int, PortBaselineEntry> ports;

  Map<String, dynamic> toJson() => {
    'switchIp': switchIp,
    'switchName': switchName,
    'isStpRoot': isStpRoot,
    'uptimeTicks': uptimeTicks,
    'ports': ports.map((k, v) => MapEntry('$k', v.toJson())),
  };

  factory SwitchBaselineEntry.fromJson(Map<String, dynamic> json) {
    final rawPorts = json['ports'] as Map<String, dynamic>? ?? const {};
    final parsedPorts = <int, PortBaselineEntry>{};
    for (final entry in rawPorts.entries) {
      final pNum = int.tryParse(entry.key);
      if (pNum != null && entry.value is Map<String, dynamic>) {
        parsedPorts[pNum] = PortBaselineEntry.fromJson(
          entry.value as Map<String, dynamic>,
        );
      }
    }
    return SwitchBaselineEntry(
      switchIp: json['switchIp']?.toString() ?? '',
      switchName: json['switchName']?.toString() ?? 'Switch',
      isStpRoot: json['isStpRoot'] == true,
      uptimeTicks: (json['uptimeTicks'] as num?)?.toInt(),
      ports: parsedPorts,
    );
  }
}

/// Captured baseline of the entire rig for drift comparison.
class ShowBaseline {
  const ShowBaseline({
    required this.lockedAt,
    required this.switches,
  });

  final DateTime lockedAt;
  final Map<String, SwitchBaselineEntry> switches;

  factory ShowBaseline.capture(List<MonitoredSwitch> monitoredSwitches) {
    final map = <String, SwitchBaselineEntry>{};
    for (final sw in monitoredSwitches) {
      final portMap = <int, PortBaselineEntry>{};
      for (final p in sw.ports) {
        final macs = <String>{};
        final labels = <String, String>{};
        for (final d in p.connectedDevices) {
          macs.add(d.macAddress);
          labels[d.macAddress] = d.displayName;
        }
        portMap[p.portNumber] = PortBaselineEntry(
          portNumber: p.portNumber,
          portName: p.portName,
          isOperUp: p.isOperUp,
          speedMbps: p.speedMbps,
          connectedMacs: macs,
          deviceLabelsByMac: labels,
          nativeVlan: p.nativeVlan,
        );
      }
      map[sw.ipAddress] = SwitchBaselineEntry(
        switchIp: sw.ipAddress,
        switchName: sw.friendlyName,
        isStpRoot: sw.isStpRoot,
        uptimeTicks: sw.uptimeTicks,
        ports: portMap,
      );
    }
    return ShowBaseline(lockedAt: DateTime.now(), switches: map);
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'lockedAt': lockedAt.toUtc().toIso8601String(),
    'switches': switches.map((k, v) => MapEntry(k, v.toJson())),
  };

  factory ShowBaseline.fromJson(Map<String, dynamic> json) {
    final lockedAt = DateTime.tryParse(json['lockedAt']?.toString() ?? '') ??
        DateTime.now();
    final rawSwitches = json['switches'] as Map<String, dynamic>? ?? const {};
    final parsed = <String, SwitchBaselineEntry>{};
    for (final entry in rawSwitches.entries) {
      if (entry.value is Map<String, dynamic>) {
        parsed[entry.key] = SwitchBaselineEntry.fromJson(
          entry.value as Map<String, dynamic>,
        );
      }
    }
    return ShowBaseline(lockedAt: lockedAt, switches: parsed);
  }
}
