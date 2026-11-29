import 'dart:convert';
import 'dart:typed_data';

/// Defensive parsers for untrusted SNMP binary payloads, OIDs, and counters.
///
/// All byte operations perform strict bounds checking and network byte order
/// (`Endian.big`) awareness so malformed or truncated SNMP frames fail safely.
class SnmpParsers {
  SnmpParsers._();

  /// Maximum PortList bitmask length accepted (4096 bytes = 32,768 ports)
  /// to prevent memory/CPU exhaustion from maliciously oversized SNMP frames.
  static const int maxBitmaskBytes = 4096;

  /// Decodes an IEEE 802.1Q PortList bitmask into 1-based bridge port IDs.
  ///
  /// Per RFC 4363, bit 7 (MSB, `0x80`) of byte 0 corresponds to port 1.
  static Set<int> decodePortListBitmask(Uint8List bytes) {
    if (bytes.isEmpty) return const <int>{};
    final length = bytes.length > maxBitmaskBytes ? maxBitmaskBytes : bytes.length;
    final ports = <int>{};
    for (var byteIdx = 0; byteIdx < length; byteIdx++) {
      final b = bytes[byteIdx];
      if (b == 0) continue;
      for (var bit = 0; bit < 8; bit++) {
        if ((b & (0x80 >> bit)) != 0) {
          ports.add(byteIdx * 8 + bit + 1);
        }
      }
    }
    return ports;
  }

  /// Extracts raw bytes from a `dart_snmp` OCTET_STRING varbind value.
  ///
  /// Handles `Uint8List`, `List<int>`, hex strings (`0x...`), and base64-encoded
  /// strings emitted by `dart_snmp` when bytes exceed 127.
  static Uint8List extractOctetBytes(dynamic value) {
    if (value == null) return Uint8List(0);
    if (value is Uint8List) return value;
    if (value is List) {
      final ints = <int>[];
      for (final e in value) {
        if (e is int) {
          ints.add(e & 0xFF);
        } else {
          return Uint8List(0);
        }
      }
      return Uint8List.fromList(ints);
    }
    if (value is String && value.isNotEmpty) {
      if (value.startsWith('0x') || value.startsWith('0X')) {
        final hex = value.substring(2).replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
        if (hex.length >= 2 && hex.length.isEven) {
          final out = Uint8List(hex.length ~/ 2);
          for (var i = 0; i < out.length; i++) {
            out[i] = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16) ?? 0;
          }
          return out;
        }
      }
      try {
        final decoded = base64Decode(value);
        if (base64Encode(decoded) == value && decoded.any((b) => b > 127)) {
          return Uint8List.fromList(decoded);
        }
      } catch (_) {
        // Not valid base64 — fall through to raw Latin-1 code units.
      }
      return Uint8List.fromList(value.codeUnits.map((c) => c & 0xFF).toList());
    }
    return Uint8List(0);
  }

  /// Parses an 8-byte STP Bridge ID (2-byte big-endian priority + 6-byte MAC)
  /// from either raw bytes or a hex/colon/space-delimited string.
  static ({int priority, String mac, String formattedId})? parseBridgeId(
    dynamic raw,
  ) {
    if (raw == null) return null;

    if (raw is Uint8List || raw is List<int>) {
      final bytes = raw is Uint8List
          ? raw
          : Uint8List.fromList(raw.map((e) => e & 0xFF).toList());
      if (bytes.length < 8) return null;
      final view = ByteData.sublistView(bytes, 0, 8);
      final priority = view.getUint16(0, Endian.big);
      final mac = List.generate(
        6,
        (i) => bytes[2 + i].toRadixString(16).padLeft(2, '0').toUpperCase(),
      ).join(':');
      return (priority: priority, mac: mac, formattedId: '$priority / $mac');
    }

    final str = raw.toString().trim();
    if (str.isEmpty) return null;

    final clean = str.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
    if (clean.length == 16) {
      final priority = int.tryParse(clean.substring(0, 4), radix: 16);
      if (priority == null) return null;
      final macHex = clean.substring(4, 16).toUpperCase();
      final mac = List.generate(
        6,
        (i) => macHex.substring(i * 2, i * 2 + 2),
      ).join(':');
      return (priority: priority, mac: mac, formattedId: '$priority / $mac');
    }

    // Fallback: try octet decoding (e.g. base64-encoded 8 bytes from dart_snmp)
    final bytes = extractOctetBytes(str);
    if (bytes.length == 8) {
      return parseBridgeId(bytes);
    }

    return null;
  }

  /// Formats a 6-byte MAC address from raw bytes, hex string, or base64 string
  /// into canonical `AA:BB:CC:DD:EE:FF`. Returns `null` if invalid.
  static String? formatMacAddress(dynamic raw) {
    if (raw == null) return null;
    if (raw is Uint8List || raw is List) {
      final bytes = extractOctetBytes(raw);
      if (bytes.length != 6) return null;
      return bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(':');
    }

    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    final clean = str.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    if (clean.length == 12) {
      return List.generate(6, (i) => clean.substring(i * 2, i * 2 + 2)).join(':');
    }

    final bytes = extractOctetBytes(str);
    if (bytes.length == 6) {
      return formatMacAddress(bytes);
    }
    return null;
  }

  /// Extracts a 6-byte MAC address from the last 6 dotted numeric arcs of a
  /// `BRIDGE-MIB` (`dot1dTpFdbPort`) or `Q-BRIDGE-MIB` (`dot1qTpFdbPort`) OID.
  static String? parseMacFromFdbOid(String oidStr) {
    final parts = oidStr.split('.');
    if (parts.length < 6) return null;
    final tail = parts.sublist(parts.length - 6);
    final bytes = <int>[];
    for (final s in tail) {
      final val = int.tryParse(s);
      if (val == null || val < 0 || val > 255) return null;
      bytes.add(val);
    }
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
  }

  /// Extracts `(vlanId, macAddress)` from a `Q-BRIDGE-MIB` `dot1qTpFdbPort` OID:
  /// `1.3.6.1.2.1.17.7.1.2.2.1.2.<vlanId>.<m1>.<m2>.<m3>.<m4>.<m5>.<m6>`.
  static ({int vlanId, String mac})? parseQBridgeFdbOid(String oidStr) {
    final parts = oidStr.split('.');
    if (parts.length < 7) return null;
    final vlanId = int.tryParse(parts[parts.length - 7]);
    if (vlanId == null || vlanId < 1 || vlanId > 4094) return null;
    final mac = parseMacFromFdbOid(oidStr);
    if (mac == null) return null;
    return (vlanId: vlanId, mac: mac);
  }

  /// Extracts `(localPortNum, key)` from an `LLDP-MIB` remote table OID.
  static ({String key, int localPortNum})? parseLldpRemoteKey(String oidStr) {
    final parts = oidStr.split('.');
    if (parts.length < 2) return null;
    final localPortNum = int.tryParse(parts[parts.length - 2]);
    final remIdx = parts[parts.length - 1];
    if (localPortNum == null || localPortNum <= 0 || remIdx.isEmpty) return null;
    return (key: '$localPortNum.$remIdx', localPortNum: localPortNum);
  }

  /// Extracts an IPv4 address from the last 4 arcs of an `IP-MIB`
  /// `ipNetToMediaPhysAddress` OID (`1.3.6.1.2.1.4.22.1.2.<ifIdx>.<a>.<b>.<c>.<d>`).
  static String? parseIpFromArpOid(String oidStr) {
    final parts = oidStr.split('.');
    if (parts.length < 4) return null;
    final tail = parts.sublist(parts.length - 4);
    final octets = <int>[];
    for (final s in tail) {
      final v = int.tryParse(s);
      if (v == null || v < 0 || v > 255) return null;
      octets.add(v);
    }
    return octets.join('.');
  }

  /// Safely parses an unsigned integer or Counter64/TimeTicks SNMP value.
  static int? parseNonNegativeInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value >= 0 ? value : null;
    if (value is BigInt) {
      if (value < BigInt.zero) return null;
      return value.toInt();
    }
    final str = value.toString().trim();
    if (str.isEmpty) return null;
    final parsed = int.tryParse(str);
    if (parsed != null && parsed >= 0) return parsed;
    final big = BigInt.tryParse(str);
    if (big != null && big >= BigInt.zero) return big.toInt();
    return null;
  }

  /// Computes a safe non-negative counter delta between consecutive polls.
  /// Returns `0` on counter reset / negative rollback.
  static int computeCounterDelta(int previous, int current) {
    if (previous < 0 || current < 0) return 0;
    if (current < previous) return 0;
    return current - previous;
  }

  /// Computes throughput in Mbps from two octet counter readings and elapsed
  /// poll duration. Guards against zero/negative intervals and counter resets.
  static double computeMbps({
    required int previousOctets,
    required int currentOctets,
    required Duration elapsed,
  }) {
    final seconds = elapsed.inMilliseconds / 1000.0;
    if (seconds <= 0.0 || currentOctets < previousOctets) return 0.0;
    final deltaBytes = currentOctets - previousOctets;
    return (deltaBytes * 8.0) / (seconds * 1000000.0);
  }

  /// Detects a concise vendor/model string from SNMP `sysDescr`.
  static String detectVendorModel(String? sysDescr) {
    if (sysDescr == null || sysDescr.trim().isEmpty) return 'Managed Switch';
    final lower = sysDescr.toLowerCase();

    if (lower.contains('m4250')) return 'Netgear AV Line M4250';
    if (lower.contains('m4300')) return 'Netgear M4300';
    if (lower.contains('m4350')) return 'Netgear AV Line M4350';
    if (lower.contains('netgear')) return 'Netgear Managed Switch';

    if (lower.contains('gigacore')) {
      final match = RegExp(r'gigacore\s*[0-9a-zA-Z/+.-]+', caseSensitive: false)
          .firstMatch(sysDescr);
      return match != null ? 'Luminex ${match.group(0)}' : 'Luminex GigaCore';
    }
    if (lower.contains('luminex')) return 'Luminex Switch';

    if (lower.contains('c1300')) return 'Cisco Catalyst 1300';
    if (lower.contains('c1200')) return 'Cisco Catalyst 1200';
    if (lower.contains('cbs350')) return 'Cisco CBS350';
    if (lower.contains('cbs250')) return 'Cisco CBS250';
    if (lower.contains('sg350')) return 'Cisco SG350';
    if (lower.contains('catalyst')) return 'Cisco Catalyst';
    if (lower.contains('cisco')) return 'Cisco Switch';

    if (lower.contains('unifi') || lower.contains('ubiquiti')) {
      return 'Ubiquiti UniFi Switch';
    }
    if (lower.contains('aruba')) return 'HPE Aruba Switch';
    if (lower.contains('mikrotik')) return 'MikroTik Switch';

    final firstLine = sysDescr.split(RegExp(r'[\r\n]+')).first.trim();
    return firstLine.length > 36 ? '${firstLine.substring(0, 36)}…' : firstLine;
  }

  /// Infers whether a port name represents an SFP / SFP+ fiber/uplink slot.
  static bool isSfpPortName(String portName, int speedMbps) {
    final lower = portName.toLowerCase();
    if (lower.contains('sfp') ||
        lower.contains('te') ||
        lower.contains('tengig') ||
        lower.contains('10g') ||
        lower.contains('xg') ||
        lower.contains('fiber') ||
        lower.contains('opt')) {
      return true;
    }
    return speedMbps >= 10000;
  }

  /// Validates an IPv4 dotted-quad string (`0..255` per octet).
  static bool isValidIpv4(String raw) {
    final trimmed = raw.trim();
    final parts = trimmed.split('.');
    if (parts.length != 4) return false;
    for (final p in parts) {
      if (p.isEmpty || p.length > 3) return false;
      final val = int.tryParse(p);
      if (val == null || val < 0 || val > 255) return false;
    }
    return true;
  }
}
