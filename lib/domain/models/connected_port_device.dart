/// Represents a network device observed on a specific switch port via FDB/LLDP.
class ConnectedPortDevice {
  const ConnectedPortDevice({
    required this.macAddress,
    required this.displayName,
    required this.vendor,
    this.ipAddress,
    this.vlanId,
    this.deviceType,
    this.lldpSysName,
    this.lldpRemotePort,
    this.hasCustomName = false,
  });

  final String macAddress;
  final String displayName;
  final String vendor;
  final String? ipAddress;
  final int? vlanId;
  final String? deviceType;
  final String? lldpSysName;
  final String? lldpRemotePort;
  final bool hasCustomName;

  ConnectedPortDevice copyWith({
    String? macAddress,
    String? displayName,
    String? vendor,
    String? ipAddress,
    int? vlanId,
    String? deviceType,
    String? lldpSysName,
    String? lldpRemotePort,
    bool? hasCustomName,
  }) {
    return ConnectedPortDevice(
      macAddress: macAddress ?? this.macAddress,
      displayName: displayName ?? this.displayName,
      vendor: vendor ?? this.vendor,
      ipAddress: ipAddress ?? this.ipAddress,
      vlanId: vlanId ?? this.vlanId,
      deviceType: deviceType ?? this.deviceType,
      lldpSysName: lldpSysName ?? this.lldpSysName,
      lldpRemotePort: lldpRemotePort ?? this.lldpRemotePort,
      hasCustomName: hasCustomName ?? this.hasCustomName,
    );
  }
}
