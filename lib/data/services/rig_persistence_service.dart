import 'dart:convert';
import 'dart:io';

import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:path/path.dart' as p;

import '../../core/constants.dart';
import '../../domain/models/monitored_switch.dart';
import '../../domain/models/show_baseline.dart';
import 'snmp/snmp_parsers.dart';

/// Pure-Dart credential store interface for SNMP community secrets.
///
/// GUI builds inject `OsKeychainSecretVault` (backed by `flutter_secure_storage`),
/// while headless CLI workers inject [InMemoryCredentialStore] or
/// [StaticCommunityCredentialStore] so CLI binaries have zero Flutter imports.
abstract class CredentialStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Backwards-compatible alias for [CredentialStore].
typedef SecretVault = CredentialStore;

/// In-memory pure-Dart [CredentialStore] (used by CLI and unit tests).
class InMemoryCredentialStore implements CredentialStore {
  InMemoryCredentialStore([Map<String, String>? initial])
    : _store = Map<String, String>.from(initial ?? const {});

  final Map<String, String> _store;

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }
}

/// Pure-Dart [CredentialStore] that supplies a fixed community string (e.g.
/// from `--community` or `--community-env`) for every switch in a rig file.
class StaticCommunityCredentialStore implements CredentialStore {
  const StaticCommunityCredentialStore(this.community);

  final String community;

  @override
  Future<String?> read(String key) async => community;

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> delete(String key) async {}
}

/// Persisted show rig configuration restored on startup.
class SavedRigState {
  const SavedRigState({
    required this.targets,
    this.pollIntervalSeconds = AppConstants.defaultPollIntervalSeconds,
    this.syslogPort = AppConstants.unprivilegedSyslogPort,
    this.baseline,
  });

  final List<SwitchTargetConfig> targets;
  final int pollIntervalSeconds;
  final int syslogPort;
  final ShowBaseline? baseline;
}

/// Persists Show Scout's configured rig (switch IPs, friendly names, SNMP ports,
/// poll/Syslog settings, and locked baseline) to a local JSON file while keeping
/// all SNMP community strings strictly inside the OS native credential vault.
class RigPersistenceService {
  RigPersistenceService({
    CredentialStore? secretVault,
    CredentialStore? credentialStore,
    this.customFilePath,
  }) : _secretVault =
           credentialStore ?? secretVault ?? InMemoryCredentialStore();

  static const int maxRigFileBytes = 4 * 1024 * 1024;
  static const String _communityKeyPrefix = 'show_scout.snmp.community.';

  final CredentialStore _secretVault;
  final String? customFilePath;
  Future<void> _writeQueue = Future<void>.value();
  final Map<String, String> _lastWrittenCommunities = {};

  String get _filePath =>
      customFilePath ??
      p.join(SuitePaths.rootDataDir(), 'show_scout_rig.json');

  static String communitySecretKey(String ipAddress) =>
      '$_communityKeyPrefix${ipAddress.trim()}';

  Future<void> _enqueueWrite(Future<void> Function() task) {
    final next = _writeQueue.then((_) => task(), onError: (_) => task());
    _writeQueue = next.catchError((_) {});
    return next;
  }

  /// Saves non-sensitive rig metadata to JSON atomically (via `.tmp` + rename)
  /// and stores changed SNMP community strings exclusively in the OS credential
  /// vault (never in plaintext JSON). Overlapping calls are serialized.
  Future<void> saveRig(SavedRigState state) {
    return _enqueueWrite(() async {
      final file = File(_filePath);
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }

      // Store only new or changed community strings in the OS Keychain
      for (final target in state.targets) {
        final key = communitySecretKey(target.ipAddress);
        if (_lastWrittenCommunities[key] != target.community) {
          await _secretVault.write(key, target.community);
          _lastWrittenCommunities[key] = target.community;
        }
      }

      // Write ONLY non-sensitive metadata to JSON atomically via temp + rename
      final payload = <String, dynamic>{
        'version': 1,
        'savedAt': DateTime.now().toUtc().toIso8601String(),
        'pollIntervalSeconds': state.pollIntervalSeconds,
        'syslogPort': state.syslogPort,
        'targets': state.targets
            .map(
              (t) => {
                'ipAddress': t.ipAddress,
                'snmpPort': t.snmpPort,
                if (t.customName != null && t.customName!.trim().isNotEmpty)
                  'customName': t.customName!.trim(),
              },
            )
            .toList(),
        if (state.baseline != null) 'baseline': state.baseline!.toJson(),
      };

      const encoder = JsonEncoder.withIndent('  ');
      final tmpFile = File('$_filePath.tmp');
      await tmpFile.writeAsString(encoder.convert(payload), flush: true);
      await tmpFile.rename(_filePath);
    });
  }

  /// Loads the remembered rig from JSON and rehydrates SNMP community strings
  /// from the OS credential vault. Waits for any queued writes to finish first
  /// so reads always observe the latest committed state. Returns `null` if no
  /// valid saved rig exists.
  Future<SavedRigState?> loadRig() async {
    await _writeQueue;
    final file = File(_filePath);
    if (!await file.exists()) return null;

    try {
      final stat = await file.stat();
      if (stat.size <= 0 || stat.size > maxRigFileBytes) return null;

      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;

      final rawTargets = decoded['targets'];
      final targets = <SwitchTargetConfig>[];
      if (rawTargets is List) {
        for (final item in rawTargets) {
          if (item is! Map) continue;
          final ip = item['ipAddress']?.toString().trim() ?? '';
          if (!SnmpParsers.isValidIpv4(ip)) continue;
          final portRaw = (item['snmpPort'] is num)
              ? (item['snmpPort'] as num).toInt()
              : AppConstants.defaultSnmpPort;
          final snmpPort = (portRaw >= 1 && portRaw <= 65535)
              ? portRaw
              : AppConstants.defaultSnmpPort;
          final customName = item['customName']?.toString().trim();

          final storedCommunity =
              await _secretVault.read(communitySecretKey(ip));
          final community =
              (storedCommunity != null && storedCommunity.trim().isNotEmpty)
                  ? storedCommunity.trim()
                  : AppConstants.defaultCommunity;
          if (storedCommunity != null && storedCommunity.trim().isNotEmpty) {
            _lastWrittenCommunities[communitySecretKey(ip)] = community;
          }

          targets.add(
            SwitchTargetConfig(
              ipAddress: ip,
              community: community,
              snmpPort: snmpPort,
              customName: (customName != null && customName.isNotEmpty)
                  ? customName
                  : null,
            ),
          );
        }
      }

      final rawPoll = (decoded['pollIntervalSeconds'] is num)
          ? (decoded['pollIntervalSeconds'] as num).toInt()
          : AppConstants.defaultPollIntervalSeconds;
      final pollInterval = AppConstants.pollIntervalsSeconds.contains(rawPoll)
          ? rawPoll
          : AppConstants.defaultPollIntervalSeconds;

      final rawSyslogPort = (decoded['syslogPort'] is num)
          ? (decoded['syslogPort'] as num).toInt()
          : AppConstants.unprivilegedSyslogPort;
      final syslogPort = AppConstants.syslogPorts.contains(rawSyslogPort)
          ? rawSyslogPort
          : AppConstants.unprivilegedSyslogPort;

      ShowBaseline? baseline;
      if (decoded['baseline'] is Map<String, dynamic>) {
        baseline = ShowBaseline.fromJson(
          decoded['baseline'] as Map<String, dynamic>,
        );
      }

      if (targets.isEmpty && baseline == null) return null;

      return SavedRigState(
        targets: targets,
        pollIntervalSeconds: pollInterval,
        syslogPort: syslogPort,
        baseline: baseline,
      );
    } catch (_) {
      return null;
    }
  }

  /// Removes a single switch's community secret from the OS credential vault.
  Future<void> deleteSwitchSecret(String ipAddress) {
    return _enqueueWrite(() async {
      final key = communitySecretKey(ipAddress);
      _lastWrittenCommunities.remove(key);
      await _secretVault.delete(key);
    });
  }

  /// Clears the saved rig JSON file and removes all stored switch secrets.
  Future<void> clearSavedRig(List<String> switchIps) {
    return _enqueueWrite(() async {
      for (final ip in switchIps) {
        final key = communitySecretKey(ip);
        _lastWrittenCommunities.remove(key);
        await _secretVault.delete(key);
      }
      final file = File(_filePath);
      if (await file.exists()) {
        await file.delete();
      }
      final tmpFile = File('$_filePath.tmp');
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
    });
  }
}
