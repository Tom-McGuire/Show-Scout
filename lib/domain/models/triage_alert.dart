/// Severity levels for technician-friendly Show Scout alerts.
enum AlertSeverity {
  critical,
  warning,
  info;

  String get label => switch (this) {
    AlertSeverity.critical => 'CRITICAL',
    AlertSeverity.warning => 'WARNING',
    AlertSeverity.info => 'INFO',
  };
}

/// Plain-English triage alert answering What Happened, Likely Show Impact,
/// and What to Check, with lifecycle timestamps (`firstSeen`, `lastSeen`,
/// `clearedAt`).
class TriageAlert {
  const TriageAlert({
    required this.id,
    required this.dedupeKey,
    required this.timestamp,
    required this.severity,
    required this.switchIp,
    required this.switchName,
    this.portNumber,
    this.portName,
    this.deviceName,
    required this.headline,
    required this.showImpact,
    required this.whatToCheck,
    this.source = 'SNMP',
    this.rawDetail,
    this.firstSeen,
    this.lastSeen,
    this.clearedAt,
    this.isDeltaTriggered = false,
  });

  final String id;
  final String dedupeKey;
  final DateTime timestamp;
  final AlertSeverity severity;
  final String switchIp;
  final String switchName;
  final int? portNumber;
  final String? portName;
  final String? deviceName;
  final String headline;
  final String showImpact;
  final String whatToCheck;
  final String source;
  final String? rawDetail;
  final DateTime? firstSeen;
  final DateTime? lastSeen;
  final DateTime? clearedAt;

  /// True for transient single-poll delta events (e.g. switch reboot, STP TCN,
  /// CRC burst) that should be held active for a hold window before retiring
  /// to the resolved history list.
  final bool isDeltaTriggered;

  DateTime get effectiveFirstSeen => firstSeen ?? timestamp;
  DateTime get effectiveLastSeen => lastSeen ?? timestamp;
  bool get isResolved => clearedAt != null;

  TriageAlert copyWith({
    String? id,
    String? dedupeKey,
    DateTime? timestamp,
    AlertSeverity? severity,
    String? switchIp,
    String? switchName,
    int? portNumber,
    String? portName,
    String? deviceName,
    String? headline,
    String? showImpact,
    String? whatToCheck,
    String? source,
    String? rawDetail,
    DateTime? firstSeen,
    DateTime? lastSeen,
    DateTime? clearedAt,
    bool clearClearedAt = false,
    bool? isDeltaTriggered,
  }) {
    return TriageAlert(
      id: id ?? this.id,
      dedupeKey: dedupeKey ?? this.dedupeKey,
      timestamp: timestamp ?? this.timestamp,
      severity: severity ?? this.severity,
      switchIp: switchIp ?? this.switchIp,
      switchName: switchName ?? this.switchName,
      portNumber: portNumber ?? this.portNumber,
      portName: portName ?? this.portName,
      deviceName: deviceName ?? this.deviceName,
      headline: headline ?? this.headline,
      showImpact: showImpact ?? this.showImpact,
      whatToCheck: whatToCheck ?? this.whatToCheck,
      source: source ?? this.source,
      rawDetail: rawDetail ?? this.rawDetail,
      firstSeen: firstSeen ?? this.firstSeen,
      lastSeen: lastSeen ?? this.lastSeen,
      clearedAt: clearClearedAt ? null : (clearedAt ?? this.clearedAt),
      isDeltaTriggered: isDeltaTriggered ?? this.isDeltaTriggered,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'dedupeKey': dedupeKey,
    'timestamp': timestamp.toIso8601String(),
    'firstSeen': effectiveFirstSeen.toIso8601String(),
    'lastSeen': effectiveLastSeen.toIso8601String(),
    if (clearedAt != null) 'clearedAt': clearedAt!.toIso8601String(),
    'severity': severity.label,
    'switchIp': switchIp,
    'switchName': switchName,
    'portNumber': portNumber,
    'portName': portName,
    'deviceName': deviceName,
    'headline': headline,
    'showImpact': showImpact,
    'whatToCheck': whatToCheck,
    'source': source,
    if (rawDetail != null) 'rawDetail': rawDetail,
  };
}
