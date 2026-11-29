import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

class _TourStep {
  const _TourStep({
    required this.title,
    required this.body,
    required this.icon,
  });

  final String title;
  final String body;
  final IconData icon;
}

/// Interactive 5-step spotlight walkthrough overlay for Show Scout Demo Mode.
class GuidedTourOverlay extends StatefulWidget {
  const GuidedTourOverlay({
    super.key,
    required this.onDismiss,
  });

  final VoidCallback onDismiss;

  @override
  State<GuidedTourOverlay> createState() => _GuidedTourOverlayState();
}

class _GuidedTourOverlayState extends State<GuidedTourOverlay> {
  int _step = 0;

  static const List<_TourStep> _steps = [
    _TourStep(
      title: '1. Single-Cable Management VLAN Monitoring',
      body:
          'Plug your laptop into the Management VLAN and add switches via read-only SNMPv2c. Show Scout polls link speed, PoE wattage, fiber optical power, STP ring state, and MAC tables across every VLAN.',
      icon: Icons.radar,
    ),
    _TourStep(
      title: '2. Visual Rack Faceplate Grid',
      body:
          'Each switch card displays live RJ45 & SFP+ port LEDs (Green = Healthy, Amber = 100M/Errors/Weak Fiber, Red = PoE Fault/Drop, Purple = STP Ring Split), PoE budget bars, and uplink bandwidth sparklines.',
      icon: Icons.dns_outlined,
    ),
    _TourStep(
      title: '3. Plain-English Triage & Live Syslog',
      body:
          'Every SNMP delta and UDP Syslog event (Cisco, Netgear, Luminex) is normalized to the exact port and connected device, telling you What Happened, Likely Show Impact, and What to Check.',
      icon: Icons.notifications_active_outlined,
    ),
    _TourStep(
      title: '4. Lock Show Baseline',
      body:
          'Once focus and soundcheck are complete, click "Lock Baseline" in the top bar. Any subsequent link drop, 100M step-down, swapped cable, switch reboot, or STP root shift triggers an instant drift alert.',
      icon: Icons.lock_outline,
    ),
    _TourStep(
      title: '5. Try the Demo Fault Simulator',
      body:
          'Use the Demo Fault Simulator bar to inject a Link Drop, 100M Step-Down, Swapped Cable, Switch Reboot, STP Ring Shift, or Dirty Fiber (-19.2 dBm) and inspect the live BASELINE DIFF tab below.',
      icon: Icons.science_outlined,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final current = _steps[_step];
    final isLast = _step == _steps.length - 1;

    return Positioned.fill(
      child: Material(
        color: Colors.black.withValues(alpha: 0.55),
        child: Center(
          child: Container(
            width: 480,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.accent, width: 1.5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(current.icon, size: 20, color: AppTheme.accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'SHOW SCOUT WALKTHROUGH • STEP ${_step + 1} OF ${_steps.length}',
                            style: TextStyle(
                              fontSize: 10,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              color: AppTheme.accent,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            current.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  current.body,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    TextButton(
                      onPressed: widget.onDismiss,
                      child: Text(
                        'Skip Tour',
                        style: TextStyle(color: AppTheme.textMuted),
                      ),
                    ),
                    const Spacer(),
                    if (_step > 0)
                      OutlinedButton(
                        onPressed: () => setState(() => _step--),
                        child: const Text('Back'),
                      ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        if (isLast) {
                          widget.onDismiss();
                        } else {
                          setState(() => _step++);
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.accent,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(isLast ? 'Finish' : 'Next'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
