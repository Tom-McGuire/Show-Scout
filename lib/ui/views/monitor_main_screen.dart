import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/connected_port_device.dart';
import '../../../domain/models/monitored_switch.dart';
import '../view_models/monitor_view_model.dart';
import 'widgets/add_switch_dialog.dart';
import 'widgets/alert_timeline_view.dart';
import 'widgets/connected_devices_table.dart';
import 'widgets/filter_toolbar.dart';
import 'widgets/guided_tour_overlay.dart';
import 'widgets/port_inspector_drawer.dart';
import 'widgets/rename_device_dialog.dart';
import 'widgets/show_status_banner.dart';
import 'widgets/switch_faceplate_card.dart';
import 'widgets/switch_setup_guide_dialog.dart';
import 'widgets/top_control_bar.dart';
import 'widgets/user_manual_dialog.dart';

/// Main 5-Tier Desktop Screen for Show Scout.
class MonitorMainScreen extends StatefulWidget {
  const MonitorMainScreen({super.key});

  @override
  State<MonitorMainScreen> createState() => _MonitorMainScreenState();
}

class _MonitorMainScreenState extends State<MonitorMainScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (mounted) {
      context.read<MonitorViewModel>().stopMonitoring();
    }
    try {
      SharedLogDatabase.instance.close();
    } catch (_) {}
    return AppExitResponse.exit;
  }

  Future<void> _openAddSwitchDialog(MonitorViewModel vm) async {
    final target = await showDialog<SwitchTargetConfig>(
      context: context,
      builder: (_) => AddSwitchDialog(vm: vm),
    );
    if (target != null && mounted) {
      await vm.addSwitch(target);
    }
  }

  Future<void> _openSetupGuide() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const SwitchSetupGuideDialog(),
    );
  }

  Future<void> _openUserManual() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const UserManualDialog(),
    );
  }

  Future<void> _openRenameDialog(
    MonitorViewModel vm,
    ConnectedPortDevice device,
  ) async {
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => RenameDeviceDialog(device: device),
    );
    if (newName != null && newName.trim().isNotEmpty && mounted) {
      vm.renameDevice(
        mac: device.macAddress,
        newName: newName,
        vendor: device.vendor,
        deviceType: device.deviceType,
      );
    }
  }

  Future<void> _handleExport(MonitorViewModel vm, String format) async {
    if (format == 'forget_rig') {
      await vm.forgetSavedRig();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cleared saved rig configuration and OS keychain secrets.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    if (format == 'import_netdesign') {
      try {
        final pickedFiles = await FilePicker.pickFiles(
          dialogTitle: 'Import Net-Design Project (.netdesign)',
          type: FileType.custom,
          allowedExtensions: const ['netdesign', 'json'],
        );
        if (pickedFiles.isEmpty || !mounted) return;
        final path = pickedFiles.single.path;
        if (path == null) return;
        final raw = await File(path).readAsString();
        final res = await vm.importNetDesignJson(raw);
        if (!mounted || res == null) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Loaded "${res.projectName}" (${res.targets.length} switches) and locked Design Baseline.',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to read .netdesign file: $e')),
        );
      }
      return;
    }

    if (format == 'export_netdesign_file') {
      try {
        final content = vm.exportNetDesignJson();
        final bytes = Uint8List.fromList(utf8.encode(content));
        final outputUri = await FilePicker.saveFile(
          dialogTitle: 'Export Live Rig to Net-Design (.netdesign)',
          fileName: 'show_scout_rig.netdesign',
          bytes: bytes,
        );
        if (outputUri != null && mounted) {
          final savedTarget = outputUri.scheme == 'file'
              ? outputUri.toFilePath()
              : outputUri.toString();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Exported Net-Design topology to $savedTarget'),
              duration: const Duration(seconds: 3),
            ),
          );
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to export .netdesign file: $e')),
        );
      }
      return;
    }

    final content = switch (format) {
      'csv' => vm.exportCsvReport(),
      'json' => vm.exportJsonReport(),
      'baseline' => vm.exportBaselineJson() ?? '{}',
      _ => vm.exportMarkdownReport(),
    };
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied ${format.toUpperCase()} export to clipboard.'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<MonitorViewModel>(
      builder: (context, vm, _) {
        return Scaffold(
          backgroundColor: AppTheme.scaffoldBg,
          body: Stack(
            children: [
              Column(
                children: [
                  // Tier 1: Top Control Bar (52px)
                  TopControlBar(
                    vm: vm,
                    onAddSwitch: () => _openAddSwitchDialog(vm),
                    onShowSetupGuide: _openSetupGuide,
                    onShowUserManual: _openUserManual,
                    onExport: (fmt) => _handleExport(vm, fmt),
                  ),

                  // Tier 2: Global Health & Show Status Banner (+ Demo Fault Simulator)
                  ShowStatusBanner(vm: vm),

                  // Tier 3: Filter & View Switcher Bar (44px)
                  FilterToolbar(vm: vm),

                  // Tier 4: Primary Workspace (Expanded)
                  Expanded(
                    child: _buildPrimaryWorkspace(vm),
                  ),

                  // Tier 5: Collapsible Port/Switch Inspector & Status Bar
                  PortInspectorDrawer(
                    vm: vm,
                    onRenameDevice: (dev) => _openRenameDialog(vm, dev),
                  ),
                ],
              ),
              if (vm.showGuidedTour)
                GuidedTourOverlay(onDismiss: vm.dismissGuidedTour),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPrimaryWorkspace(MonitorViewModel vm) {
    return switch (vm.viewMode) {
      MonitorViewMode.faceplateGrid => _buildFaceplateGrid(vm),
      MonitorViewMode.alertsTimeline => AlertTimelineView(vm: vm),
      MonitorViewMode.connectedDevices => ConnectedDevicesTable(
          vm: vm,
          onRenameDevice: (row) => _openRenameDialog(vm, row.device),
        ),
    };
  }

  Widget _buildFaceplateGrid(MonitorViewModel vm) {
    final switches = vm.filteredSwitches;
    if (switches.isEmpty) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 460),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.radar, size: 42, color: AppTheme.accent),
              const SizedBox(height: 12),
              Text(
                vm.switches.isEmpty
                    ? 'No Switches Monitored Yet'
                    : 'No Switches Match Active Filter',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                vm.switches.isEmpty
                    ? 'Plug into your Management VLAN to discover SNMPv2c switches, or launch the 4-switch festival rig Demo.'
                    : 'Clear the search box or disable "Errors / Warnings Only" to view all switches.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              if (vm.switches.isEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _openAddSwitchDialog(vm),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.accent,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add Switch / Discover'),
                    ),
                    OutlinedButton.icon(
                      onPressed: vm.enterDemoMode,
                      icon: Icon(
                        Icons.science_outlined,
                        size: 16,
                        color: AppTheme.accent,
                      ),
                      label: const Text('Launch Festival Rig Demo'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: switches.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final sw = switches[index];
        return SwitchFaceplateCard(
          monitoredSwitch: sw,
          isSwitchSelected: vm.selectedSwitchIp == sw.ipAddress,
          selectedPortNumber: vm.selectedPortNumber,
          portSyslogAlerts: vm.portSyslogAlertsForSwitch(sw.ipAddress),
          onSelectSwitch: () => vm.selectSwitchPort(sw.ipAddress),
          onSelectPort: (portNum) =>
              vm.selectSwitchPort(sw.ipAddress, portNumber: portNum),
          onRemoveSwitch: () => vm.removeSwitch(sw.ipAddress),
        );
      },
    );
  }
}
