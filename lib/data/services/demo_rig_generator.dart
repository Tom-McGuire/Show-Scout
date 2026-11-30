import 'dart:math';

import '../../domain/models/connected_port_device.dart';
import '../../domain/models/monitored_switch.dart';
import '../../domain/models/switch_port_telemetry.dart';
import '../../domain/models/syslog_event.dart';
import 'syslog/syslog_listener_service.dart';

/// Interactive live-show fault scenarios for the Phase 3 Demo Fault Simulator.
enum DemoFaultType {
  linkDrop('Link Drop (SL Stagebox)'),
  speedStepDown('100M Step-Down (FOH Trunk)'),
  swappedCable('Swapped Cable (Truss 1 DMX)'),
  switchReboot('Switch Reboot (Truss 1)'),
  ringShift('STP Ring Shift (FOH Core)'),
  dirtyFiber('Dirty Fiber (-19.2 dBm)');

  const DemoFaultType(this.label);
  final String label;
}

/// Generates a realistic 4-switch live production / festival AV rig for Demo Mode
/// and advances live telemetry counters (bandwidth, PoE, errors) each tick.
class DemoRigGenerator {
  DemoRigGenerator._();

  static final Random _rng = Random(42);

  static const Map<int, String> defaultVlans = {
    1: 'Management',
    10: 'sACN / Art-Net',
    20: 'Dante Primary',
    30: 'NDI Video',
    40: 'Intercom / Comms',
  };

  /// Builds the initial 4-switch festival rig:
  /// 1. FOH Core (Netgear M4250 — STP ROOT + IGMP QUERIER)
  /// 2. Stage Left Rack (Luminex GigaCore 16Xt — Fiber Uplink + 100M step-down warning)
  /// 3. Stage Right Rack (Cisco Catalyst 1300 — STP Ring Split on Port 24 + CRC warning)
  /// 4. Truss 1 PoE (Netgear M4250-10G2F-PoE+ — High PoE Load 86% + PoE Fault on Port 6)
  static List<MonitoredSwitch> createFestivalRig({
    String Function(String mac, String fallback)? resolveName,
  }) {
    final now = DateTime.now();
    String nameFor(String mac, String fallback) =>
        resolveName != null ? resolveName(mac, fallback) : fallback;

    final fohPorts = <SwitchPortTelemetry>[
      _port(
        1,
        '0/1',
        alias: 'ETC Eos Apex 10',
        speed: 1000,
        rx: 18.4,
        tx: 42.1,
        vlan: 10,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:07:3B:10:44:01',
            displayName: nameFor('00:07:3B:10:44:01', 'FOH ETC Eos Apex'),
            vendor: 'Electronic Theatre Controls',
            ipAddress: '10.10.10.11',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      _port(
        2,
        '0/2',
        alias: 'MA3 Full-Size',
        speed: 1000,
        rx: 12.1,
        tx: 28.5,
        vlan: 10,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:1D:C1:44:22:02',
            displayName: nameFor('00:1D:C1:44:22:02', 'FOH grandMA3 Console'),
            vendor: 'MA Lighting',
            ipAddress: '10.10.10.12',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      _port(
        3,
        '0/3',
        alias: 'FOH Dante Console',
        speed: 1000,
        rx: 64.2,
        tx: 58.9,
        vlan: 20,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:1D:C1:99:11:03',
            displayName: nameFor('00:1D:C1:99:11:03', 'FOH DiGiCo Quantum'),
            vendor: 'Audinate Pty Ltd',
            ipAddress: '10.10.20.21',
            vlanId: 20,
            deviceType: 'audio',
          ),
        ],
      ),
      _port(
        4,
        '0/4',
        alias: 'FOH Clear-Com Panel',
        speed: 1000,
        rx: 4.5,
        tx: 4.2,
        vlan: 40,
        poeState: PoePortState.delivering,
        poeClass: 'Class 3',
        poeWatts: 9.4,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:0D:B9:40:12:04',
            displayName: nameFor('00:0D:B9:40:12:04', 'FOH Clear-Com V-Series'),
            vendor: 'Clear-Com',
            ipAddress: '10.10.40.15',
            vlanId: 40,
            deviceType: 'intercom',
          ),
        ],
      ),
      _port(
        5,
        '0/5',
        alias: 'Disguise Media Server',
        speed: 1000,
        rx: 120.4,
        tx: 485.0,
        vlan: 30,
        devices: [
          ConnectedPortDevice(
            macAddress: 'A0:36:9F:30:88:05',
            displayName: nameFor('A0:36:9F:30:88:05', 'FOH Disguise gx3'),
            vendor: 'Intel Corporate',
            ipAddress: '10.10.30.10',
            vlanId: 30,
            deviceType: 'video',
          ),
        ],
      ),
      for (var i = 6; i <= 12; i++) _unusedPort(i, '0/$i', vlan: 1),
      _port(
        13,
        'SFP1',
        alias: 'Fiber Trunk -> Stage Left',
        isSfp: true,
        speed: 10000,
        rx: 412.5,
        tx: 528.2,
        vlan: 1,
        taggedVlans: {1, 10, 20, 30, 40},
        stpState: StpPortState.forwarding,
        opticalRxDbm: -6.4,
        opticalTxDbm: -2.1,
        sfpTempC: 39.2,
        lldpNeighborName: 'SL-GigaCore-16Xt',
        lldpNeighborPort: 'SFP15',
      ),
      _port(
        14,
        'SFP2',
        alias: 'Fiber Trunk -> Stage Right',
        isSfp: true,
        speed: 10000,
        rx: 288.1,
        tx: 342.8,
        vlan: 1,
        taggedVlans: {1, 10, 20, 30, 40},
        stpState: StpPortState.forwarding,
        opticalRxDbm: -7.1,
        opticalTxDbm: -2.3,
        sfpTempC: 40.1,
        lldpNeighborName: 'SR-Cisco-C1300',
        lldpNeighborPort: 'Te1/0/1',
      ),
      _port(
        15,
        'SFP3',
        alias: 'Fiber Trunk -> Truss 1 PoE',
        isSfp: true,
        speed: 10000,
        rx: 94.0,
        tx: 112.4,
        vlan: 1,
        taggedVlans: {1, 10, 40},
        stpState: StpPortState.forwarding,
        opticalRxDbm: -8.2,
        opticalTxDbm: -2.4,
        sfpTempC: 38.5,
        lldpNeighborName: 'Truss1-M4250-PoE',
        lldpNeighborPort: 'SFP1',
      ),
      _unusedPort(16, 'SFP4', isSfp: true, vlan: 1),
    ];

    final stageLeftPorts = <SwitchPortTelemetry>[
      _port(
        1,
        'Port 1',
        alias: 'SL Rio3224-D2 Stagebox',
        speed: 1000,
        rx: 88.2,
        tx: 92.4,
        vlan: 20,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:A0:DE:20:51:01',
            displayName: nameFor('00:A0:DE:20:51:01', 'SL Yamaha Rio3224-D2'),
            vendor: 'Yamaha Corporation',
            ipAddress: '10.10.20.31',
            vlanId: 20,
            deviceType: 'audio',
          ),
        ],
      ),
      _port(
        2,
        'Port 2',
        alias: 'SL DMX Gateway A',
        speed: 1000,
        rx: 14.5,
        tx: 1.8,
        vlan: 10,
        poeState: PoePortState.delivering,
        poeClass: 'Class 2',
        poeWatts: 6.2,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:07:3B:10:88:02',
            displayName: nameFor('00:07:3B:10:88:02', 'SL ETC Response Mk2'),
            vendor: 'Electronic Theatre Controls',
            ipAddress: '10.10.10.41',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      _port(
        3,
        'Port 3',
        alias: 'SL NDI PTZ Cam 1',
        speed: 1000,
        rx: 1.4,
        tx: 142.6,
        vlan: 30,
        poeState: PoePortState.delivering,
        poeClass: 'Class 4',
        poeWatts: 18.5,
        devices: [
          ConnectedPortDevice(
            macAddress: 'B4:A3:82:30:11:03',
            displayName: nameFor('B4:A3:82:30:11:03', 'SL Sony FR7 NDI Cam'),
            vendor: 'Sony Corporation',
            ipAddress: '10.10.30.51',
            vlanId: 30,
            deviceType: 'video',
          ),
        ],
      ),
      // Intentional 100M step-down warning on a trunk uplink!
      _port(
        4,
        'Port 4',
        alias: 'Monitor World Sub-Switch',
        speed: 100,
        rx: 38.2,
        tx: 44.1,
        vlan: 1,
        taggedVlans: {1, 20, 40},
        inErrors: 19,
        inErrorsDelta: 3,
        lldpNeighborName: 'MonWorld-MiniSw',
        lldpNeighborPort: 'gi1',
        devices: [
          ConnectedPortDevice(
            macAddress: '28:80:88:11:04:04',
            displayName: nameFor('28:80:88:11:04:04', 'Monitor World Switch'),
            vendor: 'Netgear',
            ipAddress: '10.10.1.24',
            vlanId: 1,
            deviceType: 'switch',
          ),
        ],
      ),
      for (var i = 5; i <= 14; i++) _unusedPort(i, 'Port $i', vlan: 1),
      _port(
        15,
        'SFP15',
        alias: 'Fiber Uplink -> FOH Core',
        isSfp: true,
        speed: 10000,
        rx: 528.2,
        tx: 412.5,
        vlan: 1,
        taggedVlans: {1, 10, 20, 30, 40},
        stpState: StpPortState.forwarding,
        isStpRootPort: true,
        opticalRxDbm: -6.8,
        opticalTxDbm: -2.0,
        sfpTempC: 41.0,
        lldpNeighborName: 'FOH-Core-M4250',
        lldpNeighborPort: 'SFP1',
      ),
      _port(
        16,
        'SFP16',
        alias: 'Ring Fiber -> Stage Right',
        isSfp: true,
        speed: 10000,
        rx: 2.1,
        tx: 2.0,
        vlan: 1,
        taggedVlans: {1, 10, 20, 30, 40},
        stpState: StpPortState.forwarding,
        opticalRxDbm: -15.4, // Weak fiber Rx warning!
        opticalTxDbm: -2.2,
        sfpTempC: 42.3,
        lldpNeighborName: 'SR-Cisco-C1300',
        lldpNeighborPort: 'Te1/0/2',
      ),
    ];

    final stageRightPorts = <SwitchPortTelemetry>[
      _port(
        1,
        'gi1',
        alias: 'SR Amp Rack L-Acoustics',
        speed: 1000,
        rx: 74.0,
        tx: 12.1,
        vlan: 20,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:1B:C5:20:77:01',
            displayName: nameFor('00:1B:C5:20:77:01', 'SR LA12X Amp Rack'),
            vendor: 'L-Acoustics',
            ipAddress: '10.10.20.41',
            vlanId: 20,
            deviceType: 'audio',
          ),
        ],
      ),
      _port(
        2,
        'gi2',
        alias: 'SR LED Processor Brompton',
        speed: 1000,
        rx: 312.4,
        tx: 18.2,
        vlan: 30,
        devices: [
          ConnectedPortDevice(
            macAddress: '70:B3:D5:30:99:02',
            displayName: nameFor('70:B3:D5:30:99:02', 'SR Brompton SX40'),
            vendor: 'Brompton Technology',
            ipAddress: '10.10.30.61',
            vlanId: 30,
            deviceType: 'video',
          ),
        ],
      ),
      _port(
        3,
        'gi3',
        alias: 'SR Bolero Antenna',
        speed: 1000,
        rx: 6.2,
        tx: 5.9,
        vlan: 40,
        poeState: PoePortState.delivering,
        poeClass: 'Class 4',
        poeWatts: 14.2,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:1D:96:40:21:03',
            displayName: nameFor('00:1D:96:40:21:03', 'SR Riedel Bolero Ant'),
            vendor: 'Riedel Communications',
            ipAddress: '10.10.40.31',
            vlanId: 40,
            deviceType: 'intercom',
          ),
        ],
      ),
      for (var i = 4; i <= 14; i++) _unusedPort(i, 'gi$i', vlan: 1),
      _port(
        15,
        'Te1/0/1',
        alias: 'Fiber Uplink -> FOH Core',
        isSfp: true,
        speed: 10000,
        rx: 342.8,
        tx: 288.1,
        vlan: 1,
        taggedVlans: {1, 10, 20, 30, 40},
        stpState: StpPortState.forwarding,
        isStpRootPort: true,
        opticalRxDbm: -7.5,
        opticalTxDbm: -2.1,
        sfpTempC: 39.8,
        lldpNeighborName: 'FOH-Core-M4250',
        lldpNeighborPort: 'SFP2',
      ),
      // Healthy STP Ring Split port (Blocking)
      _port(
        16,
        'Te1/0/2',
        alias: 'Ring Backup -> Stage Left',
        isSfp: true,
        speed: 10000,
        rx: 0.1,
        tx: 0.1,
        vlan: 1,
        taggedVlans: {1, 10, 20, 30, 40},
        stpState: StpPortState.blocking,
        opticalRxDbm: -8.9,
        opticalTxDbm: -2.4,
        sfpTempC: 38.1,
        lldpNeighborName: 'SL-GigaCore-16Xt',
        lldpNeighborPort: 'SFP16',
      ),
    ];

    final trussPorts = <SwitchPortTelemetry>[
      _port(
        1,
        '0/1',
        alias: 'Truss 1 DMX Node L',
        speed: 1000,
        rx: 12.0,
        tx: 0.4,
        vlan: 10,
        poeState: PoePortState.delivering,
        poeClass: 'Class 3',
        poeWatts: 11.4,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:07:3B:10:61:01',
            displayName: nameFor('00:07:3B:10:61:01', 'Truss 1 DMX Node L'),
            vendor: 'Electronic Theatre Controls',
            ipAddress: '10.10.10.61',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      _port(
        2,
        '0/2',
        alias: 'Truss 1 DMX Node C',
        speed: 1000,
        rx: 12.2,
        tx: 0.5,
        vlan: 10,
        poeState: PoePortState.delivering,
        poeClass: 'Class 3',
        poeWatts: 11.8,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:07:3B:10:61:02',
            displayName: nameFor('00:07:3B:10:61:02', 'Truss 1 DMX Node C'),
            vendor: 'Electronic Theatre Controls',
            ipAddress: '10.10.10.62',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      _port(
        3,
        '0/3',
        alias: 'Truss 1 DMX Node R',
        speed: 1000,
        rx: 11.9,
        tx: 0.4,
        vlan: 10,
        poeState: PoePortState.delivering,
        poeClass: 'Class 3',
        poeWatts: 11.2,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:07:3B:10:61:03',
            displayName: nameFor('00:07:3B:10:61:03', 'Truss 1 DMX Node R'),
            vendor: 'Electronic Theatre Controls',
            ipAddress: '10.10.10.63',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      _port(
        4,
        '0/4',
        alias: 'Truss Followspot Tracker',
        speed: 1000,
        rx: 22.4,
        tx: 48.2,
        vlan: 10,
        poeState: PoePortState.delivering,
        poeClass: 'Class 4',
        poeWatts: 24.8,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:1E:C0:10:64:04',
            displayName: nameFor('00:1E:C0:10:64:04', 'RoboSpot Motion Cam'),
            vendor: 'Robe Lighting',
            ipAddress: '10.10.10.64',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      _port(
        5,
        '0/5',
        alias: 'Truss Bolero Antenna',
        speed: 1000,
        rx: 5.8,
        tx: 5.4,
        vlan: 40,
        poeState: PoePortState.delivering,
        poeClass: 'Class 4',
        poeWatts: 15.6,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:1D:96:40:65:05',
            displayName: nameFor('00:1D:96:40:65:05', 'Truss 1 Bolero Ant'),
            vendor: 'Riedel Communications',
            ipAddress: '10.10.40.65',
            vlanId: 40,
            deviceType: 'intercom',
          ),
        ],
      ),
      // Intentional PoE Fault critical alert!
      _port(
        6,
        '0/6',
        alias: 'Truss Aux DMX Node',
        isOperUp: false,
        speed: 0,
        vlan: 10,
        poeState: PoePortState.fault,
        poeClass: 'Class 4',
        poeWatts: 0.0,
        devices: [
          ConnectedPortDevice(
            macAddress: '00:07:3B:10:66:06',
            displayName: nameFor('00:07:3B:10:66:06', 'Truss 1 Aux DMX Node'),
            vendor: 'Electronic Theatre Controls',
            ipAddress: '10.10.10.66',
            vlanId: 10,
            deviceType: 'lighting',
          ),
        ],
      ),
      for (var i = 7; i <= 8; i++) _unusedPort(i, '0/$i', vlan: 10),
      _port(
        9,
        'SFP1',
        alias: 'Fiber Uplink -> FOH Core',
        isSfp: true,
        speed: 10000,
        rx: 112.4,
        tx: 94.0,
        vlan: 1,
        taggedVlans: {1, 10, 40},
        stpState: StpPortState.forwarding,
        isStpRootPort: true,
        opticalRxDbm: -8.5,
        opticalTxDbm: -2.2,
        sfpTempC: 44.1,
        lldpNeighborName: 'FOH-Core-M4250',
        lldpNeighborPort: 'SFP3',
      ),
      _unusedPort(10, 'SFP2', isSfp: true, vlan: 1),
    ];

    return [
      MonitoredSwitch(
        ipAddress: '10.10.1.10',
        friendlyName: 'FOH Core Switch',
        sysName: 'FOH-Core-M4250',
        sysDescr: 'NETGEAR M4250-16XF AV Line Managed Switch v13.0.4',
        vendorModel: 'Netgear AV Line M4250',
        isOnline: true,
        uptimeTicks: 48291000,
        temperatureC: 41.5,
        poeBudgetWatts: 195,
        poeConsumedWatts: 62,
        stpBridgeMac: '28:80:88:AA:00:10',
        stpPriority: 4096,
        stpDesignatedRootMac: '28:80:88:AA:00:10',
        stpDesignatedRootId: '4096 / 28:80:88:AA:00:10',
        stpRootCost: 0,
        stpTopologyChanges: 2,
        igmpSnoopingEnabled: true,
        igmpVlans: const [
          IgmpVlanInfo(
            vlanId: 10,
            snoopingEnabled: true,
            activeQuerierIp: '10.10.1.10',
            isLocalSwitchQuerier: true,
          ),
          IgmpVlanInfo(
            vlanId: 20,
            snoopingEnabled: true,
            activeQuerierIp: '10.10.1.10',
            isLocalSwitchQuerier: true,
          ),
          IgmpVlanInfo(
            vlanId: 30,
            snoopingEnabled: true,
            activeQuerierIp: '10.10.1.10',
            isLocalSwitchQuerier: true,
          ),
        ],
        vlanNames: defaultVlans,
        ports: fohPorts,
        uplinkBandwidthHistory: const [
          780, 820, 860, 910, 895, 930, 945, 920, 940, 941,
        ],
        lastPolledAt: now,
        pollLatencyMs: 14,
      ),
      MonitoredSwitch(
        ipAddress: '10.10.1.11',
        friendlyName: 'Stage Left Rack',
        sysName: 'SL-GigaCore-16Xt',
        sysDescr: 'Luminex GigaCore 16Xt RLinkX AV Switch FW 2.11',
        vendorModel: 'Luminex GigaCore 16Xt',
        isOnline: true,
        uptimeTicks: 48284000,
        temperatureC: 43.2,
        poeBudgetWatts: 240,
        poeConsumedWatts: 88,
        stpBridgeMac: '00:1B:1B:BB:00:11',
        stpPriority: 16384,
        stpDesignatedRootMac: '28:80:88:AA:00:10',
        stpDesignatedRootId: '4096 / 28:80:88:AA:00:10',
        stpRootCost: 2000,
        stpRootPort: 15,
        stpTopologyChanges: 2,
        igmpSnoopingEnabled: true,
        igmpVlans: const [
          IgmpVlanInfo(
            vlanId: 10,
            snoopingEnabled: true,
            activeQuerierIp: '10.10.1.10',
            isLocalSwitchQuerier: false,
          ),
          IgmpVlanInfo(
            vlanId: 20,
            snoopingEnabled: true,
            activeQuerierIp: '10.10.1.10',
            isLocalSwitchQuerier: false,
          ),
        ],
        vlanNames: defaultVlans,
        ports: stageLeftPorts,
        uplinkBandwidthHistory: const [
          820, 845, 890, 915, 900, 940, 932, 928, 948, 941,
        ],
        lastPolledAt: now,
        pollLatencyMs: 18,
      ),
      MonitoredSwitch(
        ipAddress: '10.10.1.12',
        friendlyName: 'Stage Right Rack',
        sysName: 'SR-Cisco-C1300',
        sysDescr: 'Cisco Catalyst C1300-16P-2G Managed Switch v4.1.0',
        vendorModel: 'Cisco Catalyst 1300',
        isOnline: true,
        uptimeTicks: 48279000,
        temperatureC: 39.8,
        poeBudgetWatts: 240,
        poeConsumedWatts: 74,
        stpBridgeMac: '68:CA:E4:CC:00:12',
        stpPriority: 16384,
        stpDesignatedRootMac: '28:80:88:AA:00:10',
        stpDesignatedRootId: '4096 / 28:80:88:AA:00:10',
        stpRootCost: 2000,
        stpRootPort: 15,
        stpTopologyChanges: 2,
        igmpSnoopingEnabled: true,
        igmpVlans: const [
          IgmpVlanInfo(
            vlanId: 20,
            snoopingEnabled: true,
            activeQuerierIp: '10.10.1.10',
            isLocalSwitchQuerier: false,
          ),
        ],
        vlanNames: defaultVlans,
        ports: stageRightPorts,
        uplinkBandwidthHistory: const [
          580, 610, 625, 640, 615, 635, 628, 630, 622, 631,
        ],
        lastPolledAt: now,
        pollLatencyMs: 21,
      ),
      MonitoredSwitch(
        ipAddress: '10.10.1.13',
        friendlyName: 'Truss 1 PoE Switch',
        sysName: 'Truss1-M4250-PoE',
        sysDescr: 'NETGEAR M4250-10G2F-PoE+ AV Line Switch v13.0.4',
        vendorModel: 'Netgear AV Line M4250',
        isOnline: true,
        uptimeTicks: 18420000,
        temperatureC: 51.4,
        poeBudgetWatts: 125,
        poeConsumedWatts: 108, // 86.4% -> High PoE Load warning!
        stpBridgeMac: '28:80:88:DD:00:13',
        stpPriority: 32768,
        stpDesignatedRootMac: '28:80:88:AA:00:10',
        stpDesignatedRootId: '4096 / 28:80:88:AA:00:10',
        stpRootCost: 2000,
        stpRootPort: 9,
        stpTopologyChanges: 1,
        igmpSnoopingEnabled: true,
        igmpVlans: const [
          IgmpVlanInfo(
            vlanId: 10,
            snoopingEnabled: true,
            activeQuerierIp: '10.10.1.10',
            isLocalSwitchQuerier: false,
          ),
        ],
        vlanNames: defaultVlans,
        ports: trussPorts,
        uplinkBandwidthHistory: const [
          185, 192, 201, 198, 210, 204, 208, 202, 205, 206,
        ],
        lastPolledAt: now,
        pollLatencyMs: 16,
      ),
    ];
  }

  /// Advances live simulated telemetry by one poll interval for Demo Mode.
  static List<MonitoredSwitch> advanceSimulation(
    List<MonitoredSwitch> current, {
    int intervalSeconds = 5,
  }) {
    final now = DateTime.now();
    return current.map((sw) {
      final updatedPorts = sw.ports.map((p) {
        if (!p.isOperUp) return p;
        final jitterRx = (p.rxMbps * (0.94 + _rng.nextDouble() * 0.12))
            .clamp(0.1, p.speedMbps.toDouble());
        final jitterTx = (p.txMbps * (0.94 + _rng.nextDouble() * 0.12))
            .clamp(0.1, p.speedMbps.toDouble());
        final errIncrement = p.isSlowTrunk ? (_rng.nextInt(3) + 1) : 0;
        return p.copyWith(
          rxMbps: double.parse(jitterRx.toStringAsFixed(1)),
          txMbps: double.parse(jitterTx.toStringAsFixed(1)),
          inOctets: p.inOctets + (jitterRx * 125000 * intervalSeconds).round(),
          outOctets: p.outOctets + (jitterTx * 125000 * intervalSeconds).round(),
          inErrors: p.inErrors + errIncrement,
          inErrorsDelta: errIncrement,
        );
      }).toList();

      final nextSwitch = sw.copyWith(
        previousUptimeTicks: sw.uptimeTicks,
        uptimeTicks: (sw.uptimeTicks ?? 0) + intervalSeconds * 100,
        ports: updatedPorts,
        lastPolledAt: now,
        pollLatencyMs: 12 + _rng.nextInt(12),
      );
      final hist = [...sw.uplinkBandwidthHistory, nextSwitch.peakUplinkMbps];
      return nextSwitch.copyWith(
        uplinkBandwidthHistory:
            hist.length > 24 ? hist.sublist(hist.length - 24) : hist,
      );
    }).toList();
  }

  /// Creates realistic RFC 3164 / RFC 5424 switch Syslog datagrams for Demo Mode
  /// so technicians can see real-time port correlation and flapping detection.
  static List<SyslogEvent> createDemoSyslogEvents() {
    final now = DateTime.now();
    return [
      SyslogMessageParser.parse(
        raw:
            '<187>Nov 29 08:04:12 Truss1-M4250-PoE TRAPMGR[120]: PoE power overload fault on interface 0/6 (port shut down)',
        sourceIp: '10.10.1.13',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 42)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<188>Nov 29 08:04:20 SL-GigaCore-16Xt LINK[44]: Port 4 link state changed to down',
        sourceIp: '10.10.1.11',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 35)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<189>Nov 29 08:04:24 SL-GigaCore-16Xt LINK[44]: Port 4 link state changed to up',
        sourceIp: '10.10.1.11',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 28)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<188>Nov 29 08:04:31 SL-GigaCore-16Xt LINK[44]: Port 4 link state changed to down',
        sourceIp: '10.10.1.11',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 18)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<189>Nov 29 08:04:35 SL-GigaCore-16Xt LINK[44]: Port 4 link state changed to up',
        sourceIp: '10.10.1.11',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 10)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<190>Nov 29 08:04:40 SR-Cisco-C1300 %LINK-5-CHANGED: Interface Te1/0/2 RSTP port state Blocking (Ring Backup)',
        sourceIp: '10.10.1.12',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 5)),
      ),
      // Connected endpoint device logs (populate the port's DEVICE LOG tab without raising network alarms)
      SyslogMessageParser.parse(
        raw:
            '<134>Nov 29 08:04:42 FOH-Eos-Apex eos-show[812]: sACN Universe 1-16 active; Cue 42.5 GO executed (backup console synced)',
        sourceIp: '10.10.10.11',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 12)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<133>Nov 29 08:04:44 FOH-Eos-Apex eos-show[812]: RDM discovery completed on DMX Gateways (0 fixture faults)',
        sourceIp: '10.10.10.11',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 6)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<134>Nov 29 08:04:45 SL-Rio3224 dante-clock[104]: PTPv1/v2 Grandmaster locked (48 kHz, offset +42 ns)',
        sourceIp: '10.10.20.31',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 4)),
      ),
      SyslogMessageParser.parse(
        raw:
            '<134>Nov 29 08:04:46 SR-Brompton-SX40 tessera[301]: Genlock 59.94Hz locked; panel string 1-8 online (42°C)',
        sourceIp: '10.10.30.61',
        sourcePort: 514,
        receivedAt: now.subtract(const Duration(seconds: 2)),
      ),
    ];
  }

  /// Injects a realistic live-production fault into [current] for Demo Mode
  /// testing, returning the mutated rig and an optional matching Syslog event.
  static ({List<MonitoredSwitch> switches, SyslogEvent? syslogEvent})
  injectFault(List<MonitoredSwitch> current, DemoFaultType fault) {
    final now = DateTime.now();
    final updated = List<MonitoredSwitch>.from(current);
    SyslogEvent? syslogEvent;

    switch (fault) {
      case DemoFaultType.linkDrop:
        // Drop Stage Left Port 1 (SL Yamaha Rio3224-D2)
        for (var i = 0; i < updated.length; i++) {
          if (updated[i].ipAddress == '10.10.1.11') {
            final ports = updated[i].ports.map((p) {
              if (p.portNumber == 1) {
                return p.copyWith(
                  isOperUp: false,
                  speedMbps: 0,
                  rxMbps: 0,
                  txMbps: 0,
                );
              }
              return p;
            }).toList();
            updated[i] = updated[i].copyWith(ports: ports, lastPolledAt: now);
            syslogEvent = SyslogMessageParser.parse(
              raw:
                  '<187>Nov 29 09:15:01 SL-GigaCore-16Xt LINK[44]: Port 1 link state changed to down',
              sourceIp: '10.10.1.11',
              sourcePort: 514,
              receivedAt: now,
            );
          }
        }
      case DemoFaultType.speedStepDown:
        // Step FOH Core Port 14 (SFP2 -> Stage Right) down to 100M
        for (var i = 0; i < updated.length; i++) {
          if (updated[i].ipAddress == '10.10.1.10') {
            final ports = updated[i].ports.map((p) {
              if (p.portNumber == 14) {
                return p.copyWith(
                  speedMbps: 100,
                  inErrors: p.inErrors + 14,
                  inErrorsDelta: 14,
                );
              }
              return p;
            }).toList();
            updated[i] = updated[i].copyWith(ports: ports, lastPolledAt: now);
          }
        }
      case DemoFaultType.swappedCable:
        // Swap Truss 1 Port 1 (DMX Node L) and Port 2 (DMX Node C) connected devices
        for (var i = 0; i < updated.length; i++) {
          if (updated[i].ipAddress == '10.10.1.13') {
            final p1 = updated[i].ports.firstWhere((p) => p.portNumber == 1);
            final p2 = updated[i].ports.firstWhere((p) => p.portNumber == 2);
            final ports = updated[i].ports.map((p) {
              if (p.portNumber == 1) {
                return p.copyWith(connectedDevices: p2.connectedDevices);
              }
              if (p.portNumber == 2) {
                return p.copyWith(connectedDevices: p1.connectedDevices);
              }
              return p;
            }).toList();
            updated[i] = updated[i].copyWith(ports: ports, lastPolledAt: now);
          }
        }
      case DemoFaultType.switchReboot:
        // Reset Truss 1 PoE Switch uptime to 15 seconds
        for (var i = 0; i < updated.length; i++) {
          if (updated[i].ipAddress == '10.10.1.13') {
            updated[i] = updated[i].copyWith(
              previousUptimeTicks: updated[i].uptimeTicks ?? 18420000,
              uptimeTicks: 1500,
              lastPolledAt: now,
            );
          }
        }
      case DemoFaultType.ringShift:
        // Trigger STP topology change and shift Root away from FOH Core
        for (var i = 0; i < updated.length; i++) {
          if (updated[i].ipAddress == '10.10.1.10') {
            updated[i] = updated[i].copyWith(
              stpRootCost: 2000,
              stpDesignatedRootMac: '00:1B:1B:BB:00:11',
              stpDesignatedRootId: '4096 / 00:1B:1B:BB:00:11',
              stpTopologyChanges: updated[i].stpTopologyChanges + 1,
              stpTopologyChangesDelta: 1,
              lastPolledAt: now,
            );
            syslogEvent = SyslogMessageParser.parse(
              raw:
                  '<187>Nov 29 09:15:10 FOH-Core-M4250 STP[12]: RSTP topology change detected on SFP1',
              sourceIp: '10.10.1.10',
              sourcePort: 514,
              receivedAt: now,
            );
          }
        }
      case DemoFaultType.dirtyFiber:
        // Drop Stage Left SFP16 optical Rx power to -19.2 dBm (critical!)
        for (var i = 0; i < updated.length; i++) {
          if (updated[i].ipAddress == '10.10.1.11') {
            final ports = updated[i].ports.map((p) {
              if (p.portNumber == 16) {
                return p.copyWith(opticalRxDbm: -19.2);
              }
              return p;
            }).toList();
            updated[i] = updated[i].copyWith(ports: ports, lastPolledAt: now);
          }
        }
    }

    return (switches: updated, syslogEvent: syslogEvent);
  }

  static SwitchPortTelemetry _port(
    int number,
    String name, {
    String? alias,
    bool isSfp = false,
    bool isOperUp = true,
    int speed = 1000,
    double rx = 0,
    double tx = 0,
    int vlan = 1,
    Set<int>? taggedVlans,
    int inErrors = 0,
    int inErrorsDelta = 0,
    PoePortState poeState = PoePortState.unknown,
    String? poeClass,
    double? poeWatts,
    StpPortState stpState = StpPortState.forwarding,
    bool isStpRootPort = false,
    double? opticalRxDbm,
    double? opticalTxDbm,
    double? sfpTempC,
    List<ConnectedPortDevice> devices = const [],
    String? lldpNeighborName,
    String? lldpNeighborPort,
  }) {
    return SwitchPortTelemetry(
      portNumber: number,
      ifIndex: number,
      portName: name,
      portAlias: alias,
      isSfp: isSfp,
      isAdminUp: true,
      isOperUp: isOperUp,
      speedMbps: speed,
      duplex: isOperUp ? DuplexMode.full : DuplexMode.unknown,
      rxMbps: rx,
      txMbps: tx,
      inErrors: inErrors,
      inErrorsDelta: inErrorsDelta,
      poeState: poeState,
      poeClass: poeClass,
      poeWatts: poeWatts,
      stpState: stpState,
      isStpRootPort: isStpRootPort,
      nativeVlan: vlan,
      taggedVlans: taggedVlans ?? {vlan},
      opticalRxDbm: opticalRxDbm,
      opticalTxDbm: opticalTxDbm,
      sfpTempC: sfpTempC,
      connectedDevices: devices,
      lldpNeighborName: lldpNeighborName,
      lldpNeighborPort: lldpNeighborPort,
    );
  }

  static SwitchPortTelemetry _unusedPort(
    int number,
    String name, {
    bool isSfp = false,
    int vlan = 1,
  }) {
    return SwitchPortTelemetry(
      portNumber: number,
      ifIndex: number,
      portName: name,
      isSfp: isSfp,
      isAdminUp: true,
      isOperUp: false,
      speedMbps: 0,
      nativeVlan: vlan,
      taggedVlans: {vlan},
    );
  }
}
