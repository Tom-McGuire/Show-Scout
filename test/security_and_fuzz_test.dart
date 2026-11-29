import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:show_scout/data/services/baseline_service.dart';
import 'package:show_scout/data/services/net_design_bridge_service.dart';
import 'package:show_scout/data/services/snmp/snmp_parsers.dart';
import 'package:show_scout/data/services/snmp/vendor_oid_profiles.dart';
import 'package:show_scout/data/services/syslog/syslog_listener_service.dart';
import 'package:show_scout/data/services/syslog/syslog_port_correlator.dart';
import 'package:show_scout/domain/models/launch_adapter_config.dart';

/// Mandatory Security & Defensive Fuzzing Suite (`UI_AND_DESIGN_PRINCIPLES.md`).
/// Ensures all untrusted SNMP binary/OID/string parsers and CLI arg parsers
/// handle zero-byte, truncated, oversized, and random malformed inputs cleanly
/// without unhandled exceptions or runaway allocations.
void main() {
  group('Security & Fuzzing — SnmpParsers', () {
    test('decodePortListBitmask handles empty, random, and oversized payloads', () {
      expect(SnmpParsers.decodePortListBitmask(Uint8List(0)), isEmpty);

      // Oversized 100 KB malicious SNMP payload must be capped safely
      final oversized = Uint8List(100 * 1024)..fillRange(0, 100 * 1024, 0xFF);
      final ports = SnmpParsers.decodePortListBitmask(oversized);
      expect(ports.length, SnmpParsers.maxBitmaskBytes * 8);

      final rng = Random(1337);
      for (var i = 0; i < 200; i++) {
        final len = rng.nextInt(128);
        final buf = Uint8List.fromList(
          List.generate(len, (_) => rng.nextInt(256)),
        );
        expect(() => SnmpParsers.decodePortListBitmask(buf), returnsNormally);
      }
    });

    test('parseBridgeId fails gracefully on truncated, null, and fuzzed inputs', () {
      expect(SnmpParsers.parseBridgeId(null), isNull);
      expect(SnmpParsers.parseBridgeId(''), isNull);
      expect(SnmpParsers.parseBridgeId(Uint8List(0)), isNull);
      expect(SnmpParsers.parseBridgeId(Uint8List(7)), isNull);
      expect(SnmpParsers.parseBridgeId('ZZZZZZZZZZZZZZZZ'), isNull);
      expect(SnmpParsers.parseBridgeId('0x1234'), isNull);

      final rng = Random(2026);
      for (var i = 0; i < 250; i++) {
        final len = rng.nextInt(32);
        final bytes = Uint8List.fromList(
          List.generate(len, (_) => rng.nextInt(256)),
        );
        expect(() => SnmpParsers.parseBridgeId(bytes), returnsNormally);
        expect(
          () => SnmpParsers.parseBridgeId(String.fromCharCodes(bytes)),
          returnsNormally,
        );
      }
    });

    test('formatMacAddress and extractOctetBytes survive malformed strings/bytes', () {
      final malformedInputs = <dynamic>[
        null,
        '',
        'not-a-mac',
        '0x',
        '0x1',
        '0xGGGG',
        '!!!@@@###',
        Uint8List(0),
        Uint8List(5),
        Uint8List(7),
        [-1, -255, 999999, 0, 1, 2],
        'A' * 10000,
      ];

      for (final input in malformedInputs) {
        expect(() => SnmpParsers.extractOctetBytes(input), returnsNormally);
        expect(() => SnmpParsers.formatMacAddress(input), returnsNormally);
      }
    });

    test('OID parsers reject malformed, negative, and out-of-range arcs', () {
      const badMacOids = [
        '',
        '.',
        '1.3.6',
        '1.3.6.1.2.1.17.4.3.1.2.256.0.0.0.0.1',
        '1.3.6.1.2.1.17.4.3.1.2.-1.0.0.0.0.1',
        'abc.def.ghi.jkl.mno.pqr',
        '1.0.8802.1.1.2.1.4.1.1.9.-5.1',
        '1.3.6.1.2.1.4.22.1.2.1.999.0.0.1',
      ];
      const badQBridgeOids = [
        ...badMacOids,
        '1.3.6.1.2.1.17.7.1.2.2.1.2.9999.0.1.2.3.4.5',
        '1.3.6.1.2.1.17.7.1.2.2.1.2.0.0.1.2.3.4.5',
      ];

      for (final oid in badMacOids) {
        expect(SnmpParsers.parseMacFromFdbOid(oid), isNull);
      }
      for (final oid in badQBridgeOids) {
        expect(SnmpParsers.parseQBridgeFdbOid(oid), isNull);
      }
      expect(SnmpParsers.parseLldpRemoteKey('1.0.8802.1.1.2.1.4.1.1.9.-5.1'), isNull);
      expect(SnmpParsers.parseIpFromArpOid('1.3.6.1.2.1.4.22.1.2.1.999.0.0.1'), isNull);
    });

    test('counter delta & throughput math reject negative/zero-duration/rollover', () {
      expect(SnmpParsers.computeCounterDelta(-10, 50), 0);
      expect(SnmpParsers.computeCounterDelta(100, -5), 0);
      expect(SnmpParsers.computeCounterDelta(500, 100), 0);
      expect(
        SnmpParsers.computeMbps(
          previousOctets: 100,
          currentOctets: 5000,
          elapsed: Duration.zero,
        ),
        0.0,
      );
      expect(
        SnmpParsers.computeMbps(
          previousOctets: 100,
          currentOctets: 5000,
          elapsed: const Duration(seconds: -5),
        ),
        0.0,
      );
      expect(SnmpParsers.parseNonNegativeInt('-99999'), isNull);
      expect(SnmpParsers.parseNonNegativeInt('not-a-number'), isNull);
    });

    test('isValidIpv4 rejects invalid IPv4 strings', () {
      const invalidIps = [
        '',
        '999.1.1.1',
        '10.10.1',
        '10.10.1.1.1',
        '10.10.-1.1',
        '10.10.1.256',
        '10.10.1.1; rm -rf /',
        'fe80::1',
      ];
      for (final ip in invalidIps) {
        expect(SnmpParsers.isValidIpv4(ip), isFalse, reason: 'Failed for $ip');
      }
    });

    test('LaunchAdapterConfig.fromArgs safely handles malformed CLI args', () {
      final fuzzedArgs = [
        ['--adapter-ip'],
        ['--adapter-name'],
        ['--adapter-ip='],
        ['--adapter-name=   '],
        ['--adapter-ip', '--adapter-name', 'eth0'],
        ['--unknown-flag', 'val', '--adapter-ip=10.0.0.1'],
        List.filled(500, '--adapter-ip'),
      ];
      for (final args in fuzzedArgs) {
        expect(() => LaunchAdapterConfig.fromArgs(args), returnsNormally);
      }
    });
  });

  group('Security & Fuzzing — Syslog Parser & Port Correlator', () {
    test('SyslogMessageParser survives empty, oversized, invalid PRI, and binary payloads', () {
      final rng = Random(9001);
      final adversarial = <String>[
        '',
        '   ',
        '<999>1 2026-01-01T00:00:00Z host app - - invalid pri',
        '<-1>negative pri',
        '<0>',
        '<191>1 - - - - - -',
        'A' * 120000, // Oversized > 64KB payload must be bounded
        '\u202E<134>Nov 29 08:00:00 host app: \x00\x01\x07bidi spoof',
        for (var i = 0; i < 150; i++)
          String.fromCharCodes(
            List.generate(rng.nextInt(256), (_) => rng.nextInt(256)),
          ),
      ];

      final correlator = SyslogPortCorrelator();
      for (final raw in adversarial) {
        final ev = SyslogMessageParser.parse(raw: raw, sourceIp: '10.0.0.1');
        expect(ev.rawPayload.length, lessThanOrEqualTo(SyslogMessageParser.maxPayloadChars));
        expect(ev.message.contains('\u202E'), isFalse);
        expect(() => SyslogPortCorrelator.extractPort(ev.message), returnsNormally);
        expect(() => correlator.correlate(ev, const []), returnsNormally);
      }
    });
  });

  group('Security & Fuzzing — BaselineService & VendorOidProfiles', () {
    test('BaselineService.fromJsonString rejects malformed/oversized JSON safely', () {
      const service = BaselineService();
      for (final bad in [
        '',
        'not json',
        '[]',
        '{}',
        '{"switches": "wrong-type"}',
        '{"switches": {"10.0.0.1": "not-a-map"}}',
        'A' * (BaselineService.maxBaselineJsonChars + 10),
      ]) {
        expect(() => service.fromJsonString(bad), returnsNormally);
      }
      expect(service.fromJsonString('{"switches": "bad"}'), isNull);
    });

    test('VendorOidProfiles guards NaN, Inf, zero/negative Watts, and RFC 3433 sentinels', () {
      expect(VendorOidProfiles.wattsToDbm(0.0), isNull);
      expect(VendorOidProfiles.wattsToDbm(-0.5), isNull);
      expect(VendorOidProfiles.wattsToDbm(double.nan), isNull);
      expect(VendorOidProfiles.wattsToDbm(double.infinity), isNull);
      expect(
        VendorOidProfiles.scaleEntitySensorValue(
          rawValue: -1000000000,
          scaleCode: 9,
          precision: 0,
        ),
        isNull,
      );
      expect(
        VendorOidProfiles.scaleEntitySensorValue(
          rawValue: 500,
          scaleCode: 9,
          precision: 99,
        ),
        isNull,
      );
    });
  });

  group('Security & Fuzzing — NetDesignBridgeService (.netdesign)', () {
    test('importNetDesignJson safely rejects malformed, oversized, and out-of-range files', () {
      const bridge = NetDesignBridgeService();
      final badInputs = [
        '',
        'not json',
        '[]',
        '{}',
        '{"switches": []}',
        '{"switches": "invalid"}',
        '{"switches": [{"id": "", "ports": "bad", "links": 123}]}',
        '{"switches": [{"id": "sw1", "managementIp": "999.999.1.1", "stpPriority": -999999, "ports": [{"portNumber": -5, "nativeVlan": 99999}]}], "links": [{"sourceNodeId": "sw1", "sourcePortNumber": -1, "targetNodeId": "ghost", "targetPortNumber": 0}]}',
        'A' * (NetDesignBridgeService.maxJsonChars + 10),
      ];

      for (final raw in badInputs) {
        expect(() => bridge.importNetDesignJson(raw), returnsNormally);
      }
      expect(bridge.importNetDesignJson('{"switches": []}'), isNull);
    });
  });
}
