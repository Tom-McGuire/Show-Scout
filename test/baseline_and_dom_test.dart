import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/baseline_service.dart';
import 'package:show_scout/data/services/demo_rig_generator.dart';
import 'package:show_scout/data/services/snmp/vendor_oid_profiles.dart';
import 'package:show_scout/domain/models/show_baseline.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

void main() {
  group('BaselineService capture, serialization & drift diffing', () {
    const service = BaselineService();

    test('round-trips ShowBaseline through JSON with 0 drift', () {
      final rig = DemoRigGenerator.createFestivalRig();
      final baseline = ShowBaseline.capture(rig);
      final jsonStr = service.toJsonString(baseline);
      final restored = service.fromJsonString(jsonStr);

      expect(restored, isNotNull);
      expect(restored!.switches.length, 4);
      expect(service.diff(restored, rig), isEmpty);
    });

    test('detects link drop, 100M step-down, swapped cable, reboot, and ring shift', () {
      final rig = DemoRigGenerator.createFestivalRig();
      final baseline = ShowBaseline.capture(rig);

      var mutated = DemoRigGenerator.injectFault(rig, DemoFaultType.linkDrop).switches;
      mutated = DemoRigGenerator.injectFault(mutated, DemoFaultType.speedStepDown).switches;
      mutated = DemoRigGenerator.injectFault(mutated, DemoFaultType.swappedCable).switches;
      mutated = DemoRigGenerator.injectFault(mutated, DemoFaultType.switchReboot).switches;
      mutated = DemoRigGenerator.injectFault(mutated, DemoFaultType.ringShift).switches;

      final drifts = service.diff(baseline, mutated);
      final kinds = drifts.map((d) => d.kind).toSet();

      expect(kinds, contains(BaselineDriftKind.portLinkLost));
      expect(kinds, contains(BaselineDriftKind.speedStepDown));
      expect(kinds, contains(BaselineDriftKind.swappedCable));
      expect(kinds, contains(BaselineDriftKind.switchRebooted));
      expect(kinds, contains(BaselineDriftKind.stpRootShifted));

      // Verify swapped cable identifies original port
      final swap = drifts.firstWhere(
        (d) => d.kind == BaselineDriftKind.swappedCable,
      );
      expect(swap.summary, contains('Expected'));
      expect(swap.summary, contains('from Truss 1 PoE Switch'));
    });
  });

  group('VendorOidProfiles (ENTITY-SENSOR-MIB DOM & Temperature)', () {
    test('converts optical Watts to dBm accurately', () {
      // 1 mW = 0.001 W = 0.0 dBm
      expect(VendorOidProfiles.wattsToDbm(0.001), 0.0);
      // 0.1 mW = 0.0001 W = -10.0 dBm
      expect(VendorOidProfiles.wattsToDbm(0.0001), -10.0);
      // 0.01 mW = 0.00001 W = -20.0 dBm
      expect(VendorOidProfiles.wattsToDbm(0.00001), -20.0);
    });

    test('parses ENTITY-SENSOR-MIB tables into chassis temp and SFP optical DOM', () {
      final parsed = VendorOidProfiles.parseEntitySensors(
        names: const {
          10: 'Chassis Temp Sensor',
          21: 'SFP15 Receive Power Sensor',
          22: 'SFP15 Transmit Power Sensor',
          23: 'SFP15 Transceiver Temp',
        },
        types: const {
          10: VendorOidProfiles.sensorTypeCelsius,
          21: VendorOidProfiles.sensorTypeWatts,
          22: VendorOidProfiles.sensorTypeDbm,
          23: VendorOidProfiles.sensorTypeCelsius,
        },
        scales: const {
          10: 9, // units
          21: 7, // micro (10^-6 W) -> 100 uW = 0.1 mW = -10.0 dBm
          22: 9, // units
          23: 9, // units
        },
        precisions: const {
          10: 1, // 425 -> 42.5 C
          21: 0,
          22: 1, // -24 -> -2.4 dBm
          23: 1, // 398 -> 39.8 C
        },
        values: const {
          10: 425,
          21: 100,
          22: -24,
          23: 398,
        },
      );

      expect(parsed.chassisTempC, 42.5);
      expect(parsed.portDom[15]?.rxPowerDbm, -10.0);
      expect(parsed.portDom[15]?.txPowerDbm, -2.4);
      expect(parsed.portDom[15]?.temperatureC, 39.8);
    });
  });

  group('MonitorViewModel Baseline & Demo Fault Simulator', () {
    late SharedDeviceDatabase db;

    setUp(() async {
      db = SharedDeviceDatabase();
      await db.init(dbPath: ':memory:');
    });

    tearDown(() => db.close());

    test('Lock Baseline + Demo Fault Simulator tracks drift and resets cleanly', () {
      final vm = MonitorViewModel(
        repository: MonitorRepository(database: db),
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      vm.enterDemoMode();
      vm.toggleBaselineLock();
      expect(vm.isBaselineLocked, isTrue);
      expect(vm.baselineDriftCount, 0);

      vm.injectDemoFault(DemoFaultType.dirtyFiber);
      expect(
        vm.alerts.any((a) => a.headline.contains('Critical Fiber Signal')),
        isTrue,
      );

      vm.injectDemoFault(DemoFaultType.linkDrop);
      expect(vm.baselineDriftCount, greaterThan(0));
      expect(vm.exportBaselineJson(), contains('"version": 1'));

      vm.resetDemoRig();
      expect(vm.isBaselineLocked, isFalse);
      expect(vm.baselineDriftCount, 0);
    });
  });
}
