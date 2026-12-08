import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:path/path.dart' as p;
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/alert_lifecycle_manager.dart';
import 'package:show_scout/data/services/demo_rig_generator.dart';
import 'package:show_scout/data/services/net_design_bridge_service.dart';
import 'package:show_scout/data/services/rig_persistence_service.dart';
import 'package:show_scout/data/services/snmp/snmp_parsers.dart';
import 'package:show_scout/data/services/snmp/snmp_poller_service.dart';
import 'package:show_scout/data/services/syslog/shared_syslog_tail_service.dart';
import 'package:show_scout/data/services/syslog/syslog_listener_service.dart';
import 'package:show_scout/data/services/syslog/syslog_port_correlator.dart';
import 'package:show_scout/domain/models/connected_port_device.dart';
import 'package:show_scout/domain/models/monitored_switch.dart';
import 'package:show_scout/domain/models/switch_port_telemetry.dart';
import 'package:show_scout/domain/models/syslog_event.dart';
import 'package:show_scout/domain/models/triage_alert.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

class _CountingVault implements SecretVault {
  final Map<String, String> store = {};
  int writeCount = 0;

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> write(String key, String value) async {
    writeCount++;
    store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    store.remove(key);
  }
}

class _ConfigurablePoller implements SnmpPoller {
  _ConfigurablePoller({required this.handler});

  final Future<MonitoredSwitch> Function(
    SwitchTargetConfig target,
    MonitoredSwitch? previousState,
  ) handler;

  @override
  Future<MonitoredSwitch> pollSwitch({
    required SwitchTargetConfig target,
    MonitoredSwitch? previousState,
    required String Function(String mac) resolveDeviceName,
    required String Function(String mac) resolveVendor,
    required bool Function(String mac) hasCustomName,
    required String? Function(String mac) resolveDeviceType,
  }) => handler(target, previousState);

  @override
  Future<DiscoveredSwitchCandidate?> probeHost({
    required String ipAddress,
    String community = 'public',
    int port = 161,
    String? macAddress,
  }) async => null;
}

void main() {
  group('H1: IGMP querier sync preserves custom names and throttles writes', () {
    late SharedDeviceDatabase db;

    setUp(() async {
      db = SharedDeviceDatabase(notifyThrottleDuration: Duration.zero);
      await db.init(dbPath: ':memory:');
    });

    tearDown(() => db.close());

    test('markIgmpQuerier keeps existing custom device name and throttles', () async {
      const mac = '00:11:22:33:44:55';
      final now = DateTime.now().toUtc();
      db.upsertDevice(
        SharedDevice(
          macAddress: mac,
          name: 'My Custom Core Switch',
          vendor: 'Luminex',
          deviceType: 'switch',
          sourceApp: 'arp-scout',
          createdAt: now,
          updatedAt: now,
        ),
      );

      var dbChanges = 0;
      final sub = db.onDatabaseChanged.listen((_) => dbChanges++);
      addTearDown(sub.cancel);

      final poller = _ConfigurablePoller(
        handler: (target, prev) async => MonitoredSwitch(
          ipAddress: target.ipAddress,
          friendlyName: 'SNMP-SysName-Core',
          vendorModel: 'Luminex GigaCore',
          isOnline: true,
          stpBridgeMac: mac,
          igmpSnoopingEnabled: true,
          igmpVlans: const [
            IgmpVlanInfo(
              vlanId: 10,
              snoopingEnabled: true,
              activeQuerierIp: '10.10.1.10',
              isLocalSwitchQuerier: true,
            ),
          ],
          lastPolledAt: DateTime.now(),
        ),
      );

      final repo = MonitorRepository(
        snmpPoller: poller,
        database: db,
        igmpQuerierSyncInterval: const Duration(seconds: 60),
      );
      addTearDown(repo.dispose);

      const target = SwitchTargetConfig(ipAddress: '10.10.1.10');
      final first = await repo.pollSwitch(target);
      await Future<void>.delayed(Duration.zero);

      final saved = db.getDeviceByMac(mac);
      expect(saved, isNotNull);
      expect(saved!.name, 'My Custom Core Switch');
      expect(saved.isIgmpQuerier, isTrue);
      expect(saved.igmpQuerierVersion, isNull); // Not hardcoded to 'IGMPv2'
      final changesAfterFirst = dbChanges;

      // Second poll 5s later with same querier state should NOT write to DB
      await repo.pollSwitch(target, previousState: first);
      await Future<void>.delayed(Duration.zero);
      expect(dbChanges, changesAfterFirst);
    });
  });

  group('H2: Net-Design import preserves existing SNMP community', () {
    late SharedDeviceDatabase db;

    setUp(() async {
      db = SharedDeviceDatabase(notifyThrottleDuration: Duration.zero);
      await db.init(dbPath: ':memory:');
    });

    tearDown(() => db.close());

    test('merging .netdesign keeps existing community & port for matching IP', () async {
      final poller = _ConfigurablePoller(
        handler: (target, prev) async => MonitoredSwitch(
          ipAddress: target.ipAddress,
          friendlyName: target.customName ?? target.ipAddress,
          community: target.community,
          snmpPort: target.snmpPort,
          isOnline: true,
          lastPolledAt: DateTime.now(),
        ),
      );

      final vm = MonitorViewModel(
        repository: MonitorRepository(snmpPoller: poller, database: db),
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      await vm.addSwitch(
        const SwitchTargetConfig(
          ipAddress: '10.10.1.10',
          community: 'secret-show-ro',
          snmpPort: 1161,
          customName: 'Old Name',
        ),
      );

      final bridge = const NetDesignBridgeService();
      final json = bridge.exportToNetDesignJson(
        DemoRigGenerator.createFestivalRig().take(2).toList(),
      );

      await vm.importNetDesignJson(json, community: 'public', pollNow: false);

      final core = vm.targets.firstWhere((t) => t.ipAddress == '10.10.1.10');
      expect(core.community, 'secret-show-ro');
      expect(core.snmpPort, 1161);
      expect(core.customName, 'FOH Core Switch');

      // New IP not previously in rig gets the import default community
      final stageLeft = vm.targets.firstWhere((t) => t.ipAddress == '10.10.1.11');
      expect(stageLeft.community, 'public');
    });
  });

  group('H3: Alert lifecycle holds delta alerts and clears link-down on link-up', () {
    test('holds delta alerts for hold window then moves to resolved history', () {
      final mgr = AlertLifecycleManager(
        deltaHoldDuration: const Duration(minutes: 5),
      );
      final t0 = DateTime(2026, 12, 8, 20, 0, 0);

      mgr.reconcilePollAlerts([
        TriageAlert(
          id: 'r1',
          dedupeKey: '10.10.1.10:reboot',
          timestamp: t0,
          severity: AlertSeverity.critical,
          switchIp: '10.10.1.10',
          switchName: 'FOH Core',
          headline: 'Switch Rebooted: FOH Core',
          showImpact: 'Outage',
          whatToCheck: 'Check PSU',
          isDeltaTriggered: true,
        ),
      ], now: t0);
      expect(mgr.activeAlerts, hasLength(1));

      // Next poll 5s later: delta is 0 (empty fresh alerts) -> still held!
      mgr.reconcilePollAlerts(const [], now: t0.add(const Duration(seconds: 5)));
      expect(mgr.activeAlerts, hasLength(1));
      expect(mgr.resolvedAlerts, isEmpty);

      // After 6 minutes -> retired to resolvedAlerts with clearedAt set
      mgr.reconcilePollAlerts(const [], now: t0.add(const Duration(minutes: 6)));
      expect(mgr.activeAlerts, isEmpty);
      expect(mgr.resolvedAlerts, hasLength(1));
      expect(mgr.resolvedAlerts.first.clearedAt, isNotNull);
    });

    test('Syslog link-up clears matching link-down alert into history and exports', () async {
      final db = SharedDeviceDatabase(notifyThrottleDuration: Duration.zero);
      await db.init(dbPath: ':memory:');
      addTearDown(db.close);

      final vm = MonitorViewModel(
        repository: MonitorRepository(database: db),
        syslogNotifyBatchWindow: Duration.zero,
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      vm.enterDemoMode();
      vm.clearAlerts();

      final t0 = DateTime(2026, 12, 8, 20, 10, 0);
      vm.ingestSyslogEvent(
        SyslogMessageParser.parse(
          raw: '<188>Nov 29 08:10:00 SL-GigaCore-16Xt LINK: Port 4 link down',
          sourceIp: '10.10.1.11',
          receivedAt: t0,
        ),
      );
      expect(vm.alerts.any((a) => a.dedupeKey == 'syslog:10.10.1.11:down:4'), isTrue);

      vm.ingestSyslogEvent(
        SyslogMessageParser.parse(
          raw: '<189>Nov 29 08:10:05 SL-GigaCore-16Xt LINK: Port 4 link up',
          sourceIp: '10.10.1.11',
          receivedAt: t0.add(const Duration(seconds: 5)),
        ),
      );
      expect(vm.alerts.any((a) => a.dedupeKey == 'syslog:10.10.1.11:down:4'), isFalse);
      expect(
        vm.resolvedAlerts.any((a) => a.dedupeKey == 'syslog:10.10.1.11:down:4'),
        isTrue,
      );

      expect(vm.exportMarkdownReport(), contains('## Resolved Alert History'));
      expect(vm.exportJsonReport(), contains('"resolvedAlerts": ['));
    });
  });

  group('H4 & H5: Independent switch polling and stale poll generation guard', () {
    late SharedDeviceDatabase db;

    setUp(() async {
      db = SharedDeviceDatabase(notifyThrottleDuration: Duration.zero);
      await db.init(dbPath: ':memory:');
    });

    tearDown(() => db.close());

    test('H4: slow/offline switch does not stall healthy switch updates', () async {
      final slowCompleter = Completer<MonitoredSwitch>();
      final poller = _ConfigurablePoller(
        handler: (target, prev) {
          if (target.ipAddress == '10.10.1.10') {
            return slowCompleter.future;
          }
          return Future.value(
            MonitoredSwitch(
              ipAddress: target.ipAddress,
              friendlyName: 'Healthy Switch',
              isOnline: true,
              lastPolledAt: DateTime.now(),
            ),
          );
        },
      );

      final vm = MonitorViewModel(
        repository: MonitorRepository(snmpPoller: poller, database: db),
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      // Seed both targets without waiting on the slow poll
      unawaited(vm.addSwitch(const SwitchTargetConfig(ipAddress: '10.10.1.10')));
      await Future<void>.delayed(Duration.zero);
      await vm.addSwitch(const SwitchTargetConfig(ipAddress: '10.10.1.11'));

      // Healthy switch is already populated even while 10.10.1.10 is still stuck!
      expect(vm.switches.any((s) => s.ipAddress == '10.10.1.11'), isTrue);

      slowCompleter.complete(
        MonitoredSwitch(
          ipAddress: '10.10.1.10',
          friendlyName: 'Slow Switch',
          isOnline: false,
          lastPolledAt: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(vm.switches, hasLength(2));
    });

    test('H5: in-flight poll completing after enterDemoMode is discarded', () async {
      final stuckPoll = Completer<MonitoredSwitch>();
      final poller = _ConfigurablePoller(
        handler: (target, prev) => stuckPoll.future,
      );

      final vm = MonitorViewModel(
        repository: MonitorRepository(snmpPoller: poller, database: db),
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      unawaited(vm.addSwitch(const SwitchTargetConfig(ipAddress: '10.99.99.99')));
      await Future<void>.delayed(Duration.zero);

      // Enter Demo mode while live poll is still in flight
      vm.enterDemoMode();
      expect(vm.isDemoMode, isTrue);
      expect(vm.switches, hasLength(4));

      // Stale live poll resolves — must NOT overwrite Demo rig!
      stuckPoll.complete(
        MonitoredSwitch(
          ipAddress: '10.99.99.99',
          friendlyName: 'Stale Live Switch',
          isOnline: true,
          lastPolledAt: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(vm.isDemoMode, isTrue);
      expect(vm.switches, hasLength(4));
      expect(vm.switches.any((s) => s.ipAddress == '10.99.99.99'), isFalse);
    });
  });

  group('M1, M2, L5, L6: Syslog normalization, trunk preference, RFC 5424', () {
    test('M1: stacked/uplink interface tokens do not misattribute to unit 1', () {
      final sw = MonitoredSwitch(
        ipAddress: '10.10.1.20',
        friendlyName: 'Stacked Core',
        ports: const [
          SwitchPortTelemetry(
            portNumber: 1,
            ifIndex: 1,
            portName: 'Gi1/0/1',
            isOperUp: true,
            speedMbps: 1000,
          ),
          SwitchPortTelemetry(
            portNumber: 5,
            ifIndex: 5,
            portName: 'Gi1/0/5',
            isOperUp: true,
            speedMbps: 1000,
          ),
          SwitchPortTelemetry(
            portNumber: 25,
            ifIndex: 25,
            portName: 'Te1/1/1',
            isSfp: true,
            isOperUp: true,
            speedMbps: 10000,
          ),
        ],
      );

      final correlator = SyslogPortCorrelator();

      // GigabitEthernet1/0/5 matches Gi1/0/5 via normalized name
      final gi5 = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<188>%LINK-3-UPDOWN: Interface GigabitEthernet1/0/5, changed state to down',
          sourceIp: '10.10.1.20',
        ),
        [sw],
      );
      expect(gi5.event.normalizedPortNumber, 5);
      expect(gi5.event.normalizedPortName, 'Gi1/0/5');

      // Te1/1/1 matches port 25 (Te1/1/1), NOT port 1 (Gi1/0/1)!
      final te1 = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<188>%LINK-3-UPDOWN: Interface TenGigabitEthernet1/1/1, changed state to down',
          sourceIp: '10.10.1.20',
        ),
        [sw],
      );
      expect(te1.event.normalizedPortNumber, 25);
      expect(te1.event.normalizedPortName, 'Te1/1/1');

      // Gi2/0/5 (unit 2) does NOT falsely blame Gi1/0/5 (unit 1)
      final unit2 = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<188>%LINK-3-UPDOWN: Interface Gi2/0/5, changed state to down',
          sourceIp: '10.10.1.20',
        ),
        [sw],
      );
      expect(unit2.event.normalizedPortNumber, isNull);
      expect(unit2.event.normalizedPortName, 'Gi2/0/5');
    });

    test('M2: prefers edge access port over upstream trunk learning same MAC', () {
      const device = ConnectedPortDevice(
        macAddress: 'AA:BB:CC:DD:EE:01',
        displayName: 'FOH Console',
        vendor: 'MA Lighting',
        ipAddress: '10.10.10.50',
      );
      const otherDev = ConnectedPortDevice(
        macAddress: 'AA:BB:CC:DD:EE:02',
        displayName: 'Other Node',
        vendor: 'Luminex',
        ipAddress: '10.10.10.51',
      );

      final coreSwitch = MonitoredSwitch(
        ipAddress: '10.10.1.10',
        friendlyName: 'Core Switch',
        ports: const [
          SwitchPortTelemetry(
            portNumber: 24,
            ifIndex: 24,
            portName: 'Te1/0/24',
            isSfp: true,
            isOperUp: true,
            speedMbps: 10000,
            lldpNeighborName: 'Edge Switch',
            taggedVlans: {1, 10, 20},
            connectedDevices: [device, otherDev],
          ),
        ],
      );
      final edgeSwitch = MonitoredSwitch(
        ipAddress: '10.10.1.11',
        friendlyName: 'Edge Switch',
        ports: const [
          SwitchPortTelemetry(
            portNumber: 3,
            ifIndex: 3,
            portName: 'Gi1/0/3',
            isOperUp: true,
            speedMbps: 1000,
            connectedDevices: [device],
          ),
        ],
      );

      final correlator = SyslogPortCorrelator();
      final res = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<134>Nov 29 08:15:00 ma3-console DMX: Universe 1 active',
          sourceIp: '10.10.10.50',
        ),
        [coreSwitch, edgeSwitch],
      );

      expect(res.event.isDeviceLog, isTrue);
      expect(res.event.matchedSwitchIp, '10.10.1.11');
      expect(res.event.normalizedPortNumber, 3);
    });

    test('L5: RFC 5424 parses multiple SD elements and strips UTF-8 BOM', () {
      final ev = SyslogMessageParser.parse(
        raw:
            '<165>1 2026-12-08T10:00:00Z sw1 app 123 ID1 [sd1 a="1"][sd2 b="2"] \uFEFFHello BOM',
        sourceIp: '10.10.1.10',
      );
      expect(ev.hostname, 'sw1');
      expect(ev.appName, 'app');
      expect(ev.message, 'Hello BOM');
    });

    test('L6: link status "update" does not falsely trigger linkUp', () {
      final correlator = SyslogPortCorrelator();
      final switches = DemoRigGenerator.createFestivalRig();
      final res = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<189>Nov 29 08:10:00 SL-GigaCore-16Xt LINK: Port 4 link table update complete',
          sourceIp: '10.10.1.11',
        ),
        switches,
      );
      expect(res.event.category, SyslogEventCategory.general);
    });
  });

  group('M6: SharedSyslogTailService drains >limit bursts completely', () {
    test('drains 15 rows across multiple pages when limit is 5', () async {
      final logDb = SharedLogDatabase(notifyThrottleDuration: Duration.zero);
      await logDb.init(dbPath: ':memory:');
      addTearDown(logDb.close);

      final tail = SharedSyslogTailService(logDatabase: logDb);
      addTearDown(tail.dispose);

      final received = <SyslogEvent>[];
      final sub = tail.onEvent.listen(received.add);
      addTearDown(sub.cancel);

      await tail.start();

      final batch = List.generate(
        15,
        (i) => SharedSyslogEvent(
          receivedAtMs: DateTime.now().millisecondsSinceEpoch + i,
          sourceIp: '10.10.1.10',
          severity: 6,
          message: 'Burst message #$i',
          ingestedBy: 'syslog-server',
        ),
      );
      await logDb.insertBatch(batch);

      final count = await tail.pollNewEvents(limit: 5);
      await Future<void>.delayed(Duration.zero);

      expect(count, 15);
      expect(received, hasLength(15));
    });
  });

  group('M7, M8, M9, L8: Parsers, atomic rig saves, IGMP MIB guard, uptime wrap', () {
    test('M7: isSfpPortName rejects Cisco GigabitEthernet copper ports', () {
      expect(SnmpParsers.isSfpPortName('GigabitEthernet1/0/4', 1000), isFalse);
      expect(SnmpParsers.isSfpPortName('Gi1/0/4', 1000), isFalse);
      expect(SnmpParsers.isSfpPortName('Intertech-1', 1000), isFalse);
      expect(SnmpParsers.isSfpPortName('FastEthernet0/1', 100), isFalse);

      expect(SnmpParsers.isSfpPortName('Te1/0/1', 1000), isTrue);
      expect(SnmpParsers.isSfpPortName('TenGigabitEthernet1/0/1', 1000), isTrue);
      expect(SnmpParsers.isSfpPortName('SFP15', 1000), isTrue);
      expect(SnmpParsers.isSfpPortName('xg1', 1000), isTrue);
      expect(SnmpParsers.isSfpPortName('0/24', 10000), isTrue);
    });

    test('M8: concurrent saveRig calls serialize atomically and skip unchanged secrets', () async {
      final tmpDir = await Directory.systemTemp.createTemp('show_scout_m8_');
      addTearDown(() => tmpDir.delete(recursive: true));

      final vault = _CountingVault();
      final svc = RigPersistenceService(
        secretVault: vault,
        customFilePath: p.join(tmpDir.path, 'rig.json'),
      );

      final state = const SavedRigState(
        targets: [
          SwitchTargetConfig(
            ipAddress: '10.10.1.10',
            community: 'show-ro',
            customName: 'Core',
          ),
        ],
      );

      // Fire 5 overlapping saves concurrently
      await Future.wait(List.generate(5, (_) => svc.saveRig(state)));

      // Secret vault written only once since community never changed
      expect(vault.writeCount, 1);

      final loaded = await svc.loadRig();
      expect(loaded, isNotNull);
      expect(loaded!.targets, hasLength(1));
      expect(loaded.targets.first.community, 'show-ro');
      expect(File('${tmpDir.path}/rig.json.tmp').existsSync(), isFalse);
    });

    test('M9: igmpQuerierMibSupported=false avoids false No IGMP Querier alarm', () {
      final repo = MonitorRepository();
      addTearDown(repo.dispose);

      const sw = MonitoredSwitch(
        ipAddress: '10.10.1.30',
        friendlyName: 'No-IGMP-MIB Switch',
        isOnline: true,
        igmpSnoopingEnabled: true,
        igmpQuerierMibSupported: false,
        igmpVlans: [],
      );

      final alerts = repo.evaluateSwitchAlerts(sw);
      expect(alerts.any((a) => a.dedupeKey.contains('igmp-no-querier')), isFalse);
    });

    test('L8: didReboot ignores 32-bit sysUpTime 497-day wraparound', () {
      const wrapped = MonitoredSwitch(
        ipAddress: '10.10.1.10',
        friendlyName: 'Long Running Core',
        previousUptimeTicks: 4294960000, // ~497 days
        uptimeTicks: 5000, // just wrapped
      );
      expect(wrapped.didReboot, isFalse);

      const rebooted = MonitoredSwitch(
        ipAddress: '10.10.1.10',
        friendlyName: 'Rebooted Core',
        previousUptimeTicks: 500000,
        uptimeTicks: 1200,
      );
      expect(rebooted.didReboot, isTrue);
    });
  });
}
