import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/triage_alert.dart';
import '../../view_models/monitor_view_model.dart';

/// Tier 4 View: Plain-English Active Alerts & Timeline with
/// What Happened / Likely Show Impact / What to Check cards.
class AlertTimelineView extends StatelessWidget {
  const AlertTimelineView({super.key, required this.vm});

  final MonitorViewModel vm;
  static final DateFormat _timeFmt = DateFormat('HH:mm:ss');

  @override
  Widget build(BuildContext context) {
    final alerts = vm.filteredAlerts;
    if (alerts.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified_outlined, size: 42, color: AppTheme.success),
            const SizedBox(height: 10),
            Text(
              'No Active Alerts',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'All monitored switches and ports are operating within healthy thresholds.',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: alerts.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final alert = alerts[index];
        final sevColor = switch (alert.severity) {
          AlertSeverity.critical => AppTheme.error,
          AlertSeverity.warning => AppTheme.warning,
          AlertSeverity.info => AppTheme.accent,
        };

        return InkWell(
          onTap: () => vm.selectSwitchPort(
            alert.switchIp,
            portNumber: alert.portNumber,
          ),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: sevColor.withValues(alpha: 0.55)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: sevColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: sevColor.withValues(alpha: 0.5)),
                      ),
                      child: Text(
                        alert.severity.label,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: sevColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        alert.headline,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      '${alert.source} • ${_timeFmt.format(alert.timestamp)}',
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _triageLine(
                  label: 'Likely Show Impact:',
                  value: alert.showImpact,
                  labelColor: AppTheme.textSecondary,
                ),
                const SizedBox(height: 4),
                _triageLine(
                  label: 'What to Check:',
                  value: alert.whatToCheck,
                  labelColor: sevColor,
                ),
                if (alert.rawDetail != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    alert.rawDetail!,
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _triageLine({
    required String label,
    required String value,
    required Color labelColor,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 128,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: labelColor,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
