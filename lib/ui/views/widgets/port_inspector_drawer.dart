import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/connected_port_device.dart';
import '../../../domain/models/monitored_switch.dart';
import '../../../domain/models/switch_port_telemetry.dart';
import '../../../domain/models/syslog_event.dart';
import '../../view_models/monitor_view_model.dart';

/// Tier 5 — Collapsible 240px 4-Tab Port / Switch Inspector & Persistent Status Bar.
class PortInspectorDrawer extends StatefulWidget {
  const PortInspectorDrawer({
    super.key,
    required this.vm,
    required this.onRenameDevice,
  });

  final MonitorViewModel vm;
  final void Function(ConnectedPortDevice device) onRenameDevice;

  @override
  State<PortInspectorDrawer> createState() => _PortInspectorDrawerState();
}

class _PortInspectorDrawerState extends State<PortInspectorDrawer> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final sw = vm.selectedSwitch;
    final port = vm.selectedPort;

    final deviceLogCount = sw != null
        ? vm
            .deviceLogsForPort(sw.ipAddress, portNumber: port?.portNumber)
            .length
        : 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (vm.inspectorExpanded && sw != null)
          Container(
            height: 236,
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              border: Border(top: BorderSide(color: AppTheme.border)),
            ),
            child: Column(
              children: [
                // Tab Header Bar
                Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceHigh,
                    border: Border(bottom: BorderSide(color: AppTheme.border)),
                  ),
                  child: Row(
                    children: [
                      _tabButton(0, 'PORT & DEVICE'),
                      _tabButton(1, 'ERROR & TRAFFIC COUNTERS'),
                      _tabButton(2, 'SWITCH SYSLOG FEED'),
                      _tabButton(
                        3,
                        deviceLogCount > 0
                            ? 'DEVICE LOG ($deviceLogCount)'
                            : 'DEVICE LOG',
                      ),
                      _tabButton(4, 'BASELINE DIFF'),
                      const Spacer(),
                      Text(
                        port != null
                            ? '${sw.friendlyName} • ${port.portName}'
                            : '${sw.friendlyName} (${sw.ipAddress})',
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          color: AppTheme.accent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Collapse Inspector',
                        icon: Icon(
                          Icons.keyboard_arrow_down,
                          size: 16,
                          color: AppTheme.textSecondary,
                        ),
                        onPressed: vm.toggleInspectorExpanded,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 24,
                          minHeight: 24,
                        ),
                      ),
                    ],
                  ),
                ),
                // Tab Body
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: switch (_tabIndex) {
                      0 => _buildPortAndDeviceTab(sw, port),
                      1 => _buildCountersTab(sw, port),
                      2 => _buildSwitchSyslogTab(vm, sw, port),
                      3 => _buildDeviceLogTab(vm, sw, port),
                      _ => _buildBaselineDiffTab(vm, sw, port),
                    },
                  ),
                ),
              ],
            ),
          ),

        // Persistent Status Bar
        Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            border: Border(top: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              Text(
                'Interface: ${vm.selectedAdapter.displayName}',
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(width: 14),
              Text(
                'Switches: ${vm.onlineSwitchCount}/${vm.switches.length} online',
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(width: 14),
              Text(
                'Alerts: ${vm.criticalAlertCount} crit / ${vm.warningAlertCount} warn',
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: vm.criticalAlertCount > 0
                      ? AppTheme.error
                      : AppTheme.textSecondary,
                ),
              ),
              const SizedBox(width: 14),
              Text(
                vm.isSharedLogDbTailing
                    ? 'Syslog: ${vm.syslogEvents.length} (shared_logs.db live)'
                    : 'Syslog: ${vm.syslogEvents.length} (UDP :${vm.syslogPort})',
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: vm.isSyslogListening || vm.isDemoMode
                      ? AppTheme.success
                      : AppTheme.textMuted,
                ),
              ),
              const Spacer(),
              if (sw != null && !vm.inspectorExpanded)
                InkWell(
                  onTap: vm.toggleInspectorExpanded,
                  child: Row(
                    children: [
                      Icon(
                        Icons.keyboard_arrow_up,
                        size: 14,
                        color: AppTheme.accent,
                      ),
                      Text(
                        'Inspect ${sw.friendlyName}',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(width: 12),
              Text(
                'shared_devices.db synced',
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: AppTheme.success,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tabButton(int index, String title) {
    final active = _tabIndex == index;
    return InkWell(
      onTap: () => setState(() => _tabIndex = index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? AppTheme.accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: active ? AppTheme.textPrimary : AppTheme.textMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildPortAndDeviceTab(
    MonitoredSwitch sw,
    SwitchPortTelemetry? port,
  ) {
    if (port == null) {
      return SingleChildScrollView(
        child: Wrap(
          spacing: 16,
          runSpacing: 10,
          children: [
            _kvCard('Switch Name', sw.friendlyName),
            _kvCard('Management IP', sw.ipAddress, mono: true),
            _kvCard('Model', sw.vendorModel),
            _kvCard('Uptime', sw.formattedUptime, mono: true),
            _kvCard(
              'STP Role',
              sw.isStpRoot
                  ? 'STP ROOT (Prio ${sw.stpPriority ?? '—'})'
                  : 'Non-Root (Root Cost ${sw.stpRootCost ?? '—'})',
            ),
            _kvCard(
              'IGMP Querier',
              sw.isIgmpQuerier ? 'Active on this switch' : 'External / None',
            ),
            _kvCard(
              'PoE Budget',
              sw.hasPoe
                  ? '${sw.poeConsumedWatts}W / ${sw.poeBudgetWatts}W'
                  : 'N/A',
              mono: true,
            ),
          ],
        ),
      );
    }

    final primaryDevice =
        port.connectedDevices.isNotEmpty ? port.connectedDevices.first : null;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    _kvCard('Port', '${port.portName}${port.portAlias != null ? ' (${port.portAlias})' : ''}', mono: true),
                    _kvCard('Link / Speed', '${port.isOperUp ? 'UP' : 'DOWN'} • ${port.speedLabel} • ${port.duplex.label}', mono: true),
                    _kvCard('Native VLAN', 'VLAN ${port.nativeVlan}${port.taggedVlans.length > 1 ? ' (Trunk: ${port.taggedVlans.join(", ")})' : ''}', mono: true),
                    _kvCard('PoE', port.poeWatts != null ? '${port.poeState.label} • ${port.poeWatts!.toStringAsFixed(1)}W' : port.poeState.label, mono: true),
                    _kvCard('STP State', port.stpState.label),
                    if (port.opticalRxDbm != null)
                      _kvCard(
                        'Optical DOM',
                        'Rx ${port.opticalRxDbm!.toStringAsFixed(1)} dBm / Tx ${port.opticalTxDbm?.toStringAsFixed(1) ?? '—'} dBm',
                        mono: true,
                      ),
                    if (port.lldpNeighborName != null)
                      _kvCard(
                        'LLDP Neighbor',
                        '${port.lldpNeighborName} (${port.lldpNeighborPort ?? 'Uplink'})',
                        mono: true,
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (primaryDevice != null) ...[
            const SizedBox(height: 10),
            Divider(color: AppTheme.border),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      _kvCard('Connected Device', primaryDevice.displayName),
                      _kvCard('MAC Address', primaryDevice.macAddress, mono: true),
                      _kvCard('IP Address', primaryDevice.ipAddress ?? '—', mono: true),
                      _kvCard('OUI Vendor', primaryDevice.vendor),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => widget.onRenameDevice(primaryDevice),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  icon: const Icon(Icons.edit, size: 13),
                  label: const Text('Rename Device'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCountersTab(
    MonitoredSwitch sw,
    SwitchPortTelemetry? port,
  ) {
    if (port == null) {
      return Center(
        child: Text(
          'Click any port tile on ${sw.friendlyName} to inspect live traffic and CRC error counters.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      );
    }

    return Wrap(
      spacing: 16,
      runSpacing: 10,
      children: [
        _kvCard('RX Throughput', '${port.rxMbps.toStringAsFixed(2)} Mbps', mono: true),
        _kvCard('TX Throughput', '${port.txMbps.toStringAsFixed(2)} Mbps', mono: true),
        _kvCard('Link Utilization', '${port.bandwidthUtilizationPercent.toStringAsFixed(1)}%', mono: true),
        _kvCard('In Errors (CRC/FCS)', '${port.inErrors} (+${port.inErrorsDelta} last poll)', mono: true),
        _kvCard('Out Errors', '${port.outErrors} (+${port.outErrorsDelta} last poll)', mono: true),
        _kvCard('In Discards', '${port.inDiscards} (+${port.inDiscardsDelta})', mono: true),
        _kvCard('Out Discards', '${port.outDiscards} (+${port.outDiscardsDelta})', mono: true),
        _kvCard('STP State', port.stpState.label),
      ],
    );
  }

  static final DateFormat _syslogTimeFmt = DateFormat('HH:mm:ss');

  Widget _buildSwitchSyslogTab(
    MonitorViewModel vm,
    MonitoredSwitch sw,
    SwitchPortTelemetry? port,
  ) {
    final events = vm.syslogEventsForSwitch(
      sw.ipAddress,
      portNumber: port?.portNumber,
    );
    if (events.isEmpty) {
      return Center(
        child: Text(
          port != null
              ? 'No correlated Syslog events for ${sw.friendlyName} ${port.portName}.'
              : 'No Syslog events received from ${sw.friendlyName} (${sw.ipAddress}) yet.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      );
    }

    return ListView.separated(
      itemCount: events.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: AppTheme.border),
      itemBuilder: (_, index) {
        final ev = events[index];
        final badgeColor = switch (ev.category) {
          SyslogEventCategory.poeFault ||
          SyslogEventCategory.stpChange ||
          SyslogEventCategory.hardwareFault => AppTheme.error,
          SyslogEventCategory.linkFlap ||
          SyslogEventCategory.linkDown ||
          SyslogEventCategory.opticalWarn ||
          SyslogEventCategory.companionAlert => AppTheme.warning,
          SyslogEventCategory.linkUp => AppTheme.success,
          SyslogEventCategory.deviceLog ||
          SyslogEventCategory.general => AppTheme.accent,
        };

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    _syslogTimeFmt.format(ev.receivedAt),
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      ev.category.label,
                      style: TextStyle(
                        fontSize: 9,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ev.plainEnglishSummary ?? ev.message,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                ev.message,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDeviceLogTab(
    MonitorViewModel vm,
    MonitoredSwitch sw,
    SwitchPortTelemetry? port,
  ) {
    final logs = vm.deviceLogsForPort(
      sw.ipAddress,
      portNumber: port?.portNumber,
    );
    if (logs.isEmpty) {
      final targetDesc = port != null
          ? '${port.primaryDeviceLabel} on ${sw.friendlyName} ${port.portName}'
          : 'connected devices on ${sw.friendlyName}';
      return Center(
        child: Text(
          'No device Syslog messages reported by $targetDesc yet. '
          'Device logs appear here automatically when endpoints send Syslog to Syslog-Server / Show Scout.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      );
    }

    return ListView.separated(
      itemCount: logs.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: AppTheme.border),
      itemBuilder: (_, index) {
        final ev = logs[index];
        final sevColor = ev.severity.code <= SyslogSeverity.error.code
            ? AppTheme.error
            : (ev.severity.code == SyslogSeverity.warning.code
                ? AppTheme.warning
                : AppTheme.accent);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _syslogTimeFmt.format(ev.receivedAt),
                style: TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: AppTheme.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: sevColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  ev.severity.label,
                  style: TextStyle(
                    fontSize: 9,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: sevColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (ev.connectedDeviceName != null) ...[
                Text(
                  ev.connectedDeviceName!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (ev.appName != null) ...[
                Text(
                  '[${ev.appName}]',
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: AppTheme.textMuted,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  ev.message,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBaselineDiffTab(
    MonitorViewModel vm,
    MonitoredSwitch sw,
    SwitchPortTelemetry? port,
  ) {
    if (!vm.isBaselineLocked) {
      return Center(
        child: Text(
          'Show Baseline is not locked yet. Click "Lock Baseline" in the Top Control Bar after focus/soundcheck.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      );
    }

    final drifts = vm.baselineDriftsForSwitch(
      sw.ipAddress,
      portNumber: port?.portNumber,
    );
    if (drifts.isEmpty) {
      return Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified, size: 18, color: AppTheme.success),
            const SizedBox(width: 8),
            Text(
              '0 Drift — ${sw.friendlyName}${port != null ? ' ${port.portName}' : ''} matches locked Show Baseline.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.success,
              ),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      itemCount: drifts.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: AppTheme.border),
      itemBuilder: (_, index) {
        final d = drifts[index];
        final col =
            d.severity.index == 0 ? AppTheme.error : AppTheme.warning;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: col.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  d.kind.label,
                  style: TextStyle(
                    fontSize: 9,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: col,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${d.portName != null ? '${d.portName}: ' : ''}Expected ${d.expectedValue} → Current ${d.currentValue}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _kvCard(String label, String value, {bool mono = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: AppTheme.textMuted,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontFamily: mono ? 'monospace' : null,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
