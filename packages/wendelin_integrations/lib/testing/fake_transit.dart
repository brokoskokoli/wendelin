import 'package:wendelin_core/wendelin_core.dart';

import '../src/common/port_exception.dart';
import '../src/location/location_port.dart';
import '../src/transit/transit_location_port.dart';
import '../src/transit/transit_models.dart';
import '../src/transit/transit_service.dart';
import 'fake_failures.dart';

/// Scripted [TransitService]: answers from prepared data, counts the calls
/// ([methodCalls]) and throws injected failures ([failNext], [error]).
final class FakeTransitService with FakeFailures implements TransitService {
  /// Creates the fake with prepared answers.
  FakeTransitService({
    Iterable<TransitStop> stops = const [],
    Iterable<TransitItinerary> itineraries = const [],
    Map<String, List<TransitDeparture>> boards = const {},
    Map<String, List<TransitDeparture>> arrivalBoards = const {},
    Map<String, TransitTrip> trips = const {},
    this.error,
  }) : stops = [...stops],
       itineraries = [...itineraries],
       boards = {...boards},
       arrivalBoards = {...arrivalBoards},
       trips = {...trips};

  /// Stops for [findStops] (name contains the query) and [nearbyStops].
  final List<TransitStop> stops;

  /// Answer of every [plan] call (cut to `count`).
  final List<TransitItinerary> itineraries;

  /// Departure boards by stop id, in order; [departures] leaves out entries
  /// scheduled before its `time`. Unknown stops give an empty list.
  final Map<String, List<TransitDeparture>> boards;

  /// Arrival boards by stop id for `departures(arrivals: true)`, same rules
  /// as [boards] (times are arrival times).
  final Map<String, List<TransitDeparture>> arrivalBoards;

  /// Trips by trip id; unknown ids throw `PortException(notFound)`.
  final Map<String, TransitTrip> trips;

  /// If set, every call throws it.
  Object? error;

  /// Arguments of the [plan] calls, in order.
  final List<
    ({
      TransitPlace from,
      TransitPlace to,
      DateTime? time,
      bool arriveBy,
      int count,
    })
  >
  plans = [];

  /// Coordinates passed to [nearbyStops], in order.
  final List<(double, double)> nearbyCalls = [];

  /// Mode filters passed to [departures], in order.
  final List<Set<TransitMode>?> departureModes = [];

  /// Arguments of the [departures] calls, in order.
  final List<
    ({
      String stopId,
      DateTime? time,
      int count,
      Set<TransitMode>? modes,
      bool arrivals,
    })
  >
  departureCalls = [];

  /// Trip ids passed to [trip], in order.
  final List<String> tripCalls = [];

  /// Number of calls of [method] (e.g. `'plan'`).
  int calls(String method) => methodCalls.where((m) => m == method).length;

  void _enter(String method, CancelToken? cancel) {
    cancel?.throwIfCancelled();
    enter(method);
    if (error != null) throw error!;
  }

  @override
  Future<List<TransitStop>> findStops(
    String query, {
    int limit = 5,
    CancelToken? cancel,
  }) async {
    _enter('findStops', cancel);
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return stops
        .where((s) => s.name.toLowerCase().contains(q))
        .take(limit)
        .toList();
  }

  @override
  Future<List<TransitStop>> nearbyStops(
    double lat,
    double lon, {
    int limit = 20,
    CancelToken? cancel,
  }) async {
    _enter('nearbyStops', cancel);
    nearbyCalls.add((lat, lon));
    double d(TransitStop s) => distanceMeters(lat, lon, s.lat, s.lon);
    final sorted = [...stops]..sort((a, b) => d(a).compareTo(d(b)));
    return [
      for (final (i, s) in sorted.indexed)
        if (d(s) <= TransitService.nearbyRadiusMeters || i < limit) s,
    ];
  }

  @override
  Future<List<TransitItinerary>> plan({
    required TransitPlace from,
    required TransitPlace to,
    DateTime? time,
    bool arriveBy = false,
    int count = 3,
    CancelToken? cancel,
  }) async {
    _enter('plan', cancel);
    plans.add((
      from: from,
      to: to,
      time: time,
      arriveBy: arriveBy,
      count: count,
    ));
    return itineraries.take(count).toList();
  }

  @override
  Future<List<TransitDeparture>> departures(
    String stopId, {
    DateTime? time,
    int count = 10,
    Set<TransitMode>? modes,
    bool arrivals = false,
    CancelToken? cancel,
  }) async {
    _enter('departures', cancel);
    departureModes.add(modes);
    departureCalls.add((
      stopId: stopId,
      time: time,
      count: count,
      modes: modes,
      arrivals: arrivals,
    ));
    return ((arrivals ? arrivalBoards : boards)[stopId] ?? const [])
        .where((d) => time == null || !d.scheduledTime.isBefore(time))
        .take(count)
        .toList();
  }

  @override
  Future<TransitTrip> trip(String tripId, {CancelToken? cancel}) async {
    _enter('trip', cancel);
    tripCalls.add(tripId);
    return trips[tripId] ??
        (throw const PortException(
          PortErrorKind.notFound,
          'Fahrt nicht gefunden',
        ));
  }
}

/// [TransitLocationPort] with a settable [fix] (`null` = no position); counts
/// the calls and records the privacy levels asked for.
final class FakeTransitLocation implements TransitLocationPort {
  /// Creates the fake.
  FakeTransitLocation([this.fix]);

  /// Answer of [current].
  GeoFix? fix;

  /// Privacy levels of the calls, in order.
  final List<PrivacyLevel?> levels = [];

  @override
  Future<GeoFix?> current({CancelToken? cancel, PrivacyLevel? level}) async {
    levels.add(level);
    if (cancel?.isCancelled ?? false) return null;
    return fix;
  }
}
