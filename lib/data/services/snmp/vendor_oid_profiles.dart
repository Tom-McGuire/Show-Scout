import 'dart:math' as math;

/// Optical transceiver DOM & chassis temperature telemetry extracted from
/// `ENTITY-SENSOR-MIB` (`1.3.6.1.2.1.99`) and vendor-specific OIDs.
class OpticalDomReading {
  const OpticalDomReading({
    this.rxPowerDbm,
    this.txPowerDbm,
    this.temperatureC,
  });

  final double? rxPowerDbm;
  final double? txPowerDbm;
  final double? temperatureC;

  OpticalDomReading copyWith({
    double? rxPowerDbm,
    double? txPowerDbm,
    double? temperatureC,
  }) {
    return OpticalDomReading(
      rxPowerDbm: rxPowerDbm ?? this.rxPowerDbm,
      txPowerDbm: txPowerDbm ?? this.txPowerDbm,
      temperatureC: temperatureC ?? this.temperatureC,
    );
  }
}

/// Vendor OID profiles and `ENTITY-SENSOR-MIB` (RFC 3433) scaling utilities for
/// Netgear AV Line M4250, Cisco Catalyst C1300/CBS/IOS, and Luminex GigaCore.
class VendorOidProfiles {
  VendorOidProfiles._();

  // --- ENTITY-MIB & ENTITY-SENSOR-MIB (Standard RFC 3433) ---
  static const String oidEntPhysicalName = '1.3.6.1.2.1.47.1.1.1.1.7';
  static const String oidEntPhySensorType = '1.3.6.1.2.1.99.1.1.1.1';
  static const String oidEntPhySensorScale = '1.3.6.1.2.1.99.1.1.1.2';
  static const String oidEntPhySensorPrecision = '1.3.6.1.2.1.99.1.1.1.3';
  static const String oidEntPhySensorValue = '1.3.6.1.2.1.99.1.1.1.4';

  // --- Vendor Chassis Temperature Fallbacks ---
  /// Netgear FASTPATH boxServicesTempSensorTemperature
  static const String oidNetgearTempC = '1.3.6.1.4.1.4526.10.43.1.8.1.5';

  /// Cisco ENV-MON ciscoEnvMonTemperatureStatusValue
  static const String oidCiscoEnvTempC = '1.3.6.1.4.1.9.9.13.1.3.1.3';

  /// Cisco CBS / C1300 rlPhdUnitEnvParamTempSensorValue
  static const String oidCiscoCbsTempC = '1.3.6.1.4.1.9.6.1.101.83.1.1.1.1';

  // RFC 3433 EntitySensorDataType codes
  static const int sensorTypeWatts = 6;
  static const int sensorTypeCelsius = 8;
  static const int sensorTypeDbm = 14; // Cisco / vendor extension

  // RFC 3433 EntitySensorDataScale exponents relative to base unit
  static int scaleExponent(int scaleCode) {
    return switch (scaleCode) {
      1 => -24, // yocto
      2 => -21, // zepto
      3 => -18, // atto
      4 => -15, // femto
      5 => -12, // pico
      6 => -9, // nano
      7 => -6, // micro
      8 => -3, // milli
      9 => 0, // units
      10 => 3, // kilo
      11 => 6, // mega
      12 => 9, // giga
      13 => 12, // tera
      14 => 15, // exa
      15 => 18, // peta
      16 => 21, // zetta
      17 => 24, // yotta
      _ => 0,
    };
  }

  /// Scales an `ENTITY-SENSOR-MIB` integer reading using [scaleCode] and
  /// [precision] (decimal places), guarding against overflow or invalid values.
  static double? scaleEntitySensorValue({
    required int rawValue,
    required int scaleCode,
    required int precision,
  }) {
    // RFC 3433 sentinel for unavailable sensor (-1000000000 or >= 1000000000)
    if (rawValue <= -1000000000 || rawValue >= 1000000000) return null;
    if (precision < -9 || precision > 9) return null;
    final exp = scaleExponent(scaleCode) - precision;
    final result = rawValue * math.pow(10.0, exp).toDouble();
    if (!result.isFinite) return null;
    return result;
  }

  /// Converts optical power in Watts to dBm (`10 * log10(watts * 1000)`).
  /// Returns `null` for non-positive, NaN, or infinite inputs.
  static double? wattsToDbm(double watts) {
    if (!watts.isFinite || watts <= 0.0) return null;
    final milliwatts = watts * 1000.0;
    if (!milliwatts.isFinite || milliwatts <= 0.0) return null;
    final dbm = 10.0 * (math.log(milliwatts) / math.ln10);
    if (!dbm.isFinite) return null;
    return double.parse(dbm.clamp(-40.0, 20.0).toStringAsFixed(1));
  }

  /// Extracts a physical port number from an `ENTITY-MIB` sensor name such as
  /// `"Te1/0/1 Receive Power Sensor"`, `"SFP15 Rx Power"`, or `"0/13 Temp"`.
  static int? extractPortNumberFromSensorName(String name) {
    final patterns = [
      RegExp(r'\b(?:Te|Gi|Fa|SFP\+?)\s*(?:\d+/)*(\d+)\b', caseSensitive: false),
      RegExp(r'\b(?:port|slot|transceiver)\s*#?(\d+)\b', caseSensitive: false),
      RegExp(r'\b\d+/(?:\d+/)?(\d+)\b'),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(name);
      if (m != null) {
        final num = int.tryParse(m.group(1) ?? '');
        if (num != null && num > 0 && num <= 512) return num;
      }
    }
    return null;
  }

  /// Parses raw `ENTITY-SENSOR-MIB` tables into chassis temperature (Celsius)
  /// and per-port [OpticalDomReading]s.
  static ({double? chassisTempC, Map<int, OpticalDomReading> portDom})
  parseEntitySensors({
    required Map<int, String> names,
    required Map<int, int> types,
    required Map<int, int> scales,
    required Map<int, int> precisions,
    required Map<int, int> values,
  }) {
    double? chassisTempC;
    final portDom = <int, OpticalDomReading>{};

    for (final entry in values.entries) {
      final idx = entry.key;
      final rawVal = entry.value;
      final name = names[idx] ?? '';
      final lower = name.toLowerCase();
      final type = types[idx] ?? 0;
      final scale = scales[idx] ?? 9; // units
      final prec = precisions[idx] ?? 0;

      final scaled = scaleEntitySensorValue(
        rawValue: rawVal,
        scaleCode: scale,
        precision: prec,
      );
      if (scaled == null) continue;

      final portNum = extractPortNumberFromSensorName(name);

      // Optical Rx / Tx power
      final isRx = lower.contains('rx') || lower.contains('receive');
      final isTx = lower.contains('tx') || lower.contains('transmit');
      if (portNum != null && (isRx || isTx)) {
        double? dbm;
        if (type == sensorTypeDbm || lower.contains('dbm')) {
          dbm = double.parse(scaled.clamp(-40.0, 20.0).toStringAsFixed(1));
        } else if (type == sensorTypeWatts || lower.contains('power')) {
          dbm = wattsToDbm(scaled);
        }
        if (dbm != null) {
          final existing = portDom[portNum] ?? const OpticalDomReading();
          portDom[portNum] = isRx
              ? existing.copyWith(rxPowerDbm: dbm)
              : existing.copyWith(txPowerDbm: dbm);
        }
        continue;
      }

      // Temperature sensors (SFP module vs. chassis)
      if (type == sensorTypeCelsius || lower.contains('temp')) {
        if (scaled > -20 && scaled < 130) {
          final temp = double.parse(scaled.toStringAsFixed(1));
          if (portNum != null &&
              (lower.contains('sfp') ||
                  lower.contains('transceiver') ||
                  lower.contains('te') ||
                  lower.contains('opt'))) {
            final existing = portDom[portNum] ?? const OpticalDomReading();
            portDom[portNum] = existing.copyWith(temperatureC: temp);
          } else {
            if (chassisTempC == null || temp > chassisTempC) {
              chassisTempC = temp;
            }
          }
        }
      }
    }

    return (chassisTempC: chassisTempC, portDom: portDom);
  }
}
