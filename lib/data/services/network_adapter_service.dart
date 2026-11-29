import 'dart:io';

import '../../domain/models/network_adapter_info.dart';

/// Enumerates local IPv4 network adapters for Management VLAN selection.
class NetworkAdapterService {
  const NetworkAdapterService();

  Future<List<NetworkAdapterInfo>> getAvailableAdapters() async {
    final adapters = <NetworkAdapterInfo>[NetworkAdapterInfo.all];
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            adapters.add(
              NetworkAdapterInfo(
                name: iface.name,
                ipAddress: addr.address,
              ),
            );
          }
        }
      }
    } catch (_) {
      // Return fallback All Interfaces when interface listing is unavailable.
    }
    return adapters;
  }
}
