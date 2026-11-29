import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:show_scout/data/repositories/monitor_repository.dart';
import 'package:show_scout/data/services/snmp/snmp_parsers.dart';
import 'package:show_scout/domain/models/launch_adapter_config.dart';
import 'package:show_scout/domain/models/monitored_switch.dart';
import 'package:show_scout/domain/models/network_adapter_info.dart';
import 'package:show_scout/domain/models/switch_port_telemetry.dart';
import 'package:show_scout/domain/models/triage_alert.dart';

void main() {
  group('SnmpParsers', () {
    test('decodePortListBitmask decodes MSB-first 1-based IEEE 802.1Q ports', () {
      // 0x80 = port 1, 0x01 = port 8, second byte 0x80 = port 9
      final ports = SnmpParsers.decodePortListBitmask(
        Uint8List.fromList([0x81, 0x80]),
      );
      expect(ports, equals({1, 8, 9}));
    });

    test('parseBridgeId parses 8-byte big-endian binary and hex strings', () {
      final fromBytes = SnmpParsers.parseBridgeId(
        Uint8List.fromList([0x10, 0x00, 0x28, 0x80, 0x88, 0xAA, 0x00, 0x10]),
      );
      expect(fromBytes, isNotNull);
      expect(fromBytes!.priority, 4096);
      expect(fromBytes.mac, '28:80:88:AA:00:10');

      final fromHex = SnmpParsers.parseBridgeId('0x8000001122334455');
      expect(fromHex, isNotNull);
      expect(fromHex!.priority, 32768);
      expect(fromHex.mac, '00:11:22:33:44:55');
    });

    test('parseQBridgeFdbOid extracts VLAN ID and MAC', () {
      final parsed = SnmpParsers.parseQBridgeFdbOid(
        '1.3.6.1.2.1.17.7.1.2.2.1.2.20.0.29.193.153.17.3',
      );
      expect(parsed, isNotNull);
      expect(parsed!.vlanId, 20);
      expect(parsed.mac, '00:1D:C1:99:11:03');
    });

    test('computeMbps calculates throughput and guards counter resets', () {
      // 125,000,000 bytes in 10 seconds = 100 Mbps
      final mbps = SnmpParsers.computeMbps(
        previousOctets: 1000,
        currentOctets: 125001000,
        elapsed: const Duration(seconds: 10),
      );
      expect(mbps, closeTo(100.0, 0.01));

      // Counter reset -> 0.0
      final reset = SnmpParsers.computeMbps(
        previousOctets: 50000,
        currentOctets: 100,
        elapsed: const Duration(seconds: 5),
      );
      expect(reset, 0.0);
    });

    test('detectVendorModel identifies AV production switch families', () {
      expect(
        SnmpParsers.detectVendorModel('NETGEAR M4250-16XF AV Line v13.0'),
        'Netgear AV Line M4250',
      );
      expect(
        SnmpParsers.detectVendorModel('Luminex GigaCore 16Xt FW 2.11'),
        'Luminex GigaCore 16Xt',
      );
      expect(
        SnmpParsers.detectVendorModel('Cisco C1300-16P-2G Managed Switch'),
        'Cisco Catalyst 1300',
      );
    });
  });

  group('LaunchAdapterConfig CLI parsing & matching', () {
    const adapters = [
      NetworkAdapterInfo.all,
      NetworkAdapterInfo(name: 'eth0', ipAddress: '10.10.1.50'),
      NetworkAdapterInfo(name: 'wlan0', ipAddress: '192.168.1.99'),
    ];

    test('parses --adapter-ip and --adapter-name in both space and = forms', () {
      final cfg1 = LaunchAdapterConfig.fromArgs([
        '--adapter-ip',
        '10.10.1.50',
        '--adapter-name',
        'eth0',
      ]);
      expect(cfg1.adapterIp, '10.10.1.50');
      expect(cfg1.adapterName, 'eth0');

      final cfg2 = LaunchAdapterConfig.fromArgs([
        '--adapter-ip=192.168.1.99',
        '--adapter-name=wlan0',
      ]);
      expect(cfg2.adapterIp, '192.168.1.99');
      expect(cfg2.adapterName, 'wlan0');
    });

    test('matches exact IP first, then case-insensitive name', () {
      final byIp = LaunchAdapterConfig.fromArgs(['--adapter-ip=10.10.1.50']);
      expect(byIp.matchAdapter(adapters)?.name, 'eth0');

      final byName = LaunchAdapterConfig.fromArgs(['--adapter-name', 'WLAN0']);
      expect(byName.matchAdapter(adapters)?.ipAddress, '192.168.1.99');
    });
  });

  group('MonitorRepository Plain-English Triage Rules', () {
    final repo = MonitorRepository();

    test('flags offline switch as CRITICAL', () {
      const sw = MonitoredSwitch(
        ipAddress: '10.10.1.10',
        friendlyName: 'FOH Core',
        isOnline: false,
        lastError: 'Timeout',
      );
      final alerts = repo.evaluateSwitchAlerts(sw);
      expect(alerts, hasLength(1));
      expect(alerts.first.severity, AlertSeverity.critical);
      expect(alerts.first.headline, contains('Switch Offline'));
    });

    test('flags reboot, STP TCN, PoE fault, 100M trunk, and weak fiber', () {
      final sw = MonitoredSwitch(
        ipAddress: '10.10.1.11',
        friendlyName: 'Stage Left',
        isOnline: true,
        uptimeTicks: 1000,
        previousUptimeTicks: 90000,
        stpTopologyChanges: 5,
        stpTopologyChangesDelta: 1,
        poeBudgetWatts: 100,
        poeConsumedWatts: 92,
        ports: const [
          SwitchPortTelemetry(
            portNumber: 1,
            ifIndex: 1,
            portName: 'Port 1',
            isOperUp: true,
            speedMbps: 100,
            taggedVlans: {1, 10, 20},
            inErrors: 12,
            inErrorsDelta: 4,
          ),
          SwitchPortTelemetry(
            portNumber: 2,
            ifIndex: 2,
            portName: 'Port 2',
            isOperUp: false,
            poeState: PoePortState.fault,
          ),
          SwitchPortTelemetry(
            portNumber: 15,
            ifIndex: 15,
            portName: 'SFP15',
            isSfp: true,
            isOperUp: true,
            speedMbps: 10000,
            opticalRxDbm: -15.5,
          ),
        ],
      );

      final alerts = repo.evaluateSwitchAlerts(sw);
      final headlines = alerts.map((a) => a.headline).join(' | ');
      expect(headlines, contains('Switch Rebooted'));
      expect(headlines, contains('Ring Topology Recalculated'));
      expect(headlines, contains('Critical PoE Load'));
      expect(headlines, contains('Slow Link (100M)'));
      expect(headlines, contains('Cable/Signal Errors'));
      expect(headlines, contains('PoE Overload/Fault'));
      expect(headlines, contains('Weak Fiber Signal'));
    });
  });
}
