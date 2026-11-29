import 'dart:convert';

import '../../domain/models/monitored_switch.dart';
import '../../domain/models/show_baseline.dart';
import '../../domain/models/triage_alert.dart';

/// Category of deviation detected against a locked [ShowBaseline].
enum BaselineDriftKind {
  switchOffline,
  switchRebooted,
  stpRootShifted,
  portLinkLost,
  speedStepDown,
  swappedCable,
  vlanChanged;

  String get label => switch (this) {
    BaselineDriftKind.switchOffline => 'SWITCH OFFLINE',
    BaselineDriftKind.switchRebooted => 'SWITCH REBOOTED',
    BaselineDriftKind.stpRootShifted => 'RING / STP SHIFT',
    BaselineDriftKind.portLinkLost => 'LINK LOST',
    BaselineDriftKind.speedStepDown => 'SPEED STEP-DOWN',
    BaselineDriftKind.swappedCable => 'SWAPPED CABLE',
    BaselineDriftKind.vlanChanged => 'VLAN DRIFT',
  };
}

/// Structured baseline vs. current deviation record for Tier 5 `BASELINE DIFF`.
class BaselineDriftItem {
  const BaselineDriftItem({
    required this.kind,
    required this.severity,
    required this.switchIp,
    required this.switchName,
    this.portNumber,
    this.portName,
    required this.expectedValue,
    required this.currentValue,
    required this.summary,
    required this.alert,
  });

  final BaselineDriftKind kind;
  final AlertSeverity severity;
  final String switchIp;
  final String switchName;
  final int? portNumber;
  final String? portName;
  final String expectedValue;
  final String currentValue;
  final String summary;
  final TriageAlert alert;
}

/// Captures, serializes, loads, and diffs [ShowBaseline] snapshots against
/// live switch telemetry.
class BaselineService {
  const BaselineService();

  static const int maxBaselineJsonChars = 2 * 1024 * 1024; // 2 MB cap

  String toJsonString(ShowBaseline baseline) {
    return const JsonEncoder.withIndent('  ').convert(baseline.toJson());
  }

  /// Safely parses a JSON baseline string, returning `null` on malformed input.
  ShowBaseline? fromJsonString(String raw) {
    if (raw.isEmpty || raw.length > maxBaselineJsonChars) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['switches'] is! Map) return null;
      return ShowBaseline.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Compares [currentSwitches] against a locked [baseline] and produces
  /// structured [BaselineDriftItem] entries + Plain-English [TriageAlert]s.
  List<BaselineDriftItem> diff(
    ShowBaseline baseline,
    List<MonitoredSwitch> currentSwitches,
  ) {
    final drifts = <BaselineDriftItem>[];
    final now = DateTime.now();
    final currentByIp = {for (final s in currentSwitches) s.ipAddress: s};

    // Index all baseline MAC locations for swapped-cable attribution
    final baselineMacOrigin = <String, ({String switchName, String portName, String deviceName})>{};
    for (final swEntry in baseline.switches.values) {
      for (final pEntry in swEntry.ports.values) {
        for (final mac in pEntry.connectedMacs) {
          baselineMacOrigin[mac] = (
            switchName: swEntry.switchName,
            portName: pEntry.portName,
            deviceName: pEntry.deviceLabelsByMac[mac] ?? mac,
          );
        }
      }
    }

    for (final baseSw in baseline.switches.values) {
      final currSw = currentByIp[baseSw.switchIp];

      if (currSw == null || !currSw.isOnline) {
        final headline = 'Baseline Switch Offline: ${baseSw.switchName}';
        drifts.add(
          BaselineDriftItem(
            kind: BaselineDriftKind.switchOffline,
            severity: AlertSeverity.critical,
            switchIp: baseSw.switchIp,
            switchName: baseSw.switchName,
            expectedValue: 'Online',
            currentValue: 'Offline / Missing',
            summary: headline,
            alert: TriageAlert(
              id: 'base-offline-${baseSw.switchIp}',
              dedupeKey: 'baseline:${baseSw.switchIp}:offline',
              timestamp: now,
              severity: AlertSeverity.critical,
              switchIp: baseSw.switchIp,
              switchName: baseSw.switchName,
              headline: headline,
              showImpact:
                  'Baseline-locked switch ${baseSw.switchName} is no longer reachable.',
              whatToCheck:
                  'Check mains power, UPS, and Management VLAN uplink to ${baseSw.switchName} (${baseSw.switchIp}).',
              source: 'Baseline',
            ),
          ),
        );
        continue;
      }

      // Reboot detection against baseline uptime
      if (baseSw.uptimeTicks != null &&
          currSw.uptimeTicks != null &&
          currSw.uptimeTicks! < baseSw.uptimeTicks!) {
        final headline = 'Baseline Switch Rebooted: ${currSw.friendlyName}';
        drifts.add(
          BaselineDriftItem(
            kind: BaselineDriftKind.switchRebooted,
            severity: AlertSeverity.critical,
            switchIp: currSw.ipAddress,
            switchName: currSw.friendlyName,
            expectedValue: 'Continuous Uptime',
            currentValue: 'Reset (${currSw.formattedUptime})',
            summary: headline,
            alert: TriageAlert(
              id: 'base-reboot-${currSw.ipAddress}',
              dedupeKey: 'baseline:${currSw.ipAddress}:reboot',
              timestamp: now,
              severity: AlertSeverity.critical,
              switchIp: currSw.ipAddress,
              switchName: currSw.friendlyName,
              headline: headline,
              showImpact:
                  '${currSw.friendlyName} power-cycled after Show Baseline was locked.',
              whatToCheck:
                  'Check rack power, loose IEC/powerCON cable, or UPS load on ${currSw.friendlyName}.',
              source: 'Baseline',
            ),
          ),
        );
      }

      // STP Root role shifted
      if (baseSw.isStpRoot != currSw.isStpRoot) {
        final headline =
            'STP Root Bridge Shifted on ${currSw.friendlyName}';
        drifts.add(
          BaselineDriftItem(
            kind: BaselineDriftKind.stpRootShifted,
            severity: AlertSeverity.critical,
            switchIp: currSw.ipAddress,
            switchName: currSw.friendlyName,
            expectedValue: baseSw.isStpRoot ? 'STP ROOT' : 'Non-Root',
            currentValue: currSw.isStpRoot ? 'STP ROOT' : 'Non-Root',
            summary: headline,
            alert: TriageAlert(
              id: 'base-stp-${currSw.ipAddress}',
              dedupeKey: 'baseline:${currSw.ipAddress}:stp-root',
              timestamp: now,
              severity: AlertSeverity.critical,
              switchIp: currSw.ipAddress,
              switchName: currSw.friendlyName,
              headline: headline,
              showImpact:
                  'Spanning Tree root election changed mid-show; ring traffic path has shifted.',
              whatToCheck:
                  'Check ring uplinks and verify no new switch with lower STP priority was plugged in.',
              source: 'Baseline',
            ),
          ),
        );
      }

      final currPortsByNum = {for (final p in currSw.ports) p.portNumber: p};

      for (final basePort in baseSw.ports.values) {
        final currPort = currPortsByNum[basePort.portNumber];
        if (currPort == null) continue;

        final expectedDevice = basePort.deviceLabelsByMac.values.isNotEmpty
            ? basePort.deviceLabelsByMac.values.first
            : currPort.primaryDeviceLabel;

        // 1. Baseline-locked active port dropped (Up -> Down)
        if (basePort.isOperUp && !currPort.isOperUp) {
          final headline =
              '${currSw.friendlyName} ${currPort.portName} ($expectedDevice) Link Lost';
          drifts.add(
            BaselineDriftItem(
              kind: BaselineDriftKind.portLinkLost,
              severity: AlertSeverity.critical,
              switchIp: currSw.ipAddress,
              switchName: currSw.friendlyName,
              portNumber: currPort.portNumber,
              portName: currPort.portName,
              expectedValue: 'UP (${_speedStr(basePort.speedMbps)})',
              currentValue: 'DOWN',
              summary: headline,
              alert: TriageAlert(
                id: 'base-down-${currSw.ipAddress}-${currPort.portNumber}',
                dedupeKey:
                    'baseline:${currSw.ipAddress}:port-${currPort.portNumber}:down',
                timestamp: now,
                severity: AlertSeverity.critical,
                switchIp: currSw.ipAddress,
                switchName: currSw.friendlyName,
                portNumber: currPort.portNumber,
                portName: currPort.portName,
                deviceName: expectedDevice,
                headline: headline,
                showImpact:
                    '$expectedDevice was active at soundcheck/focus and is now disconnected.',
                whatToCheck:
                    'Check etherCON / fiber patch and power to $expectedDevice on ${currPort.portName}.',
                source: 'Baseline',
              ),
            ),
          );
          continue;
        }

        // 2. Speed step-down from baseline (e.g. 1G -> 100M or 10G -> 1G)
        if (basePort.isOperUp &&
            currPort.isOperUp &&
            basePort.speedMbps > 0 &&
            currPort.speedMbps > 0 &&
            currPort.speedMbps < basePort.speedMbps) {
          final headline =
              'Speed Step-Down (${_speedStr(basePort.speedMbps)} → ${_speedStr(currPort.speedMbps)}) on ${currSw.friendlyName} ${currPort.portName}';
          drifts.add(
            BaselineDriftItem(
              kind: BaselineDriftKind.speedStepDown,
              severity: AlertSeverity.warning,
              switchIp: currSw.ipAddress,
              switchName: currSw.friendlyName,
              portNumber: currPort.portNumber,
              portName: currPort.portName,
              expectedValue: _speedStr(basePort.speedMbps),
              currentValue: _speedStr(currPort.speedMbps),
              summary: headline,
              alert: TriageAlert(
                id: 'base-speed-${currSw.ipAddress}-${currPort.portNumber}',
                dedupeKey:
                    'baseline:${currSw.ipAddress}:port-${currPort.portNumber}:speed',
                timestamp: now,
                severity: AlertSeverity.warning,
                switchIp: currSw.ipAddress,
                switchName: currSw.friendlyName,
                portNumber: currPort.portNumber,
                portName: currPort.portName,
                deviceName: expectedDevice,
                headline: headline,
                showImpact:
                    'Reduced link speed on $expectedDevice can cause Dante/sACN/NDI dropouts.',
                whatToCheck:
                    'Check Cat6A termination or etherCON barrel on ${currPort.portName}.',
                source: 'Baseline',
              ),
            ),
          );
        }

        // 3. Swapped cable (different MAC detected on baseline-locked port)
        if (basePort.connectedMacs.isNotEmpty &&
            currPort.connectedDevices.isNotEmpty) {
          final currentMacs =
              currPort.connectedDevices.map((d) => d.macAddress).toSet();
          final unexpectedMacs = currentMacs.difference(basePort.connectedMacs);
          if (unexpectedMacs.isNotEmpty) {
            final foundMac = unexpectedMacs.first;
            final foundDevice = currPort.connectedDevices
                .firstWhere((d) => d.macAddress == foundMac)
                .displayName;
            final origin = baselineMacOrigin[foundMac];
            final originHint = origin != null
                ? ' (from ${origin.switchName} ${origin.portName})'
                : '';
            final headline =
                'Swapped Cable on ${currSw.friendlyName} ${currPort.portName}';
            drifts.add(
              BaselineDriftItem(
                kind: BaselineDriftKind.swappedCable,
                severity: AlertSeverity.warning,
                switchIp: currSw.ipAddress,
                switchName: currSw.friendlyName,
                portNumber: currPort.portNumber,
                portName: currPort.portName,
                expectedValue: expectedDevice,
                currentValue: '$foundDevice$originHint',
                summary:
                    'Expected $expectedDevice, found $foundDevice$originHint',
                alert: TriageAlert(
                  id: 'base-swap-${currSw.ipAddress}-${currPort.portNumber}',
                  dedupeKey:
                      'baseline:${currSw.ipAddress}:port-${currPort.portNumber}:swap',
                  timestamp: now,
                  severity: AlertSeverity.warning,
                  switchIp: currSw.ipAddress,
                  switchName: currSw.friendlyName,
                  portNumber: currPort.portNumber,
                  portName: currPort.portName,
                  deviceName: foundDevice,
                  headline: headline,
                  showImpact:
                      'Wrong device patched into ${currPort.portName} (may be on the wrong VLAN).',
                  whatToCheck:
                      'Expected $expectedDevice, found $foundDevice$originHint. Verify patch labels.',
                  source: 'Baseline',
                ),
              ),
            );
          }
        }

        // 4. Native VLAN drift
        if (basePort.isOperUp &&
            currPort.isOperUp &&
            currPort.nativeVlan != basePort.nativeVlan) {
          final headline =
              'VLAN Drift (VLAN ${basePort.nativeVlan} → VLAN ${currPort.nativeVlan}) on ${currSw.friendlyName} ${currPort.portName}';
          drifts.add(
            BaselineDriftItem(
              kind: BaselineDriftKind.vlanChanged,
              severity: AlertSeverity.warning,
              switchIp: currSw.ipAddress,
              switchName: currSw.friendlyName,
              portNumber: currPort.portNumber,
              portName: currPort.portName,
              expectedValue: 'VLAN ${basePort.nativeVlan}',
              currentValue: 'VLAN ${currPort.nativeVlan}',
              summary: headline,
              alert: TriageAlert(
                id: 'base-vlan-${currSw.ipAddress}-${currPort.portNumber}',
                dedupeKey:
                    'baseline:${currSw.ipAddress}:port-${currPort.portNumber}:vlan',
                timestamp: now,
                severity: AlertSeverity.warning,
                switchIp: currSw.ipAddress,
                switchName: currSw.friendlyName,
                portNumber: currPort.portNumber,
                portName: currPort.portName,
                deviceName: expectedDevice,
                headline: headline,
                showImpact:
                    '$expectedDevice is now on VLAN ${currPort.nativeVlan} instead of VLAN ${basePort.nativeVlan}.',
                whatToCheck:
                    'Check switch port VLAN assignment on ${currPort.portName}.',
                source: 'Baseline',
              ),
            ),
          );
        }
      }
    }

    return drifts;
  }

  static String _speedStr(int mbps) {
    if (mbps <= 0) return 'Down';
    if (mbps >= 1000) return '${(mbps / 1000).round()}G';
    return '${mbps}M';
  }
}
