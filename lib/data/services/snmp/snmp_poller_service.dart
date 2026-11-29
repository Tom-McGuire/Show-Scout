import 'dart:async';
import 'dart:io';

import 'package:dart_snmp/dart_snmp.dart';

import '../../../core/constants.dart';
import '../../../domain/models/connected_port_device.dart';
import '../../../domain/models/monitored_switch.dart';
import '../../../domain/models/switch_port_telemetry.dart';
import 'snmp_parsers.dart';
import 'vendor_oid_profiles.dart';

/// Raw SNMP discovery candidate returned during Management VLAN probing.
class DiscoveredSwitchCandidate {
  const DiscoveredSwitchCandidate({
    required this.ipAddress,
    required this.sysName,
    required this.vendorModel,
    this.macAddress,
    this.sysDescr,
  });

  final String ipAddress;
  final String sysName;
  final String vendorModel;
  final String? macAddress;
  final String? sysDescr;
}

/// Abstract SNMP poller contract for dependency injection and unit testing.
abstract class SnmpPoller {
  Future<MonitoredSwitch> pollSwitch({
    required SwitchTargetConfig target,
    MonitoredSwitch? previousState,
    required String Function(String mac) resolveDeviceName,
    required String Function(String mac) resolveVendor,
    required bool Function(String mac) hasCustomName,
    required String? Function(String mac) resolveDeviceType,
  });

  Future<DiscoveredSwitchCandidate?> probeHost({
    required String ipAddress,
    String community = AppConstants.defaultCommunity,
    int port = AppConstants.defaultSnmpPort,
    String? macAddress,
  });
}

/// Live SNMPv2c poller implementing `SNMPv2-MIB`, `IF-MIB`, `EtherLike-MIB`,
/// `POWER-ETHERNET-MIB`, `BRIDGE-MIB`, `Q-BRIDGE-MIB`, `LLDP-MIB`,
/// `IGMP-STD-MIB`, and `IP-MIB`.
class SnmpPollerService implements SnmpPoller {
  const SnmpPollerService({
    this.timeout = const Duration(seconds: 4),
    this.probeTimeout = const Duration(milliseconds: 1200),
  });

  final Duration timeout;
  final Duration probeTimeout;

  static String _oidString(Oid oid) {
    final raw = oid.identifier ??
        oid.toString().replaceFirst('Oid(', '').replaceFirst(RegExp(r'\)$'), '');
    return raw.startsWith('.') ? raw.substring(1) : raw;
  }

  static bool _isReadableVarbind(Varbind vb) {
    return vb.tag != VarbindType.noSuchObject.value &&
        vb.tag != VarbindType.noSuchInstance.value &&
        vb.tag != VarbindType.endOfMibView.value;
  }

  Future<Message?> _safeGet(
    Snmp session,
    String oidStr, {
    Duration? customTimeout,
  }) async {
    try {
      return await session
          .get(Oid.fromString(oidStr))
          .timeout(customTimeout ?? timeout);
    } catch (_) {
      return null;
    }
  }

  Future<void> _safeWalk(
    Snmp session,
    String baseOid,
    void Function(String oidStr, Varbind vb) onVarbind,
  ) async {
    try {
      final stream = session
          .walk(oid: Oid.fromString(baseOid))
          .timeout(timeout * 2);
      await for (final msg in stream) {
        for (final vb in msg.pdu.varbinds) {
          final oidStr = _oidString(vb.oid);
          if (oidStr != baseOid && !oidStr.startsWith('$baseOid.')) {
            return;
          }
          if (!_isReadableVarbind(vb)) continue;
          onVarbind(oidStr, vb);
        }
      }
    } catch (_) {
      // Partial MIB support is common across switch vendors; continue safely.
    }
  }

  @override
  Future<DiscoveredSwitchCandidate?> probeHost({
    required String ipAddress,
    String community = AppConstants.defaultCommunity,
    int port = AppConstants.defaultSnmpPort,
    String? macAddress,
  }) async {
    if (!SnmpParsers.isValidIpv4(ipAddress)) return null;
    Snmp? session;
    try {
      session = await Snmp.createSession(
        InternetAddress(ipAddress),
        community: community,
        port: port,
        version: SnmpVersion.v2c,
        retries: 0,
        timeout: probeTimeout,
      );

      final sysNameMsg = await _safeGet(
        session,
        AppConstants.oidSysName,
        customTimeout: probeTimeout,
      );
      if (sysNameMsg == null ||
          sysNameMsg.pdu.varbinds.isEmpty ||
          !_isReadableVarbind(sysNameMsg.pdu.varbinds.first)) {
        return null;
      }

      final sysName =
          sysNameMsg.pdu.varbinds.first.value?.toString().trim() ?? ipAddress;
      final sysDescrMsg = await _safeGet(
        session,
        AppConstants.oidSysDescr,
        customTimeout: probeTimeout,
      );
      final sysDescr = (sysDescrMsg != null &&
              sysDescrMsg.pdu.varbinds.isNotEmpty &&
              _isReadableVarbind(sysDescrMsg.pdu.varbinds.first))
          ? sysDescrMsg.pdu.varbinds.first.value?.toString().trim()
          : null;

      return DiscoveredSwitchCandidate(
        ipAddress: ipAddress,
        sysName: sysName.isNotEmpty ? sysName : ipAddress,
        vendorModel: SnmpParsers.detectVendorModel(sysDescr),
        macAddress: macAddress,
        sysDescr: sysDescr,
      );
    } catch (_) {
      return null;
    } finally {
      session?.close();
    }
  }

  @override
  Future<MonitoredSwitch> pollSwitch({
    required SwitchTargetConfig target,
    MonitoredSwitch? previousState,
    required String Function(String mac) resolveDeviceName,
    required String Function(String mac) resolveVendor,
    required bool Function(String mac) hasCustomName,
    required String? Function(String mac) resolveDeviceType,
  }) async {
    final stopwatch = Stopwatch()..start();
    final now = DateTime.now();

    final session = await Snmp.createSession(
      InternetAddress(target.ipAddress),
      community: target.community,
      port: target.snmpPort,
      version: SnmpVersion.v2c,
      retries: 1,
      timeout: timeout,
    );

    String sysName = target.customName ?? previousState?.sysName ?? target.ipAddress;
    String? sysDescr = previousState?.sysDescr;
    int? uptimeTicks;

    final bridgePortToIfIndex = <int, int>{};
    final ifIndexToBridgePort = <int, int>{};
    final ifIndexToName = <int, String>{};
    final ifIndexToAlias = <int, String>{};
    final ifAdminUp = <int, bool>{};
    final ifOperUp = <int, bool>{};
    final ifHighSpeed = <int, int>{};
    final ifDuplex = <int, DuplexMode>{};
    final ifInOctets = <int, int>{};
    final ifOutOctets = <int, int>{};
    final ifInErrors = <int, int>{};
    final ifOutErrors = <int, int>{};
    final ifInDiscards = <int, int>{};
    final ifOutDiscards = <int, int>{};

    // PoE
    int poeBudgetWatts = 0;
    int poeConsumedWatts = 0;
    final poePortStates = <int, PoePortState>{};
    final poePortClasses = <int, String>{};
    final poePortWatts = <int, double>{};

    // STP
    String? stpBridgeMac;
    int? stpPriority;
    String? stpDesignatedRootId;
    String? stpDesignatedRootMac;
    int? stpRootCost;
    int? stpRootPort;
    int stpTopChanges = 0;
    final stpPortStates = <int, StpPortState>{};

    // VLANs & FDB
    final bridgePortPvid = <int, int>{};
    final vlanNames = <int, String>{};
    final vlanEgressPorts = <int, Set<int>>{};
    final bridgePortMacs = <int, Map<String, int?>>{}; // port -> {mac: vlanId}

    // LLDP & ARP
    final lldpRemSysNames = <String, String>{};
    final lldpRemPortIds = <String, String>{};
    final lldpRemPortDescs = <String, String>{};
    final lldpLocalPorts = <String, int>{};
    final macToIp = <String, String>{};

    // IGMP
    bool igmpSnoopingEnabled = false;
    final igmpVlans = <IgmpVlanInfo>[];

    // ENTITY-SENSOR-MIB & Vendor Temperature / SFP Optical DOM
    final entNames = <int, String>{};
    final entSensorTypes = <int, int>{};
    final entSensorScales = <int, int>{};
    final entSensorPrecisions = <int, int>{};
    final entSensorValues = <int, int>{};
    double? vendorChassisTempC;

    try {
      // 1. SNMPv2-MIB system identity & uptime
      var responded = false;
      final sysNameMsg = await _safeGet(session, AppConstants.oidSysName);
      if (sysNameMsg != null &&
          sysNameMsg.pdu.varbinds.isNotEmpty &&
          _isReadableVarbind(sysNameMsg.pdu.varbinds.first)) {
        responded = true;
        final val = sysNameMsg.pdu.varbinds.first.value?.toString().trim() ?? '';
        if (val.isNotEmpty) sysName = val;
      }

      final sysDescrMsg = await _safeGet(session, AppConstants.oidSysDescr);
      if (sysDescrMsg != null &&
          sysDescrMsg.pdu.varbinds.isNotEmpty &&
          _isReadableVarbind(sysDescrMsg.pdu.varbinds.first)) {
        responded = true;
        final val = sysDescrMsg.pdu.varbinds.first.value?.toString().trim() ?? '';
        if (val.isNotEmpty) sysDescr = val;
      }

      final uptimeMsg = await _safeGet(session, AppConstants.oidSysUpTime);
      if (uptimeMsg != null &&
          uptimeMsg.pdu.varbinds.isNotEmpty &&
          _isReadableVarbind(uptimeMsg.pdu.varbinds.first)) {
        responded = true;
        uptimeTicks =
            SnmpParsers.parseNonNegativeInt(uptimeMsg.pdu.varbinds.first.value);
      }

      if (!responded) {
        throw TimeoutException(
          'Switch ${target.ipAddress}:${target.snmpPort} did not respond to SNMPv2c',
          timeout,
        );
      }

      // 2. BRIDGE-MIB port -> ifIndex mapping
      await _safeWalk(session, AppConstants.oidDot1dBasePortIfIndex, (oidStr, vb) {
        final bPort = int.tryParse(oidStr.split('.').last);
        final ifIdx = SnmpParsers.parseNonNegativeInt(vb.value);
        if (bPort != null && ifIdx != null) {
          bridgePortToIfIndex[bPort] = ifIdx;
          ifIndexToBridgePort[ifIdx] = bPort;
        }
      });

      // 3. IF-MIB names, aliases, admin/oper status, speed, 64-bit counters, errors
      await _safeWalk(session, AppConstants.oidIfName, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final name = vb.value?.toString().trim() ?? '';
        if (ifIdx != null && name.isNotEmpty) ifIndexToName[ifIdx] = name;
      });

      await _safeWalk(session, AppConstants.oidIfAlias, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final alias = vb.value?.toString().trim() ?? '';
        if (ifIdx != null && alias.isNotEmpty) ifIndexToAlias[ifIdx] = alias;
      });

      await _safeWalk(session, AppConstants.oidIfAdminStatus, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final code = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && code != null) ifAdminUp[ifIdx] = code == 1;
      });

      await _safeWalk(session, AppConstants.oidIfOperStatus, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final code = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && code != null) ifOperUp[ifIdx] = code == 1;
      });

      await _safeWalk(session, AppConstants.oidIfHighSpeed, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final speed = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && speed != null) ifHighSpeed[ifIdx] = speed;
      });

      await _safeWalk(session, AppConstants.oidIfHCInOctets, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final val = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && val != null) ifInOctets[ifIdx] = val;
      });

      await _safeWalk(session, AppConstants.oidIfHCOutOctets, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final val = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && val != null) ifOutOctets[ifIdx] = val;
      });

      await _safeWalk(session, AppConstants.oidIfInErrors, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final val = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && val != null) ifInErrors[ifIdx] = val;
      });

      await _safeWalk(session, AppConstants.oidIfOutErrors, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final val = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && val != null) ifOutErrors[ifIdx] = val;
      });

      await _safeWalk(session, AppConstants.oidIfInDiscards, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final val = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && val != null) ifInDiscards[ifIdx] = val;
      });

      await _safeWalk(session, AppConstants.oidIfOutDiscards, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final val = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && val != null) ifOutDiscards[ifIdx] = val;
      });

      // 4. EtherLike-MIB duplex
      await _safeWalk(session, AppConstants.oidDot3StatsDuplexStatus, (oidStr, vb) {
        final ifIdx = int.tryParse(oidStr.split('.').last);
        final code = SnmpParsers.parseNonNegativeInt(vb.value);
        if (ifIdx != null && code != null) {
          ifDuplex[ifIdx] = DuplexMode.fromSnmpCode(code);
        }
      });

      // 5. POWER-ETHERNET-MIB + Cisco PoE
      await _safeWalk(session, AppConstants.oidPethMainPsePower, (_, vb) {
        final w = SnmpParsers.parseNonNegativeInt(vb.value);
        if (w != null && w > 0) poeBudgetWatts += w;
      });
      await _safeWalk(session, AppConstants.oidPethMainPseConsumption, (_, vb) {
        final w = SnmpParsers.parseNonNegativeInt(vb.value);
        if (w != null) poeConsumedWatts += w;
      });
      await _safeWalk(session, AppConstants.oidPethPsePortDetectionStatus,
          (oidStr, vb) {
        final pNum = int.tryParse(oidStr.split('.').last);
        final code = SnmpParsers.parseNonNegativeInt(vb.value);
        if (pNum != null && code != null) {
          poePortStates[pNum] = PoePortState.fromSnmpCode(code);
        }
      });
      await _safeWalk(session, AppConstants.oidPethPsePortPowerClass,
          (oidStr, vb) {
        final pNum = int.tryParse(oidStr.split('.').last);
        final classCode = SnmpParsers.parseNonNegativeInt(vb.value);
        if (pNum != null && classCode != null && classCode > 0) {
          poePortClasses[pNum] = 'Class ${classCode - 1}';
        }
      });
      await _safeWalk(session, AppConstants.oidCiscoPoePortWattsMw, (oidStr, vb) {
        final pNum = int.tryParse(oidStr.split('.').last);
        final mw = SnmpParsers.parseNonNegativeInt(vb.value);
        if (pNum != null && mw != null) {
          poePortWatts[pNum] = mw / 1000.0;
        }
      });

      // 6. BRIDGE-MIB STP & FDB
      final bridgeAddrMsg =
          await _safeGet(session, AppConstants.oidDot1dBaseBridgeAddress);
      if (bridgeAddrMsg != null && bridgeAddrMsg.pdu.varbinds.isNotEmpty) {
        stpBridgeMac =
            SnmpParsers.formatMacAddress(bridgeAddrMsg.pdu.varbinds.first.value);
      }

      final stpPrioMsg =
          await _safeGet(session, AppConstants.oidDot1dStpPriority);
      if (stpPrioMsg != null && stpPrioMsg.pdu.varbinds.isNotEmpty) {
        stpPriority =
            SnmpParsers.parseNonNegativeInt(stpPrioMsg.pdu.varbinds.first.value);
      }

      final rootMsg =
          await _safeGet(session, AppConstants.oidDot1dStpDesignatedRoot);
      if (rootMsg != null && rootMsg.pdu.varbinds.isNotEmpty) {
        final parsed =
            SnmpParsers.parseBridgeId(rootMsg.pdu.varbinds.first.value);
        if (parsed != null) {
          stpDesignatedRootId = parsed.formattedId;
          stpDesignatedRootMac = parsed.mac;
        }
      }

      final rootCostMsg =
          await _safeGet(session, AppConstants.oidDot1dStpRootCost);
      if (rootCostMsg != null && rootCostMsg.pdu.varbinds.isNotEmpty) {
        stpRootCost =
            SnmpParsers.parseNonNegativeInt(rootCostMsg.pdu.varbinds.first.value);
      }

      final rootPortMsg =
          await _safeGet(session, AppConstants.oidDot1dStpRootPort);
      if (rootPortMsg != null && rootPortMsg.pdu.varbinds.isNotEmpty) {
        stpRootPort =
            SnmpParsers.parseNonNegativeInt(rootPortMsg.pdu.varbinds.first.value);
      }

      final topChangesMsg =
          await _safeGet(session, AppConstants.oidDot1dStpTopChanges);
      if (topChangesMsg != null && topChangesMsg.pdu.varbinds.isNotEmpty) {
        stpTopChanges = SnmpParsers.parseNonNegativeInt(
              topChangesMsg.pdu.varbinds.first.value,
            ) ??
            0;
      }

      await _safeWalk(session, AppConstants.oidDot1dStpPortState, (oidStr, vb) {
        final pNum = int.tryParse(oidStr.split('.').last);
        final code = SnmpParsers.parseNonNegativeInt(vb.value);
        if (pNum != null && code != null) {
          stpPortStates[pNum] = StpPortState.fromSnmpCode(code);
        }
      });

      // 7. Q-BRIDGE-MIB VLANs & Multi-VLAN FDB
      await _safeWalk(session, AppConstants.oidDot1qPvid, (oidStr, vb) {
        final bPort = int.tryParse(oidStr.split('.').last);
        final pvid = SnmpParsers.parseNonNegativeInt(vb.value);
        if (bPort != null && pvid != null && pvid > 0) {
          bridgePortPvid[bPort] = pvid;
        }
      });

      await _safeWalk(session, AppConstants.oidDot1qVlanStaticName, (oidStr, vb) {
        final vid = int.tryParse(oidStr.split('.').last);
        final name = vb.value?.toString().trim() ?? '';
        if (vid != null && name.isNotEmpty) vlanNames[vid] = name;
      });

      await _safeWalk(session, AppConstants.oidDot1qVlanCurrentEgressPorts,
          (oidStr, vb) {
        final vid = int.tryParse(oidStr.split('.').last);
        final bytes = SnmpParsers.extractOctetBytes(vb.value);
        if (vid != null && bytes.isNotEmpty) {
          vlanEgressPorts
              .putIfAbsent(vid, () => <int>{})
              .addAll(SnmpParsers.decodePortListBitmask(bytes));
        }
      });

      await _safeWalk(session, AppConstants.oidDot1qTpFdbPort, (oidStr, vb) {
        final parsed = SnmpParsers.parseQBridgeFdbOid(oidStr);
        final bPort = SnmpParsers.parseNonNegativeInt(vb.value);
        if (parsed != null && bPort != null && bPort > 0) {
          bridgePortMacs.putIfAbsent(bPort, () => <String, int?>{})[parsed.mac] =
              parsed.vlanId;
        }
      });

      // Fallback BRIDGE-MIB FDB when Q-BRIDGE-MIB FDB is empty
      if (bridgePortMacs.isEmpty) {
        await _safeWalk(session, AppConstants.oidDot1dTpFdbPort, (oidStr, vb) {
          final mac = SnmpParsers.parseMacFromFdbOid(oidStr);
          final bPort = SnmpParsers.parseNonNegativeInt(vb.value);
          if (mac != null && bPort != null && bPort > 0) {
            bridgePortMacs.putIfAbsent(bPort, () => <String, int?>{})[mac] =
                bridgePortPvid[bPort];
          }
        });
      }

      // 8. LLDP-MIB Remote Neighbors
      await _safeWalk(session, AppConstants.oidLldpRemSysName, (oidStr, vb) {
        final remoteSys = vb.value?.toString().trim() ?? '';
        final parsed = SnmpParsers.parseLldpRemoteKey(oidStr);
        if (remoteSys.isNotEmpty && parsed != null) {
          lldpLocalPorts[parsed.key] = parsed.localPortNum;
          lldpRemSysNames[parsed.key] = remoteSys;
        }
      });
      await _safeWalk(session, AppConstants.oidLldpRemPortId, (oidStr, vb) {
        final val = vb.value?.toString().trim() ?? '';
        final parsed = SnmpParsers.parseLldpRemoteKey(oidStr);
        if (val.isNotEmpty && parsed != null) lldpRemPortIds[parsed.key] = val;
      });
      await _safeWalk(session, AppConstants.oidLldpRemPortDesc, (oidStr, vb) {
        final val = vb.value?.toString().trim() ?? '';
        final parsed = SnmpParsers.parseLldpRemoteKey(oidStr);
        if (val.isNotEmpty && parsed != null) lldpRemPortDescs[parsed.key] = val;
      });

      // 9. IP-MIB ARP table for cross-VLAN IP resolution
      await _safeWalk(session, AppConstants.oidIpNetToMediaPhysAddress,
          (oidStr, vb) {
        final ip = SnmpParsers.parseIpFromArpOid(oidStr);
        final mac = SnmpParsers.formatMacAddress(vb.value);
        if (ip != null && mac != null) {
          macToIp[mac] = ip;
        }
      });

      // 10. IGMP Snooping & Querier
      final snoopMsg = await _safeGet(session, AppConstants.oidCiscoIgmpSnooping);
      if (snoopMsg != null &&
          snoopMsg.pdu.varbinds.isNotEmpty &&
          _isReadableVarbind(snoopMsg.pdu.varbinds.first)) {
        igmpSnoopingEnabled =
            snoopMsg.pdu.varbinds.first.value.toString().trim() == '1';
      } else {
        final cbsMsg =
            await _safeGet(session, AppConstants.oidCiscoCbsIgmpSnooping);
        if (cbsMsg != null &&
            cbsMsg.pdu.varbinds.isNotEmpty &&
            _isReadableVarbind(cbsMsg.pdu.varbinds.first)) {
          igmpSnoopingEnabled =
              cbsMsg.pdu.varbinds.first.value.toString().trim() == '1';
        }
      }

      await _safeWalk(session, AppConstants.oidIgmpInterfaceQuerier, (oidStr, vb) {
        final vlanId = int.tryParse(oidStr.split('.').last) ?? 1;
        final querierIp = vb.value?.toString().trim() ?? '';
        if (querierIp.isNotEmpty && querierIp != '0.0.0.0') {
          igmpVlans.add(
            IgmpVlanInfo(
              vlanId: vlanId,
              snoopingEnabled: igmpSnoopingEnabled,
              activeQuerierIp: querierIp,
              isLocalSwitchQuerier: querierIp == target.ipAddress,
            ),
          );
        }
      });

      if (igmpVlans.isEmpty) {
        await _safeWalk(session, AppConstants.oidCiscoIgmpQuerier, (oidStr, vb) {
          final vlanId = int.tryParse(oidStr.split('.').last) ?? 1;
          final querierIp = vb.value?.toString().trim() ?? '';
          if (querierIp.isNotEmpty && querierIp != '0.0.0.0') {
            igmpVlans.add(
              IgmpVlanInfo(
                vlanId: vlanId,
                snoopingEnabled: true,
                activeQuerierIp: querierIp,
                isLocalSwitchQuerier: querierIp == target.ipAddress,
              ),
            );
          }
        });
      }

      // 11. ENTITY-SENSOR-MIB (SFP Optical DOM & Temperature) + Vendor Temp Fallbacks
      await _safeWalk(session, VendorOidProfiles.oidEntPhySensorValue,
          (oidStr, vb) {
        final idx = int.tryParse(oidStr.split('.').last);
        final val = int.tryParse(vb.value?.toString().trim() ?? '');
        if (idx != null && val != null) entSensorValues[idx] = val;
      });
      if (entSensorValues.isNotEmpty) {
        await _safeWalk(session, VendorOidProfiles.oidEntPhysicalName,
            (oidStr, vb) {
          final idx = int.tryParse(oidStr.split('.').last);
          final name = vb.value?.toString().trim() ?? '';
          if (idx != null && name.isNotEmpty) entNames[idx] = name;
        });
        await _safeWalk(session, VendorOidProfiles.oidEntPhySensorType,
            (oidStr, vb) {
          final idx = int.tryParse(oidStr.split('.').last);
          final val = SnmpParsers.parseNonNegativeInt(vb.value);
          if (idx != null && val != null) entSensorTypes[idx] = val;
        });
        await _safeWalk(session, VendorOidProfiles.oidEntPhySensorScale,
            (oidStr, vb) {
          final idx = int.tryParse(oidStr.split('.').last);
          final val = SnmpParsers.parseNonNegativeInt(vb.value);
          if (idx != null && val != null) entSensorScales[idx] = val;
        });
        await _safeWalk(session, VendorOidProfiles.oidEntPhySensorPrecision,
            (oidStr, vb) {
          final idx = int.tryParse(oidStr.split('.').last);
          final val = int.tryParse(vb.value?.toString().trim() ?? '');
          if (idx != null && val != null) entSensorPrecisions[idx] = val;
        });
      } else {
        for (final tempOid in const [
          VendorOidProfiles.oidNetgearTempC,
          VendorOidProfiles.oidCiscoEnvTempC,
          VendorOidProfiles.oidCiscoCbsTempC,
        ]) {
          await _safeWalk(session, tempOid, (_, vb) {
            final t = int.tryParse(vb.value?.toString().trim() ?? '');
            if (t != null && t > 0 && t < 130) {
              if (vendorChassisTempC == null || t > vendorChassisTempC!) {
                vendorChassisTempC = t.toDouble();
              }
            }
          });
          if (vendorChassisTempC != null) break;
        }
      }
    } finally {
      session.close();
      stopwatch.stop();
    }

    // Build per-port LLDP lookup
    final lldpByLocalPort = <int, ({String sysName, String? port})>{};
    for (final entry in lldpRemSysNames.entries) {
      final localPort = lldpLocalPorts[entry.key];
      if (localPort != null) {
        lldpByLocalPort[localPort] = (
          sysName: entry.value,
          port: lldpRemPortDescs[entry.key] ?? lldpRemPortIds[entry.key],
        );
      }
    }

    final previousPortsByNumber = <int, SwitchPortTelemetry>{
      for (final p in previousState?.ports ?? const <SwitchPortTelemetry>[])
        p.portNumber: p,
    };
    final elapsed = previousState?.lastPolledAt != null
        ? now.difference(previousState!.lastPolledAt!)
        : Duration.zero;

    // Collect physical bridge ports (or fall back to ifIndices if bridge table empty)
    final allPortNumbers = <int>{
      ...bridgePortToIfIndex.keys,
      ...poePortStates.keys,
      ...stpPortStates.keys,
    };
    if (allPortNumbers.isEmpty) {
      allPortNumbers.addAll(ifIndexToName.keys.take(52));
    }

    final sortedPortNumbers = allPortNumbers.toList()..sort();
    final ports = <SwitchPortTelemetry>[];

    final parsedSensors = VendorOidProfiles.parseEntitySensors(
      names: entNames,
      types: entSensorTypes,
      scales: entSensorScales,
      precisions: entSensorPrecisions,
      values: entSensorValues,
    );
    final resolvedChassisTempC = parsedSensors.chassisTempC ?? vendorChassisTempC;

    for (final portNum in sortedPortNumbers) {
      final ifIdx = bridgePortToIfIndex[portNum] ?? portNum;
      final portName = ifIndexToName[ifIdx] ?? 'Port $portNum';
      final prev = previousPortsByNumber[portNum];

      final inOctets = ifInOctets[ifIdx] ?? 0;
      final outOctets = ifOutOctets[ifIdx] ?? 0;
      final rxMbps = prev != null && elapsed.inMilliseconds > 0
          ? SnmpParsers.computeMbps(
              previousOctets: prev.inOctets,
              currentOctets: inOctets,
              elapsed: elapsed,
            )
          : 0.0;
      final txMbps = prev != null && elapsed.inMilliseconds > 0
          ? SnmpParsers.computeMbps(
              previousOctets: prev.outOctets,
              currentOctets: outOctets,
              elapsed: elapsed,
            )
          : 0.0;

      final inErr = ifInErrors[ifIdx] ?? 0;
      final outErr = ifOutErrors[ifIdx] ?? 0;
      final inDisc = ifInDiscards[ifIdx] ?? 0;
      final outDisc = ifOutDiscards[ifIdx] ?? 0;

      final inErrDelta = prev != null
          ? SnmpParsers.computeCounterDelta(prev.inErrors, inErr)
          : 0;
      final outErrDelta = prev != null
          ? SnmpParsers.computeCounterDelta(prev.outErrors, outErr)
          : 0;
      final inDiscDelta = prev != null
          ? SnmpParsers.computeCounterDelta(prev.inDiscards, inDisc)
          : 0;
      final outDiscDelta = prev != null
          ? SnmpParsers.computeCounterDelta(prev.outDiscards, outDisc)
          : 0;

      final taggedVlans = <int>{
        if (bridgePortPvid.containsKey(portNum)) bridgePortPvid[portNum]!,
        for (final e in vlanEgressPorts.entries)
          if (e.value.contains(portNum)) e.key,
      };

      final lldp = lldpByLocalPort[portNum];
      final macMap = bridgePortMacs[portNum] ?? const <String, int?>{};
      final devices = macMap.entries.map((entry) {
        final mac = entry.key;
        return ConnectedPortDevice(
          macAddress: mac,
          displayName: resolveDeviceName(mac),
          vendor: resolveVendor(mac),
          ipAddress: macToIp[mac],
          vlanId: entry.value ?? bridgePortPvid[portNum],
          deviceType: resolveDeviceType(mac),
          lldpSysName: lldp?.sysName,
          lldpRemotePort: lldp?.port,
          hasCustomName: hasCustomName(mac),
        );
      }).toList();

      final speed = ifHighSpeed[ifIdx] ?? 0;
      final dom = parsedSensors.portDom[portNum];

      ports.add(
        SwitchPortTelemetry(
          portNumber: portNum,
          ifIndex: ifIdx,
          portName: portName,
          portAlias: ifIndexToAlias[ifIdx],
          isSfp: SnmpParsers.isSfpPortName(portName, speed),
          isAdminUp: ifAdminUp[ifIdx] ?? true,
          isOperUp: ifOperUp[ifIdx] ?? false,
          speedMbps: speed,
          duplex: ifDuplex[ifIdx] ?? DuplexMode.unknown,
          inOctets: inOctets,
          outOctets: outOctets,
          rxMbps: rxMbps,
          txMbps: txMbps,
          inErrors: inErr,
          outErrors: outErr,
          inErrorsDelta: inErrDelta,
          outErrorsDelta: outErrDelta,
          inDiscards: inDisc,
          outDiscards: outDisc,
          inDiscardsDelta: inDiscDelta,
          outDiscardsDelta: outDiscDelta,
          poeState: poePortStates[portNum] ?? PoePortState.unknown,
          poeClass: poePortClasses[portNum],
          poeWatts: poePortWatts[portNum],
          stpState: stpPortStates[portNum] ?? StpPortState.unknown,
          isStpRootPort: stpRootPort != null && stpRootPort == portNum,
          nativeVlan: bridgePortPvid[portNum] ?? 1,
          taggedVlans: taggedVlans,
          opticalRxDbm: dom?.rxPowerDbm,
          opticalTxDbm: dom?.txPowerDbm,
          sfpTempC: dom?.temperatureC,
          connectedDevices: devices,
          lldpNeighborName: lldp?.sysName,
          lldpNeighborPort: lldp?.port,
        ),
      );
    }

    final stpTopDelta = previousState != null
        ? SnmpParsers.computeCounterDelta(
            previousState.stpTopologyChanges,
            stpTopChanges,
          )
        : 0;

    final updatedSwitch = MonitoredSwitch(
      ipAddress: target.ipAddress,
      friendlyName: target.customName?.trim().isNotEmpty == true
          ? target.customName!.trim()
          : sysName,
      community: target.community,
      snmpPort: target.snmpPort,
      sysName: sysName,
      sysDescr: sysDescr,
      vendorModel: SnmpParsers.detectVendorModel(sysDescr),
      isOnline: true,
      uptimeTicks: uptimeTicks,
      previousUptimeTicks: previousState?.uptimeTicks,
      temperatureC: resolvedChassisTempC,
      poeBudgetWatts: poeBudgetWatts,
      poeConsumedWatts: poeConsumedWatts,
      stpBridgeMac: stpBridgeMac,
      stpPriority: stpPriority,
      stpDesignatedRootMac: stpDesignatedRootMac,
      stpDesignatedRootId: stpDesignatedRootId,
      stpRootCost: stpRootCost,
      stpRootPort: stpRootPort,
      stpTopologyChanges: stpTopChanges,
      stpTopologyChangesDelta: stpTopDelta,
      igmpSnoopingEnabled: igmpSnoopingEnabled,
      igmpVlans: igmpVlans,
      vlanNames: vlanNames,
      ports: ports,
      lastPolledAt: now,
      pollLatencyMs: stopwatch.elapsedMilliseconds,
    );

    final history = [
      ...?previousState?.uplinkBandwidthHistory,
      updatedSwitch.peakUplinkMbps,
    ];
    final trimmedHistory =
        history.length > 24 ? history.sublist(history.length - 24) : history;

    return updatedSwitch.copyWith(uplinkBandwidthHistory: trimmedHistory);
  }
}
