import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/constants.dart';
import '../../../domain/models/syslog_event.dart';

/// Exception thrown when binding the UDP Syslog socket fails (e.g. port 514
/// requires root / `CAP_NET_BIND_SERVICE` on Linux/macOS).
class SyslogBindException implements Exception {
  const SyslogBindException({
    required this.message,
    this.fixCommand,
    this.isPrivilegeError = false,
  });

  final String message;
  final String? fixCommand;
  final bool isPrivilegeError;

  @override
  String toString() => message;
}

/// Abstract Syslog listener interface for dependency injection and unit testing.
abstract class SyslogListener {
  bool get isListening;
  int? get boundPort;
  Stream<SyslogEvent> get onEvent;

  Future<void> start({
    String bindAddress = '0.0.0.0',
    int port = AppConstants.unprivilegedSyslogPort,
  });

  Future<void> stop();
  void dispose();
}

/// Defensive RFC 3164 & RFC 5424 Syslog parser.
class SyslogMessageParser {
  SyslogMessageParser._();

  /// Maximum raw Syslog datagram characters accepted (64 KB) to prevent DoS.
  static const int maxPayloadChars = 65536;

  static final RegExp _rfc5424Pattern = RegExp(
    r'^<(\d{1,3})>1\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)(?:\s+((?:\[(?:\\\]|[^\]])*\])+|-))?(?:\s+(.*))?$',
    dotAll: true,
  );

  static final RegExp _rfc3164Pattern = RegExp(
    r'^<(\d{1,3})>([A-Za-z]{3}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2})\s+(\S+)\s+(.*)$',
    dotAll: true,
  );

  static final RegExp _priPattern = RegExp(r'^<(\d{1,3})>(.*)$', dotAll: true);

  static final RegExp _tagPattern = RegExp(
    r'^([a-zA-Z0-9_\-\./]+)(?:\[(\d+)\])?:\s*(.*)$',
    dotAll: true,
  );

  /// Strips bidirectional override spoofing, zero-width chars, and control bytes.
  static String sanitizeDisplay(String text) {
    final bounded = text.length > maxPayloadChars
        ? text.substring(0, maxPayloadChars)
        : text;
    return bounded
        .replaceAll(RegExp(r'[\u202A-\u202E\u2066-\u2069]'), '')
        .replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '')
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '');
  }

  static String? _sanitizeNullable(String? text) {
    if (text == null || text.trim().isEmpty || text.trim() == '-') return null;
    return sanitizeDisplay(text.trim());
  }

  static int _seq = 0;

  /// Parses an untrusted raw UDP Syslog payload into a [SyslogEvent].
  static SyslogEvent parse({
    required String raw,
    required String sourceIp,
    int sourcePort = 0,
    DateTime? receivedAt,
  }) {
    final ts = receivedAt ?? DateTime.now();
    final boundedRaw = raw.length > maxPayloadChars
        ? raw.substring(0, maxPayloadChars)
        : raw;
    final trimmed = boundedRaw.trim();
    final eventId = 'syslog-${ts.millisecondsSinceEpoch}-${++_seq}';
    final cleanIp = sanitizeDisplay(sourceIp);

    // 1. RFC 5424
    final m5424 = _rfc5424Pattern.firstMatch(trimmed);
    if (m5424 != null) {
      final pri = int.tryParse(m5424.group(1) ?? '');
      if (pri != null && pri >= 0 && pri <= 191) {
        var msgBody = m5424.group(8) ?? '';
        // Strip RFC 5424 UTF-8 BOM prefix if present before sanitizing
        if (msgBody.startsWith('\uFEFF')) {
          msgBody = msgBody.substring(1);
        }
        return SyslogEvent(
          id: eventId,
          receivedAt: ts,
          sourceIp: cleanIp,
          sourcePort: sourcePort,
          facilityCode: pri >> 3,
          severity: SyslogSeverity.fromCode(pri & 0x07),
          hostname: _sanitizeNullable(m5424.group(3)),
          appName: _sanitizeNullable(m5424.group(4)),
          message: sanitizeDisplay(msgBody.trim()),
          rawPayload: sanitizeDisplay(boundedRaw),
        );
      }
    }

    // 2. RFC 3164 (BSD Syslog)
    final m3164 = _rfc3164Pattern.firstMatch(trimmed);
    if (m3164 != null) {
      final pri = int.tryParse(m3164.group(1) ?? '');
      if (pri != null && pri >= 0 && pri <= 191) {
        final hostname = _sanitizeNullable(m3164.group(3));
        final rest = m3164.group(4) ?? '';
        String? appName;
        String message = rest;
        final tagMatch = _tagPattern.firstMatch(rest);
        if (tagMatch != null) {
          appName = _sanitizeNullable(tagMatch.group(1));
          message = tagMatch.group(3) ?? '';
        }
        return SyslogEvent(
          id: eventId,
          receivedAt: ts,
          sourceIp: cleanIp,
          sourcePort: sourcePort,
          facilityCode: pri >> 3,
          severity: SyslogSeverity.fromCode(pri & 0x07),
          hostname: hostname,
          appName: appName,
          message: sanitizeDisplay(message.trim()),
          rawPayload: sanitizeDisplay(boundedRaw),
        );
      }
    }

    // 3. Fallback <PRI> + message (common on Cisco/Netgear switches without timestamp)
    final mPri = _priPattern.firstMatch(trimmed);
    if (mPri != null) {
      final pri = int.tryParse(mPri.group(1) ?? '');
      if (pri != null && pri >= 0 && pri <= 191) {
        final rest = (mPri.group(2) ?? '').trim();
        String? appName;
        String message = rest;
        final tagMatch = _tagPattern.firstMatch(rest);
        if (tagMatch != null) {
          appName = _sanitizeNullable(tagMatch.group(1));
          message = tagMatch.group(3) ?? '';
        }
        return SyslogEvent(
          id: eventId,
          receivedAt: ts,
          sourceIp: cleanIp,
          sourcePort: sourcePort,
          facilityCode: pri >> 3,
          severity: SyslogSeverity.fromCode(pri & 0x07),
          appName: appName,
          message: sanitizeDisplay(message.trim()),
          rawPayload: sanitizeDisplay(boundedRaw),
        );
      }
    }

    // 4. Plain text fallback
    return SyslogEvent(
      id: eventId,
      receivedAt: ts,
      sourceIp: cleanIp,
      sourcePort: sourcePort,
      facilityCode: 1,
      severity: SyslogSeverity.informational,
      message: sanitizeDisplay(trimmed),
      rawPayload: sanitizeDisplay(boundedRaw),
    );
  }
}

/// Embedded UDP Syslog listener (`RawDatagramSocket`) for port 514 / 5140.
class SyslogListenerService implements SyslogListener {
  RawDatagramSocket? _socket;
  int? _boundPort;
  final StreamController<SyslogEvent> _controller =
      StreamController<SyslogEvent>.broadcast();

  @override
  bool get isListening => _socket != null;

  @override
  int? get boundPort => _boundPort;

  @override
  Stream<SyslogEvent> get onEvent => _controller.stream;

  @override
  Future<void> start({
    String bindAddress = '0.0.0.0',
    int port = AppConstants.unprivilegedSyslogPort,
  }) async {
    await stop();
    try {
      final addr = bindAddress == '0.0.0.0'
          ? InternetAddress.anyIPv4
          : InternetAddress(bindAddress);
      _socket = await RawDatagramSocket.bind(addr, port, reuseAddress: false);
      _boundPort = _socket!.port;

      _socket!.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = _socket?.receive();
          if (datagram == null || datagram.data.isEmpty) return;

          final raw = utf8.decode(datagram.data, allowMalformed: true);
          final parsed = SyslogMessageParser.parse(
            raw: raw,
            sourceIp: datagram.address.address,
            sourcePort: datagram.port,
          );
          if (!_controller.isClosed) {
            _controller.add(parsed);
          }
        },
        onError: (_) {
          // Ignore malformed socket read glitches so listener stays resilient.
        },
      );
    } on SocketException catch (e) {
      final isPriv = port < 1024 &&
          (e.osError?.errorCode == 13 ||
              e.message.toLowerCase().contains('permission denied') ||
              e.message.toLowerCase().contains('access denied'));
      String? fixCmd;
      if (isPriv) {
        if (Platform.isLinux) {
          fixCmd =
              'sudo setcap cap_net_bind_service=+ep "${Platform.resolvedExecutable}"';
        } else if (Platform.isMacOS) {
          fixCmd = 'sudo "${Platform.resolvedExecutable}"';
        }
      }
      throw SyslogBindException(
        message: isPriv
            ? 'UDP port $port requires elevated privileges (${e.message}). Switch to port 5140 or grant bind permission.'
            : 'Failed to bind Syslog UDP $bindAddress:$port (${e.message})',
        fixCommand: fixCmd,
        isPrivilegeError: isPriv,
      );
    }
  }

  @override
  Future<void> stop() async {
    _socket?.close();
    _socket = null;
    _boundPort = null;
  }

  @override
  void dispose() {
    _socket?.close();
    _socket = null;
    _boundPort = null;
    if (!_controller.isClosed) {
      _controller.close();
    }
  }
}
