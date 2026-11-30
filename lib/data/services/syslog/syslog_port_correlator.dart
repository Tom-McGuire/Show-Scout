import '../../../core/constants.dart';
import '../../../domain/models/connected_port_device.dart';
import '../../../domain/models/monitored_switch.dart';
import '../../../domain/models/switch_port_telemetry.dart';
import '../../../domain/models/syslog_event.dart';
import '../../../domain/models/triage_alert.dart';

/// Result of correlating an incoming Syslog event against the live switch rig.
class SyslogCorrelationResult {
  const SyslogCorrelationResult({
    required this.event,
    this.alert,
  });

  final SyslogEvent event;
  final TriageAlert? alert;
}

/// Vendor port regex normalizer, 60-second flap detector, connected device log
/// matcher, and Plain-English triage rule engine for Syslog Correlation.
class SyslogPortCorrelator {
  SyslogPortCorrelator({
    this.flapThreshold = AppConstants.flapThresholdCount,
    this.flapWindow = AppConstants.flapWindowDuration,
  });

  final int flapThreshold;
  final Duration flapWindow;

  /// Sliding window of link transition timestamps keyed by `<switchIp>:<port>`.
  final Map<String, List<DateTime>> _flapHistory = {};

  /// Clears accumulated flapping history (e.g. when clearing alerts or exiting Demo).
  void resetFlapHistory() => _flapHistory.clear();

  // --- Vendor Port Regex Patterns ---
  static final RegExp _ciscoLongPort = RegExp(
    r'\b(?:TenGigabitEthernet|GigabitEthernet|FastEthernet|Ethernet|Te|Gi|Fa|Eth)\s*(?:\d+/){1,2}(\d+)\b',
    caseSensitive: false,
  );
  static final RegExp _ciscoShortPort = RegExp(
    r'\b(?:gi|te|fa|ge|eth)(\d+)\b',
    caseSensitive: false,
  );
  static final RegExp _netgearSlashPort = RegExp(
    r'(?:interface|port|unit)?\s*\b\d+/(?:\d+/)?(\d+)\b',
    caseSensitive: false,
  );
  static final RegExp _luminexOrGenericPort = RegExp(
    r'\b(?:sfp\+?|port)\s*#?(\d+)\b',
    caseSensitive: false,
  );

  /// Normalizes a vendor-specific interface token from [message] into a
  /// physical port number and raw matched token, or `null` if none found.
  static ({int portNumber, String rawToken})? extractPort(String message) {
    if (message.isEmpty) return null;

    for (final pattern in [
      _ciscoLongPort,
      _luminexOrGenericPort,
      _ciscoShortPort,
      _netgearSlashPort,
    ]) {
      final match = pattern.firstMatch(message);
      if (match != null) {
        final num = int.tryParse(match.group(1) ?? '');
        if (num != null && num > 0 && num <= 512) {
          return (portNumber: num, rawToken: match.group(0)!.trim());
        }
      }
    }
    return null;
  }

  /// Correlates [rawEvent] against [switches], updating flap counters and
  /// producing a Plain-English [TriageAlert] for switch/suite faults, or
  /// tagging endpoint messages as non-alarming `deviceLog` entries for the
  /// port's `DEVICE LOG` tab.
  SyslogCorrelationResult correlate(
    SyslogEvent rawEvent,
    List<MonitoredSwitch> switches,
  ) {
    final msg = rawEvent.message;
    final lower = msg.toLowerCase();
    final appLower = (rawEvent.appName ?? '').toLowerCase();
    final ingestedLower = (rawEvent.ingestedBy ?? '').toLowerCase();

    // 1. Companion Suite Alerts (ARP-Scout / IGMP-Tester / Multicast-Scout)
    final companionTag = _detectCompanionTool(appLower, ingestedLower);
    if (companionTag != null) {
      final isCritical = rawEvent.severity.code <= SyslogSeverity.error.code ||
          lower.contains('conflict') ||
          lower.contains('spoof') ||
          lower.contains('no querier');
      final enriched = rawEvent.copyWith(
        category: SyslogEventCategory.companionAlert,
        plainEnglishSummary: '$companionTag Alert: $msg',
      );
      final isArp = companionTag == 'ARP-Scout';
      final alert = TriageAlert(
        id: 'syslog-suite-${rawEvent.id}',
        dedupeKey: 'suite:${companionTag.toLowerCase()}:${msg.hashCode}',
        timestamp: rawEvent.receivedAt,
        severity: isCritical ? AlertSeverity.critical : AlertSeverity.warning,
        switchIp: rawEvent.sourceIp,
        switchName: companionTag,
        headline: '$companionTag: $msg',
        showImpact: isArp
            ? 'IP/MAC conflict can cause intermittent console or node dropouts.'
            : 'Multicast IGMP anomaly can disrupt sACN, Dante, or NDI streams.',
        whatToCheck: isArp
            ? 'Check for duplicate static IPs or rogue DHCP servers on the show VLAN.'
            : 'Verify IGMP Snooping & active IGMP Querier on the Core Switch.',
        source: 'Syslog ($companionTag)',
        rawDetail: rawEvent.rawPayload,
      );
      return SyslogCorrelationResult(event: enriched, alert: alert);
    }

    // 2. Match source IP or hostname to a MonitoredSwitch
    MonitoredSwitch? matchedSwitch;
    for (final sw in switches) {
      if (sw.ipAddress == rawEvent.sourceIp) {
        matchedSwitch = sw;
        break;
      }
    }
    if (matchedSwitch == null && rawEvent.hostname != null) {
      final hostLower = rawEvent.hostname!.toLowerCase();
      for (final sw in switches) {
        if (sw.friendlyName.toLowerCase() == hostLower ||
            (sw.sysName?.toLowerCase() == hostLower)) {
          matchedSwitch = sw;
          break;
        }
      }
    }

    // 3. If not a switch, check if the log came from a Connected Port Device!
    //    Endpoint logs populate the port's `DEVICE LOG` tab and intentionally
    //    do NOT trigger system error alerts in the UI.
    if (matchedSwitch == null) {
      final endpointMatch = _matchConnectedDevice(rawEvent, switches);
      if (endpointMatch != null) {
        return SyslogCorrelationResult(
          event: rawEvent.copyWith(
            matchedSwitchIp: endpointMatch.sw.ipAddress,
            matchedSwitchName: endpointMatch.sw.friendlyName,
            normalizedPortNumber: endpointMatch.port.portNumber,
            normalizedPortName: endpointMatch.port.portName,
            connectedDeviceName: endpointMatch.device.displayName,
            connectedDeviceMac: endpointMatch.device.macAddress,
            isDeviceLog: true,
            category: SyslogEventCategory.deviceLog,
            plainEnglishSummary:
                '${endpointMatch.device.displayName}: ${rawEvent.message}',
          ),
          alert: null,
        );
      }
    }

    final switchName =
        matchedSwitch?.friendlyName ?? rawEvent.hostname ?? rawEvent.sourceIp;
    final switchIp = matchedSwitch?.ipAddress ?? rawEvent.sourceIp;

    // 4. Extract & normalize port number (preferring parsedPortHint if numeric)
    final portMatch = _resolvePortFromEvent(rawEvent);
    SwitchPortTelemetry? matchedPort;
    if (matchedSwitch != null && portMatch != null) {
      for (final p in matchedSwitch.ports) {
        if (p.portName.toLowerCase() == portMatch.rawToken.toLowerCase() ||
            p.portNumber == portMatch.portNumber) {
          matchedPort = p;
          break;
        }
      }
    }

    final portNum = matchedPort?.portNumber ?? portMatch?.portNumber;
    final portName = matchedPort?.portName ??
        (portNum != null ? 'Port $portNum' : portMatch?.rawToken);
    final deviceName = matchedPort?.primaryDeviceLabel;
    final devSuffix =
        deviceName != null && deviceName != 'Unused' ? ' ($deviceName)' : '';

    // 5. Classify switch events & evaluate Plain-English triage rules
    final isPoeFault = (lower.contains('poe') ||
            lower.contains('ilpower') ||
            lower.contains('power_denied')) &&
        (lower.contains('fault') ||
            lower.contains('overload') ||
            lower.contains('denied') ||
            lower.contains('short') ||
            lower.contains('shut') ||
            lower.contains('exceed'));

    if (isPoeFault) {
      final headline =
          'PoE Overload/Fault on $switchName ${portName ?? 'Chassis'}$devSuffix';
      return SyslogCorrelationResult(
        event: rawEvent.copyWith(
          matchedSwitchIp: switchIp,
          matchedSwitchName: switchName,
          normalizedPortNumber: portNum,
          normalizedPortName: portName,
          connectedDeviceName: deviceName,
          category: SyslogEventCategory.poeFault,
          plainEnglishSummary: headline,
        ),
        alert: TriageAlert(
          id: 'syslog-poe-${rawEvent.id}',
          dedupeKey: 'syslog:$switchIp:poe:${portNum ?? 0}',
          timestamp: rawEvent.receivedAt,
          severity: AlertSeverity.critical,
          switchIp: switchIp,
          switchName: switchName,
          portNumber: portNum,
          portName: portName,
          deviceName: deviceName,
          headline: headline,
          showImpact:
              '${deviceName ?? 'Connected PoE device'} lost power or was denied PoE budget.',
          whatToCheck:
              'Unplug shorted/faulty cable on ${portName ?? switchName} or reduce switch PoE load.',
          source: 'Syslog',
          rawDetail: rawEvent.message,
        ),
      );
    }

    final isOpticalWarn = (lower.contains('sfp') ||
            lower.contains('optical') ||
            lower.contains('transceiver') ||
            lower.contains('dom')) &&
        (lower.contains('low') ||
            lower.contains('warn') ||
            lower.contains('fail') ||
            lower.contains('rx') ||
            lower.contains('alarm'));

    if (isOpticalWarn) {
      final headline =
          'Optical / SFP Warning on $switchName ${portName ?? 'Uplink'}$devSuffix';
      return SyslogCorrelationResult(
        event: rawEvent.copyWith(
          matchedSwitchIp: switchIp,
          matchedSwitchName: switchName,
          normalizedPortNumber: portNum,
          normalizedPortName: portName,
          connectedDeviceName: deviceName,
          category: SyslogEventCategory.opticalWarn,
          plainEnglishSummary: headline,
        ),
        alert: TriageAlert(
          id: 'syslog-opt-${rawEvent.id}',
          dedupeKey: 'syslog:$switchIp:opt:${portNum ?? 0}',
          timestamp: rawEvent.receivedAt,
          severity: AlertSeverity.warning,
          switchIp: switchIp,
          switchName: switchName,
          portNumber: portNum,
          portName: portName,
          deviceName: deviceName,
          headline: headline,
          showImpact:
              'Fiber link on ${portName ?? switchName} reported degraded optical levels or transceiver fault.',
          whatToCheck:
              'Clean fiber end-faces, check bend radius, or reseat SFP module on ${portName ?? switchName}.',
          source: 'Syslog',
          rawDetail: rawEvent.message,
        ),
      );
    }

    final isStpEvent = lower.contains('stp') ||
        lower.contains('rstp') ||
        lower.contains('spanning') ||
        lower.contains('topology change') ||
        lower.contains('loopguard') ||
        lower.contains('loop guard') ||
        lower.contains('loop detected') ||
        lower.contains('bpduguard') ||
        lower.contains('root guard');

    if (isStpEvent) {
      final headline =
          'Ring / STP Event on $switchName${portName != null ? ' $portName' : ''}';
      return SyslogCorrelationResult(
        event: rawEvent.copyWith(
          matchedSwitchIp: switchIp,
          matchedSwitchName: switchName,
          normalizedPortNumber: portNum,
          normalizedPortName: portName,
          connectedDeviceName: deviceName,
          category: SyslogEventCategory.stpChange,
          plainEnglishSummary: headline,
        ),
        alert: TriageAlert(
          id: 'syslog-stp-${rawEvent.id}',
          dedupeKey: 'syslog:$switchIp:stp:${portNum ?? 0}',
          timestamp: rawEvent.receivedAt,
          severity: AlertSeverity.critical,
          switchIp: switchIp,
          switchName: switchName,
          portNumber: portNum,
          portName: portName,
          deviceName: deviceName,
          headline: headline,
          showImpact:
              'Ring topology change or loop guard can cause 1–3s audio/lighting dropouts.',
          whatToCheck:
              'Inspect ring fiber/copper uplinks on $switchName for accidental loops or loose transceivers.',
          source: 'Syslog',
          rawDetail: rawEvent.message,
        ),
      );
    }

    final isHardwareFault = (lower.contains('fan') &&
            (lower.contains('fail') ||
                lower.contains('fault') ||
                lower.contains('stop'))) ||
        ((lower.contains('psu') || lower.contains('power supply')) &&
            (lower.contains('fail') ||
                lower.contains('fault') ||
                lower.contains('down'))) ||
        ((lower.contains('temp') || lower.contains('thermal')) &&
            (lower.contains('high') ||
                lower.contains('crit') ||
                lower.contains('exceed') ||
                lower.contains('overheat')));

    if (isHardwareFault) {
      final headline = 'Hardware / Thermal Fault on $switchName';
      return SyslogCorrelationResult(
        event: rawEvent.copyWith(
          matchedSwitchIp: switchIp,
          matchedSwitchName: switchName,
          category: SyslogEventCategory.hardwareFault,
          plainEnglishSummary: headline,
        ),
        alert: TriageAlert(
          id: 'syslog-hw-${rawEvent.id}',
          dedupeKey: 'syslog:$switchIp:hw',
          timestamp: rawEvent.receivedAt,
          severity: AlertSeverity.critical,
          switchIp: switchIp,
          switchName: switchName,
          headline: headline,
          showImpact:
              '$switchName risks thermal shutdown or power loss during the show.',
          whatToCheck:
              'Check rack ventilation, fan vents, and redundant PSU power on $switchName.',
          source: 'Syslog',
          rawDetail: rawEvent.message,
        ),
      );
    }

    final isLinkDown = (lower.contains('link') ||
            lower.contains('updown') ||
            lower.contains('lineproto') ||
            lower.contains('state')) &&
        (lower.contains(' down') ||
            lower.contains('to down') ||
            lower.endsWith('down'));
    final isLinkUp = (lower.contains('link') ||
            lower.contains('updown') ||
            lower.contains('lineproto') ||
            lower.contains('state')) &&
        (lower.contains(' up') ||
            lower.contains('to up') ||
            lower.endsWith('up')) &&
        !isLinkDown;

    if (isLinkDown || isLinkUp) {
      final flapKey = '$switchIp:${portNum ?? portName ?? 'unknown'}';
      final history = _flapHistory.putIfAbsent(flapKey, () => <DateTime>[]);
      final cutoff = rawEvent.receivedAt.subtract(flapWindow);
      history.removeWhere((t) => t.isBefore(cutoff));
      history.add(rawEvent.receivedAt);

      if (history.length >= flapThreshold) {
        final headline =
            'Intermittent Cable: $switchName ${portName ?? 'Port'}$devSuffix (${history.length} flaps in ${flapWindow.inSeconds}s)';
        return SyslogCorrelationResult(
          event: rawEvent.copyWith(
            matchedSwitchIp: switchIp,
            matchedSwitchName: switchName,
            normalizedPortNumber: portNum,
            normalizedPortName: portName,
            connectedDeviceName: deviceName,
            category: SyslogEventCategory.linkFlap,
            plainEnglishSummary: headline,
          ),
          alert: TriageAlert(
            id: 'syslog-flap-${rawEvent.id}',
            dedupeKey: 'syslog:$switchIp:flap:${portNum ?? 0}',
            timestamp: rawEvent.receivedAt,
            severity: AlertSeverity.warning,
            switchIp: switchIp,
            switchName: switchName,
            portNumber: portNum,
            portName: portName,
            deviceName: deviceName,
            headline: headline,
            showImpact:
                'Repeated millisecond link drops on ${deviceName ?? portName ?? switchName} will break Dante clocks and DMX/sACN output.',
            whatToCheck:
                'Replace patch cable, check etherCON barrel, or clean/reseat SFP on ${portName ?? switchName}.',
            source: 'Syslog',
            rawDetail: rawEvent.message,
          ),
        );
      }

      if (isLinkDown) {
        final headline =
            '$switchName ${portName ?? 'Port'}$devSuffix Link Down';
        return SyslogCorrelationResult(
          event: rawEvent.copyWith(
            matchedSwitchIp: switchIp,
            matchedSwitchName: switchName,
            normalizedPortNumber: portNum,
            normalizedPortName: portName,
            connectedDeviceName: deviceName,
            category: SyslogEventCategory.linkDown,
            plainEnglishSummary: headline,
          ),
          alert: TriageAlert(
            id: 'syslog-down-${rawEvent.id}',
            dedupeKey: 'syslog:$switchIp:down:${portNum ?? 0}',
            timestamp: rawEvent.receivedAt,
            severity: AlertSeverity.warning,
            switchIp: switchIp,
            switchName: switchName,
            portNumber: portNum,
            portName: portName,
            deviceName: deviceName,
            headline: headline,
            showImpact:
                '${deviceName ?? 'Device on ${portName ?? switchName}'} lost Ethernet link.',
            whatToCheck:
                'Check etherCON / fiber patch and power to ${deviceName ?? portName ?? switchName}.',
            source: 'Syslog',
            rawDetail: rawEvent.message,
          ),
        );
      }

      return SyslogCorrelationResult(
        event: rawEvent.copyWith(
          matchedSwitchIp: switchIp,
          matchedSwitchName: switchName,
          normalizedPortNumber: portNum,
          normalizedPortName: portName,
          connectedDeviceName: deviceName,
          category: SyslogEventCategory.linkUp,
          plainEnglishSummary:
              '$switchName ${portName ?? 'Port'}$devSuffix Link Up',
        ),
      );
    }

    return SyslogCorrelationResult(
      event: rawEvent.copyWith(
        matchedSwitchIp: matchedSwitch?.ipAddress,
        matchedSwitchName: matchedSwitch?.friendlyName,
        normalizedPortNumber: portNum,
        normalizedPortName: portName,
        connectedDeviceName: deviceName,
      ),
    );
  }

  static String? _detectCompanionTool(String appLower, String ingestedLower) {
    if (appLower == 'arp-scout' || ingestedLower == 'arp-scout') {
      return 'ARP-Scout';
    }
    if (appLower == 'igmp-tester' || ingestedLower == 'igmp-tester') {
      return 'IGMP-Tester';
    }
    if (appLower == 'multicast-scout' || ingestedLower == 'multicast-scout') {
      return 'Multicast-Scout';
    }
    return null;
  }

  static ({int portNumber, String rawToken})? _resolvePortFromEvent(
    SyslogEvent ev,
  ) {
    if (ev.parsedPortHint != null && ev.parsedPortHint!.trim().isNotEmpty) {
      final hint = ev.parsedPortHint!.trim();
      final directNum = int.tryParse(hint);
      if (directNum != null && directNum > 0 && directNum <= 512) {
        return (portNumber: directNum, rawToken: 'Port $directNum');
      }
      final extracted = extractPort(hint);
      if (extracted != null) return extracted;
    }
    return extractPort(ev.message);
  }

  static ({
    MonitoredSwitch sw,
    SwitchPortTelemetry port,
    ConnectedPortDevice device,
  })? _matchConnectedDevice(
    SyslogEvent rawEvent,
    List<MonitoredSwitch> switches,
  ) {
    final srcIp = rawEvent.sourceIp.trim();
    final srcMac = rawEvent.sourceMac?.trim().toUpperCase();
    final hostLower = rawEvent.hostname?.trim().toLowerCase();

    // Priority 1: Exact IP or MAC match
    for (final sw in switches) {
      for (final p in sw.ports) {
        for (final d in p.connectedDevices) {
          if (srcIp.isNotEmpty && d.ipAddress == srcIp) {
            return (sw: sw, port: p, device: d);
          }
          if (srcMac != null &&
              srcMac.isNotEmpty &&
              d.macAddress.toUpperCase() == srcMac) {
            return (sw: sw, port: p, device: d);
          }
        }
      }
    }

    // Priority 2: Hostname match against LLDP sysName or friendly displayName
    if (hostLower != null && hostLower.isNotEmpty) {
      for (final sw in switches) {
        for (final p in sw.ports) {
          for (final d in p.connectedDevices) {
            if ((d.lldpSysName?.toLowerCase() == hostLower) ||
                d.displayName.toLowerCase() == hostLower) {
              return (sw: sw, port: p, device: d);
            }
          }
        }
      }
    }

    return null;
  }
}
