import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/network_adapter_service.dart';
import 'package:show_scout/data/services/report_export_service.dart';
import 'package:show_scout/data/services/snmp/snmp_poller_service.dart';
import 'package:show_scout/domain/models/launch_adapter_config.dart';
import 'package:show_scout/domain/models/monitored_switch.dart';
import 'package:show_scout/domain/models/network_adapter_info.dart';
import 'package:show_scout/domain/models/switch_port_telemetry.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

class _FakeAdapterService extends NetworkAdapterService {
  const _FakeAdapterService(this.mockAdapters);
  final List<NetworkAdapterInfo> mockAdapters;

  @override
  Future<List<NetworkAdapterInfo>> getAvailableAdapters() async => mockAdapters;
}

class _FakeSnmpPoller implements SnmpPoller {
  @override
  Future<MonitoredSwitch> pollSwitch({
    required SwitchTargetConfig target,
    MonitoredSwitch? previousState,
    required String Function(String mac) resolveDeviceName,
    required String Function(String mac) resolveVendor,
    required bool Function(String mac) hasCustomName,
    required String? Function(String mac) resolveDeviceType,
  }) async {
    return MonitoredSwitch(
      ipAddress: target.ipAddress,
      friendlyName: target.customName ?? 'Lab Switch',
      vendorModel: 'Netgear AV Line M4250',
      isOnline: true,
      uptimeTicks: 50000,
      ports: const [
        SwitchPortTelemetry(
          portNumber: 1,
          ifIndex: 1,
          portName: '0/1',
          isOperUp: true,
          speedMbps: 1000,
        ),
      ],
      lastPolledAt: DateTime.now(),
    );
  }

  @override
  Future<DiscoveredSwitchCandidate?> probeHost({
    required String ipAddress,
    String community = 'public',
    int port = 161,
    String? macAddress,
  }) async {
    return DiscoveredSwitchCandidate(
      ipAddress: ipAddress,
      sysName: 'Found-Switch',
      vendorModel: 'Cisco Catalyst 1300',
      macAddress: macAddress,
    );
  }
}

void main() {
  late SharedDeviceDatabase db;

  setUp(() async {
    db = SharedDeviceDatabase();
    await db.init(dbPath: ':memory:');
  });

  tearDown(() {
    db.close();
  });

  test('CLI --adapter-ip pre-selects matching management NIC', () async {
    final vm = MonitorViewModel(
      repository: MonitorRepository(
        snmpPoller: _FakeSnmpPoller(),
        database: db,
      ),
      adapterService: const _FakeAdapterService([
        NetworkAdapterInfo.all,
        NetworkAdapterInfo(name: 'enp3s0', ipAddress: '10.10.1.50'),
        NetworkAdapterInfo(name: 'wlan0', ipAddress: '192.168.1.25'),
      ]),
      initialAdapterConfig: LaunchAdapterConfig.fromArgs([
        '--adapter-ip=10.10.1.50',
      ]),
      autoLoadAdapters: false,
    );
    addTearDown(vm.dispose);

    await vm.refreshAdapters();
    expect(vm.selectedAdapter.ipAddress, '10.10.1.50');
    expect(vm.selectedAdapter.name, 'enp3s0');
  });

  test('Demo mode loads 4-switch festival rig and auto-clears on exit', () {
    final vm = MonitorViewModel(
      repository: MonitorRepository(
        snmpPoller: _FakeSnmpPoller(),
        database: db,
      ),
      autoLoadAdapters: false,
    );
    addTearDown(vm.dispose);

    vm.enterDemoMode();
    expect(vm.isDemoMode, isTrue);
    expect(vm.switches, hasLength(4));
    expect(vm.alerts, isNotEmpty);

    // Search & filter verification
    vm.setSearchQuery('Brompton');
    expect(vm.filteredSwitches, hasLength(1));
    expect(vm.filteredConnectedDevices, hasLength(1));

    vm.setSearchQuery('');
    vm.setOnlyIssuesFilter(true);
    expect(vm.filteredSwitches.length, lessThan(4));

    // Export verification
    expect(vm.exportMarkdownReport(), contains('# Show Scout'));
    expect(vm.exportCsvReport(), contains('Switch,SwitchIP,Port'));
    expect(vm.exportJsonReport(), contains('"switchCount": 4'));

    // Auto-clear on exit
    vm.exitDemoMode();
    expect(vm.isDemoMode, isFalse);
    expect(vm.switches, isEmpty);
    expect(vm.alerts, isEmpty);
  });

  test('renameDevice persists to SharedDeviceDatabase and updates live rig', () {
    final vm = MonitorViewModel(
      repository: MonitorRepository(
        snmpPoller: _FakeSnmpPoller(),
        database: db,
      ),
      autoLoadAdapters: false,
    );
    addTearDown(vm.dispose);

    vm.enterDemoMode();
    const targetMac = '00:07:3B:10:44:01';
    vm.renameDevice(
      mac: targetMac,
      newName: 'Main Stage Eos Apex',
      vendor: 'Electronic Theatre Controls',
    );

    final saved = db.getDeviceByMac(targetMac);
    expect(saved, isNotNull);
    expect(saved!.name, 'Main Stage Eos Apex');

    final fohSwitch = vm.switches.first;
    expect(
      fohSwitch.ports.first.connectedDevices.first.displayName,
      'Main Stage Eos Apex',
    );
  });

  test('addSwitch polls via SnmpPoller and adds switch to state', () async {
    final vm = MonitorViewModel(
      repository: MonitorRepository(
        snmpPoller: _FakeSnmpPoller(),
        database: db,
      ),
      autoLoadAdapters: false,
    );
    addTearDown(vm.dispose);

    await vm.addSwitch(
      const SwitchTargetConfig(
        ipAddress: '10.10.1.99',
        customName: 'Dimmer Rack Switch',
      ),
    );
    expect(vm.switches, hasLength(1));
    expect(vm.switches.first.friendlyName, 'Dimmer Rack Switch');
    expect(vm.switches.first.isOnline, isTrue);

    // Verify removeSwitch, poll interval, inspector toggle, and clearAlerts
    vm.setPollInterval(10);
    expect(vm.pollIntervalSeconds, 10);
    vm.selectSwitchPort('10.10.1.99', portNumber: 1);
    expect(vm.selectedSwitch?.ipAddress, '10.10.1.99');
    expect(vm.selectedPort?.portNumber, 1);
    vm.toggleInspectorExpanded();
    expect(vm.inspectorExpanded, isFalse);

    vm.removeSwitch('10.10.1.99');
    expect(vm.switches, isEmpty);
    expect(vm.selectedSwitch, isNull);
  });

  test('ReportExportService escapes CSV commas/quotes and handles offline switches', () {
    const sw = MonitoredSwitch(
      ipAddress: '10.10.1.77',
      friendlyName: 'FOH, "Main" Switch',
      isOnline: false,
      ports: [
        SwitchPortTelemetry(
          portNumber: 1,
          ifIndex: 1,
          portName: '0/1',
          portAlias: 'Uplink, A',
          isOperUp: false,
        ),
      ],
    );
    final csv = ReportExportService.toCsv(switches: [sw]);
    expect(csv, contains('"FOH, ""Main"" Switch"'));
    expect(csv, contains('"Uplink, A"'));

    final md = ReportExportService.toMarkdown(switches: [sw], alerts: const []);
    expect(md, contains('OFFLINE'));
  });
}
