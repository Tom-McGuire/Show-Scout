/// Application constants, SNMP OIDs, and health thresholds for Show Scout.
class AppConstants {
  AppConstants._();

  static const String appName = 'Show Scout';
  static const String appTitleUpper = 'SHOW SCOUT';
  static const String appSubtitle = 'AV NETWORK HEALTH';
  static const String sourceAppId = 'show_scout';
  static const String appVersion = '0.6.1-beta';

  static const int defaultSnmpPort = 161;
  static const String defaultCommunity = 'public';
  static const List<int> pollIntervalsSeconds = [5, 10, 30];
  static const int defaultPollIntervalSeconds = 5;

  // --- Syslog Listener & Correlation ---
  static const int privilegedSyslogPort = 514;
  static const int unprivilegedSyslogPort = 5140;
  static const List<int> syslogPorts = [5140, 514];
  static const int flapThresholdCount = 3;
  static const Duration flapWindowDuration = Duration(seconds: 60);
  static const int maxSyslogEventsRetained = 500;

  // --- Health Thresholds ---
  static const double poeWarningPercent = 80.0;
  static const double poeCriticalPercent = 90.0;
  static const double bandwidthWarningPercent = 80.0;
  static const double opticalRxWarningDbm = -14.0;
  static const double opticalRxCriticalDbm = -18.0;
  static const double switchTempWarningC = 55.0;
  static const double switchTempCriticalC = 68.0;
  static const int defaultStpPriority = 32768;

  // --- SNMPv2-MIB ---
  static const String oidSysDescr = '1.3.6.1.2.1.1.1.0';
  static const String oidSysUpTime = '1.3.6.1.2.1.1.3.0';
  static const String oidSysName = '1.3.6.1.2.1.1.5.0';

  // --- IF-MIB ---
  static const String oidIfAdminStatus = '1.3.6.1.2.1.2.2.1.7';
  static const String oidIfOperStatus = '1.3.6.1.2.1.2.2.1.8';
  static const String oidIfInDiscards = '1.3.6.1.2.1.2.2.1.13';
  static const String oidIfInErrors = '1.3.6.1.2.1.2.2.1.14';
  static const String oidIfOutDiscards = '1.3.6.1.2.1.2.2.1.19';
  static const String oidIfOutErrors = '1.3.6.1.2.1.2.2.1.20';
  static const String oidIfName = '1.3.6.1.2.1.31.1.1.1.1';
  static const String oidIfHCInOctets = '1.3.6.1.2.1.31.1.1.1.6';
  static const String oidIfHCOutOctets = '1.3.6.1.2.1.31.1.1.1.10';
  static const String oidIfHighSpeed = '1.3.6.1.2.1.31.1.1.1.15';
  static const String oidIfAlias = '1.3.6.1.2.1.31.1.1.1.18';

  // --- EtherLike-MIB ---
  static const String oidDot3StatsDuplexStatus = '1.3.6.1.2.1.10.7.2.1.19';

  // --- POWER-ETHERNET-MIB & Cisco PoE ---
  static const String oidPethPsePortDetectionStatus = '1.3.6.1.2.1.105.1.1.1.6';
  static const String oidPethPsePortPowerClass = '1.3.6.1.2.1.105.1.1.1.10';
  static const String oidPethMainPsePower = '1.3.6.1.2.1.105.1.3.1.1.2';
  static const String oidPethMainPseConsumption = '1.3.6.1.2.1.105.1.3.1.1.4';
  static const String oidCiscoPoePortWattsMw = '1.3.6.1.4.1.9.9.402.1.2.1.9';

  // --- BRIDGE-MIB (STP & FDB) ---
  static const String oidDot1dBaseBridgeAddress = '1.3.6.1.2.1.17.1.1.0';
  static const String oidDot1dBasePortIfIndex = '1.3.6.1.2.1.17.1.4.1.2';
  static const String oidDot1dStpPriority = '1.3.6.1.2.1.17.2.2.0';
  static const String oidDot1dStpTimeSinceTopChange = '1.3.6.1.2.1.17.2.3.0';
  static const String oidDot1dStpTopChanges = '1.3.6.1.2.1.17.2.4.0';
  static const String oidDot1dStpDesignatedRoot = '1.3.6.1.2.1.17.2.5.0';
  static const String oidDot1dStpRootCost = '1.3.6.1.2.1.17.2.6.0';
  static const String oidDot1dStpRootPort = '1.3.6.1.2.1.17.2.7.0';
  static const String oidDot1dStpPortState = '1.3.6.1.2.1.17.2.15.1.3';
  static const String oidDot1dStpPortDesignatedBridge =
      '1.3.6.1.2.1.17.2.15.1.8';
  static const String oidDot1dTpFdbPort = '1.3.6.1.2.1.17.4.3.1.2';

  // --- Q-BRIDGE-MIB (VLANs & Multi-VLAN FDB) ---
  static const String oidDot1qTpFdbPort = '1.3.6.1.2.1.17.7.1.2.2.1.2';
  static const String oidDot1qVlanCurrentEgressPorts =
      '1.3.6.1.2.1.17.7.1.4.2.1.4';
  static const String oidDot1qVlanCurrentUntaggedPorts =
      '1.3.6.1.2.1.17.7.1.4.2.1.5';
  static const String oidDot1qVlanStaticName = '1.3.6.1.2.1.17.7.1.4.3.1.1';
  static const String oidDot1qPvid = '1.3.6.1.2.1.17.7.1.4.5.1.1';

  // --- LLDP-MIB ---
  static const String oidLldpRemPortId = '1.0.8802.1.1.2.1.4.1.1.7';
  static const String oidLldpRemPortDesc = '1.0.8802.1.1.2.1.4.1.1.8';
  static const String oidLldpRemSysName = '1.0.8802.1.1.2.1.4.1.1.9';

  // --- IGMP-STD-MIB & Vendor Fallbacks ---
  static const String oidIgmpInterfaceQuerier = '1.3.6.1.2.1.85.1.1.1.9';
  static const String oidCiscoIgmpSnooping = '1.3.6.1.4.1.9.9.263.1.1.1.1.1';
  static const String oidCiscoIgmpQuerier = '1.3.6.1.4.1.9.9.263.1.1.1.1.3';
  static const String oidCiscoCbsIgmpSnooping =
      '1.3.6.1.4.1.9.6.1.101.55.1.1.0';

  // --- IP-MIB (ARP Table for Cross-VLAN IP Resolution) ---
  static const String oidIpNetToMediaPhysAddress = '1.3.6.1.2.1.4.22.1.2';
}
