import 'package:collection/collection.dart';

const _listEq = ListEquality<Object?>();

/// Kind of vehicle, coarse enough for spoken answers.
enum TransitMode {
  /// High-speed trains (ICE, TGV).
  highSpeed,

  /// Other long-distance trains (IC, EC, night trains).
  longDistance,

  /// Regional trains (RE, RB).
  regional,

  /// Suburban trains (S-Bahn).
  suburban,

  /// Subway and elevated trains (U-Bahn).
  subway,

  /// Trams.
  tram,

  /// Buses and coaches.
  bus,

  /// Ferries.
  ferry,

  /// Everything else, including walking legs between stops.
  other,
}

/// A stop or station of the timetable service.
final class TransitStop {
  /// Creates a stop.
  const TransitStop({
    required this.id,
    required this.name,
    required this.lat,
    required this.lon,
  });

  /// Stop id of the service (opaque, used for departures and plans).
  final String id;

  /// Display name, e.g. `Hamburg Hbf`.
  final String name;

  /// Latitude in degrees.
  final double lat;

  /// Longitude in degrees.
  final double lon;

  @override
  bool operator ==(Object other) =>
      other is TransitStop &&
      other.id == id &&
      other.name == name &&
      other.lat == lat &&
      other.lon == lon;

  @override
  int get hashCode => Object.hash(id, name, lat, lon);

  @override
  String toString() => 'TransitStop($id, $name)';
}

/// Start or destination of a plan: always a stop of the service, never a
/// raw position (the exact position does not leave the device).
final class TransitPlace {
  /// The stop with [stopId].
  const TransitPlace.stopId(this.stopId) : name = null;

  /// The stop [stop] (keeps its name for display).
  TransitPlace.stop(TransitStop stop) : stopId = stop.id, name = stop.name;

  /// Stop id of the service.
  final String stopId;

  /// Name, if known.
  final String? name;

  @override
  bool operator ==(Object other) =>
      other is TransitPlace && other.stopId == stopId && other.name == name;

  @override
  int get hashCode => Object.hash(stopId, name);

  @override
  String toString() => 'TransitPlace($stopId)';
}

/// One part of a connection: a ride or a walk between two stops.
///
/// Times are UTC. A real-time value (`departure`, `arrival`) is `null` when
/// the service has none.
final class TransitLeg {
  /// Creates a leg.
  const TransitLeg({
    required this.mode,
    required this.line,
    required this.headsign,
    required this.fromName,
    required this.toName,
    required this.scheduledDeparture,
    required this.departure,
    required this.scheduledArrival,
    required this.arrival,
    required this.track,
    required this.cancelled,
    required this.realtime,
  });

  /// Kind of vehicle ([TransitMode.other] for walks).
  final TransitMode mode;

  /// Line as shown to passengers (`ICE 603`, `S1`); empty for walks.
  final String line;

  /// Direction shown on the vehicle; empty if unknown.
  final String headsign;

  /// Where the leg starts.
  final String fromName;

  /// Where the leg ends.
  final String toName;

  /// Departure according to the timetable.
  final DateTime scheduledDeparture;

  /// Expected departure (real time) or `null`.
  final DateTime? departure;

  /// Arrival according to the timetable.
  final DateTime scheduledArrival;

  /// Expected arrival (real time) or `null`.
  final DateTime? arrival;

  /// Departure track or `null`.
  final String? track;

  /// Whether the ride is cancelled.
  final bool cancelled;

  /// Whether real-time data was available.
  final bool realtime;

  @override
  bool operator ==(Object other) =>
      other is TransitLeg &&
      other.mode == mode &&
      other.line == line &&
      other.headsign == headsign &&
      other.fromName == fromName &&
      other.toName == toName &&
      other.scheduledDeparture == scheduledDeparture &&
      other.departure == departure &&
      other.scheduledArrival == scheduledArrival &&
      other.arrival == arrival &&
      other.track == track &&
      other.cancelled == cancelled &&
      other.realtime == realtime;

  @override
  int get hashCode => Object.hash(
    mode,
    line,
    headsign,
    fromName,
    toName,
    scheduledDeparture,
    departure,
    scheduledArrival,
    arrival,
    track,
    cancelled,
    realtime,
  );

  @override
  String toString() => 'TransitLeg(${mode.name}, $line, $fromName → $toName)';
}

/// A connection from start to destination.
final class TransitItinerary {
  /// Creates a connection.
  TransitItinerary({
    required this.start,
    required this.end,
    required this.duration,
    required this.transfers,
    required Iterable<TransitLeg> legs,
  }) : legs = List.unmodifiable(legs);

  /// Departure at the start (UTC, real time if known).
  final DateTime start;

  /// Arrival at the destination (UTC, real time if known).
  final DateTime end;

  /// Travel time.
  final Duration duration;

  /// Number of changes.
  final int transfers;

  /// Rides and walks in order.
  final List<TransitLeg> legs;

  @override
  bool operator ==(Object other) =>
      other is TransitItinerary &&
      other.start == start &&
      other.end == end &&
      other.duration == duration &&
      other.transfers == transfers &&
      _listEq.equals(other.legs, legs);

  @override
  int get hashCode =>
      Object.hash(start, end, duration, transfers, _listEq.hash(legs));

  @override
  String toString() => 'TransitItinerary($start → $end, $transfers)';
}

/// A departure on a stop's board.
final class TransitDeparture {
  /// Creates a departure.
  const TransitDeparture({
    required this.tripId,
    required this.line,
    required this.headsign,
    required this.scheduledTime,
    required this.time,
    required this.track,
    required this.scheduledTrack,
    required this.cancelled,
    required this.realtime,
  });

  /// Trip id for `TransitService.trip`.
  final String tripId;

  /// Line as shown to passengers.
  final String line;

  /// Direction shown on the vehicle; empty if unknown.
  final String headsign;

  /// Departure according to the timetable (UTC).
  final DateTime scheduledTime;

  /// Expected departure (real time, UTC) or `null`.
  final DateTime? time;

  /// Current track or `null`.
  final String? track;

  /// Track according to the timetable or `null` (often unknown).
  final String? scheduledTrack;

  /// Whether the departure is cancelled.
  final bool cancelled;

  /// Whether real-time data was available.
  final bool realtime;

  /// Expected minus scheduled departure, `null` without real time.
  Duration? get delay => time?.difference(scheduledTime);

  @override
  bool operator ==(Object other) =>
      other is TransitDeparture &&
      other.tripId == tripId &&
      other.line == line &&
      other.headsign == headsign &&
      other.scheduledTime == scheduledTime &&
      other.time == time &&
      other.track == track &&
      other.scheduledTrack == scheduledTrack &&
      other.cancelled == cancelled &&
      other.realtime == realtime;

  @override
  int get hashCode => Object.hash(
    tripId,
    line,
    headsign,
    scheduledTime,
    time,
    track,
    scheduledTrack,
    cancelled,
    realtime,
  );

  @override
  String toString() => 'TransitDeparture($line, $scheduledTime)';
}

/// A stop on a trip's course. Times are UTC; real-time values are `null`
/// without real time, scheduled values `null` where the trip does not
/// arrive (first stop) or depart (last stop).
final class TransitTripStop {
  /// Creates a stop of a trip.
  const TransitTripStop({
    required this.name,
    required this.scheduledArrival,
    required this.arrival,
    required this.scheduledDeparture,
    required this.departure,
    required this.track,
    required this.cancelled,
  });

  /// Stop name.
  final String name;

  /// Arrival according to the timetable.
  final DateTime? scheduledArrival;

  /// Expected arrival (real time).
  final DateTime? arrival;

  /// Departure according to the timetable.
  final DateTime? scheduledDeparture;

  /// Expected departure (real time).
  final DateTime? departure;

  /// Track or `null`.
  final String? track;

  /// Whether the trip skips this stop.
  final bool cancelled;

  @override
  bool operator ==(Object other) =>
      other is TransitTripStop &&
      other.name == name &&
      other.scheduledArrival == scheduledArrival &&
      other.arrival == arrival &&
      other.scheduledDeparture == scheduledDeparture &&
      other.departure == departure &&
      other.track == track &&
      other.cancelled == cancelled;

  @override
  int get hashCode => Object.hash(
    name,
    scheduledArrival,
    arrival,
    scheduledDeparture,
    departure,
    track,
    cancelled,
  );

  @override
  String toString() => 'TransitTripStop($name)';
}

/// The course of one trip (e.g. a train) with all its stops.
final class TransitTrip {
  /// Creates a trip.
  TransitTrip({required this.line, required Iterable<TransitTripStop> stops})
    : stops = List.unmodifiable(stops);

  /// Line as shown to passengers.
  final String line;

  /// Stops in order, first to last.
  final List<TransitTripStop> stops;

  @override
  bool operator ==(Object other) =>
      other is TransitTrip &&
      other.line == line &&
      _listEq.equals(other.stops, stops);

  @override
  int get hashCode => Object.hash(line, _listEq.hash(stops));

  @override
  String toString() => 'TransitTrip($line, ${stops.length} Halte)';
}
