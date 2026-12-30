import 'dart:async';

import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../../core/constants.dart';
import '../../domain/models/monitored_switch.dart';
import '../../domain/models/triage_alert.dart';
import '../services/snmp/snmp_poller_service.dart';

/// Coordinates SNMP polling, `SharedDeviceDatabase` naming/OUI lookups,
/// ARP-based switch discovery, and Plain-English Triage Alert evaluation.
class MonitorRepository {
  MonitorRepository({
    SnmpPoller? snmpPoller,
    SharedDeviceDatabase? database,
    ArpCacheParser? arpCacheParser,
    this.igmpQuerierSyncInterval = const Duration(seconds: 60),
    this.maxConcurrentArpProbes = 32,
  }) : _snmpPoller = snmpPoller ?? const SnmpPollerService(),
       _database = database ?? SharedDeviceDatabase.instance,
       _arpCacheParser = arpCacheParser ?? ArpCacheParser() {
    _dbSub = _database.onDatabaseChanged.listen((_) {
      refreshDeviceCache();
    });
  }

  final SnmpPoller _snmpPoller;
  final SharedDeviceDatabase _database;
  final ArpCacheParser _arpCacheParser;
  final Duration igmpQuerierSyncInterval;
  final int maxConcurrentArpProbes;

  StreamSubscription<void>? _dbSub;
  Map<String, SharedDevice>? _deviceCache;
  final Map<String, DateTime> _lastQuerierSyncByMac = {};

  SharedDeviceDatabase get database => _database;

  void dispose() {
    _dbSub?.cancel();
    _dbSub = null;
  }

  /// Reloads the in-memory MAC -> [SharedDevice] cache from SQLite so SNMP
  /// polling performs O(1) in-memory lookups instead of 4 synchronous queries
  /// per FDB MAC entry on the UI isolate.
  void refreshDeviceCache() {
    if (!_database.isInitialized) {
      _deviceCache = null;
      return;
    }
    try {
      final all = _database.getAllDevices();
      _deviceCache = {for (final d in all) d.macAddress: d};
    } catch (_) {
      // Retain previous cache if DB is temporarily unavailable.
    }
  }

  SharedDevice? _lookupCachedDevice(String normalizedMac) {
    if (!_database.isInitialized) return null;
    if (_deviceCache == null) {
      refreshDeviceCache();
    }
    return _deviceCache?[normalizedMac];
  }

  String resolveDeviceName(String mac) {
    final normalized = SharedDevice.normalizeMac(mac);
    final saved = _lookupCachedDevice(normalized);
    if (saved != null && saved.name.trim().isNotEmpty) {
      return saved.name;
    }
    final vendor = OuiLookup.lookupVendorOrNull(normalized);
    if (vendor != null) {
      final suffix = normalized.length >= 5
          ? normalized.substring(normalized.length - 5)
          : normalized;
      return '$vendor ($suffix)';
    }
    return 'Device $normalized';
  }

  String resolveVendor(String mac) {
    final normalized = SharedDevice.normalizeMac(mac);
    final saved = _lookupCachedDevice(normalized);
    if (saved?.vendor != null && saved!.vendor!.trim().isNotEmpty) {
      return saved.vendor!;
    }
    return OuiLookup.lookupVendorWithOui(normalized);
  }

  bool hasCustomDeviceName(String mac) {
    final saved = _lookupCachedDevice(SharedDevice.normalizeMac(mac));
    return saved?.hasCustomName ?? false;
  }

  String? resolveDeviceType(String mac) {
    final saved = _lookupCachedDevice(SharedDevice.normalizeMac(mac));
    if (saved?.deviceType != null) return saved!.deviceType;
    final vendor = OuiLookup.lookupVendorOrNull(mac);
    return OuiLookup.inferCategory(vendor).key;
  }

  /// Looks up a device from the in-memory cache (initializing it on demand).
  SharedDevice? getCachedDeviceByMac(String mac) =>
      _lookupCachedDevice(SharedDevice.normalizeMac(mac));

  /// Saves a user-friendly name for [mac] into `shared_devices.db`, syncing
  /// immediately across all running Network Suite tools.
  void renameDevice({
    required String mac,
    required String newName,
    String? vendor,
    String? deviceType,
    String? notes,
  }) {
    final normalized = SharedDevice.normalizeMac(mac);
    final existing = _database.getDeviceByMac(normalized);
    final now = DateTime.now().toUtc();
    if (existing != null) {
      _database.updateDeviceDetails(
        normalized,
        name: newName.trim(),
        vendor: vendor ?? existing.vendor,
        deviceType: deviceType ?? existing.deviceType,
        notes: notes ?? existing.notes,
      );
    } else {
      _database.upsertDevice(
        SharedDevice(
          macAddress: normalized,
          name: newName.trim(),
          vendor: vendor ?? OuiLookup.lookupVendorOrNull(normalized),
          deviceType: deviceType ?? resolveDeviceType(normalized),
          notes: notes,
          sourceApp: AppConstants.sourceAppId,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    refreshDeviceCache();
  }

  /// Polls a single switch via SNMP and returns the updated [MonitoredSwitch].
  /// If the switch is unreachable, marks it offline while retaining last known
  /// port structure so technicians can inspect what was plugged into it.
  Future<MonitoredSwitch> pollSwitch(
    SwitchTargetConfig target, {
    MonitoredSwitch? previousState,
  }) async {
    try {
      final result = await _snmpPoller.pollSwitch(
        target: target,
        previousState: previousState,
        resolveDeviceName: resolveDeviceName,
        resolveVendor: resolveVendor,
        hasCustomName: hasCustomDeviceName,
        resolveDeviceType: resolveDeviceType,
      );

      // Sync IGMP Querier badge to shared_devices.db when bridge MAC is known.
      // Use markIgmpQuerier() so existing user-defined custom names are never
      // overwritten, and throttle writes to state transitions or >= 60s so we
      // do not bump PRAGMA data_version every 5s poll across suite apps.
      if (result.isIgmpQuerier && result.stpBridgeMac != null) {
        final normalizedMac = SharedDevice.normalizeMac(result.stpBridgeMac!);
        final nowUtc = DateTime.now().toUtc();
        final wasQuerier = previousState?.isIgmpQuerier ?? false;
        final lastSync = _lastQuerierSyncByMac[normalizedMac];
        final shouldSync = !wasQuerier ||
            lastSync == null ||
            nowUtc.difference(lastSync) >= igmpQuerierSyncInterval;
        if (shouldSync) {
          try {
            _database.markIgmpQuerier(
              normalizedMac,
              seenAt: nowUtc,
              name: result.friendlyName,
              vendor: result.vendorModel,
              sourceApp: AppConstants.sourceAppId,
            );
            _lastQuerierSyncByMac[normalizedMac] = nowUtc;
          } catch (_) {
            // Non-fatal if shared DB is read-only or uninitialized.
          }
        }
      }

      return result;
    } catch (e) {
      final fallback = previousState ??
          MonitoredSwitch(
            ipAddress: target.ipAddress,
            friendlyName: target.customName?.trim().isNotEmpty == true
                ? target.customName!.trim()
                : target.ipAddress,
            community: target.community,
            snmpPort: target.snmpPort,
          );
      return fallback.copyWith(
        isOnline: false,
        isPending: false,
        lastError: e.toString(),
        lastPolledAt: DateTime.now(),
      );
    }
  }

  /// Probes hosts in the local OS ARP cache for SNMPv2c switch responses.
  Future<List<DiscoveredSwitchCandidate>> discoverSwitchesFromArp({
    String community = AppConstants.defaultCommunity,
    int snmpPort = AppConstants.defaultSnmpPort,
  }) async {
    final entries = await _arpCacheParser.readSystemArpCache();
    final uniqueHosts = <String, String>{};
    for (final entry in entries) {
      if (ArpCacheParser.isValidIpv4(entry.ipAddress) &&
          !ArpCacheParser.isIgnoredBroadcastOrMulticast(
            entry.ipAddress,
            entry.macAddress,
          )) {
        uniqueHosts[entry.ipAddress] = entry.macAddress;
      }
    }

    final candidates = <DiscoveredSwitchCandidate>[];
    final hostList = uniqueHosts.entries.toList(growable: false);
    final limit = maxConcurrentArpProbes.clamp(1, 128);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (nextIndex >= hostList.length) return;
        final entry = hostList[nextIndex++];
        final found = await _snmpPoller.probeHost(
          ipAddress: entry.key,
          community: community,
          port: snmpPort,
          macAddress: entry.value,
        );
        if (found != null) candidates.add(found);
      }
    }

    final workerCount = hostList.length < limit ? hostList.length : limit;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    candidates.sort((a, b) => a.ipAddress.compareTo(b.ipAddress));
    return candidates;
  }

  /// Evaluates SNMP telemetry for [sw] against the Plain-English Triage rules
  /// defined in Section 3 of `SHOW_SCOUT_SPECIFICATION.md`.
  List<TriageAlert> evaluateSwitchAlerts(MonitoredSwitch sw) {
    final alerts = <TriageAlert>[];
    final now = sw.lastPolledAt ?? DateTime.now();

    void addAlert({
      required String key,
      required AlertSeverity severity,
      int? portNumber,
      String? portName,
      String? deviceName,
      required String headline,
      required String showImpact,
      required String whatToCheck,
      String? rawDetail,
      bool isDeltaTriggered = false,
    }) {
      alerts.add(
        TriageAlert(
          id: '${sw.ipAddress}:$key:${now.millisecondsSinceEpoch}',
          dedupeKey: '${sw.ipAddress}:$key',
          timestamp: now,
          severity: severity,
          switchIp: sw.ipAddress,
          switchName: sw.friendlyName,
          portNumber: portNumber,
          portName: portName,
          deviceName: deviceName,
          headline: headline,
          showImpact: showImpact,
          whatToCheck: whatToCheck,
          source: 'SNMP',
          rawDetail: rawDetail,
          isDeltaTriggered: isDeltaTriggered,
        ),
      );
    }

    // Do not emit alerts for saved switches before their first SNMP poll finishes
    if (sw.isPending && sw.isOnline) {
      return alerts;
    }

    if (!sw.isOnline) {
      addAlert(
        key: 'offline',
        severity: AlertSeverity.critical,
        headline: 'Switch Offline: ${sw.friendlyName}',
        showImpact:
            'All lighting, audio, video, and comms devices on ${sw.friendlyName} may have lost connectivity.',
        whatToCheck:
            'Check mains power / UPS / Management uplink to ${sw.friendlyName} (${sw.ipAddress}).',
        rawDetail: sw.lastError,
      );
      return alerts;
    }

    if (sw.didReboot) {
      addAlert(
        key: 'reboot',
        severity: AlertSeverity.critical,
        headline: 'Switch Rebooted: ${sw.friendlyName}',
        showImpact:
            'Brief total traffic outage on ${sw.friendlyName}; Dante clocks and sACN/Art-Net streams may have dropped.',
        whatToCheck:
            'Check rack power, loose IEC/powerCON cable, or UPS load on ${sw.friendlyName}.',
        rawDetail:
            'sysUpTime dropped from ${sw.previousUptimeTicks} to ${sw.uptimeTicks}',
        isDeltaTriggered: true,
      );
    }

    if (sw.stpTopologyChangesDelta > 0) {
      addAlert(
        key: 'stp-tcn',
        severity: AlertSeverity.critical,
        headline: 'Ring Topology Recalculated on ${sw.friendlyName}',
        showImpact:
            'Spanning Tree reconvergence can cause 1–3s audio/lighting dropouts across the rig.',
        whatToCheck:
            'Check primary/backup ring uplinks for loose fiber or copper patch cables.',
        rawDetail:
            'dot1dStpTopChanges +${sw.stpTopologyChangesDelta} (total ${sw.stpTopologyChanges})',
        isDeltaTriggered: true,
      );
    }

    if (sw.isStpRoot && sw.stpPriority == AppConstants.defaultStpPriority) {
      addAlert(
        key: 'stp-default-prio',
        severity: AlertSeverity.warning,
        headline: 'STP Root Uses Factory Default Priority (32768) on ${sw.friendlyName}',
        showImpact:
            'Adding another switch later could hijack STP Root and trigger a mid-show ring storm.',
        whatToCheck:
            'Set STP Bridge Priority to 4096 on your intended Core Switch.',
      );
    }

    if (sw.igmpSnoopingEnabled &&
        sw.igmpQuerierMibSupported &&
        sw.igmpVlans.isEmpty) {
      addAlert(
        key: 'igmp-no-querier',
        severity: AlertSeverity.critical,
        headline: 'No IGMP Querier Detected on ${sw.friendlyName} — Multicast Risk',
        showImpact:
            'sACN, Dante, and NDI multicast streams may drop after ~260 seconds when snooping ages out.',
        whatToCheck:
            'Enable IGMP Querier on the Core Switch for active AV VLANs.',
      );
    }

    if (sw.hasPoe) {
      final pct = sw.poeUtilizationPercent;
      if (pct >= AppConstants.poeCriticalPercent) {
        addAlert(
          key: 'poe-critical',
          severity: AlertSeverity.critical,
          headline:
              'Critical PoE Load (${pct.toStringAsFixed(0)}%) on ${sw.friendlyName}',
          showImpact:
              'Switch may shed power to DMX nodes, intercom antennas, or PoE wall panels.',
          whatToCheck:
              'Move PoE devices to another switch or add a local PoE injector (${sw.poeConsumedWatts}W / ${sw.poeBudgetWatts}W).',
        );
      } else if (pct >= AppConstants.poeWarningPercent) {
        addAlert(
          key: 'poe-warning',
          severity: AlertSeverity.warning,
          headline:
              'High PoE Load (${pct.toStringAsFixed(0)}%) on ${sw.friendlyName}',
          showImpact:
              'Approaching PoE power budget (${sw.poeConsumedWatts}W / ${sw.poeBudgetWatts}W).',
          whatToCheck:
              'Avoid adding more PoE nodes to ${sw.friendlyName}.',
        );
      }
    }

    for (final p in sw.ports) {
      final dev = p.primaryDeviceLabel;

      if (p.poeState.isFault) {
        addAlert(
          key: 'port-${p.portNumber}-poe-fault',
          severity: AlertSeverity.critical,
          portNumber: p.portNumber,
          portName: p.portName,
          deviceName: dev,
          headline:
              'PoE Overload/Fault on ${sw.friendlyName} ${p.portName} ($dev)',
          showImpact:
              '$dev is not receiving PoE power and is offline.',
          whatToCheck:
              'Unplug short/faulty cable on ${p.portName} or reduce switch PoE load.',
          rawDetail: 'pethPsePortDetectionStatus=${p.poeState.label}',
        );
      }

      if (p.isSlowTrunk) {
        addAlert(
          key: 'port-${p.portNumber}-slow-trunk',
          severity: AlertSeverity.warning,
          portNumber: p.portNumber,
          portName: p.portName,
          deviceName: dev,
          headline:
              'Slow Link (${p.speedLabel}) on ${sw.friendlyName} ${p.portName} ($dev)',
          showImpact:
              'Trunk bandwidth reduced to ${p.speedLabel}; Dante/NDI/sACN congestion likely.',
          whatToCheck:
              'Check Cat6A termination or etherCON barrel on ${p.portName} (damaged pair causes 100M step-down).',
        );
      }

      if (p.isHalfDuplex) {
        addAlert(
          key: 'port-${p.portNumber}-half-duplex',
          severity: AlertSeverity.warning,
          portNumber: p.portNumber,
          portName: p.portName,
          deviceName: dev,
          headline:
              'Half-Duplex Mismatch on ${sw.friendlyName} ${p.portName} ($dev)',
          showImpact:
              'Severe packet collisions and audio/lighting dropouts on ${p.portName}.',
          whatToCheck:
              'Check auto-negotiation settings and swap patch cable on ${p.portName}.',
        );
      }

      if (p.totalErrorDelta > 0) {
        addAlert(
          key: 'port-${p.portNumber}-crc',
          severity: AlertSeverity.warning,
          portNumber: p.portNumber,
          portName: p.portName,
          deviceName: dev,
          headline:
              'Cable/Signal Errors (+${p.totalErrorDelta} CRC) on ${sw.friendlyName} ${p.portName}',
          showImpact:
              'Corrupted Ethernet frames on $dev can trigger Dante clock slips or DMX stutter.',
          whatToCheck:
              'Swap Cat6A cable, inspect etherCON barrel, or clean fiber connector on ${p.portName}.',
          rawDetail:
              'inErrors=${p.inErrors} (+${p.inErrorsDelta}), outErrors=${p.outErrors} (+${p.outErrorsDelta})',
          isDeltaTriggered: true,
        );
      }

      if (p.hasCriticalOpticalRx) {
        addAlert(
          key: 'port-${p.portNumber}-opt-crit',
          severity: AlertSeverity.critical,
          portNumber: p.portNumber,
          portName: p.portName,
          deviceName: dev,
          headline:
              'Critical Fiber Signal (${p.opticalRxDbm!.toStringAsFixed(1)} dBm) on ${sw.friendlyName} ${p.portName}',
          showImpact:
              'Fiber link to $dev is at imminent risk of dropping completely.',
          whatToCheck:
              'Clean fiber end-faces immediately and inspect for pinched/kinked fiber.',
        );
      } else if (p.hasWeakOpticalRx) {
        addAlert(
          key: 'port-${p.portNumber}-opt-warn',
          severity: AlertSeverity.warning,
          portNumber: p.portNumber,
          portName: p.portName,
          deviceName: dev,
          headline:
              'Weak Fiber Signal (${p.opticalRxDbm!.toStringAsFixed(1)} dBm) on ${sw.friendlyName} ${p.portName}',
          showImpact:
              'Degraded optical margin on link to $dev; may drop if bumped during show.',
          whatToCheck:
              'Clean fiber connectors or check for tight bend radius on ${p.portName}.',
        );
      }

      if (p.bandwidthUtilizationPercent >= AppConstants.bandwidthWarningPercent) {
        addAlert(
          key: 'port-${p.portNumber}-bw',
          severity: AlertSeverity.warning,
          portNumber: p.portNumber,
          portName: p.portName,
          deviceName: dev,
          headline:
              'High Bandwidth (${p.maxDirectionalMbps.toStringAsFixed(0)} Mbps) on ${sw.friendlyName} ${p.portName}',
          showImpact:
              'Link saturation (${p.bandwidthUtilizationPercent.toStringAsFixed(0)}%) can cause queue drops for Dante/sACN.',
          whatToCheck:
              'Check NDI/video streams or verify IGMP Snooping is isolating multicast traffic.',
        );
      }
    }

    return alerts;
  }
}
