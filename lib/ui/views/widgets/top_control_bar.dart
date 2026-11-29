import 'package:material_ui/material_ui.dart';

import '../../../core/constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/network_adapter_info.dart';
import '../../view_models/monitor_view_model.dart';

/// Tier 1 — 52px Top Control Bar conforming to `UI_AND_DESIGN_PRINCIPLES.md`
/// and `SHOW_SCOUT_SPECIFICATION.md`.
class TopControlBar extends StatelessWidget {
  const TopControlBar({
    super.key,
    required this.vm,
    required this.onAddSwitch,
    required this.onShowSetupGuide,
    required this.onShowUserManual,
    required this.onExport,
  });

  final MonitorViewModel vm;
  final VoidCallback onAddSwitch;
  final VoidCallback onShowSetupGuide;
  final VoidCallback onShowUserManual;
  final void Function(String format) onExport;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          // Zone 1: Brand
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: AppTheme.accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: AppTheme.accent.withValues(alpha: 0.45),
              ),
            ),
            child: Icon(Icons.radar, size: 18, color: AppTheme.accent),
          ),
          const SizedBox(width: 10),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppConstants.appTitleUpper,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0,
                  color: AppTheme.textPrimary,
                ),
              ),
              Text(
                AppConstants.appSubtitle,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
          Container(width: 1, height: 26, color: AppTheme.border),
          const SizedBox(width: 8),

          // Zone 2–5: Interface, Poll Rate, Syslog Port, Actions & Utilities
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildAdapterSelector(),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Refresh Network Adapters',
                    icon: Icon(
                      Icons.refresh,
                      size: 16,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: vm.refreshAdapters,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                  const SizedBox(width: 4),
                  _buildPollIntervalSelector(),
                  const SizedBox(width: 6),
                  _buildSyslogPortSelector(),
                  const SizedBox(width: 8),

                  // Zone 3: Primary Actions
                  FilledButton.icon(
                    onPressed: vm.isMonitoring
                        ? vm.stopMonitoring
                        : vm.startMonitoring,
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          vm.isMonitoring ? AppTheme.error : AppTheme.success,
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
                    icon: Icon(
                      vm.isMonitoring ? Icons.stop : Icons.play_arrow,
                      size: 15,
                    ),
                    label: Text(vm.isMonitoring ? 'Stop' : 'Start'),
                  ),
                  const SizedBox(width: 6),
                  _buildBaselineButton(),
                  const SizedBox(width: 6),

                  // Zone 4: Ecosystem & Demo
                  OutlinedButton.icon(
                    onPressed: onAddSwitch,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.textPrimary,
                      side: BorderSide(color: AppTheme.border),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    icon: Icon(
                      Icons.add_circle_outline,
                      size: 14,
                      color: AppTheme.accent,
                    ),
                    label: const Text('Add Switch'),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: onShowSetupGuide,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.textSecondary,
                      side: BorderSide(color: AppTheme.border),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    icon: const Icon(Icons.menu_book_outlined, size: 14),
                    label: const Text('Guide'),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: vm.toggleDemoMode,
                    style: OutlinedButton.styleFrom(
                      foregroundColor:
                          vm.isDemoMode ? AppTheme.warning : AppTheme.accent,
                      side: BorderSide(
                        color: vm.isDemoMode
                            ? AppTheme.warning
                            : AppTheme.accent.withValues(alpha: 0.6),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    icon: Icon(
                      vm.isDemoMode ? Icons.close : Icons.science_outlined,
                      size: 14,
                    ),
                    label: Text(vm.isDemoMode ? 'Exit Demo' : 'Demo'),
                  ),
                  const SizedBox(width: 6),

                  // Zone 5: Utilities
                  IconButton(
                    tooltip: 'User Manual',
                    onPressed: onShowUserManual,
                    icon: Icon(
                      Icons.help_outline,
                      size: 17,
                      color: AppTheme.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Clear Active Alerts',
                    onPressed: vm.alerts.isEmpty ? null : vm.clearAlerts,
                    icon: Icon(
                      Icons.notifications_off_outlined,
                      size: 17,
                      color: vm.alerts.isEmpty
                          ? AppTheme.textMuted
                          : AppTheme.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Import / Export Reports & .netdesign',
                    onSelected: onExport,
                    color: AppTheme.surfaceElevated,
                    icon: Icon(
                      Icons.download_outlined,
                      size: 18,
                      color: AppTheme.textSecondary,
                    ),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'import_netdesign',
                        child: Text(
                          'Import Net-Design (.netdesign)…',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.accent,
                          ),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'export_netdesign_file',
                        enabled: vm.switches.isNotEmpty,
                        child: Text(
                          'Export to Net-Design (.netdesign)…',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: vm.switches.isNotEmpty
                                ? AppTheme.accent
                                : AppTheme.textMuted,
                          ),
                        ),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: 'markdown',
                        child: Text(
                          'Copy Markdown Report',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'csv',
                        child: Text(
                          'Copy CSV Port Inventory',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'json',
                        child: Text(
                          'Copy JSON Snapshot',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      if (vm.isBaselineLocked)
                        PopupMenuItem(
                          value: 'baseline',
                          child: Text(
                            'Copy Locked Baseline JSON',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.accent,
                            ),
                          ),
                        ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: 'forget_rig',
                        child: Text(
                          'Forget Saved Rig & Secrets',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBaselineButton() {
    final locked = vm.isBaselineLocked;
    final drift = vm.baselineDriftCount;
    final bg = !locked
        ? AppTheme.accent
        : (drift > 0 ? AppTheme.error : AppTheme.success);

    return FilledButton.icon(
      onPressed: vm.switches.isEmpty ? null : vm.toggleBaselineLock,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppTheme.surfaceHigh,
        disabledForegroundColor: AppTheme.textMuted,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      ),
      icon: Icon(
        locked ? Icons.lock : Icons.lock_open_outlined,
        size: 14,
      ),
      label: Text(
        locked ? 'Locked ($drift Drift)' : 'Lock Baseline',
      ),
    );
  }

  Widget _buildAdapterSelector() {
    return Container(
      height: 30,
      constraints: const BoxConstraints(maxWidth: 132),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<NetworkAdapterInfo>(
          isDense: true,
          isExpanded: true,
          value: vm.adapters.contains(vm.selectedAdapter)
              ? vm.selectedAdapter
              : vm.adapters.first,
          dropdownColor: AppTheme.surfaceElevated,
          style: TextStyle(
            fontSize: 11,
            fontFamily: 'monospace',
            color: AppTheme.textPrimary,
          ),
          icon: Icon(
            Icons.arrow_drop_down,
            size: 15,
            color: AppTheme.textSecondary,
          ),
          items: vm.adapters
              .map(
                (a) => DropdownMenuItem<NetworkAdapterInfo>(
                  value: a,
                  child: Text(
                    a.displayName,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (val) {
            if (val != null) vm.selectAdapter(val);
          },
        ),
      ),
    );
  }

  Widget _buildPollIntervalSelector() {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          isDense: true,
          value: vm.pollIntervalSeconds,
          dropdownColor: AppTheme.surfaceElevated,
          style: TextStyle(
            fontSize: 11,
            fontFamily: 'monospace',
            color: AppTheme.textPrimary,
          ),
          icon: Icon(
            Icons.arrow_drop_down,
            size: 15,
            color: AppTheme.textSecondary,
          ),
          items: AppConstants.pollIntervalsSeconds
              .map(
                (sec) => DropdownMenuItem<int>(
                  value: sec,
                  child: Text('${sec}s'),
                ),
              )
              .toList(),
          onChanged: (val) {
            if (val != null) vm.setPollInterval(val);
          },
        ),
      ),
    );
  }

  Widget _buildSyslogPortSelector() {
    final active = vm.isSyslogListening || vm.isDemoMode;
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: active
              ? AppTheme.success.withValues(alpha: 0.5)
              : AppTheme.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? AppTheme.success : AppTheme.textMuted,
            ),
          ),
          const SizedBox(width: 4),
          DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              isDense: true,
              value: vm.syslogPort,
              dropdownColor: AppTheme.surfaceElevated,
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: AppTheme.textPrimary,
              ),
              icon: Icon(
                Icons.arrow_drop_down,
                size: 15,
                color: AppTheme.textSecondary,
              ),
              items: AppConstants.syslogPorts
                  .map(
                    (port) => DropdownMenuItem<int>(
                      value: port,
                      child: Text('UDP :$port'),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) vm.setSyslogPort(val);
              },
            ),
          ),
        ],
      ),
    );
  }
}
