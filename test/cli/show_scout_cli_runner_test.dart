import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:path/path.dart' as p;
import 'package:show_scout/cli/show_scout_cli_runner.dart';
import 'package:show_scout/data/services/network_adapter_service.dart';
import 'package:show_scout/data/services/snmp/snmp_poller_service.dart';
import 'package:show_scout/domain/models/monitored_switch.dart';
import 'package:show_scout/domain/models/network_adapter_info.dart';
import 'package:show_scout/domain/models/switch_port_telemetry.dart';

class _FakePoller implements SnmpPoller {
  _FakePoller({this.port1SpeedMbps = 1000});

  int port1SpeedMbps;
  SwitchTargetConfig? lastTarget;

  @override
  Future<MonitoredSwitch> pollSwitch({
    required SwitchTargetConfig target,
    MonitoredSwitch? previousState,
    required String Function(String mac) resolveDeviceName,
    required String Function(String mac) resolveVendor,
    required bool Function(String mac) hasCustomName,
    required String? Function(String mac) resolveDeviceType,
  }) async {
    lastTarget = target;
    return MonitoredSwitch(
      ipAddress: target.ipAddress,
      friendlyName: target.customName ?? 'Mock-Core-24',
      community: target.community,
      snmpPort: target.snmpPort,
      sysName: 'Mock-Core-24',
      vendorModel: 'Netgear AV Line M4250',
      isOnline: true,
      uptimeTicks: 120000,
      poeBudgetWatts: 300,
      poeConsumedWatts: 65,
      stpBridgeMac: '00:11:22:33:44:55',
      stpPriority: 4096,
      stpRootCost: 0,
      ports: [
        SwitchPortTelemetry(
          portNumber: 1,
          ifIndex: 1,
          portName: '0/1',
          isOperUp: true,
          speedMbps: port1SpeedMbps,
          duplex: DuplexMode.full,
          nativeVlan: 10,
          lldpNeighborName: 'Stage-Left-Rack',
        ),
        const SwitchPortTelemetry(
          portNumber: 2,
          ifIndex: 2,
          portName: '0/2',
          isOperUp: true,
          speedMbps: 1000,
          duplex: DuplexMode.full,
          nativeVlan: 20,
        ),
      ],
      lastPolledAt: DateTime.now().toUtc(),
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

class _FakeAdapters extends NetworkAdapterService {
  const _FakeAdapters();

  @override
  Future<List<NetworkAdapterInfo>> getAvailableAdapters() async => const [
    NetworkAdapterInfo.all,
    NetworkAdapterInfo(name: 'eth0', ipAddress: '10.10.1.50'),
  ];
}

Future<int> _pickFreePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('show_scout_cli_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  ShowScoutCliRunner createRunner({
    _FakePoller? poller,
    required StringBuffer out,
    required StringBuffer err,
    Map<String, String>? env,
  }) {
    return ShowScoutCliRunner(
      snmpPoller: poller ?? _FakePoller(),
      adapterService: const _FakeAdapters(),
      outSink: out,
      errSink: err,
      hasTerminal: false,
      environment: env ?? const {},
    );
  }

  test('version and capabilities emit valid SuiteCliEnvelope JSON', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final runner = createRunner(out: out, err: err);

    final code = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'version',
    ]);
    expect(code, SuiteExitCode.ok);
    final payload = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(payload['ok'], isTrue);
    expect(payload['appId'], 'show-scout');
    expect((payload['data'] as Map)['defaultControlPort'], 44105);

    out.clear();
    final capCode = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'capabilities',
    ]);
    expect(capCode, SuiteExitCode.ok);
    final capPayload = jsonDecode(out.toString()) as Map<String, dynamic>;
    final commands = ((capPayload['data'] as Map)['commands'] as List)
        .map((e) => (e as Map)['name'])
        .toSet();
    expect(
      commands,
      containsAll([
        'poll',
        'poll-rig',
        'lock-baseline',
        'diff',
        'correlate-syslog',
        'report',
        'serve',
        'adapters',
        'gui',
      ]),
    );
  });

  test('poll honors --port 1161 and --community-env without OS keychain', () async {
    final poller = _FakePoller();
    final out = StringBuffer();
    final err = StringBuffer();
    final runner = createRunner(
      poller: poller,
      out: out,
      err: err,
      env: const {'SHOW_RO_COMMUNITY': 'tour-secret'},
    );

    final code = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'poll',
      '--switch',
      '127.0.0.1',
      '--port',
      '1161',
      '--community-env',
      'SHOW_RO_COMMUNITY',
      '--vendor',
      'netgear',
    ]);
    expect(code, SuiteExitCode.ok);
    expect(poller.lastTarget?.snmpPort, 1161);
    expect(poller.lastTarget?.community, 'tour-secret');

    final payload = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect(payload['ok'], isTrue);
    final sw = (payload['data'] as Map)['switch'] as Map<String, dynamic>;
    expect(sw['friendlyName'], 'Mock-Core-24');
    expect(sw['snmpPort'], 1161);
    expect(sw['isOnline'], isTrue);
  });

  test('lock-baseline + diff detects 100M step-down and correlates shared_logs.db', () async {
    final poller = _FakePoller(port1SpeedMbps: 1000);
    final baselinePath = p.join(tempDir.path, 'baseline.json');
    final out = StringBuffer();
    final err = StringBuffer();
    final runner = createRunner(poller: poller, out: out, err: err);

    // 1. Lock baseline at 1000M
    final lockCode = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'lock-baseline',
      '--switch',
      '127.0.0.1',
      '--port',
      '1161',
      '--out',
      baselinePath,
    ]);
    expect(lockCode, SuiteExitCode.ok);
    expect(File(baselinePath).existsSync(), isTrue);

    // 2. Seed shared_logs.db inside tempDir (SCOUT_DATA_DIR) with a link-down event
    final logDb = SharedLogDatabase(
      customPath: p.join(tempDir.path, 'shared_logs.db'),
      notifyThrottleDuration: Duration.zero,
    );
    await logDb.init();
    await logDb.insertEvent(
      SharedSyslogEvent(
        receivedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
        sourceIp: '127.0.0.1',
        severity: 4,
        message: 'TRAPMGR: Link down on interface 0/1',
        ingestedBy: 'syslog-server',
      ),
    );
    logDb.dispose();

    // 3. Inject 100M step-down and run diff --correlate-syslog
    poller.port1SpeedMbps = 100;
    out.clear();
    final diffCode = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'diff',
      '--switch',
      '127.0.0.1',
      '--port',
      '1161',
      '--baseline',
      baselinePath,
      '--correlate-syslog',
    ]);
    expect(diffCode, SuiteExitCode.ok);
    final payload = jsonDecode(out.toString()) as Map<String, dynamic>;
    final data = payload['data'] as Map<String, dynamic>;
    expect(data['driftCount'], greaterThanOrEqualTo(1));
    expect(data['syslogEventCount'], 1);
    final alerts = data['alerts'] as List;
    expect(
      alerts.any((a) => (a as Map)['source'] == 'Syslog'),
      isTrue,
    );
  });

  test('poll-rig and report generate Markdown report from rig JSON', () async {
    final rigPath = p.join(tempDir.path, 'rig.json');
    final reportPath = p.join(tempDir.path, 'health.md');
    await File(rigPath).writeAsString(
      jsonEncode({
        'version': 1,
        'targets': [
          {'ipAddress': '127.0.0.1', 'snmpPort': 1161, 'customName': 'FOH Core'},
        ],
      }),
    );

    final out = StringBuffer();
    final err = StringBuffer();
    final runner = createRunner(out: out, err: err);

    final pollRigCode = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'poll-rig',
      '--rig',
      rigPath,
    ]);
    expect(pollRigCode, SuiteExitCode.ok);
    final rigPayload = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect((rigPayload['data'] as Map)['onlineCount'], 1);

    out.clear();
    final reportCode = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'report',
      '--rig',
      rigPath,
      '--out',
      reportPath,
    ]);
    expect(reportCode, SuiteExitCode.ok);
    expect(File(reportPath).existsSync(), isTrue);
    expect(await File(reportPath).readAsString(), contains('# Show Scout'));
  });

  test('serve daemon exposes SuiteControlServer and responds to gui status/results/shutdown', () async {
    final rigPath = p.join(tempDir.path, 'rig.json');
    await File(rigPath).writeAsString(
      jsonEncode({
        'version': 1,
        'targets': [
          {'ipAddress': '127.0.0.1', 'snmpPort': 1161, 'customName': 'FOH Core'},
        ],
      }),
    );

    final port = await _pickFreePort();
    final serveOut = StringBuffer();
    final serveErr = StringBuffer();
    final serveRunner = createRunner(out: serveOut, err: serveErr);

    final serveFuture = serveRunner.run([
      '--data-dir',
      tempDir.path,
      '--control-port',
      '$port',
      '--json',
      'serve',
      '--rig',
      rigPath,
      '--poll-interval',
      '60',
    ]);

    // Wait briefly for SuiteControlServer to bind
    final runFile = File(p.join(tempDir.path, 'run', 'show-scout.json'));
    for (var i = 0; i < 40 && !runFile.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(runFile.existsSync(), isTrue);

    // Query via `gui status`
    final guiOut = StringBuffer();
    final guiErr = StringBuffer();
    final guiRunner = createRunner(out: guiOut, err: guiErr);
    final statusCode = await guiRunner.run([
      '--data-dir',
      tempDir.path,
      '--control-port',
      '$port',
      '--json',
      'gui',
      'status',
    ]);
    expect(statusCode, SuiteExitCode.ok);
    final statusPayload = jsonDecode(guiOut.toString()) as Map<String, dynamic>;
    expect((statusPayload['data'] as Map)['switchCount'], 1);

    // Query via `gui results`
    guiOut.clear();
    final resultsCode = await guiRunner.run([
      '--data-dir',
      tempDir.path,
      '--control-port',
      '$port',
      '--json',
      'gui',
      'results',
    ]);
    expect(resultsCode, SuiteExitCode.ok);
    final resultsPayload =
        jsonDecode(guiOut.toString()) as Map<String, dynamic>;
    expect(((resultsPayload['data'] as Map)['switches'] as List), hasLength(1));

    // Shut down via `gui shutdown`
    guiOut.clear();
    final shutdownCode = await guiRunner.run([
      '--data-dir',
      tempDir.path,
      '--control-port',
      '$port',
      '--json',
      'gui',
      'shutdown',
    ]);
    expect(shutdownCode, SuiteExitCode.ok);

    final serveExit = await serveFuture.timeout(const Duration(seconds: 5));
    expect(serveExit, SuiteExitCode.ok);
  });

  test('adapters lists available IPv4 interfaces', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final runner = createRunner(out: out, err: err);

    final code = await runner.run(['--json', 'adapters']);
    expect(code, SuiteExitCode.ok);
    final payload = jsonDecode(out.toString()) as Map<String, dynamic>;
    expect((payload['data'] as Map)['count'], 2);
  });

  test('redirects stray print() calls to stderr and keeps stdout pure JSON', () async {
    final noisyPoller = _NoisyPrintPoller();
    final out = StringBuffer();
    final err = StringBuffer();
    final runner = ShowScoutCliRunner(
      snmpPoller: noisyPoller,
      adapterService: const _FakeAdapters(),
      outSink: out,
      errSink: err,
      hasTerminal: false,
      environment: const {},
    );

    final code = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'poll',
      '--switch',
      '127.0.0.1',
      '--port',
      '1161',
    ]);
    expect(code, SuiteExitCode.ok);

    // stdout MUST parse cleanly as a single JSON object with zero INFO lines
    final stdoutStr = out.toString().trim();
    expect(stdoutStr.startsWith('{'), isTrue);
    expect(stdoutStr.contains('INFO:'), isFalse);
    final payload = jsonDecode(stdoutStr) as Map<String, dynamic>;
    expect(payload['ok'], isTrue);

    // Stray print() output is captured on stderr instead
    expect(err.toString(), contains('INFO: Snmp v2c session initialized.'));
  });

  test('real SnmpPollerService with dart_snmp Level.OFF emits zero stdout logs', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final freePort = await _pickFreePort();
    final runner = ShowScoutCliRunner(
      snmpPoller: const SnmpPollerService(
        timeout: Duration(milliseconds: 100),
      ),
      adapterService: const _FakeAdapters(),
      outSink: out,
      errSink: err,
      hasTerminal: false,
      environment: const {},
    );

    final code = await runner.run([
      '--data-dir',
      tempDir.path,
      '--json',
      'poll',
      '--switch',
      '127.0.0.1',
      '--port',
      '$freePort',
    ]);
    expect(code, SuiteExitCode.ok);

    final stdoutStr = out.toString().trim();
    expect(stdoutStr.startsWith('{'), isTrue);
    expect(stdoutStr.contains('INFO:'), isFalse);
    final payload = jsonDecode(stdoutStr) as Map<String, dynamic>;
    expect(payload['ok'], isTrue);
    expect(err.toString(), isEmpty);
  });
}

class _NoisyPrintPoller extends _FakePoller {
  @override
  Future<MonitoredSwitch> pollSwitch({
    required SwitchTargetConfig target,
    MonitoredSwitch? previousState,
    required String Function(String mac) resolveDeviceName,
    required String Function(String mac) resolveVendor,
    required bool Function(String mac) hasCustomName,
    required String? Function(String mac) resolveDeviceType,
  }) async {
    // ignore: avoid_print
    print('INFO: Snmp v2c session initialized.');
    return super.pollSwitch(
      target: target,
      previousState: previousState,
      resolveDeviceName: resolveDeviceName,
      resolveVendor: resolveVendor,
      hasCustomName: hasCustomName,
      resolveDeviceType: resolveDeviceType,
    );
  }
}
