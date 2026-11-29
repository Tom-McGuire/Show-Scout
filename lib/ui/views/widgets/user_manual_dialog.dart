import 'package:material_ui/material_ui.dart';

import '../../../core/constants.dart';
import '../../../core/theme/app_theme.dart';

/// Built-in technician User Manual dialog accessible via the `?` button in Tier 1.
class UserManualDialog extends StatelessWidget {
  const UserManualDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppTheme.border),
      ),
      title: Row(
        children: [
          Icon(Icons.help_outline, size: 18, color: AppTheme.accent),
          const SizedBox(width: 8),
          Text(
            '${AppConstants.appName} v${AppConstants.appVersion} — User Manual',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _section(
                '1. Single-Cable Management VLAN Workflow',
                'Plug your laptop into the Management VLAN (typically VLAN 1). '
                    'Select your local Ethernet NIC in the Top Control Bar, click "Add Switch" '
                    'to enter switch IPs or scan local ARP neighbors, and click "Start".',
              ),
              _section(
                '2. Reading the Rack Faceplate Grid',
                '• Green Port: Healthy link at full expected speed.\n'
                    '• Amber Port: 100M step-down on a trunk, half-duplex, CRC errors, high bandwidth (>=80%), or weak fiber Rx (< -14 dBm).\n'
                    '• Red Port: PoE overload/fault, broken STP, critical fiber Rx (< -18 dBm), or dropped baseline-locked link.\n'
                    '• Purple Port (BLK): Healthy Spanning Tree Ring Split (Backup path).',
              ),
              _section(
                '3. Lock Show Baseline (Focus / Soundcheck)',
                'Once your rig is tested and healthy, click "Lock Baseline" in the Top Control Bar. '
                    'Show Scout records every active port, negotiated speed, connected MAC address, VLAN, '
                    'STP Root, and switch uptime. Any deviation mid-show triggers an immediate plain-English alert '
                    'and appears in the Tier 5 BASELINE DIFF tab.',
              ),
              _section(
                '4. Real-Time Syslog Correlation (UDP 514 / 5140)',
                'Point your switches\' Syslog target to your Show Scout laptop IP. '
                    'Show Scout normalizes vendor port names (Cisco, Netgear, Luminex), detects intermittent '
                    'cable flapping (>= 3 transitions in 60s), and correlates events to your named devices.',
              ),
              _section(
                '5. Cross-Suite Device Naming & Dark/Light Mode',
                'Renaming any device saves directly to shared_devices.db and updates ARP-Scout, '
                    'Net Route Scout, Syslog Server, and Packet Inspector in real time. '
                    'Theme changes toggled in Net-App-Launcher synchronize automatically.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.accent,
            foregroundColor: Colors.white,
          ),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _section(String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppTheme.accent,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            body,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
