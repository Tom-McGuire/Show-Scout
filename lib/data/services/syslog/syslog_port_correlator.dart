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

  static final RegExp _linkDownWord = RegExp(r'\bdown\b', caseSensitive: false);
  static final RegExp _linkUpWord = RegExp(r'\bup\b', caseSensitive: false);

  /// Normalizes a vendor interface name (e.g. `GigabitEthernet1/0/5` -> `gi1/0/5`,
  /// `TenGigabitEthernet 1/1/1` -> `te1/1/1`, `SFP+ 16` -> `sfp16`) so Syslog
  /// interface tokens match SNMP `ifName` values accurately across stacks/slots.
  static String normalizeInterfaceName(String raw) {
    var s = raw.trim().toLowerCase();
    s = s.replaceFirst(RegExp(r'^(?:interface|port|unit)\s+'), '');
    s = s.replaceAll(RegExp(r'\s+'), '');
    s = s.replaceAll('#', '');
    if (s.startsWith('tengigabitethernet')) {
      s = 'te${s.substring('tengigabitethernet'.length)}';
    } else if (s.startsWith('tengig')) {
      s = 'te${s.substring('tengig'.length)}';
    } else if (s.startsWith('gigabitethernet')) {
      s = 'gi${s.substring('gigabitethernet'.length)}';
    } else if (s.startsWith('fastethernet')) {
      s = 'fa${s.substring('fastethernet'.length)}';
    } else if (s.startsWith('ethernet')) {
      s = 'eth${s.substring('ethernet'.length)}';
    } else if (s.startsWith('sfp+')) {
      s = 'sfp${s.substring('sfp+'.length)}';
    }
    return s;
  }

  /// Extracts a leading unit/slot prefix from a normalized interface name
  /// (e.g. `gi2/0/5` -> `gi2/0/`, `te1/1/1` -> `te1/1/`), or `null` if simple.
  static String? _interfaceSlotPrefix(String normalized) {
    final slashIdx = normalized.lastIndexOf('/');
    if (slashIdx <= 0) return null;
    return normalized.substring(0, slashIdx + 1);
  }

  static bool _isSfpPrefix(String normalized) {
    return normalized.startsWith('te') ||
        normalized.startsWith('xg') ||
        normalized.startsWith('sfp');
  }

  /// Matches a parsed Syslog port token against [ports], preferring exact
  /// normalized interface name equality (preserving stack/slot/speed prefixes)
  /// before falling back to bare port number only when unambiguous.
  static SwitchPortTelemetry? _matchSwitchPort(
    ({int portNumber, String rawToken}) portMatch,
    List<SwitchPortTelemetry> ports,
  ) {
    final normToken = normalizeInterfaceName(portMatch.rawToken);

    // Pass 1: Exact normalized interface name match (e.g. GigabitEthernet1/0/5 == Gi1/0/5)
    for (final p in ports) {
      if (normalizeInterfaceName(p.portName) == normToken) {
        return p;
      }
    }

    // Pass 2: If token has an explicit multi-part slot/unit (e.g. gi2/0/5 or te1/1/1)
    // and the switch's ports also use slash-based names with a *different* slot
    // or prefix kind (e.g. Gi1/0/x), do NOT misattribute to unit 1 / copper port.
    final tokenPrefix = _interfaceSlotPrefix(normToken);
    final tokenIsSfp = _isSfpPrefix(normToken);
    if (tokenPrefix != null) {
      final switchHasSlashNames =
          ports.any((p) => _interfaceSlotPrefix(normalizeInterfaceName(p.portName)) != null);
      if (switchHasSlashNames) {
        // Check if any port matches the exact slot prefix + port number
        for (final p in ports) {
          final pNorm = normalizeInterfaceName(p.portName);
          if (_interfaceSlotPrefix(pNorm) == tokenPrefix &&
              p.portNumber == portMatch.portNumber) {
            return p;
          }
        }
        // If token specifies a different unit/slot (e.g. unit 2 on a 1-unit
        // switch, or Te1/1/1 vs Gi1/0/1), check whether it's an unambiguous
        // Netgear-style `0/6` matching `0/6` (already handled in Pass 1) or
        // single-slot generic `0/6` matching `Port 6` (switchHasSlashNames is false).
        // Otherwise refuse to blame the wrong port!
        final unitMatch = RegExp(r'(\d+)/').firstMatch(tokenPrefix);
        final tokenUnit = unitMatch != null ? int.tryParse(unitMatch.group(1)!) : null;
        final switchUnits = ports
            .map((p) => RegExp(r'(\d+)/').firstMatch(normalizeInterfaceName(p.portName))?.group(1))
            .whereType<String>()
            .map(int.tryParse)
            .whereType<int>()
            .toSet();
        if (tokenUnit != null &&
            switchUnits.isNotEmpty &&
            !switchUnits.contains(tokenUnit)) {
          return null;
        }
        if (tokenIsSfp) {
          // Don't map Te1/1/1 to copper port 1 when no Te1/1/1 port exists
          for (final p in ports) {
            if (p.isSfp && p.portNumber == portMatch.portNumber) return p;
          }
          return null;
        }
      }
    }

    // Pass 3: Bare port number fallback for single-unit / generic port names
    for (final p in ports) {
      if (p.portNumber == portMatch.portNumber) {
        if (tokenIsSfp && !p.isSfp && ports.any((other) => other.isSfp)) {
          continue;
        }
        return p;
      }
    }
    return null;
  }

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
    //    Only trust companion alerts ingested via the local shared_logs.db
    //    (`ingestedBy`) or loopback (`127.0.0.1`/`::1`) so unauthenticated
    //    devices on the show VLAN cannot spoof critical suite alerts over UDP.
    final isTrustedLocalSource =
        ingestedLower.isNotEmpty ||
        rawEvent.sourceIp == '127.0.0.1' ||
        rawEvent.sourceIp == '::1';
    final companionTag = isTrustedLocalSource
        ? _detectCompanionTool(appLower, ingestedLower)
        : null;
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

    // 4. Extract & normalize port number (preferring exact normalized ifName match)
    final portMatch = _resolvePortFromEvent(rawEvent);
    SwitchPortTelemetry? matchedPort;
    if (matchedSwitch != null && portMatch != null) {
      matchedPort = _matchSwitchPort(portMatch, matchedSwitch.ports);
    }

    // If the switch is known and the token explicitly named a stack/slot/SFP
    // interface that didn't match any port on this switch, keep rawToken without
    // falsely attributing to bare portNumber (e.g. Gi2/0/5 != Port 5 on Unit 1).
    final suppressFallbackPortNum = matchedSwitch != null &&
        matchedPort == null &&
        portMatch != null &&
        _interfaceSlotPrefix(normalizeInterfaceName(portMatch.rawToken)) != null &&
        matchedSwitch.ports.any(
          (p) => _interfaceSlotPrefix(normalizeInterfaceName(p.portName)) != null,
        );

    final portNum = matchedPort?.portNumber ??
        (suppressFallbackPortNum ? null : portMatch?.portNumber);
    final portName = matchedPort?.portName ??
        (suppressFallbackPortNum
            ? portMatch.rawToken
            : (portNum != null ? 'Port $portNum' : portMatch?.rawToken));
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

    final hasLinkContext = lower.contains('link') ||
        lower.contains('updown') ||
        lower.contains('lineproto') ||
        lower.contains('state');
    final isLinkDown = hasLinkContext && _linkDownWord.hasMatch(msg);
    final isLinkUp = hasLinkContext && _linkUpWord.hasMatch(msg) && !isLinkDown;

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

    final candidates = <({
      MonitoredSwitch sw,
      SwitchPortTelemetry port,
      ConnectedPortDevice device,
      int matchPriority,
    })>[];

    for (final sw in switches) {
      for (final p in sw.ports) {
        for (final d in p.connectedDevices) {
          if ((srcIp.isNotEmpty && d.ipAddress == srcIp) ||
              (srcMac != null &&
                  srcMac.isNotEmpty &&
                  d.macAddress.toUpperCase() == srcMac)) {
            candidates.add((sw: sw, port: p, device: d, matchPriority: 1));
          } else if (hostLower != null &&
              hostLower.isNotEmpty &&
              ((d.lldpSysName?.toLowerCase() == hostLower) ||
                  d.displayName.toLowerCase() == hostLower)) {
            candidates.add((sw: sw, port: p, device: d, matchPriority: 2));
          }
        }
      }
    }

    if (candidates.isEmpty) return null;

    // Prefer: (1) exact IP/MAC over hostname, (2) non-trunk access ports without
    // LLDP switch neighbors over upstream trunks, (3) fewest learned MACs.
    candidates.sort((a, b) {
      final prioCmp = a.matchPriority.compareTo(b.matchPriority);
      if (prioCmp != 0) return prioCmp;

      final aIsUplink = a.port.isTrunk || a.port.lldpNeighborName != null;
      final bIsUplink = b.port.isTrunk || b.port.lldpNeighborName != null;
      if (aIsUplink != bIsUplink) return aIsUplink ? 1 : -1;

      return a.port.connectedDevices.length
          .compareTo(b.port.connectedDevices.length);
    });

    final best = candidates.first;
    return (sw: best.sw, port: best.port, device: best.device);
  }
}
