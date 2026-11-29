import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/switch_port_telemetry.dart';
import '../../view_models/monitor_view_model.dart';

/// Tier 4 View: Virtualized high-density Connected Devices Table across all
/// monitored switches and VLANs, with 1-click cross-suite device renaming.
class ConnectedDevicesTable extends StatelessWidget {
  const ConnectedDevicesTable({
    super.key,
    required this.vm,
    required this.onRenameDevice,
  });

  final MonitorViewModel vm;
  final void Function(ConnectedDeviceRow row) onRenameDevice;

  @override
  Widget build(BuildContext context) {
    final rows = vm.filteredConnectedDevices;
    if (rows.isEmpty) {
      return Center(
        child: Text(
          'No connected devices discovered yet.',
          style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
        ),
      );
    }

    return Column(
      children: [
        // Table Header
        Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: AppTheme.surfaceHigh,
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              _headerCell('DEVICE NAME', flex: 3),
              _headerCell('MAC ADDRESS', flex: 2),
              _headerCell('IP ADDRESS', flex: 2),
              _headerCell('OUI VENDOR', flex: 2),
              _headerCell('SWITCH / PORT', flex: 3),
              _headerCell('VLAN', width: 64),
              _headerCell('LINK / PoE', width: 110),
              const SizedBox(width: 36),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, color: AppTheme.border),
            itemBuilder: (context, index) {
              final row = rows[index];
              final isSelected = vm.selectedSwitchIp == row.switchIp &&
                  vm.selectedPortNumber == row.port.portNumber;
              final statusColor = switch (row.port.healthState) {
                PortHealthState.critical => AppTheme.error,
                PortHealthState.warning => AppTheme.warning,
                PortHealthState.stpBlocked => AppTheme.purple,
                PortHealthState.healthy => AppTheme.success,
                _ => AppTheme.textMuted,
              };

              return InkWell(
                onTap: () => vm.selectSwitchPort(
                  row.switchIp,
                  portNumber: row.port.portNumber,
                ),
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  color: isSelected
                      ? AppTheme.accent.withValues(alpha: 0.14)
                      : AppTheme.surface,
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: statusColor,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                row.device.displayName,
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
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          row.device.macAddress,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          row.device.ipAddress ?? '—',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          row.device.vendor,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Text(
                          '${row.switchName} • ${row.port.portName}',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 64,
                        child: Text(
                          'VLAN ${row.device.vlanId ?? row.port.nativeVlan}',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppTheme.accent,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 110,
                        child: Text(
                          row.port.poeWatts != null && row.port.poeWatts! > 0
                              ? '${row.port.speedLabel} • ${row.port.poeWatts!.toStringAsFixed(1)}W'
                              : row.port.speedLabel,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: statusColor,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 36,
                        child: IconButton(
                          tooltip: 'Rename Device (Syncs Across Suite)',
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 14,
                            color: AppTheme.textSecondary,
                          ),
                          onPressed: () => onRenameDevice(row),
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _headerCell(String label, {int? flex, double? width}) {
    final child = Text(
      label,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.5,
        color: AppTheme.textMuted,
      ),
    );
    if (width != null) return SizedBox(width: width, child: child);
    return Expanded(flex: flex ?? 1, child: child);
  }
}
