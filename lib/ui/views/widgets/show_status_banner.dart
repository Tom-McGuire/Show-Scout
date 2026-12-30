import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/services/demo_rig_generator.dart';
import '../../../domain/models/triage_alert.dart';
import '../../view_models/monitor_view_model.dart';

/// Tier 2 — Global Health & Show Status Banner for FOH/Dimmer visibility.
class ShowStatusBanner extends StatelessWidget {
  const ShowStatusBanner({super.key, required this.vm});

  final MonitorViewModel vm;

  @override
  Widget build(BuildContext context) {
    if (vm.lastError != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: AppTheme.error.withValues(alpha: 0.14),
          border: Border(
            bottom: BorderSide(color: AppTheme.error.withValues(alpha: 0.4)),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 16, color: AppTheme.error),
            const SizedBox(width: 10),
            Expanded(
              child: SelectableText(
                vm.lastError!,
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: vm.fixCommand != null ? 'monospace' : null,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            if (vm.fixCommand != null) ...[
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.copy, size: 13),
                label: const Text(
                  'Copy Fix Command',
                  style: TextStyle(fontSize: 11),
                ),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: vm.fixCommand!));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Copied privilege fix command to clipboard.'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
              ),
            ],
            const SizedBox(width: 4),
            IconButton(
              icon: Icon(Icons.close, size: 15, color: AppTheme.textSecondary),
              onPressed: vm.clearError,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            ),
          ],
        ),
      );
    }

    if (vm.switches.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: AppTheme.surfaceHigh,
          border: Border(bottom: BorderSide(color: AppTheme.border)),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 16, color: AppTheme.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'READY — Connect to your Management VLAN and click "Add Switch / Discover", or click "Demo" to preview a 4-switch festival rig.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final crit = vm.criticalAlertCount;
    final warn = vm.warningAlertCount;
    final online = vm.onlineSwitchCount;
    final total = vm.switches.length;

    late final Color statusColor;
    late final IconData icon;
    late final String headline;

    if (crit > 0) {
      statusColor = AppTheme.error;
      icon = Icons.report_problem;
      final topCrit = vm.alerts
          .where((a) => a.severity == AlertSeverity.critical)
          .take(2)
          .map((a) => a.headline)
          .join(' • ');
      headline =
          '$crit CRITICAL ALERT${crit == 1 ? '' : 'S'} — $topCrit';
    } else if (warn > 0) {
      statusColor = AppTheme.warning;
      icon = Icons.warning_amber_rounded;
      headline =
          '$warn WARNING${warn == 1 ? '' : 'S'} — $online/$total Switches Online • Check Active Alerts for cable/PoE triage';
    } else {
      statusColor = AppTheme.success;
      icon = Icons.check_circle;
      headline =
          'SHOW NETWORK HEALTHY — $online/$total Switches Online • 0 Active Alerts${vm.isDemoMode ? ' • DEMO MODE' : ''}';
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.14),
            border: Border(
              bottom: BorderSide(color: statusColor.withValues(alpha: 0.45)),
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 17, color: statusColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  headline,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              if (vm.isBaselineLocked)
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: (vm.baselineDriftCount > 0
                            ? AppTheme.error
                            : AppTheme.success)
                        .withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: (vm.baselineDriftCount > 0
                              ? AppTheme.error
                              : AppTheme.success)
                          .withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    vm.baselineDriftCount == 0
                        ? 'BASELINE LOCKED (0 DRIFT)'
                        : 'BASELINE DRIFT (${vm.baselineDriftCount})',
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: vm.baselineDriftCount > 0
                          ? AppTheme.error
                          : AppTheme.success,
                    ),
                  ),
                ),
              if (vm.isDemoMode)
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: AppTheme.warning.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    'DEMO RIG',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.warning,
                    ),
                  ),
                ),
              if (crit > 0 || warn > 0)
                TextButton(
                  onPressed: () =>
                      vm.setViewMode(MonitorViewMode.alertsTimeline),
                  style: TextButton.styleFrom(
                    foregroundColor: statusColor,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: const Size(0, 24),
                  ),
                  child: const Text(
                    'View Alerts',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ),
        if (vm.isDemoMode) _buildDemoFaultSimulatorStrip(),
      ],
    );
  }

  Widget _buildDemoFaultSimulatorStrip() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.bolt, size: 14, color: AppTheme.warning),
          const SizedBox(width: 6),
          Text(
            'DEMO FAULT SIMULATOR:',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: AppTheme.warning,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final fault in DemoFaultType.values) ...[
                    OutlinedButton(
                      onPressed: () => vm.injectDemoFault(fault),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.textPrimary,
                        side: BorderSide(color: AppTheme.border),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        minimumSize: const Size(0, 24),
                      ),
                      child: Text(
                        fault.label,
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: vm.openGuidedTour,
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.accent,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(0, 24),
            ),
            icon: const Icon(Icons.slideshow, size: 13),
            label: const Text('Tour', style: TextStyle(fontSize: 10)),
          ),
          TextButton.icon(
            onPressed: vm.resetDemoRig,
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(0, 24),
            ),
            icon: const Icon(Icons.restart_alt, size: 13),
            label: const Text('Reset Rig', style: TextStyle(fontSize: 10)),
          ),
        ],
      ),
    );
  }
}
