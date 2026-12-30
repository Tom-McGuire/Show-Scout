import 'dart:async';
import 'dart:io';

import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:path/path.dart' as p;

import '../core/constants.dart';
import '../data/repositories/monitor_repository.dart';
import '../data/services/alert_lifecycle_manager.dart';
import '../data/services/baseline_service.dart';
import '../data/services/network_adapter_service.dart';
import '../data/services/report_export_service.dart';
import '../data/services/rig_persistence_service.dart';
import '../data/services/snmp/snmp_parsers.dart';
import '../data/services/snmp/snmp_poller_service.dart';
import '../data/services/syslog/shared_syslog_tail_service.dart';
import '../data/services/syslog/syslog_port_correlator.dart';
import '../domain/models/monitored_switch.dart';
import '../domain/models/show_baseline.dart';
import '../domain/models/syslog_event.dart';
import '../domain/models/triage_alert.dart';

/// Pure-Dart CLI runner for **Show Scout** (`show_scout_cli`), exposing
/// headless SNMPv2c polling, rig polling, baseline lock & drift diffing,
/// `shared_logs.db` syslog correlation, report export, headless `serve` daemon
/// with [SuiteControlServer] on port `44105`, adapter listing, and `gui`
/// control commands.
class ShowScoutCliRunner extends SuiteCliRunner {
  ShowScoutCliRunner({
    SnmpPoller? snmpPoller,
    NetworkAdapterService? adapterService,
    super.outSink,
    super.errSink,
    super.hasTerminal,
    super.environment,
  }) : _snmpPoller = snmpPoller ?? const SnmpPollerService(),
       _adapterService = adapterService ?? const NetworkAdapterService(),
       _environment = environment ?? Platform.environment,
       _errSink = errSink ?? stderr,
       _shutdownHook = _ShutdownHook(),
       super(
         appId: 'show-scout',
         appName: AppConstants.appName,
         version: AppConstants.appVersion,
         executableName: 'show_scout_cli',
         description:
             'Show Scout pure-Dart CLI worker — SNMPv2c switch polling, '
             'baseline lock/diff, shared_logs.db syslog correlation, and '
             'headless serve daemon.',
         defaultControlPort: SuiteControlPorts.showScout,
         supportedModes: const ['headless', 'serve', 'connect'],
         onShutdown: null,
       ) {
    addCommand(_PollCommand());
    addCommand(_PollRigCommand());
    addCommand(_LockBaselineCommand());
    addCommand(_DiffCommand());
    addCommand(_CorrelateSyslogCommand());
    addCommand(_ReportCommand());
    addCommand(_ServeCommand(_shutdownHook));
    addCommand(_AdaptersCommand());
    addCommand(_GuiCommand());
  }

  final SnmpPoller _snmpPoller;
  final NetworkAdapterService _adapterService;
  final Map<String, String> _environment;
  final StringSink _errSink;
  final _ShutdownHook _shutdownHook;

  SnmpPoller get snmpPoller => _snmpPoller;
  NetworkAdapterService get adapterService => _adapterService;
  Map<String, String> get environment => _environment;

  @override
  Future<void> Function()? get onShutdown => _shutdownHook.trigger;

  /// Wraps command execution in a zone that redirects any stray `print()` calls
  /// (e.g. from third-party libraries) to [_errSink] so `stdout` stays strictly
  /// valid JSON for machine consumers.
  @override
  Future<int> run(Iterable<String> args) {
    return runZoned(
      () => super.run(args),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => _errSink.writeln(line),
      ),
    );
  }

  /// Triggers any active `serve` daemon to stop gracefully (for tests/signals).
  Future<void> requestGracefulShutdown() => _shutdownHook.trigger();
}

class _ShutdownHook {
  Future<void> Function()? _handler;

  void register(Future<void> Function()? handler) {
    _handler = handler;
  }

  Future<void> trigger() async {
    final fn = _handler;
    if (fn != null) {
      await fn();
    }
  }
}

// =============================================================================
// Shared Serialization & Argument Helpers
// =============================================================================

int _parseIntArg(
  String? raw,
  String flagName, {
  required int defaultValue,
  int? min,
  int? max,
}) {
  if (raw == null || raw.trim().isEmpty) return defaultValue;
  final parsed = int.tryParse(raw.trim());
  if (parsed == null) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: 'Invalid integer value for --$flagName: "$raw".',
    );
  }
  if (min != null && parsed < min) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--$flagName must be >= $min (got $parsed).',
    );
  }
  if (max != null && parsed > max) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--$flagName must be <= $max (got $parsed).',
    );
  }
  return parsed;
}

String _resolveCommunity({
  required String? communityOption,
  required String? communityEnvOption,
  required Map<String, String> env,
}) {
  final envVar = communityEnvOption?.trim();
  if (envVar != null && envVar.isNotEmpty) {
    final val = env[envVar]?.trim();
    if (val == null || val.isEmpty) {
      throw SuiteCliException(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_ENV_VAR',
        message: 'Environment variable "$envVar" specified by --community-env is unset or empty.',
      );
    }
    return val;
  }
  final direct = communityOption?.trim();
  if (direct != null && direct.isNotEmpty) return direct;
  return AppConstants.defaultCommunity;
}

String _requireValidIpv4(String? raw, String flagName) {
  final ip = raw?.trim() ?? '';
  if (ip.isEmpty || !SnmpParsers.isValidIpv4(ip)) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_IP',
      message: '--$flagName must be a valid IPv4 address (got "$raw").',
    );
  }
  return ip;
}

/// Converts a [MonitoredSwitch] into a JSON-safe CLI map.
Map<String, dynamic> monitoredSwitchToCliJson(MonitoredSwitch sw) {
  return {
    'ipAddress': sw.ipAddress,
    'friendlyName': sw.friendlyName,
    'snmpPort': sw.snmpPort,
    if (sw.sysName != null) 'sysName': sw.sysName,
    if (sw.sysDescr != null) 'sysDescr': sw.sysDescr,
    'vendorModel': sw.vendorModel,
    'isOnline': sw.isOnline,
    if (sw.lastError != null) 'lastError': sw.lastError,
    'uptimeTicks': sw.uptimeTicks,
    'formattedUptime': sw.formattedUptime,
    if (sw.temperatureC != null) 'temperatureC': sw.temperatureC,
    'poeBudgetWatts': sw.poeBudgetWatts,
    'poeConsumedWatts': sw.poeConsumedWatts,
    'poeUtilizationPercent': sw.poeUtilizationPercent,
    'isStpRoot': sw.isStpRoot,
    if (sw.stpPriority != null) 'stpPriority': sw.stpPriority,
    if (sw.stpBridgeMac != null) 'stpBridgeMac': sw.stpBridgeMac,
    'stpTopologyChanges': sw.stpTopologyChanges,
    'igmpSnoopingEnabled': sw.igmpSnoopingEnabled,
    'isIgmpQuerier': sw.isIgmpQuerier,
    'igmpVlans': sw.igmpVlans
        .map(
          (v) => {
            'vlanId': v.vlanId,
            'snoopingEnabled': v.snoopingEnabled,
            'activeQuerierIp': v.activeQuerierIp,
            'isLocalSwitchQuerier': v.isLocalSwitchQuerier,
          },
        )
        .toList(growable: false),
    'activePorts': sw.activePortsCount,
    'totalPorts': sw.ports.length,
    if (sw.lastPolledAt != null)
      'lastPolledAt': sw.lastPolledAt!.toUtc().toIso8601String(),
    if (sw.pollLatencyMs != null) 'pollLatencyMs': sw.pollLatencyMs,
    'ports': sw.ports
        .map(
          (p) => {
            'portNumber': p.portNumber,
            'ifIndex': p.ifIndex,
            'portName': p.portName,
            if (p.portAlias != null) 'portAlias': p.portAlias,
            'isSfp': p.isSfp,
            'isAdminUp': p.isAdminUp,
            'isOperUp': p.isOperUp,
            'speedMbps': p.speedMbps,
            'duplex': p.duplex.label,
            'nativeVlan': p.nativeVlan,
            'taggedVlans': p.taggedVlans.toList()..sort(),
            'rxMbps': p.rxMbps,
            'txMbps': p.txMbps,
            'inErrors': p.inErrors,
            'outErrors': p.outErrors,
            'poeState': p.poeState.label,
            if (p.poeWatts != null) 'poeWatts': p.poeWatts,
            if (p.opticalRxDbm != null) 'opticalRxDbm': p.opticalRxDbm,
            if (p.opticalTxDbm != null) 'opticalTxDbm': p.opticalTxDbm,
            if (p.lldpNeighborName != null)
              'lldpNeighborName': p.lldpNeighborName,
            if (p.lldpNeighborPort != null)
              'lldpNeighborPort': p.lldpNeighborPort,
            'connectedDevices': p.connectedDevices
                .map(
                  (d) => {
                    'macAddress': d.macAddress,
                    'displayName': d.displayName,
                    'vendor': d.vendor,
                    if (d.ipAddress != null) 'ipAddress': d.ipAddress,
                    if (d.vlanId != null) 'vlanId': d.vlanId,
                    if (d.deviceType != null) 'deviceType': d.deviceType,
                  },
                )
                .toList(growable: false),
          },
        )
        .toList(growable: false),
  };
}

/// Converts a correlated [SyslogEvent] into a JSON-safe CLI map.
Map<String, dynamic> syslogEventToCliJson(SyslogEvent e) {
  return {
    'id': e.id,
    'receivedAt': e.receivedAt.toUtc().toIso8601String(),
    'sourceIp': e.sourceIp,
    'severity': e.severity.label,
    'category': e.category.name,
    if (e.hostname != null) 'hostname': e.hostname,
    if (e.appName != null) 'appName': e.appName,
    if (e.matchedSwitchIp != null) 'matchedSwitchIp': e.matchedSwitchIp,
    if (e.matchedSwitchName != null) 'matchedSwitchName': e.matchedSwitchName,
    if (e.normalizedPortNumber != null)
      'normalizedPortNumber': e.normalizedPortNumber,
    if (e.normalizedPortName != null)
      'normalizedPortName': e.normalizedPortName,
    if (e.connectedDeviceName != null)
      'connectedDeviceName': e.connectedDeviceName,
    'isDeviceLog': e.isDeviceLog,
    'message': e.message,
    if (e.plainEnglishSummary != null)
      'plainEnglishSummary': e.plainEnglishSummary,
  };
}

/// Loads a rig JSON file using pure-Dart [RigPersistenceService] (supporting
/// both `show_scout_rig.json` format and simple `{targets: [...]}` JSON).
Future<SavedRigState> _loadRigFile({
  required String rigPath,
  required String community,
}) async {
  final file = File(rigPath);
  if (!await file.exists()) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'RIG_FILE_NOT_FOUND',
      message: 'Rig file not found: "$rigPath".',
    );
  }

  final persistence = RigPersistenceService(
    customFilePath: rigPath,
    credentialStore: StaticCommunityCredentialStore(community),
  );
  final saved = await persistence.loadRig();
  if (saved == null || saved.targets.isEmpty) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_RIG_FILE',
      message: 'Rig file "$rigPath" contains no valid switch targets.',
    );
  }
  return saved;
}

/// Opens a fresh [SharedDeviceDatabase] routed through [SuitePaths], runs [fn],
/// and ALWAYS closes it in `finally` so the 1s watcher timer never hangs CLI exit.
Future<T> _withDeviceDb<T>(
  Future<T> Function(SharedDeviceDatabase db) fn,
) async {
  final db = SharedDeviceDatabase(
    customPath: SuitePaths.sharedDevicesDbPath(),
  );
  try {
    await db.init();
  } catch (_) {
    // Standalone resilient: proceed even if DB cannot be opened.
  }
  try {
    return await fn(db);
  } finally {
    try {
      db.close();
    } catch (_) {}
  }
}

/// Queries `SCOUT_DATA_DIR/shared_logs.db` for events within [windowSec] and
/// correlates them against [switches], always disposing the DB in `finally`.
Future<({List<SyslogEvent> events, List<TriageAlert> alerts})>
_correlateSharedSyslog({
  required List<MonitoredSwitch> switches,
  required String switchIp,
  required int windowSec,
}) async {
  final logDb = SharedLogDatabase(
    customPath: SuitePaths.sharedLogsDbPath(),
  );
  try {
    await logDb.init();
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final startMs = nowMs - (windowSec * 1000);
    final rows = await logDb.getEventsInRange(
      startMs,
      nowMs + 60000,
      limit: 1000,
    );

    final correlator = SyslogPortCorrelator();
    final correlatedEvents = <SyslogEvent>[];
    final alerts = <TriageAlert>[];

    // Process oldest -> newest so flap detection sees chronological order
    for (final row in rows.reversed) {
      final ev = SharedSyslogTailService.fromSharedEvent(row);
      final res = correlator.correlate(ev, switches);
      final matchesTarget = res.event.matchedSwitchIp == switchIp ||
          res.event.sourceIp == switchIp;
      if (matchesTarget) {
        correlatedEvents.add(res.event);
        if (res.alert != null) {
          alerts.add(res.alert!);
        }
      }
    }

    return (events: correlatedEvents, alerts: alerts);
  } finally {
    try {
      logDb.dispose();
    } catch (_) {}
  }
}

// =============================================================================
// poll
// =============================================================================

class _PollCommand extends SuiteCliCommand {
  _PollCommand() {
    argParser
      ..addOption(
        'switch',
        mandatory: true,
        valueHelp: 'ip',
        help: 'Target switch management IPv4 address.',
      )
      ..addOption(
        'port',
        defaultsTo: '${AppConstants.defaultSnmpPort}',
        valueHelp: 'port',
        help: 'SNMPv2c UDP port (default 161; use 1161 for unprivileged E2E).',
      )
      ..addOption(
        'community',
        defaultsTo: AppConstants.defaultCommunity,
        valueHelp: 'string',
        help: 'SNMPv2c read-only community string.',
      )
      ..addOption(
        'community-env',
        valueHelp: 'VAR',
        help: 'Read SNMPv2c community string from environment variable VAR.',
      )
      ..addOption(
        'vendor',
        allowed: const ['auto', 'cisco', 'netgear', 'luminex'],
        defaultsTo: 'auto',
        help: 'Optional vendor profile hint (auto, cisco, netgear, luminex).',
      );
  }

  @override
  String get name => 'poll';

  @override
  String get description =>
      'Poll a single switch via SNMPv2c and evaluate Plain-English triage alerts.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as ShowScoutCliRunner;
    final res = argResults!;
    final ip = _requireValidIpv4(res.option('switch'), 'switch');
    final port = _parseIntArg(
      res.option('port'),
      'port',
      defaultValue: AppConstants.defaultSnmpPort,
      min: 1,
      max: 65535,
    );
    final community = _resolveCommunity(
      communityOption: res.option('community'),
      communityEnvOption: res.option('community-env'),
      env: cli.environment,
    );
    final vendorHint = res.option('vendor') ?? 'auto';

    return _withDeviceDb((db) async {
      final repo = MonitorRepository(snmpPoller: cli.snmpPoller, database: db);
      try {
        final target = SwitchTargetConfig(
          ipAddress: ip,
          community: community,
          snmpPort: port,
        );
        final sw = await repo.pollSwitch(target);
        final alerts = repo.evaluateSwitchAlerts(sw);

        return emitSuccess(
          {
            'vendorProfile': vendorHint,
            'switch': monitoredSwitchToCliJson(sw),
            'alertCount': alerts.length,
            'alerts': alerts.map((a) => a.toJson()).toList(growable: false),
          },
          tableRenderer: (_) {
            final buf = StringBuffer();
            buf.writeln(
              '${sw.friendlyName} (${sw.ipAddress}:$port) — '
              '${sw.isOnline ? 'ONLINE' : 'OFFLINE'} | ${sw.vendorModel} | '
              'Ports: ${sw.activePortsCount}/${sw.ports.length} up | '
              'PoE: ${sw.poeConsumedWatts}W/${sw.poeBudgetWatts}W | '
              'Alerts: ${alerts.length}',
            );
            for (final a in alerts) {
              buf.writeln('  [${a.severity.label}] ${a.headline}');
            }
            return buf.toString().trimRight();
          },
        );
      } finally {
        repo.dispose();
      }
    });
  }
}

// =============================================================================
// poll-rig
// =============================================================================

class _PollRigCommand extends SuiteCliCommand {
  _PollRigCommand() {
    argParser
      ..addOption(
        'rig',
        mandatory: true,
        valueHelp: 'file.json',
        help: 'Path to a Show Scout rig JSON file.',
      )
      ..addOption(
        'community',
        defaultsTo: AppConstants.defaultCommunity,
        valueHelp: 'string',
        help: 'Fallback SNMPv2c community string.',
      )
      ..addOption(
        'community-env',
        valueHelp: 'VAR',
        help: 'Read SNMPv2c community string from environment variable VAR.',
      );
  }

  @override
  String get name => 'poll-rig';

  @override
  String get description =>
      'Poll every switch in a rig JSON file and report health and triage alerts.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as ShowScoutCliRunner;
    final res = argResults!;
    final rigPath = res.option('rig')!.trim();
    final community = _resolveCommunity(
      communityOption: res.option('community'),
      communityEnvOption: res.option('community-env'),
      env: cli.environment,
    );
    final savedRig = await _loadRigFile(rigPath: rigPath, community: community);

    return _withDeviceDb((db) async {
      final repo = MonitorRepository(snmpPoller: cli.snmpPoller, database: db);
      try {
        final switches = await Future.wait(
          savedRig.targets.map((t) => repo.pollSwitch(t)),
        );
        final alerts = <TriageAlert>[];
        for (final sw in switches) {
          alerts.addAll(repo.evaluateSwitchAlerts(sw));
        }
        final onlineCount = switches.where((s) => s.isOnline).length;

        return emitSuccess(
          {
            'rigFile': rigPath,
            'switchCount': switches.length,
            'onlineCount': onlineCount,
            'alertCount': alerts.length,
            'switches':
                switches.map(monitoredSwitchToCliJson).toList(growable: false),
            'alerts': alerts.map((a) => a.toJson()).toList(growable: false),
          },
          tableRenderer: (_) {
            final buf = StringBuffer();
            buf.writeln(
              'Rig Poll: $onlineCount/${switches.length} online | ${alerts.length} alerts',
            );
            for (final sw in switches) {
              buf.writeln(
                '  ${sw.friendlyName.padRight(24)} ${sw.ipAddress.padRight(16)} '
                '${(sw.isOnline ? 'ONLINE' : 'OFFLINE').padRight(8)} '
                '${sw.activePortsCount}/${sw.ports.length} ports',
              );
            }
            return buf.toString().trimRight();
          },
        );
      } finally {
        repo.dispose();
      }
    });
  }
}

// =============================================================================
// lock-baseline
// =============================================================================

class _LockBaselineCommand extends SuiteCliCommand {
  _LockBaselineCommand() {
    argParser
      ..addOption(
        'switch',
        mandatory: true,
        valueHelp: 'ip',
        help: 'Target switch management IPv4 address.',
      )
      ..addOption(
        'out',
        mandatory: true,
        valueHelp: 'baseline.json',
        help: 'Output path for the locked ShowBaseline JSON file.',
      )
      ..addOption(
        'port',
        defaultsTo: '${AppConstants.defaultSnmpPort}',
        valueHelp: 'port',
        help: 'SNMPv2c UDP port (default 161).',
      )
      ..addOption(
        'community',
        defaultsTo: AppConstants.defaultCommunity,
        valueHelp: 'string',
        help: 'SNMPv2c read-only community string.',
      )
      ..addOption(
        'community-env',
        valueHelp: 'VAR',
        help: 'Read SNMPv2c community string from environment variable VAR.',
      );
  }

  @override
  String get name => 'lock-baseline';

  @override
  String get description =>
      'Poll a switch and save a locked ShowBaseline JSON snapshot for drift diffing.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as ShowScoutCliRunner;
    final res = argResults!;
    final ip = _requireValidIpv4(res.option('switch'), 'switch');
    final outPath = res.option('out')!.trim();
    final port = _parseIntArg(
      res.option('port'),
      'port',
      defaultValue: AppConstants.defaultSnmpPort,
      min: 1,
      max: 65535,
    );
    final community = _resolveCommunity(
      communityOption: res.option('community'),
      communityEnvOption: res.option('community-env'),
      env: cli.environment,
    );

    return _withDeviceDb((db) async {
      final repo = MonitorRepository(snmpPoller: cli.snmpPoller, database: db);
      try {
        final sw = await repo.pollSwitch(
          SwitchTargetConfig(
            ipAddress: ip,
            community: community,
            snmpPort: port,
          ),
        );
        if (!sw.isOnline) {
          return emitFailure(
            exitCode: SuiteExitCode.runtimeError,
            code: 'SWITCH_OFFLINE',
            message:
                'Cannot lock baseline: switch $ip:$port did not respond (${sw.lastError ?? 'timeout'}).',
          );
        }

        final baseline = ShowBaseline.capture([sw]);
        final jsonStr = const BaselineService().toJsonString(baseline);
        final outFile = File(outPath);
        if (!outFile.parent.existsSync()) {
          outFile.parent.createSync(recursive: true);
        }
        await outFile.writeAsString(jsonStr, flush: true);

        return emitSuccess({
          'baselineFile': outPath,
          'lockedAt': baseline.lockedAt.toUtc().toIso8601String(),
          'switchCount': baseline.switches.length,
          'portCount': sw.ports.length,
          'baseline': baseline.toJson(),
        });
      } finally {
        repo.dispose();
      }
    });
  }
}

// =============================================================================
// diff
// =============================================================================

class _DiffCommand extends SuiteCliCommand {
  _DiffCommand() {
    argParser
      ..addOption(
        'switch',
        mandatory: true,
        valueHelp: 'ip',
        help: 'Target switch management IPv4 address.',
      )
      ..addOption(
        'baseline',
        mandatory: true,
        valueHelp: 'baseline.json',
        help: 'Path to a locked ShowBaseline JSON file.',
      )
      ..addOption(
        'port',
        defaultsTo: '${AppConstants.defaultSnmpPort}',
        valueHelp: 'port',
        help: 'SNMPv2c UDP port (default 161).',
      )
      ..addOption(
        'community',
        defaultsTo: AppConstants.defaultCommunity,
        valueHelp: 'string',
        help: 'SNMPv2c read-only community string.',
      )
      ..addOption(
        'community-env',
        valueHelp: 'VAR',
        help: 'Read SNMPv2c community string from environment variable VAR.',
      )
      ..addFlag(
        'correlate-syslog',
        negatable: false,
        help:
            'Also correlate recent events from SCOUT_DATA_DIR/shared_logs.db.',
      )
      ..addOption(
        'window-sec',
        defaultsTo: '300',
        valueHelp: 'seconds',
        help: 'Lookback window in seconds when --correlate-syslog is enabled.',
      );
  }

  @override
  String get name => 'diff';

  @override
  String get description =>
      'Poll a switch, compare against a locked baseline, and optionally correlate syslog.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as ShowScoutCliRunner;
    final res = argResults!;
    final ip = _requireValidIpv4(res.option('switch'), 'switch');
    final baselinePath = res.option('baseline')!.trim();
    final port = _parseIntArg(
      res.option('port'),
      'port',
      defaultValue: AppConstants.defaultSnmpPort,
      min: 1,
      max: 65535,
    );
    final community = _resolveCommunity(
      communityOption: res.option('community'),
      communityEnvOption: res.option('community-env'),
      env: cli.environment,
    );
    final correlateSyslog = res.flag('correlate-syslog');
    final windowSec = _parseIntArg(
      res.option('window-sec'),
      'window-sec',
      defaultValue: 300,
      min: 1,
      max: 86400,
    );

    final baselineFile = File(baselinePath);
    if (!await baselineFile.exists()) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'BASELINE_NOT_FOUND',
        message: 'Baseline file not found: "$baselinePath".',
      );
    }
    final baseline = const BaselineService().fromJsonString(
      await baselineFile.readAsString(),
    );
    if (baseline == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_BASELINE',
        message: 'Failed to parse baseline JSON from "$baselinePath".',
      );
    }

    return _withDeviceDb((db) async {
      final repo = MonitorRepository(snmpPoller: cli.snmpPoller, database: db);
      try {
        final sw = await repo.pollSwitch(
          SwitchTargetConfig(
            ipAddress: ip,
            community: community,
            snmpPort: port,
          ),
        );
        final drifts = const BaselineService().diff(baseline, [sw]);
        final snmpAlerts = repo.evaluateSwitchAlerts(sw);

        List<SyslogEvent> syslogEvents = const [];
        List<TriageAlert> syslogAlerts = const [];
        if (correlateSyslog) {
          final corr = await _correlateSharedSyslog(
            switches: [sw],
            switchIp: ip,
            windowSec: windowSec,
          );
          syslogEvents = corr.events;
          syslogAlerts = corr.alerts;
        }

        final allAlerts = <TriageAlert>[
          ...snmpAlerts,
          ...drifts.map((d) => d.alert),
          ...syslogAlerts,
        ];

        return emitSuccess(
          {
            'switch': monitoredSwitchToCliJson(sw),
            'driftCount': drifts.length,
            'drifts': drifts
                .map(
                  (d) => {
                    'kind': d.kind.name,
                    'switchIp': d.switchIp,
                    'switchName': d.switchName,
                    if (d.portNumber != null) 'portNumber': d.portNumber,
                    if (d.portName != null) 'portName': d.portName,
                    'expected': d.expectedValue,
                    'actual': d.currentValue,
                    'summary': d.summary,
                    'alert': d.alert.toJson(),
                  },
                )
                .toList(growable: false),
            'alertCount': allAlerts.length,
            'alerts': allAlerts.map((a) => a.toJson()).toList(growable: false),
            if (correlateSyslog) ...{
              'syslogWindowSec': windowSec,
              'syslogEventCount': syslogEvents.length,
              'syslogEvents': syslogEvents
                  .map(syslogEventToCliJson)
                  .toList(growable: false),
            },
          },
          tableRenderer: (_) {
            final buf = StringBuffer();
            buf.writeln(
              'Baseline Diff for ${sw.friendlyName} ($ip:$port): '
              '${drifts.length} drift(s), ${allAlerts.length} alert(s)',
            );
            for (final d in drifts) {
              buf.writeln(
                '  [${d.kind.name}] ${d.portName ?? d.switchName}: '
                'expected "${d.expectedValue}" -> actual "${d.currentValue}"',
              );
            }
            return buf.toString().trimRight();
          },
        );
      } finally {
        repo.dispose();
      }
    });
  }
}

// =============================================================================
// correlate-syslog
// =============================================================================

class _CorrelateSyslogCommand extends SuiteCliCommand {
  _CorrelateSyslogCommand() {
    argParser
      ..addOption(
        'switch-ip',
        mandatory: true,
        valueHelp: 'ip',
        help: 'Switch management IPv4 address to correlate syslog events for.',
      )
      ..addOption(
        'window-sec',
        defaultsTo: '300',
        valueHelp: 'seconds',
        help: 'Lookback window in seconds (default 300).',
      );
  }

  @override
  String get name => 'correlate-syslog';

  @override
  String get description =>
      'Correlate recent events from shared_logs.db for a switch IP into port triage alerts.';

  @override
  Future<int> run() async {
    final res = argResults!;
    final switchIp = _requireValidIpv4(res.option('switch-ip'), 'switch-ip');
    final windowSec = _parseIntArg(
      res.option('window-sec'),
      'window-sec',
      defaultValue: 300,
      min: 1,
      max: 86400,
    );

    final stubSwitch = MonitoredSwitch(
      ipAddress: switchIp,
      friendlyName: switchIp,
      isOnline: true,
    );
    final corr = await _correlateSharedSyslog(
      switches: [stubSwitch],
      switchIp: switchIp,
      windowSec: windowSec,
    );

    return emitSuccess({
      'switchIp': switchIp,
      'windowSec': windowSec,
      'eventCount': corr.events.length,
      'alertCount': corr.alerts.length,
      'events': corr.events.map(syslogEventToCliJson).toList(growable: false),
      'alerts': corr.alerts.map((a) => a.toJson()).toList(growable: false),
    });
  }
}

// =============================================================================
// report
// =============================================================================

class _ReportCommand extends SuiteCliCommand {
  _ReportCommand() {
    argParser
      ..addOption(
        'rig',
        mandatory: true,
        valueHelp: 'file.json',
        help: 'Path to a Show Scout rig JSON file.',
      )
      ..addOption(
        'out',
        mandatory: true,
        valueHelp: 'report.md',
        help: 'Output report path (.md, .json, or .csv).',
      )
      ..addOption(
        'community',
        defaultsTo: AppConstants.defaultCommunity,
        valueHelp: 'string',
        help: 'Fallback SNMPv2c community string.',
      )
      ..addOption(
        'community-env',
        valueHelp: 'VAR',
        help: 'Read SNMPv2c community string from environment variable VAR.',
      );
  }

  @override
  String get name => 'report';

  @override
  String get description =>
      'Poll a rig and write a Markdown, JSON, or CSV health report.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as ShowScoutCliRunner;
    final res = argResults!;
    final rigPath = res.option('rig')!.trim();
    final outPath = res.option('out')!.trim();
    final community = _resolveCommunity(
      communityOption: res.option('community'),
      communityEnvOption: res.option('community-env'),
      env: cli.environment,
    );
    final savedRig = await _loadRigFile(rigPath: rigPath, community: community);

    return _withDeviceDb((db) async {
      final repo = MonitorRepository(snmpPoller: cli.snmpPoller, database: db);
      try {
        final switches = await Future.wait(
          savedRig.targets.map((t) => repo.pollSwitch(t)),
        );
        final alerts = <TriageAlert>[];
        for (final sw in switches) {
          alerts.addAll(repo.evaluateSwitchAlerts(sw));
        }

        final ext = p.extension(outPath).toLowerCase();
        final String content;
        final String reportFormat;
        if (ext == '.json') {
          content = ReportExportService.toJsonString(
            switches: switches,
            alerts: alerts,
          );
          reportFormat = 'json';
        } else if (ext == '.csv') {
          content = ReportExportService.toCsv(switches: switches);
          reportFormat = 'csv';
        } else {
          content = ReportExportService.toMarkdown(
            switches: switches,
            alerts: alerts,
          );
          reportFormat = 'markdown';
        }

        final outFile = File(outPath);
        if (!outFile.parent.existsSync()) {
          outFile.parent.createSync(recursive: true);
        }
        await outFile.writeAsString(content, flush: true);

        return emitSuccess({
          'outputFile': outPath,
          'reportFormat': reportFormat,
          'switchCount': switches.length,
          'alertCount': alerts.length,
        });
      } finally {
        repo.dispose();
      }
    });
  }
}

// =============================================================================
// serve (Headless Daemon + SuiteControlServer on port 44105)
// =============================================================================

class _ServeCommand extends SuiteCliCommand {
  _ServeCommand(this._shutdownHook) {
    argParser
      ..addOption(
        'rig',
        valueHelp: 'file.json',
        help: 'Path to a Show Scout rig JSON file.',
      )
      ..addOption(
        'poll-interval',
        defaultsTo: '15',
        valueHelp: 'seconds',
        help: 'SNMP polling interval in seconds (default 15).',
      )
      ..addOption(
        'community',
        defaultsTo: AppConstants.defaultCommunity,
        valueHelp: 'string',
        help: 'Fallback SNMPv2c community string.',
      )
      ..addOption(
        'community-env',
        valueHelp: 'VAR',
        help: 'Read SNMPv2c community string from environment variable VAR.',
      );
  }

  final _ShutdownHook _shutdownHook;

  @override
  String get name => 'serve';

  @override
  String get executionMode => 'serve';

  @override
  String get description =>
      'Run headless SNMP + shared_logs.db monitoring daemon with SuiteControlServer on port 44105.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as ShowScoutCliRunner;
    final res = argResults!;
    final rigPath = res.option('rig')?.trim();
    final pollIntervalSec = _parseIntArg(
      res.option('poll-interval'),
      'poll-interval',
      defaultValue: 15,
      min: 1,
      max: 3600,
    );
    final community = _resolveCommunity(
      communityOption: res.option('community'),
      communityEnvOption: res.option('community-env'),
      env: cli.environment,
    );

    var targets = <SwitchTargetConfig>[];
    ShowBaseline? baseline;
    if (rigPath != null && rigPath.isNotEmpty) {
      final loaded = await _loadRigFile(rigPath: rigPath, community: community);
      targets = loaded.targets;
      baseline = loaded.baseline;
    }

    final deviceDb = SharedDeviceDatabase(
      customPath: SuitePaths.sharedDevicesDbPath(),
    );
    final logDb = SharedLogDatabase(
      customPath: SuitePaths.sharedLogsDbPath(),
    );
    try {
      await deviceDb.init();
    } catch (_) {}
    try {
      await logDb.init();
    } catch (_) {}

    final repo = MonitorRepository(
      snmpPoller: cli.snmpPoller,
      database: deviceDb,
    );
    final alertManager = AlertLifecycleManager();
    final correlator = SyslogPortCorrelator();
    final tailService = SharedSyslogTailService(logDatabase: logDb);

    var switches = <MonitoredSwitch>[];
    var baselineDrifts = <BaselineDriftItem>[];
    var pollCount = 0;
    DateTime? lastPollAt;

    Future<void> runPollCycle() async {
      if (targets.isEmpty) return;
      final prevByIp = {for (final s in switches) s.ipAddress: s};
      final next = await Future.wait(
        targets.map(
          (t) => repo.pollSwitch(t, previousState: prevByIp[t.ipAddress]),
        ),
      );
      switches = next;
      pollCount++;
      lastPollAt = DateTime.now().toUtc();

      final freshAlerts = <TriageAlert>[];
      for (final sw in switches) {
        freshAlerts.addAll(repo.evaluateSwitchAlerts(sw));
      }
      if (baseline != null) {
        baselineDrifts = const BaselineService().diff(baseline!, switches);
        freshAlerts.addAll(baselineDrifts.map((d) => d.alert));
      } else {
        baselineDrifts = [];
      }
      alertManager.reconcilePollAlerts(freshAlerts);
    }

    final syslogSub = tailService.onEvent.listen((ev) {
      final corr = correlator.correlate(ev, switches);
      if (corr.event.category == SyslogEventCategory.linkUp) {
        alertManager.clearLinkDownForPort(
          switchIp: corr.event.matchedSwitchIp ?? corr.event.sourceIp,
          portNumber: corr.event.normalizedPortNumber,
          now: corr.event.receivedAt,
        );
      }
      if (corr.alert != null) {
        alertManager.upsertSyslogAlert(corr.alert!, now: corr.event.receivedAt);
      }
    });

    if (logDb.isInitialized) {
      await tailService.start();
    }
    await runPollCycle();

    final pollTimer = Timer.periodic(
      Duration(seconds: pollIntervalSec),
      (_) => unawaited(runPollCycle()),
    );

    final shutdownCompleter = Completer<void>();
    void triggerStop() {
      if (!shutdownCompleter.isCompleted) {
        shutdownCompleter.complete();
      }
    }

    final server = SuiteControlServer(
      appId: 'show-scout',
      version: AppConstants.appVersion,
      port: suiteRunner.controlPortOption ?? SuiteControlPorts.showScout,
      host: suiteRunner.controlHost,
      mode: 'serve',
      authToken: suiteRunner.controlToken,
      runtimeRegistry: SuiteRuntimeRegistry(),
      onStatus: () => {
        'monitoring': true,
        'rigFile': rigPath,
        'pollIntervalSeconds': pollIntervalSec,
        'pollCount': pollCount,
        if (lastPollAt != null) 'lastPollAt': lastPollAt!.toIso8601String(),
        'switchCount': switches.length,
        'onlineSwitchCount': switches.where((s) => s.isOnline).length,
        'activeAlertCount': alertManager.activeAlerts.length,
        'resolvedAlertCount': alertManager.resolvedAlerts.length,
        'baselineLocked': baseline != null,
        'baselineDriftCount': baselineDrifts.length,
        'sharedLogDbTailing': tailService.isTailing,
      },
      onCapabilities: () => {
        'appId': 'show-scout',
        'appName': AppConstants.appName,
        'version': AppConstants.appVersion,
        'mode': 'serve',
        'defaultControlPort': SuiteControlPorts.showScout,
        'actions': const [
          'poll',
          'lock-baseline',
          'clear-alerts',
        ],
      },
      onResults: () => {
        'switches':
            switches.map(monitoredSwitchToCliJson).toList(growable: false),
        'alerts': alertManager.activeAlerts
            .map((a) => a.toJson())
            .toList(growable: false),
        'resolvedAlerts': alertManager.resolvedAlerts
            .map((a) => a.toJson())
            .toList(growable: false),
      },
      onAction: (actionName, params) async {
        switch (actionName) {
          case 'poll':
            await runPollCycle();
            return <String, dynamic>{
              'pollCount': pollCount,
              'switchCount': switches.length,
              'activeAlertCount': alertManager.activeAlerts.length,
            };
          case 'lock-baseline':
            baseline = ShowBaseline.capture(switches);
            baselineDrifts = [];
            return <String, dynamic>{
              'baselineLocked': true,
              'lockedAt': baseline!.lockedAt.toUtc().toIso8601String(),
              'switchCount': baseline!.switches.length,
            };
          case 'clear-alerts':
            alertManager.clearAll();
            correlator.resetFlapHistory();
            return <String, dynamic>{'cleared': true};
          default:
            throw ArgumentError('Unknown action: $actionName');
        }
      },
      onShutdown: () async {
        triggerStop();
      },
    );

    _shutdownHook.register(() async => triggerStop());

    try {
      await server.start();
      output.writeVerbose(
        'Show Scout serve daemon listening on '
        'http://${server.host}:${server.port} '
        '(${targets.length} switch target(s), poll every ${pollIntervalSec}s)',
      );
      await shutdownCompleter.future;
      return emitSuccess({
        'stopped': true,
        'pollCount': pollCount,
        'switchCount': switches.length,
      });
    } finally {
      _shutdownHook.register(null);
      pollTimer.cancel();
      await syslogSub.cancel();
      tailService.dispose();
      await server.stop();
      repo.dispose();
      try {
        logDb.dispose();
      } catch (_) {}
      try {
        deviceDb.close();
      } catch (_) {}
    }
  }
}

// =============================================================================
// adapters
// =============================================================================

class _AdaptersCommand extends SuiteCliCommand {
  @override
  String get name => 'adapters';

  @override
  String get description => 'List available local IPv4 network adapters.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as ShowScoutCliRunner;
    final adapters = await cli.adapterService.getAvailableAdapters();
    final rows = adapters
        .map(
          (a) => {
            'name': a.name,
            'ipv4': a.ipAddress,
            'isAll': a.isAllInterfaces,
          },
        )
        .toList(growable: false);

    return emitSuccess(
      {
        'count': rows.length,
        'adapters': rows,
      },
      tableRenderer: (_) {
        final buf = StringBuffer();
        buf.writeln('${'NAME'.padRight(28)} IPV4');
        buf.writeln('-' * 48);
        for (final row in rows) {
          buf.writeln(
            '${(row['name'] as String).padRight(28)} ${row['ipv4']}',
          );
        }
        return buf.toString().trimRight();
      },
    );
  }
}

// =============================================================================
// gui status | results | shutdown
// =============================================================================

class _GuiCommand extends SuiteCliCommand {
  _GuiCommand() {
    addSubcommand(
      _GuiActionSubcommand('status', 'Query GET /status on running instance.'),
    );
    addSubcommand(
      _GuiActionSubcommand(
        'results',
        'Query GET /results on running instance.',
      ),
    );
    addSubcommand(
      _GuiActionSubcommand(
        'shutdown',
        'Send POST /shutdown to running instance.',
      ),
    );
  }

  @override
  String get name => 'gui';

  @override
  String get description =>
      'Inspect or shut down a running Show Scout GUI or serve instance.';
}

class _GuiActionSubcommand extends SuiteCliCommand {
  _GuiActionSubcommand(this.name, this.description);

  @override
  final String name;

  @override
  final String description;

  @override
  String get executionMode => 'connect';

  @override
  Future<int> run() async {
    final client = SuiteControlClient.resolve(
      appIdOrAlias: 'show-scout',
      hostOverride: suiteRunner.controlHost,
      portOverride: suiteRunner.controlPortOption,
      tokenOverride: suiteRunner.controlToken,
      timeout: suiteRunner.timeoutDuration ?? const Duration(seconds: 5),
    );

    final SuiteCliEnvelope response;
    switch (name) {
      case 'status':
        response = await client.getStatus();
      case 'results':
        response = await client.getResults();
      case 'shutdown':
        response = await client.shutdown();
      default:
        return emitFailure(
          exitCode: SuiteExitCode.usageError,
          code: 'UNKNOWN_SUBCOMMAND',
          message: 'Unknown gui subcommand: $name',
        );
    }

    if (!response.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: response.error?.code ?? 'CONTROL_ERROR',
        message: response.error?.message ?? 'Control server returned error.',
        data: response.data,
      );
    }

    return emitSuccess(response.data);
  }
}
