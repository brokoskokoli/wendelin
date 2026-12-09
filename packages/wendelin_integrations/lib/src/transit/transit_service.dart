import 'package:wendelin_core/wendelin_core.dart';

import 'transit_models.dart';

/// Timetable service for trains and public transport (stops, connections,
/// departures with real time, course of a trip). Must pass
/// `transitServiceContract`.
///
/// Every method throws `PortException` for failures (German message without
/// coordinates or search text) and [CancelledException] when [CancelToken]
/// fires first.
abstract interface class TransitService {
  /// Up to [limit] stops matching [query]; no match gives an empty list.
  Future<List<TransitStop>> findStops(
    String query, {
    int limit = 5,
    CancelToken? cancel,
  });

  /// Radius around the point of [nearbyStops] in which every stop is
  /// returned.
  static const nearbyRadiusMeters = 1500.0;

  /// Stops around [lat]/[lon], nearest first: every stop within
  /// [nearbyRadiusMeters] of the point, even more than [limit]; farther
  /// stops only while the list is shorter than [limit]. Callers pass
  /// coordinates rounded to two decimals only and pick among the candidates
  /// with the exact position.
  Future<List<TransitStop>> nearbyStops(
    double lat,
    double lon, {
    int limit = 20,
    CancelToken? cancel,
  });

  /// Up to [count] connections from [from] to [to], departing at [time]
  /// (or arriving by it if [arriveBy]); `null` means now.
  Future<List<TransitItinerary>> plan({
    required TransitPlace from,
    required TransitPlace to,
    DateTime? time,
    bool arriveBy = false,
    int count = 3,
    CancelToken? cancel,
  });

  /// The next [count] departures at [stopId] from [time] (`null` = now),
  /// optionally only of [modes]. With [arrivals] the next arrivals from
  /// [time] instead: `time` and `scheduledTime` are then arrival times, and
  /// trips ending at [stopId] are included. An unknown stop gives an empty
  /// list.
  Future<List<TransitDeparture>> departures(
    String stopId, {
    DateTime? time,
    int count = 10,
    Set<TransitMode>? modes,
    bool arrivals = false,
    CancelToken? cancel,
  });

  /// Course of the trip [tripId]; `PortException(notFound)` if unknown.
  Future<TransitTrip> trip(String tripId, {CancelToken? cancel});
}
