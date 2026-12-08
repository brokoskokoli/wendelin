import 'dart:math' as math;

import 'package:wendelin_core/wendelin_core.dart';

import '../location/location_port.dart';

/// Where the user is right now, for „from here“ and the nearest stop.
///
/// Implementations answer `null` without permission, without a fix, when
/// the position may not be used for the target of the question ([level],
/// the privacy level of the model; `null` = unknown) or when cancelled;
/// they never throw. The exact position stays on the device: the transit
/// integration sends only coordinates rounded by [roundCoordinate] to the
/// timetable service and never puts coordinates into a result.
abstract interface class TransitLocationPort {
  /// The current position or `null`.
  Future<GeoFix?> current({CancelToken? cancel, PrivacyLevel? level});
}

/// [v] rounded to two decimals (about one kilometre).
double roundCoordinate(double v) => (v * 100).round() / 100;

/// Great-circle distance in metres between two points (haversine).
double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}
