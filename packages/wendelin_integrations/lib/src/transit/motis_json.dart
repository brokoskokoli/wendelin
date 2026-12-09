import 'dart:math' as math;

import 'transit_models.dart';

// JSON of the MOTIS API (v1/v6) to the transit models. Readers throw
// [FormatException] for unexpected answers. Internal, not exported.

List<TransitStop> motisStops(Object json) {
  if (json is! List<Object?>) throw const FormatException('Liste');
  return [
    for (final m in json)
      TransitStop(
        id: _str(jsonMap(m), 'id'),
        name: _str(jsonMap(m), 'name'),
        lat: _num(jsonMap(m), 'lat'),
        lon: _num(jsonMap(m), 'lon'),
      ),
  ];
}

/// Stops of `/api/v1/map/stops` (MOTIS `Place` objects); places without a
/// stop id are left out.
List<TransitStop> motisPlaces(Object json) {
  if (json is! List<Object?>) throw const FormatException('Liste');
  return [
    for (final m in json.map(jsonMap))
      if (m['stopId'] is String)
        TransitStop(
          id: _str(m, 'stopId'),
          name: _str(m, 'name'),
          lat: _num(m, 'lat'),
          lon: _num(m, 'lon'),
        ),
  ];
}

/// Box queried by `nearbyStops` around a rounded point: at least
/// ±0.015° latitude and ±0.025° longitude, wider in longitude where that is
/// less than 1.6 km, so every stop within 1.5 km of the point lies inside.
/// Corners as text with three decimals.
({String north, String south, String west, String east}) nearbyBox(
  double lat,
  double lon,
) {
  // In thousandths of a degree, so the corners carry no rounding noise.
  const dLat = 15;
  const metresPerDegree = 111320.0;
  final cos = math.cos(math.min(lat.abs(), 89) * math.pi / 180);
  final dLon = math.max(25, (1600 * 1000 / (metresPerDegree * cos)).ceil());
  final la = (lat * 1000).round(), lo = (lon * 1000).round();
  String f(int v) => (v / 1000).toStringAsFixed(3);
  return (
    north: f(math.min(90000, la + dLat)),
    south: f(math.max(-90000, la - dLat)),
    west: f(lo - dLon),
    east: f(lo + dLon),
  );
}

TransitItinerary motisItinerary(Map<String, Object?> i) {
  final legs = [for (final l in jsonMaps(i['legs'])) _leg(l)];
  return TransitItinerary(
    start: _time(i, 'startTime'),
    end: _time(i, 'endTime'),
    duration: Duration(seconds: _num(i, 'duration').round()),
    transfers: _num(i, 'transfers').round(),
    legs: legs,
  );
}

TransitLeg _leg(Map<String, Object?> l) {
  final from = jsonMap(l['from']);
  final to = jsonMap(l['to']);
  final realtime = l['realTime'] == true;
  final mode = _mode(l['mode']);
  final transit = l['tripId'] is String;
  return TransitLeg(
    mode: transit ? mode : TransitMode.other,
    line: transit ? _line(l) : '',
    headsign: _optStr(l, 'headsign') ?? '',
    fromName: _str(from, 'name'),
    toName: _str(to, 'name'),
    scheduledDeparture: _time(l, 'scheduledStartTime'),
    departure: realtime ? _time(l, 'startTime') : null,
    scheduledArrival: _time(l, 'scheduledEndTime'),
    arrival: realtime ? _time(l, 'endTime') : null,
    track: _track(from, 'track'),
    cancelled: l['cancelled'] == true,
    realtime: realtime,
  );
}

/// One entry of a `stoptimes` answer; with [arrival] its times are the
/// arrival times, else the departure times.
TransitDeparture motisDeparture(
  Map<String, Object?> s, {
  bool arrival = false,
}) {
  final place = jsonMap(s['place']);
  final realtime = s['realTime'] == true;
  final scheduled = arrival
      ? _optTime(place, 'scheduledArrival') ??
            _time(place, 'scheduledDeparture')
      : _optTime(place, 'scheduledDeparture') ??
            _time(place, 'scheduledArrival');
  final actual = arrival
      ? _optTime(place, 'arrival') ?? _optTime(place, 'departure')
      : _optTime(place, 'departure') ?? _optTime(place, 'arrival');
  return TransitDeparture(
    tripId: _str(s, 'tripId'),
    line: _line(s),
    headsign: _optStr(s, 'headsign') ?? '',
    scheduledTime: scheduled,
    time: realtime ? actual : null,
    track: _track(place, 'track'),
    scheduledTrack: _track(place, 'scheduledTrack'),
    cancelled: s['cancelled'] == true || s['tripCancelled'] == true,
    realtime: realtime,
  );
}

TransitTrip? motisTrip(Map<String, Object?> json) {
  final legs = jsonMaps(json['legs']).where((l) => l['tripId'] is String);
  if (legs.isEmpty) return null;
  final stops = <TransitTripStop>[];
  for (final leg in legs) {
    final realtime = leg['realTime'] == true;
    final cancelled = leg['cancelled'] == true;
    final places = [
      if (stops.isEmpty) jsonMap(leg['from']),
      ...jsonMaps(leg['intermediateStops']),
      jsonMap(leg['to']),
    ];
    for (final p in places) {
      stops.add(
        TransitTripStop(
          name: _str(p, 'name'),
          scheduledArrival: _optTime(p, 'scheduledArrival'),
          arrival: realtime ? _optTime(p, 'arrival') : null,
          scheduledDeparture: _optTime(p, 'scheduledDeparture'),
          departure: realtime ? _optTime(p, 'departure') : null,
          track: _track(p, 'track'),
          cancelled: cancelled || p['cancelled'] == true,
        ),
      );
    }
  }
  return TransitTrip(line: _line(legs.first), stops: stops);
}

String _line(Map<String, Object?> m) =>
    _optStr(m, 'displayName') ??
    _optStr(m, 'routeShortName') ??
    _optStr(m, 'tripShortName') ??
    '';

Map<String, Object?> jsonMap(Object? v) =>
    v is Map<String, Object?> ? v : throw const FormatException('Objekt');

List<Map<String, Object?>> jsonMaps(Object? v) {
  if (v == null) return const [];
  if (v is! List<Object?>) throw const FormatException('Liste');
  return [for (final e in v) jsonMap(e)];
}

String _str(Map<String, Object?> m, String key) =>
    _optStr(m, key) ?? (throw FormatException(key));

String? _optStr(Map<String, Object?> m, String key) {
  final v = m[key];
  if (v == null) return null;
  if (v is! String) throw FormatException(key);
  return v.isEmpty ? null : v;
}

/// Track [key] of [m]; missing or blank gives `null`.
String? _track(Map<String, Object?> m, String key) {
  final t = _optStr(m, key)?.trim();
  return t == null || t.isEmpty ? null : t;
}

double _num(Map<String, Object?> m, String key) {
  final v = m[key];
  return v is num ? v.toDouble() : throw FormatException(key);
}

DateTime _time(Map<String, Object?> m, String key) =>
    _optTime(m, key) ?? (throw FormatException(key));

DateTime? _optTime(Map<String, Object?> m, String key) {
  final v = _optStr(m, key);
  return v == null ? null : DateTime.parse(v).toUtc();
}

TransitMode _mode(Object? mode) => switch (mode) {
  'HIGHSPEED_RAIL' => TransitMode.highSpeed,
  'LONG_DISTANCE' || 'NIGHT_RAIL' => TransitMode.longDistance,
  'REGIONAL_RAIL' || 'REGIONAL_FAST_RAIL' => TransitMode.regional,
  'SUBURBAN' => TransitMode.suburban,
  'SUBWAY' || 'METRO' => TransitMode.subway,
  'TRAM' => TransitMode.tram,
  'BUS' || 'COACH' => TransitMode.bus,
  'FERRY' => TransitMode.ferry,
  _ => TransitMode.other,
};

const _modeNames = {
  TransitMode.highSpeed: ['HIGHSPEED_RAIL'],
  TransitMode.longDistance: ['LONG_DISTANCE', 'NIGHT_RAIL'],
  TransitMode.regional: ['REGIONAL_RAIL'],
  TransitMode.suburban: ['SUBURBAN'],
  TransitMode.subway: ['SUBWAY'],
  TransitMode.tram: ['TRAM'],
  TransitMode.bus: ['BUS', 'COACH'],
  TransitMode.ferry: ['FERRY'],
  TransitMode.other: ['FUNICULAR', 'AERIAL_LIFT', 'OTHER'],
};

/// MOTIS `mode` list for [modes], in a fixed order (stable cache key).
String motisModes(Set<TransitMode> modes) => [
  for (final m in TransitMode.values)
    if (modes.contains(m)) ...?_modeNames[m],
].join(',');

String motisTime(DateTime t) {
  final u = t.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${u.year.toString().padLeft(4, '0')}-${two(u.month)}-'
      '${two(u.day)}T${two(u.hour)}:${two(u.minute)}:${two(u.second)}Z';
}
