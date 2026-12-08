import '../../domain/models/triage_alert.dart';

/// Manages the lifecycle of SNMP, Baseline, and Syslog triage alerts:
/// - Preserves `firstSeen` / `lastSeen` across consecutive polls.
/// - Holds transient delta-triggered alerts (switch reboot, STP TCN, CRC burst)
///   active for [deltaHoldDuration] (default 5 minutes) so operators never miss
///   a brief fault between 5-second polls.
/// - Retires cleared alerts into a bounded [resolvedAlerts] history list.
/// - Automatically clears `syslog:<ip>:down:<port>` alerts when a matching
///   `linkUp` event arrives for the same switch and port.
class AlertLifecycleManager {
  AlertLifecycleManager({
    this.deltaHoldDuration = const Duration(minutes: 5),
    this.maxHistoryEntries = 200,
  });

  final Duration deltaHoldDuration;
  final int maxHistoryEntries;

  final Map<String, TriageAlert> _snmpAndBaselineByKey = {};
  final Map<String, TriageAlert> _syslogByKey = {};
  final List<TriageAlert> _resolvedHistory = [];

  List<TriageAlert> get activeAlerts {
    final combined = <TriageAlert>[
      ..._snmpAndBaselineByKey.values,
      ..._syslogByKey.values,
    ];
    combined.sort((a, b) {
      final sevCmp = a.severity.index.compareTo(b.severity.index);
      if (sevCmp != 0) return sevCmp;
      return b.effectiveLastSeen.compareTo(a.effectiveLastSeen);
    });
    return combined;
  }

  List<TriageAlert> get resolvedAlerts => List.unmodifiable(_resolvedHistory);

  Map<String, TriageAlert> get activeSyslogAlertsByKey =>
      Map.unmodifiable(_syslogByKey);

  /// Reconciles freshly evaluated SNMP and Baseline alerts against active state.
  void reconcilePollAlerts(
    List<TriageAlert> freshAlerts, {
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final freshByKey = <String, TriageAlert>{
      for (final a in freshAlerts) a.dedupeKey: a,
    };

    // Update or insert currently firing alerts
    for (final entry in freshByKey.entries) {
      final existing = _snmpAndBaselineByKey[entry.key];
      final incoming = entry.value;
      _snmpAndBaselineByKey[entry.key] = incoming.copyWith(
        firstSeen: existing?.effectiveFirstSeen ?? incoming.effectiveFirstSeen,
        lastSeen: ts,
        clearClearedAt: true,
      );
    }

    // Check previously active alerts that are no longer firing on this poll
    final toRetire = <String>[];
    for (final entry in _snmpAndBaselineByKey.entries) {
      if (freshByKey.containsKey(entry.key)) continue;
      final existing = entry.value;
      if (existing.isDeltaTriggered &&
          ts.difference(existing.effectiveLastSeen) < deltaHoldDuration) {
        // Hold transient delta alert active so the operator sees it
        continue;
      }
      toRetire.add(entry.key);
    }

    for (final key in toRetire) {
      final retired = _snmpAndBaselineByKey.remove(key);
      if (retired != null) {
        _recordResolved(retired.copyWith(clearedAt: ts));
      }
    }
  }

  /// Inserts or updates a Syslog-derived triage alert.
  void upsertSyslogAlert(TriageAlert alert, {DateTime? now}) {
    final ts = now ?? alert.timestamp;
    final existing = _syslogByKey[alert.dedupeKey];
    _syslogByKey[alert.dedupeKey] = alert.copyWith(
      firstSeen: existing?.effectiveFirstSeen ?? alert.effectiveFirstSeen,
      lastSeen: ts,
      clearClearedAt: true,
    );
  }

  /// Clears any active Syslog `linkDown` alert for [switchIp] + [portNumber]
  /// when a matching `linkUp` event arrives, moving it to [resolvedAlerts].
  bool clearLinkDownForPort({
    required String switchIp,
    int? portNumber,
    DateTime? now,
  }) {
    final key = 'syslog:$switchIp:down:${portNumber ?? 0}';
    final removed = _syslogByKey.remove(key);
    if (removed == null) return false;
    _recordResolved(removed.copyWith(clearedAt: now ?? DateTime.now()));
    return true;
  }

  /// Removes all active alerts for a switch that was removed from the rig.
  void removeForSwitch(String switchIp) {
    _snmpAndBaselineByKey.removeWhere((_, a) => a.switchIp == switchIp);
    _syslogByKey.removeWhere((_, a) => a.switchIp == switchIp);
  }

  /// Clears all active alerts and resolved history.
  void clearAll() {
    _snmpAndBaselineByKey.clear();
    _syslogByKey.clear();
    _resolvedHistory.clear();
  }

  void _recordResolved(TriageAlert resolved) {
    _resolvedHistory.insert(0, resolved);
    if (_resolvedHistory.length > maxHistoryEntries) {
      _resolvedHistory.removeRange(maxHistoryEntries, _resolvedHistory.length);
    }
  }
}
