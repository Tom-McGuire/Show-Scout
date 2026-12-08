import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/monitored_switch.dart';
import '../../../domain/models/switch_port_telemetry.dart';
import '../../../domain/models/triage_alert.dart';

/// Visual rack switch faceplate card for Tier 4 Rack Faceplate Grid.
class SwitchFaceplateCard extends StatelessWidget {
  const SwitchFaceplateCard({
    super.key,
    required this.monitoredSwitch,
    required this.isSwitchSelected,
    required this.selectedPortNumber,
    required this.onSelectSwitch,
    required this.onSelectPort,
    required this.onRemoveSwitch,
    this.portSyslogAlerts = const {},
  });

  final MonitoredSwitch monitoredSwitch;
  final bool isSwitchSelected;
  final int? selectedPortNumber;
  final VoidCallback onSelectSwitch;
  final void Function(int portNumber) onSelectPort;
  final VoidCallback onRemoveSwitch;
  final Map<int, TriageAlert> portSyslogAlerts;

  @override
  Widget build(BuildContext context) {
    final sw = monitoredSwitch;
    final borderColor = !sw.isOnline || sw.hasCriticalIssue
        ? AppTheme.error.withValues(alpha: 0.7)
        : (isSwitchSelected
            ? AppTheme.accent
            : (sw.hasWarningIssue
                ? AppTheme.warning.withValues(alpha: 0.6)
                : AppTheme.border));

    final rj45Ports = sw.ports.where((p) => !p.isSfp).toList();
    final sfpPorts = sw.ports.where((p) => p.isSfp).toList();

    return InkWell(
      onTap: onSelectSwitch,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: borderColor,
            width: isSwitchSelected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Switch Header Row
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.only(top: 4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: !sw.isOnline || sw.hasCriticalIssue
                        ? AppTheme.error
                        : (sw.isPending
                            ? AppTheme.textMuted
                            : (sw.hasWarningIssue
                                ? AppTheme.warning
                                : AppTheme.success)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              sw.friendlyName,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            sw.ipAddress,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${sw.vendorModel} • Uptime ${sw.formattedUptime}'
                        '${sw.temperatureC != null ? ' • ${sw.temperatureC!.toStringAsFixed(0)}°C' : ''}'
                        '${sw.pollLatencyMs != null ? ' • ${sw.pollLatencyMs}ms' : ''}',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                // Role Badges
                Wrap(
                  spacing: 4,
                  children: [
                    if (!sw.isOnline)
                      _rolePill('OFFLINE', AppTheme.error)
                    else if (sw.isPending)
                      _rolePill('PENDING', AppTheme.textMuted),
                    if (sw.isStpRoot)
                      _rolePill(
                        'STP ROOT',
                        sw.stpPriority == AppConstants.defaultStpPriority
                            ? AppTheme.warning
                            : AppTheme.accent,
                      ),
                    if (sw.isIgmpQuerier)
                      _rolePill('IGMP QUERIER', AppTheme.purple),
                  ],
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Remove Switch',
                  icon: Icon(
                    Icons.close,
                    size: 15,
                    color: AppTheme.textMuted,
                  ),
                  onPressed: onRemoveSwitch,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Visual Port Faceplate Chassis
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.surfaceHigh,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.border),
              ),
              child: sw.ports.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Text(
                          sw.isOnline
                              ? 'Awaiting port telemetry…'
                              : 'Switch unreachable — check power / SNMP community',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ),
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (rj45Ports.isNotEmpty)
                          Expanded(
                            child: Wrap(
                              spacing: 5,
                              runSpacing: 5,
                              children: rj45Ports
                                  .map(
                                    (p) => _PortTile(
                                      port: p,
                                      isSelected: isSwitchSelected &&
                                          selectedPortNumber == p.portNumber,
                                      syslogAlert:
                                          portSyslogAlerts[p.portNumber],
                                      onTap: () => onSelectPort(p.portNumber),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        if (rj45Ports.isNotEmpty && sfpPorts.isNotEmpty)
                          Container(
                            width: 1,
                            height: 44,
                            margin: const EdgeInsets.symmetric(horizontal: 10),
                            color: AppTheme.border,
                          ),
                        if (sfpPorts.isNotEmpty)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'SFP / UPLINKS',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 5,
                                runSpacing: 5,
                                children: sfpPorts
                                    .map(
                                      (p) => _PortTile(
                                        port: p,
                                        isSelected: isSwitchSelected &&
                                            selectedPortNumber == p.portNumber,
                                        syslogAlert:
                                            portSyslogAlerts[p.portNumber],
                                        onTap: () => onSelectPort(p.portNumber),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ],
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 10),

            // Bottom Telemetry Strip: PoE Utilization Bar + Uplink Sparkline
            Row(
              children: [
                if (sw.hasPoe) ...[
                  Expanded(
                    flex: 3,
                    child: _buildPoeBar(sw),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  flex: 2,
                  child: _buildSparklineStrip(sw),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _rolePill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
          color: color,
        ),
      ),
    );
  }

  Widget _buildPoeBar(MonitoredSwitch sw) {
    final pct = sw.poeUtilizationPercent;
    final barColor = pct >= AppConstants.poeCriticalPercent
        ? AppTheme.error
        : (pct >= AppConstants.poeWarningPercent
            ? AppTheme.warning
            : AppTheme.success);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'PoE Budget',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            Text(
              '${sw.poeConsumedWatts}W / ${sw.poeBudgetWatts}W • ${pct.toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 10,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
                color: barColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: (pct / 100.0).clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: AppTheme.border,
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ),
      ],
    );
  }

  Widget _buildSparklineStrip(MonitoredSwitch sw) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Peak Uplink',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            Text(
              '${sw.peakUplinkMbps.toStringAsFixed(1)} Mbps',
              style: TextStyle(
                fontSize: 10,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
                color: AppTheme.accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        SizedBox(
          height: 18,
          width: double.infinity,
          child: CustomPaint(
            painter: _BandwidthSparklinePainter(
              values: sw.uplinkBandwidthHistory,
              isDark: AppTheme.isDark,
            ),
          ),
        ),
      ],
    );
  }
}

class _PortTile extends StatelessWidget {
  const _PortTile({
    required this.port,
    required this.isSelected,
    required this.onTap,
    this.syslogAlert,
  });

  final SwitchPortTelemetry port;
  final bool isSelected;
  final VoidCallback onTap;
  final TriageAlert? syslogAlert;

  @override
  Widget build(BuildContext context) {
    var health = port.healthState;
    if (syslogAlert != null) {
      if (syslogAlert!.severity == AlertSeverity.critical) {
        health = PortHealthState.critical;
      } else if (syslogAlert!.severity == AlertSeverity.warning &&
          health != PortHealthState.critical) {
        health = PortHealthState.warning;
      }
    }
    final Color fillColor;
    final Color borderColor;
    final Color textColor;

    switch (health) {
      case PortHealthState.healthy:
        fillColor = AppTheme.success.withValues(alpha: 0.22);
        borderColor = AppTheme.success;
        textColor = AppTheme.textPrimary;
      case PortHealthState.warning:
        fillColor = AppTheme.warning.withValues(alpha: 0.24);
        borderColor = AppTheme.warning;
        textColor = AppTheme.textPrimary;
      case PortHealthState.critical:
        fillColor = AppTheme.error.withValues(alpha: 0.28);
        borderColor = AppTheme.error;
        textColor = AppTheme.textPrimary;
      case PortHealthState.stpBlocked:
        fillColor = AppTheme.purple.withValues(alpha: 0.20);
        borderColor = AppTheme.purple;
        textColor = AppTheme.textPrimary;
      case PortHealthState.down:
      case PortHealthState.disabled:
        fillColor = AppTheme.surface;
        borderColor = AppTheme.border;
        textColor = AppTheme.textMuted;
    }

    final tooltipParts = <String>[
      '${port.portName} (${port.speedLabel})',
      if (port.poeState == PoePortState.delivering && port.poeWatts != null)
        'PoE ${port.poeWatts!.toStringAsFixed(1)}W'
      else if (port.poeState.isFault)
        'PoE ${port.poeState.label}',
      'VLAN ${port.nativeVlan}',
      if (port.stpState == StpPortState.blocking) 'STP Ring Split',
      if (port.opticalRxDbm != null)
        'Rx ${port.opticalRxDbm!.toStringAsFixed(1)} dBm',
      port.primaryDeviceLabel,
      if (syslogAlert != null) 'Syslog: ${syslogAlert!.headline}',
    ];

    return Tooltip(
      message: tooltipParts.join(' • '),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: port.isSfp ? 46 : 38,
          height: 36,
          decoration: BoxDecoration(
            color: fillColor,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: isSelected ? AppTheme.accent : borderColor,
              width: isSelected ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '${port.portNumber}',
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: textColor,
                    ),
                  ),
                  if (port.poeState == PoePortState.delivering)
                    Icon(Icons.bolt, size: 9, color: AppTheme.warning),
                  if (port.poeState.isFault)
                    Icon(Icons.bolt, size: 9, color: AppTheme.error),
                ],
              ),
              Text(
                port.stpState == StpPortState.blocking
                    ? 'BLK'
                    : (port.isOperUp ? port.speedLabel : '—'),
                style: TextStyle(
                  fontSize: 8,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                  color: health == PortHealthState.down
                      ? AppTheme.textMuted
                      : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BandwidthSparklinePainter extends CustomPainter {
  const _BandwidthSparklinePainter({
    required this.values,
    required this.isDark,
  });

  final List<double> values;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..color = AppTheme.border.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      bgPaint,
    );

    if (values.length < 2) return;
    final maxVal = math.max(values.reduce(math.max), 1.0);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = (i / (values.length - 1)) * size.width;
      final y = size.height - 2 - ((values[i] / maxVal) * (size.height - 4));
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = AppTheme.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _BandwidthSparklinePainter oldDelegate) {
    return oldDelegate.isDark != isDark || oldDelegate.values != values;
  }
}
