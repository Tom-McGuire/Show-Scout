/// RFC 5424 / RFC 3164 Syslog severity codes (0 = Emergency .. 7 = Debug).
enum SyslogSeverity {
  emergency(0, 'EMERG'),
  alert(1, 'ALERT'),
  critical(2, 'CRIT'),
  error(3, 'ERR'),
  warning(4, 'WARN'),
  notice(5, 'NOTICE'),
  informational(6, 'INFO'),
  debug(7, 'DEBUG');

  const SyslogSeverity(this.code, this.label);

  final int code;
  final String label;

  static SyslogSeverity fromCode(int code) {
    return switch (code) {
      0 => SyslogSeverity.emergency,
      1 => SyslogSeverity.alert,
      2 => SyslogSeverity.critical,
      3 => SyslogSeverity.error,
      4 => SyslogSeverity.warning,
      5 => SyslogSeverity.notice,
      6 => SyslogSeverity.informational,
      7 => SyslogSeverity.debug,
      _ => SyslogSeverity.informational,
    };
  }
}

/// High-level live-production event classification derived from a Syslog line.
enum SyslogEventCategory {
  linkDown,
  linkUp,
  linkFlap,
  poeFault,
  stpChange,
  hardwareFault,
  opticalWarn,
  companionAlert,
  deviceLog,
  general;

  String get label => switch (this) {
    SyslogEventCategory.linkDown => 'LINK DOWN',
    SyslogEventCategory.linkUp => 'LINK UP',
    SyslogEventCategory.linkFlap => 'FLAPPING',
    SyslogEventCategory.poeFault => 'PoE FAULT',
    SyslogEventCategory.stpChange => 'STP / RING',
    SyslogEventCategory.hardwareFault => 'HARDWARE',
    SyslogEventCategory.opticalWarn => 'OPTICAL / SFP',
    SyslogEventCategory.companionAlert => 'SUITE ALERT',
    SyslogEventCategory.deviceLog => 'DEVICE LOG',
    SyslogEventCategory.general => 'SYSLOG',
  };
}

/// A parsed and port-correlated Syslog event from a switch, connected endpoint
/// device, or companion Network Suite tool (`shared_logs.db` or UDP).
class SyslogEvent {
  const SyslogEvent({
    required this.id,
    required this.receivedAt,
    required this.sourceIp,
    this.sourcePort = 0,
    this.sourceMac,
    required this.facilityCode,
    required this.severity,
    required this.message,
    required this.rawPayload,
    this.hostname,
    this.appName,
    this.ingestedBy,
    this.parsedPortHint,
    this.matchedSwitchIp,
    this.matchedSwitchName,
    this.normalizedPortNumber,
    this.normalizedPortName,
    this.connectedDeviceName,
    this.connectedDeviceMac,
    this.isDeviceLog = false,
    this.category = SyslogEventCategory.general,
    this.plainEnglishSummary,
  });

  final String id;
  final DateTime receivedAt;
  final String sourceIp;
  final int sourcePort;
  final String? sourceMac;
  final int facilityCode;
  final SyslogSeverity severity;
  final String message;
  final String rawPayload;
  final String? hostname;
  final String? appName;
  final String? ingestedBy;
  final String? parsedPortHint;

  // Correlated switch / port / device metadata
  final String? matchedSwitchIp;
  final String? matchedSwitchName;
  final int? normalizedPortNumber;
  final String? normalizedPortName;
  final String? connectedDeviceName;
  final String? connectedDeviceMac;
  final bool isDeviceLog;
  final SyslogEventCategory category;
  final String? plainEnglishSummary;

  SyslogEvent copyWith({
    String? ingestedBy,
    String? matchedSwitchIp,
    String? matchedSwitchName,
    int? normalizedPortNumber,
    String? normalizedPortName,
    String? connectedDeviceName,
    String? connectedDeviceMac,
    bool? isDeviceLog,
    SyslogEventCategory? category,
    String? plainEnglishSummary,
  }) {
    return SyslogEvent(
      id: id,
      receivedAt: receivedAt,
      sourceIp: sourceIp,
      sourcePort: sourcePort,
      sourceMac: sourceMac,
      facilityCode: facilityCode,
      severity: severity,
      message: message,
      rawPayload: rawPayload,
      hostname: hostname,
      appName: appName,
      ingestedBy: ingestedBy ?? this.ingestedBy,
      parsedPortHint: parsedPortHint,
      matchedSwitchIp: matchedSwitchIp ?? this.matchedSwitchIp,
      matchedSwitchName: matchedSwitchName ?? this.matchedSwitchName,
      normalizedPortNumber: normalizedPortNumber ?? this.normalizedPortNumber,
      normalizedPortName: normalizedPortName ?? this.normalizedPortName,
      connectedDeviceName: connectedDeviceName ?? this.connectedDeviceName,
      connectedDeviceMac: connectedDeviceMac ?? this.connectedDeviceMac,
      isDeviceLog: isDeviceLog ?? this.isDeviceLog,
      category: category ?? this.category,
      plainEnglishSummary: plainEnglishSummary ?? this.plainEnglishSummary,
    );
  }
}
