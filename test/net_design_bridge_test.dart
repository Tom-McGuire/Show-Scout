import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/baseline_service.dart';
import 'package:show_scout/data/services/demo_rig_generator.dart';
import 'package:show_scout/data/services/net_design_bridge_service.dart';
import 'package:show_scout/domain/models/monitored_switch.dart';
import 'package:show_scout/domain/models/switch_port_telemetry.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

void main() {
  const bridge = NetDesignBridgeService();

  group('NetDesignBridgeService — Export to .netdesign', () {
    test('exports 4-switch festival rig to valid schemaVersion 1 .netdesign JSON', () {
      final rig = DemoRigGenerator.createFestivalRig();
      final jsonStr = bridge.exportToNetDesignJson(
        rig,
        projectName: 'Main Stage Festival Rig',
      );
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;

      expect(map['schemaVersion'], 1);
      expect(map['name'], 'Main Stage Festival Rig');

      final knownVlans = map['knownVlans'] as Map<String, dynamic>;
      expect(knownVlans['10'], 'sACN / Art-Net');
      expect(knownVlans['20'], 'Dante Primary');

      final switches = map['switches'] as List<dynamic>;
      expect(switches, hasLength(4));

      // FOH Core is STP ROOT (top-center dy = 80.0) and IGMP Querier on VLAN 10
      final foh = switches.firstWhere(
        (s) => (s as Map)['managementIp'] == '10.10.1.10',
      ) as Map<String, dynamic>;
      expect(foh['userLabel'], 'FOH Core Switch');
      expect(foh['stpPriority'], 4096);
      expect(foh['dy'], 80.0);
      final fohVlan10 = (foh['vlanConfigs'] as Map)['10'] as Map<String, dynamic>;
      expect(fohVlan10['igmpQuerierEnabled'], isTrue);
      expect(fohVlan10['igmpSnoopingEnabled'], isTrue);

      // Verify deduplicated LLDP inter-switch links exist (FOH<->SL, FOH<->SR, FOH<->Truss1, SL<->SR)
      final links = map['links'] as List<dynamic>;
      final switchIds = switches.map((s) => (s as Map)['id']).toSet();
      final interSwitchLinks = links.where((l) {
        final lm = l as Map<String, dynamic>;
        return switchIds.contains(lm['sourceNodeId']) &&
            switchIds.contains(lm['targetNodeId']);
      }).toList();
      expect(interSwitchLinks.length, greaterThanOrEqualTo(3));

      // Verify endpoints have inferred Net-Design categories
      final endpoints = map['endpoints'] as List<dynamic>;
      expect(endpoints, isNotEmpty);
      final categories =
          endpoints.map((e) => (e as Map)['category'].toString()).toSet();
      expect(categories, containsAll(['console', 'gatewayNode', 'audioDsp', 'mediaServer']));
    });
  });

  group('NetDesignBridgeService — Import .netdesign & Verify Against Live Rig', () {
    test('imports switches, elects STP root, skips switches without IP, and diffs live drift', () {
      const sampleNetDesign = '''
      {
        "schemaVersion": 1,
        "name": "Theater Rig Design",
        "knownVlans": {"1": "Mgmt", "10": "sACN", "20": "Dante"},
        "switches": [
          {
            "id": "sw-core",
            "userLabel": "Core M4250",
            "managementIp": "10.10.1.10",
            "macAddress": "28:80:88:AA:00:10",
            "stpMode": "rstp",
            "stpPriority": 4096,
            "ports": [
              {"portNumber": 1, "customLabel": "Eos Console", "maxSpeed": "speed1G", "nativeVlan": 10},
              {"portNumber": 2, "customLabel": "Audio Console", "maxSpeed": "speed1G", "nativeVlan": 20}
            ]
          },
          {
            "id": "sw-no-ip",
            "userLabel": "Unconfigured Spare",
            "macAddress": "28:80:88:AA:00:99",
            "stpMode": "rstp",
            "stpPriority": 32768,
            "ports": []
          }
        ],
        "endpoints": [
          {
            "id": "ep-1",
            "userLabel": "ETC Eos Apex",
            "nicSpeed": "speed1G",
            "macAddress": "00:07:3B:10:44:01"
          },
          {
            "id": "ep-2",
            "userLabel": "DiGiCo Quantum",
            "nicSpeed": "speed1G"
          }
        ],
        "links": [
          {"id": "l1", "sourceNodeId": "sw-core", "sourcePortNumber": 1, "targetNodeId": "ep-1", "targetPortNumber": 1},
          {"id": "l2", "sourceNodeId": "sw-core", "sourcePortNumber": 2, "targetNodeId": "ep-2", "targetPortNumber": 1}
        ]
      }
      ''';

      final imported = bridge.importNetDesignJson(sampleNetDesign);
      expect(imported, isNotNull);
      expect(imported!.projectName, 'Theater Rig Design');
      expect(imported.targets, hasLength(1));
      expect(imported.targets.first.ipAddress, '10.10.1.10');
      expect(imported.switchesMissingIp, equals(['Unconfigured Spare']));
      expect(imported.baseline.switches['10.10.1.10']?.isStpRoot, isTrue);

      // Simulate a live switch where Port 1 dropped and Port 2 is on wrong VLAN 99
      const liveSwitch = MonitoredSwitch(
        ipAddress: '10.10.1.10',
        friendlyName: 'Core M4250',
        isOnline: true,
        stpRootCost: 0,
        ports: [
          SwitchPortTelemetry(
            portNumber: 1,
            ifIndex: 1,
            portName: '0/1',
            isOperUp: false,
            speedMbps: 0,
            nativeVlan: 10,
          ),
          SwitchPortTelemetry(
            portNumber: 2,
            ifIndex: 2,
            portName: '0/2',
            isOperUp: true,
            speedMbps: 1000,
            nativeVlan: 99,
          ),
        ],
      );

      const baselineService = BaselineService();
      final drifts = baselineService.diff(imported.baseline, [liveSwitch]);
      final kinds = drifts.map((d) => d.kind).toSet();
      expect(kinds, contains(BaselineDriftKind.portLinkLost));
      expect(kinds, contains(BaselineDriftKind.vlanChanged));
    });

    test('round-trips Demo rig export -> import cleanly', () {
      final rig = DemoRigGenerator.createFestivalRig();
      final exported = bridge.exportToNetDesignJson(rig);
      final imported = bridge.importNetDesignJson(exported);

      expect(imported, isNotNull);
      expect(imported!.targets, hasLength(4));
      expect(imported.switchesMissingIp, isEmpty);
      expect(imported.baseline.switches['10.10.1.10']?.isStpRoot, isTrue);
    });
  });

  group('MonitorViewModel .netdesign integration', () {
    late SharedDeviceDatabase db;

    setUp(() async {
      db = SharedDeviceDatabase();
      await db.init(dbPath: ':memory:');
    });

    tearDown(() => db.close());

    test('imports .netdesign into ViewModel and rejects malformed files', () async {
      final vm = MonitorViewModel(
        repository: MonitorRepository(database: db),
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      // Malformed file sets error banner
      final bad = await vm.importNetDesignJson('{not valid}', pollNow: false);
      expect(bad, isNull);
      expect(vm.lastError, contains('Invalid .netdesign'));

      // Export Demo rig, then import it back into ViewModel
      vm.enterDemoMode();
      final exported = vm.exportNetDesignJson(projectName: 'Festival Backup');
      final res = await vm.importNetDesignJson(exported, pollNow: false);

      expect(res, isNotNull);
      expect(res!.projectName, 'Festival Backup');
      expect(vm.isDemoMode, isFalse);
      expect(vm.isBaselineLocked, isTrue);
      expect(vm.lastError, isNull);
    });
  });
}
