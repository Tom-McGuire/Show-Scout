import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/demo_rig_generator.dart';
import 'package:show_scout/data/services/syslog/shared_syslog_tail_service.dart';
import 'package:show_scout/data/services/syslog/syslog_port_correlator.dart';
import 'package:show_scout/domain/models/syslog_event.dart';
import 'package:show_scout/domain/models/triage_alert.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

void main() {
  late SharedDeviceDatabase deviceDb;
  late SharedLogDatabase logDb;

  setUp(() async {
    deviceDb = SharedDeviceDatabase(notifyThrottleDuration: Duration.zero);
    await deviceDb.init(dbPath: ':memory:');
    logDb = SharedLogDatabase(notifyThrottleDuration: Duration.zero);
    await logDb.init(dbPath: ':memory:');
  });

  tearDown(() {
    logDb.close();
    deviceDb.close();
  });

  test('SharedSyslogTailService loads recent events and incrementally tails new inserts', () async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await logDb.insertEvent(
      SharedSyslogEvent(
        receivedAtMs: nowMs - 5000,
        sourceIp: '10.10.1.13',
        hostname: 'Truss1-M4250-PoE',
        appName: 'TRAPMGR',
        severity: 3,
        parsedPort: '6',
        message: 'PoE overload fault on interface 0/6',
        ingestedBy: 'syslog-server',
      ),
    );

    final tail = SharedSyslogTailService(logDatabase: logDb);
    addTearDown(tail.dispose);

    final received = <SyslogEvent>[];
    final sub = tail.onEvent.listen(received.add);
    addTearDown(sub.cancel);

    await tail.start();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(received, hasLength(1));
    expect(received.first.parsedPortHint, '6');

    // Insert a new event after tailing started -> should arrive via onLogsChanged
    await logDb.insertEvent(
      SharedSyslogEvent(
        receivedAtMs: DateTime.now().millisecondsSinceEpoch,
        sourceIp: '10.10.10.11',
        hostname: 'FOH-Eos-Apex',
        appName: 'eos-show',
        severity: 6,
        message: 'Cue 50 GO executed',
        ingestedBy: 'syslog-server',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(received, hasLength(2));
    expect(received.last.sourceIp, '10.10.10.11');
    expect(tail.lastSeenLogId, greaterThanOrEqualTo(2));
  });

  test('correlates endpoint device logs to port DEVICE LOG without raising system alerts', () async {
    final tail = SharedSyslogTailService(logDatabase: logDb);
    final vm = MonitorViewModel(
      repository: MonitorRepository(database: deviceDb),
      sharedLogTail: tail,
      autoLoadAdapters: false,
    );
    addTearDown(vm.dispose);

    // Load switches into ViewModel (via Demo rig, then inspect alert baseline)
    vm.enterDemoMode();
    final initialAlertCount = vm.alerts.length;

    await vm.startSharedLogTailing();

    // Insert a connected endpoint log from FOH ETC Eos Apex (10.10.10.11 -> FOH Core Port 1)
    await logDb.insertEvent(
      SharedSyslogEvent(
        receivedAtMs: DateTime.now().millisecondsSinceEpoch,
        sourceIp: '10.10.10.11',
        hostname: 'FOH-Eos-Apex',
        appName: 'eos-show',
        severity: 3, // Even ERR-level device log must NOT trigger a network alarm
        message: 'DMX universe 4 RDM sensor warning',
        ingestedBy: 'syslog-server',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // Verify it appears in Port 1's DEVICE LOG, NOT in switch syslog, and adds 0 system alerts
    final devLogs = vm.deviceLogsForPort('10.10.1.10', portNumber: 1);
    expect(
      devLogs.any((e) => e.message.contains('DMX universe 4 RDM sensor warning')),
      isTrue,
    );
    expect(vm.alerts.length, initialAlertCount);

    final swLogs = vm.syslogEventsForSwitch('10.10.1.10', portNumber: 1);
    expect(swLogs.any((e) => e.isDeviceLog), isFalse);
  });

  test('correlates OPTICAL_SFP_WARN and companion ingestedBy=multicast-scout alerts', () {
    final correlator = SyslogPortCorrelator();
    final switches = DemoRigGenerator.createFestivalRig();

    final sfpRes = correlator.correlate(
      SharedSyslogTailService.fromSharedEvent(
        SharedSyslogEvent(
          receivedAtMs: DateTime.now().millisecondsSinceEpoch,
          sourceIp: '10.10.1.11',
          severity: 4,
          parsedPort: '16',
          message: 'SFP16 optical Rx power low alarm (-16.1 dBm)',
          ingestedBy: 'syslog-server',
        ),
      ),
      switches,
    );
    expect(sfpRes.event.category, SyslogEventCategory.opticalWarn);
    expect(sfpRes.alert?.severity, AlertSeverity.warning);
    expect(sfpRes.alert?.portNumber, 16);

    final suiteRes = correlator.correlate(
      SharedSyslogTailService.fromSharedEvent(
        SharedSyslogEvent(
          receivedAtMs: DateTime.now().millisecondsSinceEpoch,
          sourceIp: '10.10.1.50',
          severity: 3,
          message: 'Multicast flood detected on VLAN 20',
          ingestedBy: 'multicast-scout',
        ),
      ),
      switches,
    );
    expect(suiteRes.event.category, SyslogEventCategory.companionAlert);
    expect(suiteRes.alert?.source, 'Syslog (Multicast-Scout)');
    expect(suiteRes.alert?.severity, AlertSeverity.critical);
  });
}
