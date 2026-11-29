import 'network_adapter_info.dart';

/// Launch-time CLI configuration for pre-selecting a network adapter.
///
/// Supports `--adapter-ip <ip>`, `--adapter-ip=<ip>`,
/// `--adapter-name <name>`, and `--adapter-name=<name>`.
class LaunchAdapterConfig {
  const LaunchAdapterConfig({this.adapterIp, this.adapterName});

  factory LaunchAdapterConfig.fromArgs(List<String> args) {
    String? adapterIp;
    String? adapterName;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--adapter-ip' || arg == '--adapter-name') {
        if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
          final value = _normalizeArgValue(args[++i]);
          if (arg == '--adapter-ip') {
            adapterIp = value;
          } else {
            adapterName = value;
          }
        }
      } else if (arg.startsWith('--adapter-ip=')) {
        adapterIp = _normalizeArgValue(arg.substring('--adapter-ip='.length));
      } else if (arg.startsWith('--adapter-name=')) {
        adapterName = _normalizeArgValue(
          arg.substring('--adapter-name='.length),
        );
      }
    }

    return LaunchAdapterConfig(adapterIp: adapterIp, adapterName: adapterName);
  }

  final String? adapterIp;
  final String? adapterName;

  bool get hasOverride =>
      (adapterIp != null && adapterIp!.trim().isNotEmpty) ||
      (adapterName != null && adapterName!.trim().isNotEmpty);

  /// Priority 1: exact IPv4 match against [adapterIp].
  /// Priority 2: case-insensitive exact then substring match against
  /// `name` / `displayName`, skipping `0.0.0.0` / `isAllInterfaces`.
  NetworkAdapterInfo? matchAdapter(List<NetworkAdapterInfo> adapters) {
    if (!hasOverride || adapters.isEmpty) {
      return null;
    }

    final targetIp = adapterIp?.trim();
    if (targetIp != null && targetIp.isNotEmpty) {
      for (final adapter in adapters) {
        if (adapter.ipAddress == targetIp) {
          return adapter;
        }
      }
    }

    final rawName = adapterName?.trim();
    if (rawName != null && rawName.isNotEmpty) {
      final targetName = rawName.toLowerCase();
      final candidates = adapters
          .where((a) => !a.isAllInterfaces && a.ipAddress != '0.0.0.0')
          .toList();

      for (final adapter in candidates) {
        if (adapter.name.toLowerCase() == targetName ||
            adapter.displayName.toLowerCase() == targetName) {
          return adapter;
        }
      }

      for (final adapter in candidates) {
        if (adapter.name.toLowerCase().contains(targetName) ||
            adapter.displayName.toLowerCase().contains(targetName)) {
          return adapter;
        }
      }
    }

    return null;
  }

  static String? _normalizeArgValue(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LaunchAdapterConfig &&
          runtimeType == other.runtimeType &&
          adapterIp == other.adapterIp &&
          adapterName == other.adapterName;

  @override
  int get hashCode => Object.hash(adapterIp, adapterName);

  @override
  String toString() =>
      'LaunchAdapterConfig(adapterIp: $adapterIp, adapterName: $adapterName)';
}
