import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:path/path.dart' as p;
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/demo_rig_generator.dart';
import 'package:show_scout/data/services/rig_persistence_service.dart';
import 'package:show_scout/data/services/snmp/snmp_poller_service.dart';
import 'package:show_scout/domain/models/monitored_switch.dart';
import 'package:show_scout/domain/models/show_baseline.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

class _InMemorySecretVault implements SecretVault {
  final Map<String, String> store = {};

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> write(String key, String value) async => store[key] = value;

  @override
  Future<void> delete(String key) async => store.remove(key);
}

class _StubPoller implements SnmpPoller {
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
      friendlyName: target.customName ?? target.ipAddress,
      community: target.community,
      snmpPort: target.snmpPort,
      isOnline: true,
    );
  }

  @override
  Future<DiscoveredSwitchCandidate?> probeHost({
    required String ipAddress,
    String community = 'public',
    int port = 161,
    String? macAddress,
  }) async => null;
}

void main() {
  late Directory tempDir;
  late _InMemorySecretVault vault;
  late RigPersistenceService persistence;
  late String rigFilePath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('show_scout_rig_test_');
    rigFilePath = p.join(tempDir.path, 'show_scout_rig.json');
    vault = _InMemorySecretVault();
    persistence = RigPersistenceService(
      secretVault: vault,
      customFilePath: rigFilePath,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('stores community strings in SecretVault and NEVER writes them to plaintext JSON', () async {
    const secretCommunity = 's3cr3t-sh0w-r0!';
    final baseline = ShowBaseline.capture(DemoRigGenerator.createFestivalRig());

    await persistence.saveRig(
      SavedRigState(
        targets: const [
          SwitchTargetConfig(
            ipAddress: '10.10.1.10',
            community: secretCommunity,
            snmpPort: 1161,
            customName: 'FOH Core Switch',
          ),
        ],
        pollIntervalSeconds: 10,
        syslogPort: 514,
        baseline: baseline,
      ),
    );

    // 1. Plaintext JSON file must NOT contain the secret community string
    final rawJson = await File(rigFilePath).readAsString();
    expect(rawJson.contains(secretCommunity), isFalse);
    expect(rawJson.contains('FOH Core Switch'), isTrue);

    // 2. SecretVault MUST contain the community string keyed by IP
    expect(
      vault.store[RigPersistenceService.communitySecretKey('10.10.1.10')],
      secretCommunity,
    );

    // 3. loadRig() rehydrates metadata + secret community + locked baseline
    final loaded = await persistence.loadRig();
    expect(loaded, isNotNull);
    expect(loaded!.targets, hasLength(1));
    expect(loaded.targets.first.ipAddress, '10.10.1.10');
    expect(loaded.targets.first.community, secretCommunity);
    expect(loaded.targets.first.snmpPort, 1161);
    expect(loaded.targets.first.customName, 'FOH Core Switch');
    expect(loaded.pollIntervalSeconds, 10);
    expect(loaded.syslogPort, 514);
    expect(loaded.baseline, isNotNull);
    expect(loaded.baseline!.switches, hasLength(4));
  });

  test('loadRig gracefully ignores corrupted or malformed rig files', () async {
    await File(rigFilePath).writeAsString('{broken json');
    expect(await persistence.loadRig(), isNull);

    await File(rigFilePath).writeAsString('{"targets": [{"ipAddress": "999.1.1.1"}]}');
    expect(await persistence.loadRig(), isNull);
  });

  test('MonitorViewModel remembers rig across restarts, isolates Demo Mode, and forgets cleanly', () async {
    final db = SharedDeviceDatabase();
    await db.init(dbPath: ':memory:');
    addTearDown(db.close);

    // Session 1: Add a live switch with custom secret community and lock baseline
    final vm1 = MonitorViewModel(
      repository: MonitorRepository(snmpPoller: _StubPoller(), database: db),
      rigPersistence: persistence,
      autoLoadAdapters: false,
    );
    await vm1.addSwitch(
      const SwitchTargetConfig(
        ipAddress: '10.10.1.25',
        community: 'tour-ro-key',
        customName: 'Stage Rack B',
      ),
    );
    vm1.toggleBaselineLock();
    // Entering Demo Mode must NOT overwrite the real saved rig
    vm1.enterDemoMode();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    vm1.dispose();

    // Session 2: Fresh ViewModel restores yesterday's rig + secret community automatically
    final vm2 = MonitorViewModel(
      repository: MonitorRepository(snmpPoller: _StubPoller(), database: db),
      rigPersistence: persistence,
      autoLoadAdapters: false,
    );
    addTearDown(vm2.dispose);

    final restored = await vm2.loadSavedRig();
    expect(restored, isTrue);
    expect(vm2.switches, hasLength(1));
    expect(vm2.switches.first.friendlyName, 'Stage Rack B');
    expect(vm2.switches.first.community, 'tour-ro-key');
    expect(vm2.isBaselineLocked, isTrue);

    // Forget Saved Rig wipes both JSON file and OS keychain secret
    await vm2.forgetSavedRig();
    expect(vm2.switches, isEmpty);
    expect(vm2.isBaselineLocked, isFalse);
    expect(await File(rigFilePath).exists(), isFalse);
    expect(vault.store, isEmpty);
  });
}
