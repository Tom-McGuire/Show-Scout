import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';

import 'core/constants.dart';
import 'core/theme/app_theme.dart';
import 'domain/models/launch_adapter_config.dart';
import 'ui/view_models/monitor_view_model.dart';
import 'ui/views/monitor_main_screen.dart';

Future<void> main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  final launchAdapterConfig = LaunchAdapterConfig.fromArgs(args);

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

  runApp(ShowScoutApp(launchAdapterConfig: launchAdapterConfig));
}

class ShowScoutApp extends StatefulWidget {
  const ShowScoutApp({
    super.key,
    this.launchAdapterConfig,
    this.viewModel,
    this.database,
  });

  final LaunchAdapterConfig? launchAdapterConfig;
  final MonitorViewModel? viewModel;
  final SharedDeviceDatabase? database;

  @override
  State<ShowScoutApp> createState() => _ShowScoutAppState();
}

class _ShowScoutAppState extends State<ShowScoutApp> {
  late ThemeMode _themeMode;
  StreamSubscription<void>? _dbSubscription;
  Timer? _pollTimer;

  SharedDeviceDatabase get _db =>
      widget.database ?? SharedDeviceDatabase.instance;

  ThemeMode get _currentThemeMode =>
      AppTheme.isDark ? ThemeMode.dark : ThemeMode.light;

  @override
  void initState() {
    super.initState();
    _themeMode = _currentThemeMode;
    _syncTheme();
    _dbSubscription = _db.onDatabaseChanged.listen((_) => _syncTheme());
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _pollTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _syncTheme(),
      );
    }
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
    _dbSubscription?.cancel();
    _pollTimer?.cancel();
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

    if (widget.viewModel != null) {
      return ChangeNotifierProvider<MonitorViewModel>.value(
        value: widget.viewModel!,
        child: app,
      );
    }

    return ChangeNotifierProvider<MonitorViewModel>(
      create: (_) => MonitorViewModel(
        initialAdapterConfig: widget.launchAdapterConfig,
        autoLoadSavedRig: true,
      ),
      child: app,
    );
  }
}
