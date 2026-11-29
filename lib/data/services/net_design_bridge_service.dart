import 'dart:convert';

import '../../core/constants.dart';
import '../../domain/models/connected_port_device.dart';
import '../../domain/models/monitored_switch.dart';
import '../../domain/models/show_baseline.dart';
import '../../domain/models/switch_port_telemetry.dart';
import 'snmp/snmp_parsers.dart';

/// Result of importing a Net-Design `.netdesign` topology project into Show Scout.
class NetDesignImportResult {
  const NetDesignImportResult({
    required this.projectName,
    required this.targets,
    required this.baseline,
    required this.switchesMissingIp,
    required this.switchCount,
    required this.endpointCount,
    required this.linkCount,
  });

  final String projectName;
  final List<SwitchTargetConfig> targets;
  final ShowBaseline baseline;
  final List<String> switchesMissingIp;
  final int switchCount;
  final int endpointCount;
  final int linkCount;
}

/// Bidirectional bridge between Show Scout live switch telemetry and
/// Net-Design `.netdesign` JSON projects (`schemaVersion: 1`).
class NetDesignBridgeService {
  const NetDesignBridgeService();

  static const int maxJsonChars = 4 * 1024 * 1024; // 4 MB safety cap

  /// Exports live [switches] from Show Scout into a valid Net-Design
  /// `.netdesign` JSON string (`schemaVersion: 1`) for offline topology
  /// simulation (STP, VLAN reachability, IGMP domain, and multicast tracing).
  String exportToNetDesignJson(
    List<MonitoredSwitch> switches, {
    String projectName = 'Show Scout Live Capture',
    String? description,
  }) {
    final knownVlans = <int, String>{1: 'Default / Mgmt'};
    final switchIdByIp = <String, String>{};
    final switchByNormalizedName = <String, MonitoredSwitch>{};

    for (var i = 0; i < switches.length; i++) {
      final sw = switches[i];
      switchIdByIp[sw.ipAddress] = 'sw-${i + 1}';
      switchByNormalizedName[sw.friendlyName.toLowerCase()] = sw;
      if (sw.sysName != null && sw.sysName!.trim().isNotEmpty) {
        switchByNormalizedName[sw.sysName!.trim().toLowerCase()] = sw;
      }
      for (final entry in sw.vlanNames.entries) {
        if (entry.key >= 1 && entry.key <= 4094) {
          knownVlans[entry.key] = entry.value;
        }
      }
      for (final p in sw.ports) {
        knownVlans.putIfAbsent(p.nativeVlan, () => 'VLAN ${p.nativeVlan}');
        for (final v in p.taggedVlans) {
          if (v >= 1 && v <= 4094) {
            knownVlans.putIfAbsent(v, () => 'VLAN $v');
          }
        }
      }
    }

    // Order switches so STP Root is placed prominently at top-center
    final rootSwitches = switches.where((s) => s.isStpRoot).toList();
    final nonRootSwitches = switches.where((s) => !s.isStpRoot).toList();
    final orderedSwitches = [...rootSwitches, ...nonRootSwitches];
    final switchPositions = <String, ({double dx, double dy})>{};

    for (var i = 0; i < orderedSwitches.length; i++) {
      final sw = orderedSwitches[i];
      final isTopRoot = rootSwitches.isNotEmpty && i == 0;
      final dx = isTopRoot
          ? 420.0
          : 120.0 + ((i - (rootSwitches.isNotEmpty ? 1 : 0)) * 340.0);
      final dy = isTopRoot ? 80.0 : 280.0;
      switchPositions[sw.ipAddress] = (dx: dx, dy: dy);
    }

    final switchJsonList = <Map<String, dynamic>>[];
    final endpointJsonList = <Map<String, dynamic>>[];
    final linkJsonList = <Map<String, dynamic>>[];
    final seenInterSwitchPairs = <String>{};
    var endpointCounter = 0;
    var linkCounter = 0;

    // 1. Serialize switches and identify switch-to-switch vs access ports
    final interSwitchPorts = <String>{}; // "<swIp>:<portNum>"

    for (var i = 0; i < switches.length; i++) {
      final sw = switches[i];
      final swId = switchIdByIp[sw.ipAddress]!;
      final pos = switchPositions[sw.ipAddress] ?? (dx: 120.0 + i * 320.0, dy: 120.0);

      // Build per-VLAN IGMP configs
      final vlanConfigs = <String, dynamic>{};
      final querierByVlan = {
        for (final igmp in sw.igmpVlans) igmp.vlanId: igmp,
      };
      final swVlans = <int>{1, ...sw.vlanNames.keys, ...querierByVlan.keys};
      for (final p in sw.ports) {
        swVlans.add(p.nativeVlan);
        swVlans.addAll(p.taggedVlans);
      }
      for (final vid in swVlans) {
        if (vid < 1 || vid > 4094) continue;
        final igmp = querierByVlan[vid];
        vlanConfigs['$vid'] = {
          'vlanId': vid,
          'vlanName': knownVlans[vid] ?? 'VLAN $vid',
          'igmpSnoopingEnabled': igmp?.snoopingEnabled ?? sw.igmpSnoopingEnabled,
          'igmpQuerierEnabled': igmp?.isLocalSwitchQuerier ?? false,
          'igmpQuerierVersion': 'v2',
          'dropUnregisteredMulticast': true,
        };
      }

      // Normalize STP priority to 4096 increments (0..61440)
      final rawPrio = sw.stpPriority ?? AppConstants.defaultStpPriority;
      final normPrio =
          ((rawPrio.clamp(0, 61440) / 4096).round() * 4096).clamp(0, 61440);

      final mac = (sw.stpBridgeMac != null && sw.stpBridgeMac!.isNotEmpty)
          ? sw.stpBridgeMac!
          : _fallbackMac('sw', i + 1);

      final portsJson = sw.ports.map((p) {
        final allowed = <int>{p.nativeVlan, ...p.taggedVlans}
            .where((v) => v >= 1 && v <= 4094)
            .toList()
          ..sort();
        final mediaType = p.isSfp ? 'sfpFibre' : 'rj45';
        final maxSpeed = _mbpsToNetDesignSpeed(
          p.speedMbps > 0 ? p.speedMbps : (p.isSfp ? 10000 : 1000),
          isSfp: p.isSfp,
        );
        final poeCapable = !p.isSfp && (sw.hasPoe || p.poeWatts != null);
        final poeEnabled = poeCapable &&
            (p.poeState == PoePortState.delivering ||
                p.poeState == PoePortState.searching ||
                p.poeState.isFault);
        return {
          'portNumber': p.portNumber.clamp(1, 512),
          if (p.portAlias != null && p.portAlias!.trim().isNotEmpty)
            'customLabel': p.portAlias!.trim(),
          'mediaType': mediaType,
          'maxSpeed': maxSpeed,
          'poeCapable': poeCapable,
          'poeEnabled': poeEnabled,
          'portMode': p.isTrunk ? 'trunk' : 'access',
          'nativeVlan': p.nativeVlan.clamp(1, 4094),
          'allowedVlans': allowed.isEmpty ? [1] : allowed,
        };
      }).toList();

      switchJsonList.add({
        'id': swId,
        'templateId': 'show-scout-imported',
        'userLabel': sw.friendlyName,
        'macAddress': mac,
        'managementIp': sw.ipAddress,
        'stpMode': 'rstp',
        'stpPriority': normPrio,
        'poeBudgetWatts': sw.poeBudgetWatts.clamp(0, 5000),
        'supportsStp': true,
        'supportsVlans': true,
        'supportsIgmpSnooping': true,
        'supportsIgmpQuerier': true,
        'vlanConfigs': vlanConfigs,
        'ports': portsJson,
        'dx': pos.dx,
        'dy': pos.dy,
      });

      // 2. Reconstruct Switch-to-Switch links from LLDP neighbors
      for (final p in sw.ports) {
        if (p.lldpNeighborName == null || p.lldpNeighborName!.trim().isEmpty) {
          continue;
        }
        final peer = switchByNormalizedName[p.lldpNeighborName!.trim().toLowerCase()];
        if (peer == null || peer.ipAddress == sw.ipAddress) continue;

        final peerSwId = switchIdByIp[peer.ipAddress]!;
        final peerPortNum = _resolvePeerPortNumber(peer, p.lldpNeighborPort);
        if (peerPortNum == null) continue;

        interSwitchPorts.add('${sw.ipAddress}:${p.portNumber}');
        interSwitchPorts.add('${peer.ipAddress}:$peerPortNum');

        final a = '$swId:${p.portNumber}';
        final b = '$peerSwId:$peerPortNum';
        final pairKey = a.compareTo(b) <= 0 ? '$a<->$b' : '$b<->$a';
        if (seenInterSwitchPairs.add(pairKey)) {
          linkJsonList.add({
            'id': 'link-${++linkCounter}',
            'sourceNodeId': swId,
            'sourcePortNumber': p.portNumber.clamp(1, 512),
            'targetNodeId': peerSwId,
            'targetPortNumber': peerPortNum.clamp(1, 512),
          });
        }
      }
    }

    // 3. Serialize access-port connected devices as EndpointNodeInstance + links
    for (final sw in switches) {
      final swId = switchIdByIp[sw.ipAddress]!;
      final swPos = switchPositions[sw.ipAddress] ?? (dx: 120.0, dy: 280.0);
      var localEpIdx = 0;

      for (final p in sw.ports) {
        if (interSwitchPorts.contains('${sw.ipAddress}:${p.portNumber}')) {
          continue;
        }
        for (final dev in p.connectedDevices) {
          final epId = 'ep-${++endpointCounter}';
          final speed = _mbpsToNetDesignSpeed(
            p.speedMbps > 0 ? p.speedMbps : 1000,
            isSfp: false,
          );
          final poeDraw = (p.poeWatts ?? 0.0).clamp(0.0, 200.0);
          final category = _inferNetDesignCategory(dev);

          endpointJsonList.add({
            'id': epId,
            'templateId': 'show-scout-endpoint',
            'userLabel': dev.displayName,
            'category': category,
            'nicSpeed': speed,
            'macAddress': dev.macAddress,
            if (dev.ipAddress != null && dev.ipAddress!.isNotEmpty)
              'ipAddress': dev.ipAddress,
            'ports': [
              {
                'portNumber': 1,
                'mediaType': 'rj45',
                'speed': speed,
                'poeDrawWatts': poeDraw,
              },
            ],
            'activeTrafficFlows': const [],
            'poeDrawWatts': poeDraw,
            'dx': swPos.dx - 80.0 + (localEpIdx * 170.0),
            'dy': swPos.dy + 220.0,
          });

          linkJsonList.add({
            'id': 'link-${++linkCounter}',
            'sourceNodeId': swId,
            'sourcePortNumber': p.portNumber.clamp(1, 512),
            'targetNodeId': epId,
            'targetPortNumber': 1,
          });
          localEpIdx++;
        }
      }
    }

    final payload = {
      'schemaVersion': 1,
      'name': projectName,
      'description': description ??
          'Exported from Show Scout (${switches.length} switches, ${endpointJsonList.length} endpoints).',
      'knownVlans': {
        for (final entry in knownVlans.entries) '${entry.key}': entry.value,
      },
      'switches': switchJsonList,
      'endpoints': endpointJsonList,
      'links': linkJsonList,
    };

    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Imports a Net-Design `.netdesign` JSON string into Show Scout switch
  /// targets and a locked [ShowBaseline] so technicians can verify the live rig
  /// against the offline design. Returns `null` on malformed/invalid files.
  NetDesignImportResult? importNetDesignJson(
    String rawJson, {
    String defaultCommunity = AppConstants.defaultCommunity,
    int defaultSnmpPort = AppConstants.defaultSnmpPort,
  }) {
    if (rawJson.isEmpty || rawJson.length > maxJsonChars) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final rawSwitches = decoded['switches'];
    if (rawSwitches is! List || rawSwitches.isEmpty) return null;

    final projectName = decoded['name'] is String &&
            (decoded['name'] as String).trim().isNotEmpty
        ? (decoded['name'] as String).trim()
        : 'Imported Net-Design';

    // Parse endpoints by ID
    final endpointsById = <String, _DesignEndpoint>{};
    if (decoded['endpoints'] is List) {
      for (final item in decoded['endpoints'] as List) {
        if (item is! Map) continue;
        final id = item['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        endpointsById[id] = _DesignEndpoint(
          id: id,
          label: item['userLabel']?.toString().trim().isNotEmpty == true
              ? item['userLabel'].toString().trim()
              : 'Endpoint',
          macAddress: SnmpParsers.formatMacAddress(item['macAddress']),
          speedMbps: _netDesignSpeedToMbps(item['nicSpeed']),
        );
      }
    }

    // Parse switches by ID
    final switchesById = <String, _DesignSwitch>{};
    for (final item in rawSwitches) {
      if (item is! Map) continue;
      final id = item['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final label = item['userLabel']?.toString().trim().isNotEmpty == true
          ? item['userLabel'].toString().trim()
          : 'Switch';
      final mgmtIp = item['managementIp']?.toString().trim();
      final validIp =
          (mgmtIp != null && SnmpParsers.isValidIpv4(mgmtIp)) ? mgmtIp : null;
      final stpMode = item['stpMode']?.toString() ?? 'rstp';
      final stpPrio = (item['stpPriority'] is num)
          ? (item['stpPriority'] as num).toInt().clamp(0, 61440)
          : 32768;
      final mac = SnmpParsers.formatMacAddress(item['macAddress']) ??
          'FF:FF:FF:FF:FF:FF';

      final ports = <int, _DesignPort>{};
      if (item['ports'] is List) {
        for (final pItem in item['ports'] as List) {
          if (pItem is! Map) continue;
          final pNum = (pItem['portNumber'] is num)
              ? (pItem['portNumber'] as num).toInt().clamp(1, 512)
              : null;
          if (pNum == null) continue;
          final customLabel = pItem['customLabel']?.toString().trim();
          final nativeVlan = (pItem['nativeVlan'] is num)
              ? (pItem['nativeVlan'] as num).toInt().clamp(1, 4094)
              : 1;
          ports[pNum] = _DesignPort(
            portNumber: pNum,
            portName: (customLabel != null && customLabel.isNotEmpty)
                ? customLabel
                : 'Port $pNum',
            maxSpeedMbps: _netDesignSpeedToMbps(pItem['maxSpeed']),
            nativeVlan: nativeVlan,
          );
        }
      }

      switchesById[id] = _DesignSwitch(
        id: id,
        label: label,
        managementIp: validIp,
        macAddress: mac,
        stpEnabled: stpMode != 'disabled',
        stpPriority: stpPrio,
        ports: ports,
      );
    }

    if (switchesById.isEmpty) return null;

    // Elect expected STP Root among STP-enabled designed switches
    String? expectedRootId;
    final stpCandidates =
        switchesById.values.where((s) => s.stpEnabled).toList();
    if (stpCandidates.isNotEmpty) {
      stpCandidates.sort((a, b) {
        final prioCmp = a.stpPriority.compareTo(b.stpPriority);
        if (prioCmp != 0) return prioCmp;
        return a.macAddress.compareTo(b.macAddress);
      });
      expectedRootId = stpCandidates.first.id;
    }

    // Map designed links onto switch ports to determine expected UP state, speed & peers
    final expectedPortLink =
        <String, ({int expectedSpeedMbps, String? peerMac, String peerLabel})>{};
    var linkCount = 0;
    if (decoded['links'] is List) {
      for (final lItem in decoded['links'] as List) {
        if (lItem is! Map) continue;
        final srcId = lItem['sourceNodeId']?.toString() ?? '';
        final tgtId = lItem['targetNodeId']?.toString() ?? '';
        final srcPort = (lItem['sourcePortNumber'] is num)
            ? (lItem['sourcePortNumber'] as num).toInt()
            : 0;
        final tgtPort = (lItem['targetPortNumber'] is num)
            ? (lItem['targetPortNumber'] as num).toInt()
            : 0;
        if (srcId.isEmpty || tgtId.isEmpty || srcPort <= 0 || tgtPort <= 0) {
          continue;
        }
        linkCount++;

        final srcSw = switchesById[srcId];
        final tgtSw = switchesById[tgtId];
        final srcEp = endpointsById[srcId];
        final tgtEp = endpointsById[tgtId];

        if (srcSw != null && tgtSw != null) {
          final sSpeed = srcSw.ports[srcPort]?.maxSpeedMbps ?? 1000;
          final tSpeed = tgtSw.ports[tgtPort]?.maxSpeedMbps ?? 1000;
          final negotiated = sSpeed < tSpeed ? sSpeed : tSpeed;
          expectedPortLink['$srcId:$srcPort'] = (
            expectedSpeedMbps: negotiated,
            peerMac: null,
            peerLabel: tgtSw.label,
          );
          expectedPortLink['$tgtId:$tgtPort'] = (
            expectedSpeedMbps: negotiated,
            peerMac: null,
            peerLabel: srcSw.label,
          );
        } else if (srcSw != null && tgtEp != null) {
          final sSpeed = srcSw.ports[srcPort]?.maxSpeedMbps ?? 1000;
          final negotiated =
              sSpeed < tgtEp.speedMbps ? sSpeed : tgtEp.speedMbps;
          expectedPortLink['$srcId:$srcPort'] = (
            expectedSpeedMbps: negotiated,
            peerMac: tgtEp.macAddress,
            peerLabel: tgtEp.label,
          );
        } else if (tgtSw != null && srcEp != null) {
          final tSpeed = tgtSw.ports[tgtPort]?.maxSpeedMbps ?? 1000;
          final negotiated =
              tSpeed < srcEp.speedMbps ? tSpeed : srcEp.speedMbps;
          expectedPortLink['$tgtId:$tgtPort'] = (
            expectedSpeedMbps: negotiated,
            peerMac: srcEp.macAddress,
            peerLabel: srcEp.label,
          );
        }
      }
    }

    // Build Show Scout targets + ShowBaseline entries
    final targets = <SwitchTargetConfig>[];
    final switchesMissingIp = <String>[];
    final baselineSwitches = <String, SwitchBaselineEntry>{};

    for (final sw in switchesById.values) {
      if (sw.managementIp == null) {
        switchesMissingIp.add(sw.label);
        continue;
      }

      targets.add(
        SwitchTargetConfig(
          ipAddress: sw.managementIp!,
          community: defaultCommunity,
          snmpPort: defaultSnmpPort,
          customName: sw.label,
        ),
      );

      final portBaselines = <int, PortBaselineEntry>{};
      for (final p in sw.ports.values) {
        final link = expectedPortLink['${sw.id}:${p.portNumber}'];
        final isUp = link != null;
        final macs = <String>{
          if (link?.peerMac != null) link!.peerMac!,
        };
        final labels = <String, String>{
          if (link?.peerMac != null) link!.peerMac!: link.peerLabel,
        };
        portBaselines[p.portNumber] = PortBaselineEntry(
          portNumber: p.portNumber,
          portName: p.portName,
          isOperUp: isUp,
          speedMbps: link?.expectedSpeedMbps ?? 0,
          connectedMacs: macs,
          deviceLabelsByMac: labels,
          nativeVlan: p.nativeVlan,
        );
      }

      baselineSwitches[sw.managementIp!] = SwitchBaselineEntry(
        switchIp: sw.managementIp!,
        switchName: sw.label,
        isStpRoot: expectedRootId == sw.id,
        uptimeTicks: null, // Design file has no runtime uptime
        ports: portBaselines,
      );
    }

    return NetDesignImportResult(
      projectName: projectName,
      targets: targets,
      baseline: ShowBaseline(
        lockedAt: DateTime.now(),
        switches: baselineSwitches,
      ),
      switchesMissingIp: switchesMissingIp,
      switchCount: switchesById.length,
      endpointCount: endpointsById.length,
      linkCount: linkCount,
    );
  }

  static int? _resolvePeerPortNumber(
    MonitoredSwitch peer,
    String? remotePortToken,
  ) {
    if (remotePortToken == null || remotePortToken.trim().isEmpty) return null;
    final tokenLower = remotePortToken.trim().toLowerCase();
    for (final p in peer.ports) {
      if (p.portName.toLowerCase() == tokenLower) return p.portNumber;
    }
    final match = RegExp(r'(\d+)$').firstMatch(tokenLower);
    if (match != null) {
      final parsed = int.tryParse(match.group(1) ?? '');
      if (parsed != null && peer.ports.any((p) => p.portNumber == parsed)) {
        return parsed;
      }
    }
    return null;
  }

  static String _mbpsToNetDesignSpeed(int mbps, {required bool isSfp}) {
    if (isSfp) {
      return mbps >= 10000 ? 'speed10G' : 'speed1G';
    }
    if (mbps >= 10000) return 'speed10G';
    if (mbps >= 5000) return 'speed5G';
    if (mbps >= 2500) return 'speed2_5G';
    if (mbps >= 1000) return 'speed1G';
    return 'speed100M';
  }

  static int _netDesignSpeedToMbps(dynamic raw) {
    final s = raw?.toString() ?? '';
    return switch (s) {
      'speed100M' || '100M' => 100,
      'speed2_5G' || '2.5G' => 2500,
      'speed5G' || '5G' => 5000,
      'speed10G' || '10G' => 10000,
      _ => 1000,
    };
  }

  static String _inferNetDesignCategory(ConnectedPortDevice dev) {
    final text = '${dev.deviceType ?? ''} ${dev.displayName} ${dev.vendor}'
        .toLowerCase();
    if (text.contains('console') ||
        text.contains('eos') ||
        text.contains('ma3') ||
        text.contains('digico')) {
      return 'console';
    }
    if (text.contains('dmx') ||
        text.contains('gateway') ||
        text.contains('node') ||
        text.contains('response')) {
      return 'gatewayNode';
    }
    if (text.contains('audio') ||
        text.contains('dante') ||
        text.contains('rio') ||
        text.contains('amp') ||
        text.contains('yamaha') ||
        text.contains('l-acoustics') ||
        text.contains('intercom') ||
        text.contains('bolero') ||
        text.contains('clear-com')) {
      return 'audioDsp';
    }
    if (text.contains('video') ||
        text.contains('ndi') ||
        text.contains('disguise') ||
        text.contains('brompton') ||
        text.contains('media') ||
        text.contains('cam')) {
      return 'mediaServer';
    }
    if (text.contains('pc') || text.contains('laptop') || text.contains('mac')) {
      return 'controlPc';
    }
    return 'genericEndpoint';
  }

  static String _fallbackMac(String prefix, int index) {
    final p = prefix == 'sw' ? 0x53 : 0x45;
    final hi = (index >> 8) & 0xFF;
    final lo = index & 0xFF;
    return '02:${p.toRadixString(16).padLeft(2, '0').toUpperCase()}:00:00:'
        '${hi.toRadixString(16).padLeft(2, '0').toUpperCase()}:'
        '${lo.toRadixString(16).padLeft(2, '0').toUpperCase()}';
  }
}

class _DesignSwitch {
  const _DesignSwitch({
    required this.id,
    required this.label,
    required this.managementIp,
    required this.macAddress,
    required this.stpEnabled,
    required this.stpPriority,
    required this.ports,
  });

  final String id;
  final String label;
  final String? managementIp;
  final String macAddress;
  final bool stpEnabled;
  final int stpPriority;
  final Map<int, _DesignPort> ports;
}

class _DesignPort {
  const _DesignPort({
    required this.portNumber,
    required this.portName,
    required this.maxSpeedMbps,
    required this.nativeVlan,
  });

  final int portNumber;
  final String portName;
  final int maxSpeedMbps;
  final int nativeVlan;
}

class _DesignEndpoint {
  const _DesignEndpoint({
    required this.id,
    required this.label,
    required this.macAddress,
    required this.speedMbps,
  });

  final String id;
  final String label;
  final String? macAddress;
  final int speedMbps;
}
