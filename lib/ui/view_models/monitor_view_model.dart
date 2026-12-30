import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/constants.dart';
import '../../data/repositories/monitor_repository.dart';
import '../../data/services/alert_lifecycle_manager.dart';
import '../../data/services/baseline_service.dart';
import '../../data/services/demo_rig_generator.dart';
import '../../data/services/net_design_bridge_service.dart';
import '../../data/services/network_adapter_service.dart';
import '../../data/services/os_keychain_secret_vault.dart';
import '../../data/services/report_export_service.dart';
import '../../data/services/rig_persistence_service.dart';
import '../../data/services/snmp/snmp_poller_service.dart';
import '../../data/services/syslog/shared_syslog_tail_service.dart';
import '../../data/services/syslog/syslog_listener_service.dart';
import '../../data/services/syslog/syslog_port_correlator.dart';
import '../../domain/models/connected_port_device.dart';
import '../../domain/models/launch_adapter_config.dart';
import '../../domain/models/monitored_switch.dart';
import '../../domain/models/network_adapter_info.dart';
import '../../domain/models/show_baseline.dart';
import '../../domain/models/switch_port_telemetry.dart';
import '../../domain/models/syslog_event.dart';
import '../../domain/models/triage_alert.dart';

/// Primary workspace view tabs (Tier 3).
enum MonitorViewMode {
  faceplateGrid,
  alertsTimeline,
  connectedDevices,
}

/// Flattened row model for the Connected Devices Table view.
class ConnectedDeviceRow {
  const ConnectedDeviceRow({
    required this.switchIp,
    required this.switchName,
    required this.port,
    required this.device,
  });

  final String switchIp;
  final String switchName;
  final SwitchPortTelemetry port;
  final ConnectedPortDevice device;
}

/// Main MVVM ViewModel managing Show Scout polling, switches, alerts,
/// filtering, Demo Mode, SharedDeviceDatabase sync, and Tier 5 selection.
class MonitorViewModel extends ChangeNotifier {
  MonitorViewModel({
    MonitorRepository? repository,
    NetworkAdapterService? adapterService,
    SyslogListener? syslogListener,
    SharedSyslogTailService? sharedLogTail,
    SyslogPortCorrelator? syslogCorrelator,
    BaselineService? baselineService,
    NetDesignBridgeService? netDesignBridge,
    RigPersistenceService? rigPersistence,
    AlertLifecycleManager? alertLifecycle,
    this.syslogNotifyBatchWindow = const Duration(milliseconds: 150),
    this.initialAdapterConfig,
    bool autoLoadAdapters = true,
    bool autoLoadSavedRig = false,
  }) : _repository = repository ?? MonitorRepository(),
       _adapterService = adapterService ?? const NetworkAdapterService(),
       _syslogListener = syslogListener ?? SyslogListenerService(),
       _sharedLogTail = sharedLogTail ?? SharedSyslogTailService(),
       _syslogCorrelator = syslogCorrelator ?? SyslogPortCorrelator(),
       _baselineService = baselineService ?? const BaselineService(),
       _netDesignBridge = netDesignBridge ?? const NetDesignBridgeService(),
       _rigPersistence =
           rigPersistence ??
           RigPersistenceService(credentialStore: OsKeychainSecretVault()),
       _alertManager = alertLifecycle ?? AlertLifecycleManager() {
    _dbSub = _repository.database.onDatabaseChanged.listen((_) {
      _refreshDeviceNamesFromDb();
    });
    _syslogSub = _syslogListener.onEvent.listen(ingestSyslogEvent);
    _sharedLogSub = _sharedLogTail.onEvent.listen(ingestSyslogEvent);
    if (autoLoadAdapters) {
      unawaited(refreshAdapters());
    }
    if (autoLoadSavedRig) {
      unawaited(loadSavedRig());
    }
  }

  final MonitorRepository _repository;
  final NetworkAdapterService _adapterService;
  final SyslogListener _syslogListener;
  final SharedSyslogTailService _sharedLogTail;
  final SyslogPortCorrelator _syslogCorrelator;
  final BaselineService _baselineService;
  final NetDesignBridgeService _netDesignBridge;
  final RigPersistenceService _rigPersistence;
  final AlertLifecycleManager _alertManager;
  final Duration syslogNotifyBatchWindow;
  final LaunchAdapterConfig? initialAdapterConfig;

  StreamSubscription<void>? _dbSub;
  StreamSubscription<SyslogEvent>? _syslogSub;
  StreamSubscription<SyslogEvent>? _sharedLogSub;
  Timer? _pollTimer;
  Timer? _syslogNotifyTimer;
  bool _disposed = false;

  // --- Polling Concurrency & Stale-Generation Guards ---
  int _pollGeneration = 0;
  final Set<String> _inFlightSwitchIps = {};
  final Map<String, DateTime> _recentSyslogFingerprints = {};

  // --- Adapter & Polling Controls ---
  List<NetworkAdapterInfo> _adapters = const [NetworkAdapterInfo.all];
  NetworkAdapterInfo _selectedAdapter = NetworkAdapterInfo.all;
  int _pollIntervalSeconds = AppConstants.defaultPollIntervalSeconds;
  int _syslogPort = AppConstants.unprivilegedSyslogPort;
  bool _isMonitoring = false;
  bool _isDemoMode = false;
  bool _isDiscovering = false;
  String? _lastError;
  String? _fixCommand;

  // --- Core Telemetry State ---
  final List<SwitchTargetConfig> _targets = [];
  List<MonitoredSwitch> _switches = [];
  final List<SyslogEvent> _syslogEvents = [];
  ShowBaseline? _baseline;
  List<BaselineDriftItem> _baselineDrifts = [];
  bool _showGuidedTour = false;

  // --- Filters & View Mode ---
  MonitorViewMode _viewMode = MonitorViewMode.faceplateGrid;
  bool _onlyIssuesFilter = false;
  String _searchQuery = '';

  // --- Tier 5 Inspector Selection ---
  String? _selectedSwitchIp;
  int? _selectedPortNumber;
  bool _inspectorExpanded = true;

  // --- Getters ---
  MonitorRepository get repository => _repository;
  List<NetworkAdapterInfo> get adapters => List.unmodifiable(_adapters);
  NetworkAdapterInfo get selectedAdapter => _selectedAdapter;
  int get pollIntervalSeconds => _pollIntervalSeconds;
  int get syslogPort => _syslogPort;
  bool get isSyslogListening =>
      _syslogListener.isListening || _sharedLogTail.isTailing;
  bool get isSharedLogDbTailing => _sharedLogTail.isTailing;
  bool get isSharedLogDbReady => _sharedLogTail.isDatabaseReady;
  bool get isMonitoring => _isMonitoring;
  bool get isPollingNow => _inFlightSwitchIps.isNotEmpty;
  bool get isDemoMode => _isDemoMode;
  bool get isDiscovering => _isDiscovering;
  String? get lastError => _lastError;
  String? get fixCommand => _fixCommand;

  List<SwitchTargetConfig> get targets => List.unmodifiable(_targets);
  List<MonitoredSwitch> get switches => List.unmodifiable(_switches);
  List<TriageAlert> get alerts => _alertManager.activeAlerts;
  List<TriageAlert> get resolvedAlerts => _alertManager.resolvedAlerts;
  List<SyslogEvent> get syslogEvents => List.unmodifiable(_syslogEvents);
  ShowBaseline? get baseline => _baseline;
  bool get isBaselineLocked => _baseline != null;
  List<BaselineDriftItem> get baselineDrifts =>
      List.unmodifiable(_baselineDrifts);
  int get baselineDriftCount => _baselineDrifts.length;
  bool get showGuidedTour => _showGuidedTour;

  MonitorViewMode get viewMode => _viewMode;
  bool get onlyIssuesFilter => _onlyIssuesFilter;
  String get searchQuery => _searchQuery;

  bool get inspectorExpanded => _inspectorExpanded;
  String? get selectedSwitchIp => _selectedSwitchIp;
  int? get selectedPortNumber => _selectedPortNumber;

  int get onlineSwitchCount => _switches.where((s) => s.isOnline).length;
  int get criticalAlertCount =>
      alerts.where((a) => a.severity == AlertSeverity.critical).length;
  int get warningAlertCount =>
      alerts.where((a) => a.severity == AlertSeverity.warning).length;

  MonitoredSwitch? get selectedSwitch {
    if (_selectedSwitchIp == null) return null;
    for (final sw in _switches) {
      if (sw.ipAddress == _selectedSwitchIp) return sw;
    }
    return null;
  }

  SwitchPortTelemetry? get selectedPort {
    final sw = selectedSwitch;
    if (sw == null || _selectedPortNumber == null) return null;
    for (final p in sw.ports) {
      if (p.portNumber == _selectedPortNumber) return p;
    }
    return null;
  }

  /// Switches filtered by the Tier 3 search query and "Errors / Warnings Only" chip.
  List<MonitoredSwitch> get filteredSwitches {
    final q = _searchQuery.trim().toLowerCase();
    return _switches.where((sw) {
      if (_onlyIssuesFilter && !sw.hasCriticalIssue && !sw.hasWarningIssue) {
        return false;
      }
      if (q.isEmpty) return true;
      if (sw.friendlyName.toLowerCase().contains(q) ||
          sw.ipAddress.toLowerCase().contains(q) ||
          sw.vendorModel.toLowerCase().contains(q) ||
          (sw.sysName?.toLowerCase().contains(q) ?? false)) {
        return true;
      }
      for (final p in sw.ports) {
        if (p.portName.toLowerCase().contains(q) ||
            (p.portAlias?.toLowerCase().contains(q) ?? false) ||
            'vlan ${p.nativeVlan}'.contains(q) ||
            '${p.nativeVlan}' == q ||
            (p.lldpNeighborName?.toLowerCase().contains(q) ?? false)) {
          return true;
        }
        for (final d in p.connectedDevices) {
          if (d.displayName.toLowerCase().contains(q) ||
              d.macAddress.toLowerCase().contains(q) ||
              d.vendor.toLowerCase().contains(q) ||
              (d.ipAddress?.toLowerCase().contains(q) ?? false)) {
            return true;
          }
        }
      }
      return false;
    }).toList();
  }

  /// Active alerts filtered by search query.
  List<TriageAlert> get filteredAlerts => _filterAlertList(alerts);

  /// Resolved alert history filtered by search query.
  List<TriageAlert> get filteredResolvedAlerts =>
      _filterAlertList(resolvedAlerts);

  List<TriageAlert> _filterAlertList(List<TriageAlert> source) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return List.unmodifiable(source);
    return source.where((a) {
      return a.headline.toLowerCase().contains(q) ||
          a.switchName.toLowerCase().contains(q) ||
          a.switchIp.toLowerCase().contains(q) ||
          a.showImpact.toLowerCase().contains(q) ||
          a.whatToCheck.toLowerCase().contains(q) ||
          (a.portName?.toLowerCase().contains(q) ?? false) ||
          (a.deviceName?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  /// Flattened connected devices across all switches, respecting Tier 3 filters.
  List<ConnectedDeviceRow> get filteredConnectedDevices {
    final q = _searchQuery.trim().toLowerCase();
    final rows = <ConnectedDeviceRow>[];
    for (final sw in _switches) {
      for (final p in sw.ports) {
        if (_onlyIssuesFilter &&
            p.healthState != PortHealthState.warning &&
            p.healthState != PortHealthState.critical) {
          continue;
        }
        for (final d in p.connectedDevices) {
          if (q.isNotEmpty) {
            final matches = d.displayName.toLowerCase().contains(q) ||
                d.macAddress.toLowerCase().contains(q) ||
                d.vendor.toLowerCase().contains(q) ||
                (d.ipAddress?.toLowerCase().contains(q) ?? false) ||
                sw.friendlyName.toLowerCase().contains(q) ||
                p.portName.toLowerCase().contains(q) ||
                '${d.vlanId ?? p.nativeVlan}' == q ||
                'vlan ${d.vlanId ?? p.nativeVlan}'.contains(q);
            if (!matches) continue;
          }
          rows.add(
            ConnectedDeviceRow(
              switchIp: sw.ipAddress,
              switchName: sw.friendlyName,
              port: p,
              device: d,
            ),
          );
        }
      }
    }
    return rows;
  }

  // --- Adapter Management ---
  Future<void> refreshAdapters() async {
    final list = await _adapterService.getAvailableAdapters();
    if (_disposed) return;
    _adapters = list.isEmpty ? const [NetworkAdapterInfo.all] : list;

    if (initialAdapterConfig != null &&
        initialAdapterConfig!.hasOverride &&
        _selectedAdapter == NetworkAdapterInfo.all) {
      final matched = initialAdapterConfig!.matchAdapter(_adapters);
      if (matched != null) {
        _selectedAdapter = matched;
      }
    } else if (!_adapters.contains(_selectedAdapter)) {
      _selectedAdapter = _adapters.first;
    }
    _safeNotify();
  }

  void selectAdapter(NetworkAdapterInfo adapter) {
    if (_selectedAdapter == adapter) return;
    _selectedAdapter = adapter;
    _safeNotify();
    if (_syslogListener.isListening) {
      unawaited(startSyslogListener());
    }
  }

  void setPollInterval(int seconds) {
    if (_pollIntervalSeconds == seconds) return;
    _pollIntervalSeconds = seconds;
    if (_isMonitoring) {
      _restartPollTimer();
    }
    _persistRigIfLive();
    _safeNotify();
  }

  // --- View & Filter Actions ---
  void setViewMode(MonitorViewMode mode) {
    if (_viewMode == mode) return;
    _viewMode = mode;
    _safeNotify();
  }

  void setOnlyIssuesFilter(bool value) {
    if (_onlyIssuesFilter == value) return;
    _onlyIssuesFilter = value;
    _safeNotify();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    _safeNotify();
  }

  void selectSwitchPort(String switchIp, {int? portNumber}) {
    _selectedSwitchIp = switchIp;
    _selectedPortNumber = portNumber;
    _inspectorExpanded = true;
    _safeNotify();
  }

  void toggleInspectorExpanded() {
    _inspectorExpanded = !_inspectorExpanded;
    _safeNotify();
  }

  void clearError() {
    _lastError = null;
    _fixCommand = null;
    _safeNotify();
  }

  void clearAlerts() {
    _alertManager.clearAll();
    _syslogCorrelator.resetFlapHistory();
    _safeNotify();
  }

  /// Sets the UDP Syslog listener port (`5140` or `514`) and restarts the
  /// listener if currently active.
  Future<void> setSyslogPort(int port) async {
    if (_syslogPort == port) return;
    _syslogPort = port;
    _persistRigIfLive();
    _safeNotify();
    if (_syslogListener.isListening) {
      await startSyslogListener();
    }
  }

  /// Binds the embedded UDP Syslog listener on the selected adapter & port.
  Future<void> startSyslogListener() async {
    try {
      await _syslogListener.start(
        bindAddress: _selectedAdapter.ipAddress,
        port: _syslogPort,
      );
      _lastError = null;
      _fixCommand = null;
    } on SyslogBindException catch (e) {
      _lastError = e.message;
      _fixCommand = e.fixCommand;
    } catch (e) {
      _lastError = 'Syslog listener error: $e';
      _fixCommand = null;
    }
    _safeNotify();
  }

  Future<void> stopSyslogListener() async {
    await _syslogListener.stop();
    _safeNotify();
  }

  /// Correlates an incoming [SyslogEvent] against the monitored switches,
  /// deduplicates dual UDP/`shared_logs.db` deliveries within ±1 s, appends it
  /// to the live Syslog buffer, updates Syslog alert lifecycle (including
  /// clearing `linkDown` on matching `linkUp`), and batches UI notifications.
  void ingestSyslogEvent(SyslogEvent rawEvent) {
    if (_disposed) return;

    // Deduplicate identical messages from the same source within ±1 second
    // (guards against double-counting if both UDP and shared_logs.db are active).
    final fpKey = '${rawEvent.sourceIp}|${rawEvent.message.hashCode}';
    final prevTs = _recentSyslogFingerprints[fpKey];
    if (prevTs != null &&
        rawEvent.receivedAt.difference(prevTs).abs() <=
            const Duration(seconds: 1)) {
      return;
    }
    _recentSyslogFingerprints[fpKey] = rawEvent.receivedAt;
    if (_recentSyslogFingerprints.length > 256) {
      final cutoff = rawEvent.receivedAt.subtract(const Duration(seconds: 5));
      _recentSyslogFingerprints.removeWhere((_, ts) => ts.isBefore(cutoff));
    }

    final result = _syslogCorrelator.correlate(rawEvent, _switches);
    _syslogEvents.insert(0, result.event);
    if (_syslogEvents.length > AppConstants.maxSyslogEventsRetained) {
      _syslogEvents.removeRange(
        AppConstants.maxSyslogEventsRetained,
        _syslogEvents.length,
      );
    }

    if (result.event.category == SyslogEventCategory.linkUp) {
      final swIp = result.event.matchedSwitchIp ?? result.event.sourceIp;
      _alertManager.clearLinkDownForPort(
        switchIp: swIp,
        portNumber: result.event.normalizedPortNumber,
        now: result.event.receivedAt,
      );
    }

    if (result.alert != null) {
      _alertManager.upsertSyslogAlert(
        result.alert!,
        now: result.event.receivedAt,
      );
    }

    _scheduleSyslogNotify();
  }

  void _scheduleSyslogNotify() {
    if (syslogNotifyBatchWindow <= Duration.zero) {
      _safeNotify();
      return;
    }
    if (_syslogNotifyTimer?.isActive ?? false) return;
    _syslogNotifyTimer = Timer(syslogNotifyBatchWindow, () {
      _syslogNotifyTimer = null;
      _safeNotify();
    });
  }

  /// Returns switch infrastructure Syslog events (excluding endpoint device logs)
  /// filtered for a specific switch (and optional port).
  List<SyslogEvent> syslogEventsForSwitch(
    String switchIp, {
    int? portNumber,
  }) {
    return _syslogEvents.where((e) {
      if (e.isDeviceLog) return false;
      final matchesSwitch =
          e.matchedSwitchIp == switchIp || e.sourceIp == switchIp;
      if (!matchesSwitch) return false;
      if (portNumber != null && e.normalizedPortNumber != null) {
        return e.normalizedPortNumber == portNumber;
      }
      return true;
    }).toList();
  }

  /// Returns endpoint device logs reported by the device(s) plugged into
  /// [switchIp] port [portNumber] (for the Tier 5 `DEVICE LOG` tab).
  List<SyslogEvent> deviceLogsForPort(
    String switchIp, {
    int? portNumber,
  }) {
    return _syslogEvents.where((e) {
      if (!e.isDeviceLog) return false;
      if (e.matchedSwitchIp != switchIp) return false;
      if (portNumber != null) {
        return e.normalizedPortNumber == portNumber;
      }
      return true;
    }).toList();
  }

  /// Returns active port-level Syslog triage alerts keyed by port number for
  /// [switchIp], used to highlight affected ports on `SwitchFaceplateCard`.
  Map<int, TriageAlert> portSyslogAlertsForSwitch(String switchIp) {
    final map = <int, TriageAlert>{};
    for (final alert in _alertManager.activeSyslogAlertsByKey.values) {
      if (alert.switchIp != switchIp || alert.portNumber == null) continue;
      final existing = map[alert.portNumber!];
      if (existing == null ||
          alert.severity.index < existing.severity.index) {
        map[alert.portNumber!] = alert;
      }
    }
    return map;
  }

  /// Starts tailing the shared `shared_logs.db` written by `Syslog-Server`.
  Future<void> startSharedLogTailing() async {
    await _sharedLogTail.start();
    _safeNotify();
  }

  void stopSharedLogTailing() {
    _sharedLogTail.stop();
    _safeNotify();
  }

  void toggleBaselineLock() {
    if (_baseline != null) {
      _baseline = null;
      _baselineDrifts = [];
    } else if (_switches.isNotEmpty) {
      _baseline = ShowBaseline.capture(_switches);
      _baselineDrifts = [];
    }
    _rebuildAlerts();
    _persistRigIfLive();
    _safeNotify();
  }

  /// Exports the currently locked [ShowBaseline] as formatted JSON, or `null`.
  String? exportBaselineJson() {
    if (_baseline == null) return null;
    return _baselineService.toJsonString(_baseline!);
  }

  /// Imports a previously saved JSON baseline and immediately computes drift.
  bool importBaselineJson(String rawJson) {
    final parsed = _baselineService.fromJsonString(rawJson);
    if (parsed == null) return false;
    _baseline = parsed;
    _rebuildAlerts();
    _persistRigIfLive();
    _safeNotify();
    return true;
  }

  /// Returns baseline drift items filtered for a specific switch (and optional port).
  List<BaselineDriftItem> baselineDriftsForSwitch(
    String switchIp, {
    int? portNumber,
  }) {
    return _baselineDrifts.where((d) {
      if (d.switchIp != switchIp) return false;
      if (portNumber != null && d.portNumber != null) {
        return d.portNumber == portNumber;
      }
      return true;
    }).toList();
  }

  /// Injects a simulated live-show fault during Demo Mode.
  void injectDemoFault(DemoFaultType fault) {
    if (!_isDemoMode || _switches.isEmpty) return;
    final res = DemoRigGenerator.injectFault(_switches, fault);
    _switches = res.switches;
    if (res.syslogEvent != null) {
      ingestSyslogEvent(res.syslogEvent!);
    }
    _rebuildAlerts();
    _safeNotify();
  }

  /// Resets the Demo festival rig back to its clean initial state.
  void resetDemoRig() {
    if (!_isDemoMode) return;
    enterDemoMode(startTour: false);
  }

  void openGuidedTour() {
    _showGuidedTour = true;
    _safeNotify();
  }

  void dismissGuidedTour() {
    if (!_showGuidedTour) return;
    _showGuidedTour = false;
    _safeNotify();
  }

  // --- Switch Management ---
  Future<void> addSwitch(SwitchTargetConfig target) async {
    if (_isDemoMode) {
      exitDemoMode();
    }
    final existingIdx =
        _targets.indexWhere((t) => t.ipAddress == target.ipAddress);
    if (existingIdx >= 0) {
      _targets[existingIdx] = target;
    } else {
      _targets.add(target);
    }
    _lastError = null;
    _persistRigIfLive();
    _safeNotify();
    await pollAllSwitches();
  }

  void removeSwitch(String ipAddress) {
    _pollGeneration++;
    _inFlightSwitchIps.remove(ipAddress);
    _targets.removeWhere((t) => t.ipAddress == ipAddress);
    _switches = _switches.where((s) => s.ipAddress != ipAddress).toList();
    _alertManager.removeForSwitch(ipAddress);
    if (_selectedSwitchIp == ipAddress) {
      _selectedSwitchIp = null;
      _selectedPortNumber = null;
    }
    if (!_isDemoMode) {
      unawaited(_rigPersistence.deleteSwitchSecret(ipAddress));
      _persistRigIfLive();
    }
    _safeNotify();
  }

  /// Restores the remembered rig (switch targets, OS-keychain communities,
  /// poll/Syslog settings, and locked baseline) from disk on startup.
  Future<bool> loadSavedRig() async {
    final saved = await _rigPersistence.loadRig();
    if (_disposed || saved == null) return false;
    _pollGeneration++;
    _inFlightSwitchIps.clear();
    _targets
      ..clear()
      ..addAll(saved.targets);
    _pollIntervalSeconds = saved.pollIntervalSeconds;
    _syslogPort = saved.syslogPort;
    _baseline = saved.baseline;
    _switches = saved.targets
        .map(
          (t) => MonitoredSwitch(
            ipAddress: t.ipAddress,
            friendlyName: t.customName ?? t.ipAddress,
            community: t.community,
            snmpPort: t.snmpPort,
            isOnline: true,
            isPending: true,
            lastPolledAt: null, // Pending until first SNMP poll finishes
          ),
        )
        .toList();
    _safeNotify();
    return true;
  }

  /// Clears all saved switches, baseline, and OS-keychain secrets for a new venue.
  Future<void> forgetSavedRig() async {
    stopMonitoring();
    _pollGeneration++;
    _inFlightSwitchIps.clear();
    final ips = _targets.map((t) => t.ipAddress).toList();
    await _rigPersistence.clearSavedRig(ips);
    _targets.clear();
    _switches = [];
    _alertManager.clearAll();
    _syslogEvents.clear();
    _recentSyslogFingerprints.clear();
    _syslogCorrelator.resetFlapHistory();
    _baseline = null;
    _baselineDrifts = [];
    _selectedSwitchIp = null;
    _selectedPortNumber = null;
    _safeNotify();
  }

  void _persistRigIfLive() {
    if (_isDemoMode || _disposed) return;
    unawaited(
      _rigPersistence.saveRig(
        SavedRigState(
          targets: List<SwitchTargetConfig>.from(_targets),
          pollIntervalSeconds: _pollIntervalSeconds,
          syslogPort: _syslogPort,
          baseline: _baseline,
        ),
      ),
    );
  }

  Future<List<DiscoveredSwitchCandidate>> discoverSwitches({
    String community = AppConstants.defaultCommunity,
    int snmpPort = AppConstants.defaultSnmpPort,
  }) async {
    _isDiscovering = true;
    _lastError = null;
    _safeNotify();
    try {
      return await _repository.discoverSwitchesFromArp(
        community: community,
        snmpPort: snmpPort,
      );
    } catch (e) {
      _lastError = 'Switch discovery failed: $e';
      return const [];
    } finally {
      _isDiscovering = false;
      _safeNotify();
    }
  }

  // --- Monitoring Loop ---
  Future<void> startMonitoring() async {
    if (_isMonitoring) return;
    if (!_isDemoMode && _targets.isEmpty) {
      _lastError =
          'No switches configured. Click "Add Switch" or "Demo" to load a sample festival rig.';
      _fixCommand = null;
      _safeNotify();
      return;
    }
    _lastError = null;
    _fixCommand = null;
    _isMonitoring = true;
    _safeNotify();

    if (!_isDemoMode) {
      if (_sharedLogTail.isDatabaseReady) {
        await _sharedLogTail.start();
      }
      // When shared_logs.db is actively tailing Syslog-Server, skip binding
      // the embedded UDP socket to avoid stealing unicast UDP 514/5140 packets.
      if (!_sharedLogTail.isTailing) {
        await startSyslogListener();
      }
    }
    await pollAllSwitches();
    _restartPollTimer();
  }

  void stopMonitoring() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _sharedLogTail.stop();
    unawaited(_syslogListener.stop());
    if (_isMonitoring) {
      _isMonitoring = false;
      _safeNotify();
    }
  }

  void _restartPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      Duration(seconds: _pollIntervalSeconds),
      (_) => unawaited(pollAllSwitches()),
    );
  }

  /// Polls all configured switches concurrently and independently.
  ///
  /// Each switch updates `_switches` as soon as its own future completes so an
  /// offline/slow switch never stalls healthy switches. Results from stale
  /// [_pollGeneration] cycles or removed targets are discarded safely.
  Future<void> pollAllSwitches() async {
    if (_disposed) return;

    if (_isDemoMode) {
      _switches = DemoRigGenerator.advanceSimulation(
        _switches,
        intervalSeconds: _pollIntervalSeconds,
      );
      _rebuildAlerts();
      _safeNotify();
      return;
    }

    if (_targets.isEmpty) return;

    final generation = _pollGeneration;
    final snapshotTargets = List<SwitchTargetConfig>.from(_targets);
    final previousByIp = {for (final s in _switches) s.ipAddress: s};

    final futures = <Future<void>>[];
    for (final target in snapshotTargets) {
      if (_inFlightSwitchIps.contains(target.ipAddress)) continue;
      _inFlightSwitchIps.add(target.ipAddress);

      futures.add(() async {
        try {
          final updated = await _repository.pollSwitch(
            target,
            previousState: previousByIp[target.ipAddress],
          );
          if (_disposed || generation != _pollGeneration) return;
          if (!_targets.any((t) => t.ipAddress == target.ipAddress)) return;

          final nextSwitches = List<MonitoredSwitch>.from(_switches);
          final existingIdx = nextSwitches
              .indexWhere((s) => s.ipAddress == updated.ipAddress);
          if (existingIdx >= 0) {
            nextSwitches[existingIdx] = updated;
          } else {
            nextSwitches.add(updated);
          }
          // Keep display order aligned with configured _targets order
          final orderByIp = {
            for (var i = 0; i < _targets.length; i++) _targets[i].ipAddress: i,
          };
          nextSwitches.sort(
            (a, b) => (orderByIp[a.ipAddress] ?? 9999)
                .compareTo(orderByIp[b.ipAddress] ?? 9999),
          );
          _switches = nextSwitches;
          _rebuildAlerts();
        } finally {
          _inFlightSwitchIps.remove(target.ipAddress);
          _safeNotify();
        }
      }());
    }

    if (futures.isNotEmpty) {
      _safeNotify();
      await Future.wait(futures);
    }
  }

  void _rebuildAlerts({DateTime? now}) {
    final generated = <TriageAlert>[];
    for (final sw in _switches) {
      generated.addAll(_repository.evaluateSwitchAlerts(sw));
    }
    if (_baseline != null) {
      _baselineDrifts = _baselineService.diff(_baseline!, _switches);
      for (final drift in _baselineDrifts) {
        generated.add(drift.alert);
      }
    } else {
      _baselineDrifts = [];
    }
    _alertManager.reconcilePollAlerts(generated, now: now);
  }

  // --- Demo Mode (with auto-clear on exit) ---
  void toggleDemoMode() {
    if (_isDemoMode) {
      exitDemoMode();
    } else {
      enterDemoMode();
    }
  }

  void enterDemoMode({bool startTour = false}) {
    stopMonitoring();
    _pollGeneration++;
    _inFlightSwitchIps.clear();
    _isDemoMode = true;
    _lastError = null;
    _fixCommand = null;
    _baseline = null;
    _baselineDrifts = [];
    _syslogEvents.clear();
    _recentSyslogFingerprints.clear();
    _alertManager.clearAll();
    _syslogCorrelator.resetFlapHistory();
    _switches = DemoRigGenerator.createFestivalRig(
      resolveName: (mac, fallback) {
        final saved = _repository.getCachedDeviceByMac(mac);
        if (saved != null && saved.hasCustomName) return saved.name;
        return fallback;
      },
    );
    for (final ev in DemoRigGenerator.createDemoSyslogEvents()) {
      final res = _syslogCorrelator.correlate(ev, _switches);
      _syslogEvents.insert(0, res.event);
      if (res.alert != null) {
        _alertManager.upsertSyslogAlert(res.alert!, now: res.event.receivedAt);
      }
    }
    _rebuildAlerts();
    if (_switches.isNotEmpty) {
      _selectedSwitchIp = _switches.first.ipAddress;
      _selectedPortNumber = _switches.first.ports.isNotEmpty
          ? _switches.first.ports.first.portNumber
          : null;
    }
    _isMonitoring = true;
    _showGuidedTour = startTour;
    _restartPollTimer();
    _safeNotify();
  }

  void exitDemoMode() {
    stopMonitoring();
    _pollGeneration++;
    _inFlightSwitchIps.clear();
    _isDemoMode = false;
    _showGuidedTour = false;
    _switches = [];
    _alertManager.clearAll();
    _syslogEvents.clear();
    _recentSyslogFingerprints.clear();
    _syslogCorrelator.resetFlapHistory();
    _baseline = null;
    _baselineDrifts = [];
    _selectedSwitchIp = null;
    _selectedPortNumber = null;
    _viewMode = MonitorViewMode.faceplateGrid;
    _safeNotify();
  }

  // --- Cross-Suite Device Rename ---
  void renameDevice({
    required String mac,
    required String newName,
    String? vendor,
    String? deviceType,
    String? notes,
  }) {
    _repository.renameDevice(
      mac: mac,
      newName: newName,
      vendor: vendor,
      deviceType: deviceType,
      notes: notes,
    );
    _refreshDeviceNamesFromDb();
  }

  void _refreshDeviceNamesFromDb() {
    if (_switches.isEmpty || _disposed) return;
    _switches = _switches.map((sw) {
      final updatedPorts = sw.ports.map((p) {
        if (p.connectedDevices.isEmpty) return p;
        final updatedDevices = p.connectedDevices.map((d) {
          final saved = _repository.getCachedDeviceByMac(d.macAddress);
          if (saved != null && saved.name.trim().isNotEmpty) {
            return d.copyWith(
              displayName: saved.name,
              vendor: saved.vendor ?? d.vendor,
              deviceType: saved.deviceType ?? d.deviceType,
              hasCustomName: saved.hasCustomName,
            );
          }
          return d;
        }).toList();
        return p.copyWith(connectedDevices: updatedDevices);
      }).toList();
      return sw.copyWith(ports: updatedPorts);
    }).toList();
    _rebuildAlerts();
    _safeNotify();
  }

  // --- Net-Design (.netdesign) Bidirectional Bridge ---
  /// Exports the currently monitored switches, discovered endpoints, and
  /// LLDP/access links as a Net-Design `.netdesign` JSON document (`schemaVersion: 1`).
  String exportNetDesignJson({String projectName = 'Show Scout Live Capture'}) {
    return _netDesignBridge.exportToNetDesignJson(
      _switches,
      projectName: projectName,
    );
  }

  /// Imports a Net-Design `.netdesign` JSON file: adds all switches that have
  /// a Management IP, locks the imported Design Baseline so live drift can be
  /// verified immediately, and triggers a poll (unless [pollNow] is false).
  Future<NetDesignImportResult?> importNetDesignJson(
    String rawJson, {
    String community = AppConstants.defaultCommunity,
    int snmpPort = AppConstants.defaultSnmpPort,
    bool pollNow = true,
  }) async {
    final result = _netDesignBridge.importNetDesignJson(
      rawJson,
      defaultCommunity: community,
      defaultSnmpPort: snmpPort,
    );
    if (result == null) {
      _lastError =
          'Invalid .netdesign file. Expected a Net-Design JSON project with at least one switch.';
      _fixCommand = null;
      _safeNotify();
      return null;
    }

    if (_isDemoMode) {
      exitDemoMode();
    }

    _pollGeneration++;
    for (final target in result.targets) {
      final idx = _targets.indexWhere((t) => t.ipAddress == target.ipAddress);
      if (idx >= 0) {
        // Preserve existing SNMP community & port so importing a design never
        // overwrites working OS-keychain credentials with 'public'.
        final existing = _targets[idx];
        _targets[idx] = existing.copyWith(
          customName: target.customName ?? existing.customName,
        );
      } else {
        _targets.add(target);
      }
    }

    _baseline = result.baseline;
    if (result.switchesMissingIp.isNotEmpty) {
      _lastError =
          'Imported "${result.projectName}" (${result.targets.length} switches). '
          'Skipped ${result.switchesMissingIp.length} switch(es) without Management IP: '
          '${result.switchesMissingIp.join(', ')}.';
    } else {
      _lastError = null;
    }
    _fixCommand = null;
    _rebuildAlerts();
    _persistRigIfLive();
    _safeNotify();

    if (pollNow && result.targets.isNotEmpty) {
      await pollAllSwitches();
    }
    return result;
  }

  // --- Export Helpers ---
  String exportMarkdownReport() => ReportExportService.toMarkdown(
    switches: _switches,
    alerts: alerts,
    resolvedAlerts: resolvedAlerts,
  );

  String exportCsvReport() => ReportExportService.toCsv(switches: _switches);

  String exportJsonReport() => ReportExportService.toJsonString(
    switches: _switches,
    alerts: alerts,
    resolvedAlerts: resolvedAlerts,
  );

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _syslogNotifyTimer?.cancel();
    _dbSub?.cancel();
    _syslogSub?.cancel();
    _sharedLogSub?.cancel();
    _sharedLogTail.dispose();
    _syslogListener.dispose();
    _repository.dispose();
    super.dispose();
  }
}
