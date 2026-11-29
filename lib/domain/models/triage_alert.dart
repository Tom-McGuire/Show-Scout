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
/// and What to Check.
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

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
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
