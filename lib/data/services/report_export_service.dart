import 'dart:convert';

import 'package:intl/intl.dart';

import '../../domain/models/monitored_switch.dart';
import '../../domain/models/triage_alert.dart';

/// Exports Show Scout rig telemetry and triage alerts as Markdown, CSV, or JSON.
class ReportExportService {
  ReportExportService._();

  static final DateFormat _tsFormat = DateFormat('yyyy-MM-dd HH:mm:ss');

  static String toMarkdown({
    required List<MonitoredSwitch> switches,
    required List<TriageAlert> alerts,
    List<TriageAlert> resolvedAlerts = const [],
  }) {
    final buf = StringBuffer();
    buf.writeln('# Show Scout — Live Production Network Health Report');
    buf.writeln('Generated: ${_tsFormat.format(DateTime.now())}');
    buf.writeln();

    final online = switches.where((s) => s.isOnline).length;
    final critCount =
        alerts.where((a) => a.severity == AlertSeverity.critical).length;
    final warnCount =
        alerts.where((a) => a.severity == AlertSeverity.warning).length;
    buf.writeln(
      '**Summary:** $online/${switches.length} switches online • $critCount critical • $warnCount warnings',
    );
    buf.writeln();

    if (alerts.isNotEmpty) {
      buf.writeln('## Active Triage Alerts');
      buf.writeln('| Severity | Switch | Port | What Happened | What to Check |');
      buf.writeln('| :--- | :--- | :--- | :--- | :--- |');
      for (final a in alerts) {
        buf.writeln(
          '| ${a.severity.label} | ${a.switchName} | ${a.portName ?? '-'} | ${a.headline} | ${a.whatToCheck} |',
        );
      }
      buf.writeln();
    }

    if (resolvedAlerts.isNotEmpty) {
      buf.writeln('## Resolved Alert History');
      buf.writeln('| Severity | Switch | Port | First Seen | Cleared | What Happened |');
      buf.writeln('| :--- | :--- | :--- | :--- | :--- | :--- |');
      for (final a in resolvedAlerts) {
        buf.writeln(
          '| ${a.severity.label} | ${a.switchName} | ${a.portName ?? '-'} | '
          '${_tsFormat.format(a.effectiveFirstSeen.toLocal())} | '
          '${a.clearedAt != null ? _tsFormat.format(a.clearedAt!.toLocal()) : '-'} | '
          '${a.headline} |',
        );
      }
      buf.writeln();
    }

    buf.writeln('## Monitored Switches');
    buf.writeln('| Switch | IP | Model | Status | Uptime | PoE | Roles |');
    buf.writeln('| :--- | :--- | :--- | :--- | :--- | :--- | :--- |');
    for (final sw in switches) {
      final roles = <String>[
        if (sw.isStpRoot) 'STP ROOT',
        if (sw.isIgmpQuerier) 'IGMP QUERIER',
      ];
      final poe = sw.hasPoe
          ? '${sw.poeConsumedWatts}W / ${sw.poeBudgetWatts}W (${sw.poeUtilizationPercent.toStringAsFixed(0)}%)'
          : '—';
      buf.writeln(
        '| ${sw.friendlyName} | `${sw.ipAddress}` | ${sw.vendorModel} | '
        '${sw.isOnline ? 'Online' : 'OFFLINE'} | ${sw.formattedUptime} | $poe | '
        '${roles.isEmpty ? '—' : roles.join(', ')} |',
      );
    }

    return buf.toString();
  }

  static String toCsv({
    required List<MonitoredSwitch> switches,
  }) {
    final buf = StringBuffer();
    buf.writeln(
      'Switch,SwitchIP,Port,PortAlias,LinkState,SpeedMbps,Duplex,VLAN,RxMbps,TxMbps,InErrors,OutErrors,PoEState,PoEWatts,DeviceName,MAC,DeviceIP,Vendor',
    );
    for (final sw in switches) {
      for (final p in sw.ports) {
        if (p.connectedDevices.isEmpty) {
          buf.writeln(_csvRow([
            sw.friendlyName,
            sw.ipAddress,
            p.portName,
            p.portAlias ?? '',
            p.isOperUp ? 'Up' : 'Down',
            '${p.speedMbps}',
            p.duplex.label,
            '${p.nativeVlan}',
            p.rxMbps.toStringAsFixed(2),
            p.txMbps.toStringAsFixed(2),
            '${p.inErrors}',
            '${p.outErrors}',
            p.poeState.label,
            p.poeWatts?.toStringAsFixed(1) ?? '',
            p.lldpNeighborName ?? '',
            '',
            '',
            '',
          ]));
        } else {
          for (final d in p.connectedDevices) {
            buf.writeln(_csvRow([
              sw.friendlyName,
              sw.ipAddress,
              p.portName,
              p.portAlias ?? '',
              p.isOperUp ? 'Up' : 'Down',
              '${p.speedMbps}',
              p.duplex.label,
              '${d.vlanId ?? p.nativeVlan}',
              p.rxMbps.toStringAsFixed(2),
              p.txMbps.toStringAsFixed(2),
              '${p.inErrors}',
              '${p.outErrors}',
              p.poeState.label,
              p.poeWatts?.toStringAsFixed(1) ?? '',
              d.displayName,
              d.macAddress,
              d.ipAddress ?? '',
              d.vendor,
            ]));
          }
        }
      }
    }
    return buf.toString();
  }

  static String toJsonString({
    required List<MonitoredSwitch> switches,
    required List<TriageAlert> alerts,
    List<TriageAlert> resolvedAlerts = const [],
  }) {
    final payload = {
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'summary': {
        'switchCount': switches.length,
        'onlineCount': switches.where((s) => s.isOnline).length,
        'criticalAlerts':
            alerts.where((a) => a.severity == AlertSeverity.critical).length,
        'warningAlerts':
            alerts.where((a) => a.severity == AlertSeverity.warning).length,
        'resolvedAlerts': resolvedAlerts.length,
      },
      'alerts': alerts.map((a) => a.toJson()).toList(),
      'resolvedAlerts': resolvedAlerts.map((a) => a.toJson()).toList(),
      'switches': switches
          .map(
            (sw) => {
              'ipAddress': sw.ipAddress,
              'friendlyName': sw.friendlyName,
              'vendorModel': sw.vendorModel,
              'isOnline': sw.isOnline,
              'uptime': sw.formattedUptime,
              'isStpRoot': sw.isStpRoot,
              'isIgmpQuerier': sw.isIgmpQuerier,
              'poeBudgetWatts': sw.poeBudgetWatts,
              'poeConsumedWatts': sw.poeConsumedWatts,
              'activePorts': sw.activePortsCount,
              'totalPorts': sw.ports.length,
            },
          )
          .toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static String _csvRow(List<String> fields) {
    return fields.map((f) {
      if (f.contains(',') || f.contains('"') || f.contains('\n')) {
        return '"${f.replaceAll('"', '""')}"';
      }
      return f;
    }).join(',');
  }
}
