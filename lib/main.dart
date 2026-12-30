import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';

import 'cli/show_scout_cli_runner.dart';
import 'core/constants.dart';
import 'core/theme/app_theme.dart';
import 'domain/models/launch_adapter_config.dart';
import 'ui/view_models/monitor_view_model.dart';
import 'ui/views/monitor_main_screen.dart';

String? _readArgValue(List<String> args, String flag) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == flag && i + 1 < args.length) {
      return args[i + 1].trim();
    }
    if (arg.startsWith('$flag=')) {
      return arg.substring(flag.length + 1).trim();
    }
  }
  return null;
}

Future<void> main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();

  final dataDir = _readArgValue(args, '--data-dir');
  if (dataDir != null && dataDir.isNotEmpty) {
    SuitePaths.setDataDirOverride(dataDir);
  }

  final launchAdapterConfig = LaunchAdapterConfig.fromArgs(args);
  final controlPortStr = _readArgValue(args, '--control-port');
  final controlPort =
      controlPortStr != null ? int.tryParse(controlPortStr) : null;
  final controlHost = _readArgValue(args, '--control-host') ?? '127.0.0.1';
  final controlToken =
      _readArgValue(args, '--control-token') ??
      Platform.environment['SCOUT_CONTROL_TOKEN'];

  // Safely initialize shared device & log databases (standalone resilient).
  try {
    await SharedDeviceDatabase.instance.init();
    final mode = await SharedDeviceDatabase.instance.getThemeMode();
    AppTheme.applyThemeMode(mode);
  } catch (e) {
    debugPrint('Shared device database fallback: $e');
  }

  try {
    await SharedLogDatabase.instance.init();
  } catch (e) {
    debugPrint('Shared log database fallback: $e');
  }

  runApp(
    ShowScoutApp(
      launchAdapterConfig: launchAdapterConfig,
      controlPort: controlPort,
      controlHost: controlHost,
      controlToken: controlToken,
    ),
  );
}

class ShowScoutApp extends StatefulWidget {
  const ShowScoutApp({
    super.key,
    this.launchAdapterConfig,
    this.viewModel,
    this.database,
    this.controlPort,
    this.controlHost = '127.0.0.1',
    this.controlToken,
  });

  final LaunchAdapterConfig? launchAdapterConfig;
  final MonitorViewModel? viewModel;
  final SharedDeviceDatabase? database;
  final int? controlPort;
  final String controlHost;
  final String? controlToken;

  @override
  State<ShowScoutApp> createState() => _ShowScoutAppState();
}

class _ShowScoutAppState extends State<ShowScoutApp>
    with WidgetsBindingObserver {
  late ThemeMode _themeMode;
  late final MonitorViewModel _viewModel;
  late final bool _ownsViewModel;
  StreamSubscription<void>? _dbSubscription;
  Timer? _pollTimer;
  SuiteControlServer? _controlServer;

  SharedDeviceDatabase get _db =>
      widget.database ?? SharedDeviceDatabase.instance;

  ThemeMode get _currentThemeMode =>
      AppTheme.isDark ? ThemeMode.dark : ThemeMode.light;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsViewModel = widget.viewModel == null;
    _viewModel = widget.viewModel ??
        MonitorViewModel(
          initialAdapterConfig: widget.launchAdapterConfig,
          autoLoadSavedRig: true,
        );
    _themeMode = _currentThemeMode;
    _syncTheme();
    _dbSubscription = _db.onDatabaseChanged.listen((_) => _syncTheme());
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _pollTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _syncTheme(),
      );
      unawaited(_startControlServer());
    }
  }

  Future<void> _startControlServer() async {
    final server = SuiteControlServer(
      appId: 'show-scout',
      version: AppConstants.appVersion,
      port: widget.controlPort ?? SuiteControlPorts.showScout,
      host: widget.controlHost,
      mode: 'gui',
      authToken: widget.controlToken,
      runtimeRegistry: SuiteRuntimeRegistry(),
      onStatus: () => {
        'monitoring': _viewModel.isMonitoring,
        'demoMode': _viewModel.isDemoMode,
        'pollIntervalSeconds': _viewModel.pollIntervalSeconds,
        'syslogListening': _viewModel.isSyslogListening,
        'sharedLogDbTailing': _viewModel.isSharedLogDbTailing,
        'switchCount': _viewModel.switches.length,
        'onlineSwitchCount': _viewModel.onlineSwitchCount,
        'criticalAlertCount': _viewModel.criticalAlertCount,
        'warningAlertCount': _viewModel.warningAlertCount,
        'baselineLocked': _viewModel.isBaselineLocked,
        'baselineDriftCount': _viewModel.baselineDriftCount,
        'activeAdapter': _viewModel.selectedAdapter.ipAddress,
      },
      onCapabilities: () => {
        'appId': 'show-scout',
        'appName': AppConstants.appName,
        'version': AppConstants.appVersion,
        'mode': 'gui',
        'defaultControlPort': SuiteControlPorts.showScout,
        'actions': const [
          'start',
          'stop',
          'poll',
          'demo',
          'lock-baseline',
          'clear-alerts',
        ],
      },
      onResults: () => {
        'switches': _viewModel.switches
            .map(monitoredSwitchToCliJson)
            .toList(growable: false),
        'alerts': _viewModel.alerts
            .map((a) => a.toJson())
            .toList(growable: false),
        'resolvedAlerts': _viewModel.resolvedAlerts
            .map((a) => a.toJson())
            .toList(growable: false),
      },
      onAction: (actionName, params) async {
        switch (actionName) {
          case 'start':
            await _viewModel.startMonitoring();
            return {'monitoring': _viewModel.isMonitoring};
          case 'stop':
            _viewModel.stopMonitoring();
            return {'monitoring': false};
          case 'poll':
            await _viewModel.pollAllSwitches();
            return {
              'switchCount': _viewModel.switches.length,
              'onlineSwitchCount': _viewModel.onlineSwitchCount,
            };
          case 'demo':
            _viewModel.enterDemoMode();
            return {
              'demoMode': _viewModel.isDemoMode,
              'switchCount': _viewModel.switches.length,
            };
          case 'lock-baseline':
            if (!_viewModel.isBaselineLocked) {
              _viewModel.toggleBaselineLock();
            }
            return {'baselineLocked': _viewModel.isBaselineLocked};
          case 'clear-alerts':
            _viewModel.clearAlerts();
            return {'cleared': true};
          default:
            throw ArgumentError('Unknown action: $actionName');
        }
      },
      onShutdown: () async {
        await _teardownRuntime();
        exit(0);
      },
    );

    try {
      await server.start();
      _controlServer = server;
    } catch (e) {
      debugPrint('SuiteControlServer startup warning: $e');
    }
  }

  Future<void> _teardownRuntime() async {
    try {
      await _controlServer?.stop();
      _controlServer = null;
    } catch (_) {}
    try {
      _viewModel.stopMonitoring();
    } catch (_) {}
    try {
      if (SharedLogDatabase.instance.isInitialized) {
        SharedLogDatabase.instance.dispose();
      }
    } catch (_) {}
    try {
      if (SharedDeviceDatabase.instance.isInitialized) {
        SharedDeviceDatabase.instance.close();
      }
    } catch (_) {}
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _teardownRuntime();
    return AppExitResponse.exit;
  }

  Future<void> _syncTheme() async {
    try {
      final modeStr = await _db.getThemeMode();
      AppTheme.applyThemeMode(modeStr);
      final nextMode = _currentThemeMode;
      if (mounted && _themeMode != nextMode) {
        setState(() {
          _themeMode = nextMode;
        });
      }
    } catch (_) {
      // Ignore if shared database is unavailable during startup.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dbSubscription?.cancel();
    _pollTimer?.cancel();
    unawaited(_controlServer?.stop());
    if (_ownsViewModel) {
      _viewModel.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      home: KeyedSubtree(
        key: ValueKey(_themeMode),
        child: const MonitorMainScreen(),
      ),
    );

    return ChangeNotifierProvider<MonitorViewModel>.value(
      value: _viewModel,
      child: app,
    );
  }
}
