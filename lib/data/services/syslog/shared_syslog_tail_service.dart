import 'dart:async';

import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../../../domain/models/syslog_event.dart';
import 'syslog_listener_service.dart';

/// Tails the Network Suite's cross-process WAL-mode SQLite log database
/// (`shared_logs.db`) written by `Syslog-Server` (and companion tools) with
/// zero UDP port 514 conflicts.
class SharedSyslogTailService {
  SharedSyslogTailService({
    SharedLogDatabase? logDatabase,
  }) : _logDb = logDatabase ?? SharedLogDatabase.instance;

  final SharedLogDatabase _logDb;
  final StreamController<SyslogEvent> _eventController =
      StreamController<SyslogEvent>.broadcast();

  StreamSubscription<void>? _dbSub;
  int _lastSeenLogId = 0;
  bool _isTailing = false;
  bool _pollingInFlight = false;
  bool _dirty = false;

  bool get isTailing => _isTailing;
  bool get isDatabaseReady => _logDb.isInitialized;
  int get lastSeenLogId => _lastSeenLogId;
  Stream<SyslogEvent> get onEvent => _eventController.stream;

  /// Converts a [SharedSyslogEvent] row from `shared_logs.db` into Show Scout's
  /// sanitized [SyslogEvent] model.
  static SyslogEvent fromSharedEvent(SharedSyslogEvent row) {
    final cleanMsg = SyslogMessageParser.sanitizeDisplay(row.message);
    final cleanRaw = row.rawPayload != null
        ? SyslogMessageParser.sanitizeDisplay(row.rawPayload!)
        : cleanMsg;
    return SyslogEvent(
      id: 'shared-log-${row.id ?? row.receivedAtMs}',
      receivedAt: row.receivedAt,
      sourceIp: SyslogMessageParser.sanitizeDisplay(row.sourceIp),
      sourceMac: row.sourceMac,
      facilityCode: row.facility,
      severity: SyslogSeverity.fromCode(row.severity),
      message: cleanMsg,
      rawPayload: cleanRaw,
      hostname: row.hostname != null
          ? SyslogMessageParser.sanitizeDisplay(row.hostname!)
          : null,
      appName: row.appName != null
          ? SyslogMessageParser.sanitizeDisplay(row.appName!)
          : null,
      ingestedBy: row.ingestedBy,
      parsedPortHint: row.parsedPort,
    );
  }

  /// Starts live incremental tailing from `shared_logs.db`.
  ///
  /// When [lookbackWindow] is provided, loads recent events within that window
  /// first so technicians immediately see recent switch/device activity, then
  /// tails all newly inserted rows via `onLogsChanged` + `getEventsAfterId`.
  Future<void> start({
    Duration lookbackWindow = const Duration(minutes: 15),
    int initialLimit = 200,
  }) async {
    if (_isTailing) return;
    if (!_logDb.isInitialized) return;

    _isTailing = true;
    final cutoffMs =
        DateTime.now().subtract(lookbackWindow).millisecondsSinceEpoch;

    try {
      final recent = await _logDb.getRecentEvents(limit: initialLimit);
      // Emit chronologically (oldest -> newest) so flap detection sees true order
      final inWindow = recent
          .where((e) => e.receivedAtMs >= cutoffMs)
          .toList()
          .reversed;
      for (final row in inWindow) {
        if (row.id != null && row.id! > _lastSeenLogId) {
          _lastSeenLogId = row.id!;
        }
        if (!_eventController.isClosed) {
          _eventController.add(fromSharedEvent(row));
        }
      }
      final latestId = await _logDb.getLatestEventId();
      if (latestId > _lastSeenLogId) {
        _lastSeenLogId = latestId;
      }
    } catch (_) {
      // Non-fatal if DB is busy or empty during startup
    }

    _dbSub?.cancel();
    _dbSub = _logDb.onLogsChanged.listen((_) {
      unawaited(pollNewEvents());
    });
  }

  /// Fetches any events inserted after [_lastSeenLogId] and emits them in order.
  /// Drains all pages if more than [limit] rows arrived, and re-runs if a
  /// change notification arrived while a query was already in flight.
  Future<int> pollNewEvents({int limit = 500}) async {
    if (!_isTailing || !_logDb.isInitialized) return 0;
    if (_pollingInFlight) {
      _dirty = true;
      return 0;
    }
    _pollingInFlight = true;
    var count = 0;
    try {
      while (_isTailing && _logDb.isInitialized) {
        _dirty = false;
        final prevLastId = _lastSeenLogId;
        final rows = await _logDb.getEventsAfterId(_lastSeenLogId, limit: limit);
        for (final row in rows) {
          if (row.id != null && row.id! > _lastSeenLogId) {
            _lastSeenLogId = row.id!;
          }
          if (!_eventController.isClosed) {
            _eventController.add(fromSharedEvent(row));
          }
          count++;
        }
        final advanced = _lastSeenLogId > prevLastId;
        final hasMorePages = rows.length >= limit && advanced;
        if (!hasMorePages && !_dirty) {
          break;
        }
      }
    } catch (_) {
      // Resilient to transient SQLite contention
    } finally {
      _pollingInFlight = false;
    }
    return count;
  }

  /// Queries recent historical events directly from `shared_logs.db` for a
  /// specific switch or connected device IP.
  Future<List<SyslogEvent>> queryRecentEventsForIp(
    String sourceIp, {
    int limit = 100,
  }) async {
    if (!_logDb.isInitialized || sourceIp.trim().isEmpty) return const [];
    try {
      final rows = await _logDb.getRecentEvents(
        sourceIp: sourceIp.trim(),
        limit: limit,
      );
      return rows.map(fromSharedEvent).toList();
    } catch (_) {
      return const [];
    }
  }

  void stop() {
    _isTailing = false;
    _dbSub?.cancel();
    _dbSub = null;
  }

  void dispose() {
    stop();
    if (!_eventController.isClosed) {
      _eventController.close();
    }
  }
}
