import 'package:material_ui/material_ui.dart';

import '../../../core/constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/network_adapter_info.dart';
import '../../view_models/monitor_view_model.dart';

/// Tier 1 — 52px Top Control Bar conforming strictly to
/// `TOP_BAR_STANDARDIZATION_SPEC.md` (5-Zone layout, 6px button radii,
/// space-between left/right clusters, standardized `Load Demo`, `Clear`,
/// and `Export ▾` chip).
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

  static final RoundedRectangleBorder _btnShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(6),
  );

  @override
  Widget build(BuildContext context) {
    final isRunning = vm.isMonitoring;
    final isDemo = vm.isDemoMode;

    return Container(
      height: 52,
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border(bottom: BorderSide(color: AppTheme.border, width: 1)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Left Cluster: Zone 1 (Branding) -> Zone 2 (Interface) -> Zone 3 (Primary)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // ==================== ZONE 1: BRANDING ====================
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.asset(
                            'assets/icons/app_icon.png',
                            width: 32,
                            height: 32,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: AppTheme.accent.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Icon(
                                Icons.radar,
                                size: 18,
                                color: AppTheme.accent,
                              ),
                            ),
                          ),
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
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.8,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Text(
                              AppConstants.appSubtitle,
                              style: TextStyle(
                                fontSize: 10,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 16),

                        // ==================== ZONE 2: INTERFACE & POLL ====================
                        _buildAdapterSelector(context),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Refresh Interfaces',
                          icon: Icon(
                            Icons.refresh,
                            size: 16,
                            color: AppTheme.textSecondary,
                          ),
                          onPressed: vm.refreshAdapters,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                        ),
                        const SizedBox(width: 6),
                        _buildPollIntervalSelector(),
                        const SizedBox(width: 6),
                        _buildSyslogPortSelector(),
                        const SizedBox(width: 12),

                        // ==================== ZONE 3: PRIMARY ACTIONS ====================
                        FilledButton.icon(
                          onPressed: isRunning
                              ? vm.stopMonitoring
                              : vm.startMonitoring,
                          style: FilledButton.styleFrom(
                            backgroundColor: isRunning
                                ? AppTheme.error
                                : AppTheme.success,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            shape: _btnShape,
                          ),
                          icon: Icon(
                            isRunning ? Icons.stop : Icons.play_arrow,
                            size: 17,
                          ),
                          label: Text(
                            isRunning ? 'Stop' : 'Start',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _buildBaselineButton(),
                      ],
                    ),

                    const SizedBox(width: 16),

                    // Right Cluster: Zone 4 (Ecosystem & Demo) -> Zone 5 (Clear & Export)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // ==================== ZONE 4: ECOSYSTEM & DEMO ====================
                        OutlinedButton.icon(
                          onPressed: onAddSwitch,
                          icon: const Icon(Icons.router_outlined, size: 15),
                          label: const Text(
                            'Add Switch',
                            style: TextStyle(fontSize: 11),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textPrimary,
                            side: BorderSide(color: AppTheme.border),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            shape: _btnShape,
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: vm.toggleDemoMode,
                          icon: Icon(
                            isDemo
                                ? Icons.stop_circle_outlined
                                : Icons.play_circle_outline,
                            size: 15,
                            color: isDemo ? AppTheme.warning : null,
                          ),
                          label: Text(
                            isDemo ? 'Exit Demo' : 'Load Demo',
                            style: TextStyle(
                              fontSize: 11,
                              color: isDemo ? AppTheme.warning : null,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textPrimary,
                            side: BorderSide(
                              color: isDemo
                                  ? AppTheme.warning.withValues(alpha: 0.7)
                                  : AppTheme.border,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            shape: _btnShape,
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Switch Setup Guide',
                          onPressed: onShowSetupGuide,
                          icon: Icon(
                            Icons.menu_book_outlined,
                            size: 16,
                            color: AppTheme.textSecondary,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                        ),
                        IconButton(
                          tooltip: 'User Manual',
                          onPressed: onShowUserManual,
                          icon: Icon(
                            Icons.help_outline,
                            size: 16,
                            color: AppTheme.textSecondary,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                        ),
                        const SizedBox(width: 6),

                        // ==================== ZONE 5: CLEAR & EXPORT ====================
                        OutlinedButton.icon(
                          onPressed: vm.alerts.isEmpty ? null : vm.clearAlerts,
                          icon: const Icon(
                            Icons.delete_sweep_outlined,
                            size: 15,
                          ),
                          label: const Text(
                            'Clear',
                            style: TextStyle(fontSize: 11),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.error,
                            side: BorderSide(color: AppTheme.border),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            shape: _btnShape,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _buildExportChipMenu(),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBaselineButton() {
    final locked = vm.isBaselineLocked;
    final drift = vm.baselineDriftCount;

    if (locked) {
      final bg = drift > 0 ? AppTheme.error : AppTheme.success;
      return FilledButton.icon(
        onPressed: vm.toggleBaselineLock,
        style: FilledButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          shape: _btnShape,
        ),
        icon: const Icon(Icons.lock, size: 15),
        label: Text(
          'Locked ($drift Drift)',
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        ),
      );
    }

    return FilledButton.tonalIcon(
      onPressed: vm.switches.isEmpty ? null : vm.toggleBaselineLock,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: _btnShape,
      ),
      icon: const Icon(Icons.lock_open_outlined, size: 15),
      label: const Text(
        'Lock Baseline',
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _buildExportChipMenu() {
    return PopupMenuButton<String>(
      tooltip: 'Import / Export Reports & .netdesign',
      onSelected: onExport,
      color: AppTheme.surfaceElevated,
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'import_netdesign',
          child: Row(
            children: [
              Icon(Icons.file_open_outlined, size: 15, color: AppTheme.accent),
              const SizedBox(width: 8),
              Text(
                'Import Net-Design (.netdesign)…',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.accent,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'export_netdesign_file',
          enabled: vm.switches.isNotEmpty,
          child: Row(
            children: [
              Icon(
                Icons.save_alt,
                size: 15,
                color: vm.switches.isNotEmpty
                    ? AppTheme.accent
                    : AppTheme.textMuted,
              ),
              const SizedBox(width: 8),
              Text(
                'Export to Net-Design (.netdesign)…',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: vm.switches.isNotEmpty
                      ? AppTheme.accent
                      : AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'markdown',
          child: Text(
            'Copy Markdown Report',
            style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
          ),
        ),
        PopupMenuItem(
          value: 'csv',
          child: Text(
            'Copy CSV Port Inventory',
            style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
          ),
        ),
        PopupMenuItem(
          value: 'json',
          child: Text(
            'Copy JSON Snapshot',
            style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
          ),
        ),
        if (vm.isBaselineLocked)
          PopupMenuItem(
            value: 'baseline',
            child: Text(
              'Copy Locked Baseline JSON',
              style: TextStyle(fontSize: 12, color: AppTheme.accent),
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'forget_rig',
          child: Text(
            'Forget Saved Rig & Secrets',
            style: TextStyle(fontSize: 12, color: AppTheme.error),
          ),
        ),
      ],
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTheme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.download, size: 15, color: AppTheme.textSecondary),
            const SizedBox(width: 6),
            Text(
              'Export',
              style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
            ),
            Icon(
              Icons.arrow_drop_down,
              size: 14,
              color: AppTheme.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdapterSelector(BuildContext context) {
    return Container(
      height: 32,
      constraints: const BoxConstraints(maxWidth: 168),
      padding: const EdgeInsets.symmetric(horizontal: 8),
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
          style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
          icon: Icon(
            Icons.arrow_drop_down,
            size: 16,
            color: AppTheme.textSecondary,
          ),
          items: vm.adapters.map((a) {
            IconData icon = Icons.lan_outlined;
            if (a.isAllInterfaces) {
              icon = Icons.public;
            } else if (a.name.toLowerCase().contains('wi-fi') ||
                a.name.toLowerCase().contains('wlan')) {
              icon = Icons.wifi;
            }
            return DropdownMenuItem<NetworkAdapterInfo>(
              value: a,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 13, color: AppTheme.accent),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      a.displayName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
          onChanged: (val) {
            if (val != null) vm.selectAdapter(val);
          },
        ),
      ),
    );
  }

  Widget _buildPollIntervalSelector() {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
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
            size: 16,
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
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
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
          const SizedBox(width: 5),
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
                size: 16,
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
