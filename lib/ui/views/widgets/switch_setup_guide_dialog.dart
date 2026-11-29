import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Quick-reference SNMPv2c setup cheat sheet for common live-production switches
/// (Netgear AV Line M4250, Cisco Catalyst C1300 / CBS350, Luminex GigaCore).
class SwitchSetupGuideDialog extends StatelessWidget {
  const SwitchSetupGuideDialog({super.key});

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
          Icon(Icons.menu_book_outlined, size: 18, color: AppTheme.accent),
          const SizedBox(width: 8),
          Text(
            'Switch SNMPv2c Setup Guide (Read-Only)',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Show Scout uses read-only SNMPv2c over UDP port 161 on your Management VLAN. It never modifies switch configurations.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              _vendorCard(
                title: 'Netgear AV Line (M4250 / M4300 / M4350)',
                steps: const [
                  '1. Open the Netgear Main UI (not AV UI) → System → SNMP → SNMP V1/V2 → Community Configuration.',
                  '2. Enable community "public" (or custom string) with Access Mode = Read Only and Status = Enable.',
                  '3. Ensure Management VLAN IP is reachable from your Show Scout laptop.',
                ],
              ),
              const SizedBox(height: 10),
              _vendorCard(
                title: 'Cisco Catalyst 1200 / 1300 & CBS250 / CBS350',
                steps: const [
                  '1. Web UI → Administration → SNMP → Communities → Add.',
                  '2. Set Community String (e.g. "public"), Basic Mode = Read Only, and Apply.',
                  '3. CLI equivalent: snmp-server community public ro',
                ],
              ),
              const SizedBox(height: 10),
              _vendorCard(
                title: 'Luminex GigaCore (Araneo / Web UI)',
                steps: const [
                  '1. Open GigaCore Web UI → Settings → SNMP.',
                  '2. Toggle SNMP Agent ON and verify Read-Only Community string ("public").',
                  '3. Enable LLDP globally so Show Scout maps ring uplinks automatically.',
                ],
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

  Widget _vendorCard({required String title, required List<String> steps}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.border),
      ),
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
          const SizedBox(height: 6),
          for (final step in steps)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                step,
                style: TextStyle(
                  fontSize: 11,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
