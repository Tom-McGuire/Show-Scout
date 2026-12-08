import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/demo_rig_generator.dart';
import 'package:show_scout/data/services/syslog/syslog_listener_service.dart';
import 'package:show_scout/data/services/syslog/syslog_port_correlator.dart';
import 'package:show_scout/domain/models/syslog_event.dart';
import 'package:show_scout/domain/models/triage_alert.dart';
import 'package:show_scout/ui/view_models/monitor_view_model.dart';

class _FakeSyslogListener implements SyslogListener {
  _FakeSyslogListener({this.throwBindError});

  final SyslogBindException? throwBindError;
  final StreamController<SyslogEvent> _ctrl =
      StreamController<SyslogEvent>.broadcast();
  bool _listening = false;
  int? _port;

  @override
  bool get isListening => _listening;

  @override
  int? get boundPort => _port;

  @override
  Stream<SyslogEvent> get onEvent => _ctrl.stream;

  void emit(SyslogEvent ev) => _ctrl.add(ev);

  @override
  Future<void> start({String bindAddress = '0.0.0.0', int port = 5140}) async {
    if (throwBindError != null) throw throwBindError!;
    _listening = true;
    _port = port;
  }

  @override
  Future<void> stop() async {
    _listening = false;
    _port = null;
  }

  @override
  void dispose() {
    _ctrl.close();
  }
}

void main() {
  group('SyslogMessageParser (RFC 3164 & RFC 5424)', () {
    test('parses RFC 3164 BSD switch Syslog message', () {
      final ev = SyslogMessageParser.parse(
        raw:
            '<187>Nov 29 08:04:12 Truss1-M4250-PoE TRAPMGR[120]: PoE power overload fault on interface 0/6',
        sourceIp: '10.10.1.13',
        sourcePort: 514,
      );
      expect(ev.facilityCode, 23); // local7
      expect(ev.severity, SyslogSeverity.error);
      expect(ev.hostname, 'Truss1-M4250-PoE');
      expect(ev.appName, 'TRAPMGR');
      expect(ev.message, contains('PoE power overload fault on interface 0/6'));
    });

    test('parses RFC 5424 companion suite alert from arp-scout', () {
      final ev = SyslogMessageParser.parse(
        raw:
            '<132>1 2026-11-29T08:05:00Z foh-laptop arp-scout 4211 ID01 - IP conflict detected for 10.10.10.11',
        sourceIp: '10.10.1.50',
      );
      expect(ev.severity, SyslogSeverity.warning);
      expect(ev.hostname, 'foh-laptop');
      expect(ev.appName, 'arp-scout');
      expect(ev.message, 'IP conflict detected for 10.10.10.11');
    });

    test('strips Unicode bidi overrides and control characters', () {
      final clean = SyslogMessageParser.sanitizeDisplay(
        'Port 4 \u202Espoof\u200B\x07 down',
      );
      expect(clean, 'Port 4 spoof down');
    });
  });

  group('SyslogPortCorrelator vendor port normalization', () {
    test('normalizes Cisco, Netgear, Luminex, and generic port tokens', () {
      expect(
        SyslogPortCorrelator.extractPort(
          '%LINK-3-UPDOWN: Interface GigabitEthernet1/0/4, changed state to down',
        )?.portNumber,
        4,
      );
      expect(
        SyslogPortCorrelator.extractPort(
          '%LINK-5-CHANGED: Interface Te1/0/2 RSTP blocking',
        )?.portNumber,
        2,
      );
      expect(
        SyslogPortCorrelator.extractPort('Interface gi4 link down')?.portNumber,
        4,
      );
      expect(
        SyslogPortCorrelator.extractPort(
          'PoE fault on interface 0/6 (port shut down)',
        )?.portNumber,
        6,
      );
      expect(
        SyslogPortCorrelator.extractPort('Port 15 fiber link up')?.portNumber,
        15,
      );
      expect(
        SyslogPortCorrelator.extractPort('SFP16 optical Rx drop')?.portNumber,
        16,
      );
      expect(
        SyslogPortCorrelator.extractPort('eth8 carrier lost')?.portNumber,
        8,
      );
    });
  });

  group('SyslogPortCorrelator triage & flapping detection', () {
    final switches = DemoRigGenerator.createFestivalRig();

    test('detects intermittent cable flapping (>= 3 flaps in 60s)', () {
      final correlator = SyslogPortCorrelator();
      final base = DateTime(2026, 11, 29, 8, 10, 0);

      final r1 = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<188>Nov 29 08:10:00 SL-GigaCore-16Xt LINK: Port 4 link down',
          sourceIp: '10.10.1.11',
          receivedAt: base,
        ),
        switches,
      );
      expect(r1.event.category, SyslogEventCategory.linkDown);
      expect(r1.event.matchedSwitchName, 'Stage Left Rack');
      expect(r1.event.normalizedPortNumber, 4);

      correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<189>Nov 29 08:10:05 SL-GigaCore-16Xt LINK: Port 4 link up',
          sourceIp: '10.10.1.11',
          receivedAt: base.add(const Duration(seconds: 5)),
        ),
        switches,
      );

      final r3 = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<188>Nov 29 08:10:12 SL-GigaCore-16Xt LINK: Port 4 link down',
          sourceIp: '10.10.1.11',
          receivedAt: base.add(const Duration(seconds: 12)),
        ),
        switches,
      );
      expect(r3.event.category, SyslogEventCategory.linkFlap);
      expect(r3.alert, isNotNull);
      expect(r3.alert!.severity, AlertSeverity.warning);
      expect(r3.alert!.headline, contains('Intermittent Cable'));
      expect(r3.alert!.headline, contains('Stage Left Rack'));
      expect(r3.alert!.headline, contains('Port 4'));
    });

    test('correlates PoE fault, STP ring change, fan fault, and suite alerts', () {
      final correlator = SyslogPortCorrelator();

      final poe = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<187>TRAPMGR: PoE overload fault on interface 0/6',
          sourceIp: '10.10.1.13',
        ),
        switches,
      );
      expect(poe.event.category, SyslogEventCategory.poeFault);
      expect(poe.alert?.severity, AlertSeverity.critical);
      expect(poe.alert?.headline, contains('Truss 1 Aux DMX Node'));

      final stp = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<188>%STP-4-TOPOLOGY: RSTP topology change on Te1/0/2',
          sourceIp: '10.10.1.12',
        ),
        switches,
      );
      expect(stp.event.category, SyslogEventCategory.stpChange);
      expect(stp.alert?.severity, AlertSeverity.critical);

      final fan = correlator.correlate(
        SyslogMessageParser.parse(
          raw: '<186>ENV: Chassis fan 2 failed',
          sourceIp: '10.10.1.10',
        ),
        switches,
      );
      expect(fan.event.category, SyslogEventCategory.hardwareFault);
      expect(fan.alert?.severity, AlertSeverity.critical);

      final suite = correlator.correlate(
        SyslogMessageParser.parse(
          raw:
              '<131>1 2026-11-29T08:12:00Z foh igmp-tester 99 - - No IGMP Querier on VLAN 10',
          sourceIp: '10.10.1.50',
        ).copyWith(ingestedBy: 'igmp-tester'),
        switches,
      );
      expect(suite.event.category, SyslogEventCategory.companionAlert);
      expect(suite.alert?.severity, AlertSeverity.critical);
      expect(suite.alert?.source, 'Syslog (IGMP-Tester)');

      // Unauthenticated remote UDP packets claiming app_name=arp-scout must NOT
      // raise trusted companion suite alerts (prevents show-VLAN spoofing).
      final spoofed = correlator.correlate(
        SyslogMessageParser.parse(
          raw:
              '<131>1 2026-11-29T08:12:01Z rogue arp-scout 99 - - IP conflict detected',
          sourceIp: '10.10.1.222',
        ),
        switches,
      );
      expect(spoofed.event.category, isNot(SyslogEventCategory.companionAlert));
      expect(spoofed.alert, isNull);
    });
  });

  group('MonitorViewModel Syslog integration', () {
    late SharedDeviceDatabase db;

    setUp(() async {
      db = SharedDeviceDatabase();
      await db.init(dbPath: ':memory:');
    });

    tearDown(() => db.close());

    test('surfaces privileged port bind error and fixCommand', () async {
      final listener = _FakeSyslogListener(
        throwBindError: const SyslogBindException(
          message: 'UDP port 514 requires elevated privileges',
          fixCommand: 'sudo setcap cap_net_bind_service=+ep "/usr/bin/show_scout"',
          isPrivilegeError: true,
        ),
      );
      final vm = MonitorViewModel(
        repository: MonitorRepository(database: db),
        syslogListener: listener,
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      await vm.setSyslogPort(514);
      await vm.startSyslogListener();
      expect(vm.lastError, contains('UDP port 514'));
      expect(vm.fixCommand, contains('setcap'));
    });

    test('ingests live Syslog stream events and populates alerts', () async {
      final listener = _FakeSyslogListener();
      final vm = MonitorViewModel(
        repository: MonitorRepository(database: db),
        syslogListener: listener,
        autoLoadAdapters: false,
      );
      addTearDown(vm.dispose);

      await vm.startSyslogListener();
      expect(vm.isSyslogListening, isTrue);

      listener.emit(
        SyslogMessageParser.parse(
          raw: '<186>ENV: Power supply 1 failed on Core Switch',
          sourceIp: '10.10.1.10',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(vm.syslogEvents, hasLength(1));
      expect(vm.alerts.any((a) => a.source == 'Syslog'), isTrue);
    });
  });
}
