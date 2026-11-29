import 'package:material_ui/material_ui.dart';

import '../../../core/constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/snmp/snmp_parsers.dart';
import '../../../data/services/snmp/snmp_poller_service.dart';
import '../../../domain/models/monitored_switch.dart';
import '../../view_models/monitor_view_model.dart';

/// Modal for manually adding an SNMPv2c switch or discovering switches on the
/// Management VLAN via the local OS ARP table.
class AddSwitchDialog extends StatefulWidget {
  const AddSwitchDialog({super.key, required this.vm});

  final MonitorViewModel vm;

  @override
  State<AddSwitchDialog> createState() => _AddSwitchDialogState();
}

class _AddSwitchDialogState extends State<AddSwitchDialog> {
  final _ipController = TextEditingController();
  final _communityController =
      TextEditingController(text: AppConstants.defaultCommunity);
  final _portController =
      TextEditingController(text: '${AppConstants.defaultSnmpPort}');
  final _nameController = TextEditingController();

  String? _validationError;
  bool _discovering = false;
  bool _obscureCommunity = true;
  List<DiscoveredSwitchCandidate> _discovered = const [];

  @override
  void dispose() {
    _ipController.dispose();
    _communityController.dispose();
    _portController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _runDiscovery() async {
    setState(() {
      _discovering = true;
      _validationError = null;
    });
    final port =
        int.tryParse(_portController.text.trim()) ?? AppConstants.defaultSnmpPort;
    final community = _communityController.text.trim().isEmpty
        ? AppConstants.defaultCommunity
        : _communityController.text.trim();
    final found = await widget.vm.discoverSwitches(
      community: community,
      snmpPort: port,
    );
    if (!mounted) return;
    setState(() {
      _discovering = false;
      _discovered = found;
      if (found.isEmpty) {
        _validationError =
            'No SNMPv2c switches responded from the local ARP cache using community "$community".';
      }
    });
  }

  Future<void> _submitManual() async {
    final ip = _ipController.text.trim();
    if (!SnmpParsers.isValidIpv4(ip)) {
      setState(() {
        _validationError = 'Enter a valid IPv4 address (e.g. 10.10.1.10).';
      });
      return;
    }
    final port = int.tryParse(_portController.text.trim());
    if (port == null || port < 1 || port > 65535) {
      setState(() {
        _validationError = 'Enter a valid UDP port (1–65535, default 161).';
      });
      return;
    }
    final community = _communityController.text.trim().isEmpty
        ? AppConstants.defaultCommunity
        : _communityController.text.trim();

    final target = SwitchTargetConfig(
      ipAddress: ip,
      community: community,
      snmpPort: port,
      customName: _nameController.text.trim().isEmpty
          ? null
          : _nameController.text.trim(),
    );

    Navigator.of(context).pop(target);
  }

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
          Icon(Icons.router_outlined, size: 18, color: AppTheme.accent),
          const SizedBox(width: 8),
          Text(
            'Add Switch / Discover on Management VLAN',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter switch Management IP & read-only SNMPv2c community, or scan local ARP neighbors.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _ipController,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: AppTheme.textPrimary,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Switch Management IP',
                        hintText: '10.10.1.10',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _communityController,
                      obscureText: _obscureCommunity,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: AppTheme.textPrimary,
                      ),
                      decoration: InputDecoration(
                        labelText: 'SNMPv2c Community',
                        suffixIcon: IconButton(
                          tooltip: _obscureCommunity
                              ? 'Show Community String'
                              : 'Hide Community String',
                          icon: Icon(
                            _obscureCommunity
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 15,
                            color: AppTheme.textSecondary,
                          ),
                          onPressed: () => setState(
                            () => _obscureCommunity = !_obscureCommunity,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 78,
                    child: TextField(
                      controller: _portController,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: AppTheme.textPrimary,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Port',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Friendly Switch Name (Optional)',
                  hintText: 'e.g. FOH Core Switch, Stage Left Rack',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _discovering ? null : _runDiscovery,
                    icon: _discovering
                        ? SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.accent,
                            ),
                          )
                        : Icon(Icons.radar, size: 15, color: AppTheme.accent),
                    label: Text(
                      _discovering
                          ? 'Scanning ARP Neighbors…'
                          : 'Scan Management VLAN (ARP)',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              if (_validationError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _validationError!,
                  style: TextStyle(fontSize: 11, color: AppTheme.error),
                ),
              ],
              if (_discovered.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'DISCOVERED SNMP SWITCHES (${_discovered.length})',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: AppTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 160),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceHigh,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _discovered.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: AppTheme.border),
                    itemBuilder: (_, idx) {
                      final c = _discovered[idx];
                      return ListTile(
                        dense: true,
                        title: Text(
                          '${c.sysName} (${c.ipAddress})',
                          style: TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          c.vendorModel,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        trailing: FilledButton(
                          onPressed: () {
                            Navigator.of(context).pop(
                              SwitchTargetConfig(
                                ipAddress: c.ipAddress,
                                community: _communityController.text.trim().isEmpty
                                    ? AppConstants.defaultCommunity
                                    : _communityController.text.trim(),
                                snmpPort: int.tryParse(
                                        _portController.text.trim()) ??
                                    AppConstants.defaultSnmpPort,
                                customName: c.sysName,
                              ),
                            );
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.accent,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Add', style: TextStyle(fontSize: 11)),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
        ),
        FilledButton.icon(
          onPressed: _submitManual,
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.accent,
            foregroundColor: Colors.white,
          ),
          icon: const Icon(Icons.add, size: 15),
          label: const Text('Add Switch'),
        ),
      ],
    );
  }
}
