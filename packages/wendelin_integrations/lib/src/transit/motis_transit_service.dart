import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:wendelin_core/wendelin_core.dart';

import '../common/port_exception.dart';
import '../web/web_search_backend.dart' show sendForJson;
import 'transit_models.dart';
import 'transit_service.dart';

/// User agent for the timetable service (name, version, project URL; no
/// personal contact data).
String transitUserAgent(String appVersion) =>
    'Wendelin/$appVersion (+https://github.com/brokoskokoli/wendelin)';

/// Adapter for a MOTIS server (API v6), by default the open Transitous
/// instance. Uses only the given [http.Client]; answers are kept in a small
/// memory cache, nothing is stored.
final class MotisTransitService implements TransitService {
  /// Creates the adapter. [baseUrl] may point to an own MOTIS instance.
  MotisTransitService(
    this._client, {
    Uri? baseUrl,
    required this.userAgent,
    this.requestTimeout = const Duration(seconds: 8),
    DateTime Function()? now,
  }) : baseUrl = baseUrl ?? defaultBaseUrl,
       _now = now ?? DateTime.now;

  /// Public Transitous instance.
  static final Uri defaultBaseUrl = Uri.parse('https://api.transitous.org');

  /// Path prefix of the geocoding endpoints.
  static const geocodeApi = '/api/v1';

  /// Path prefix of the routing and timetable endpoints.
  static const timetableApi = '/api/v6';

  /// How long stop searches are cached.
  static const stopsTtl = Duration(hours: 24);

  /// How long connections are cached.
  static const planTtl = Duration(seconds: 60);

  /// How long departure boards are cached.
  static const departuresTtl = Duration(seconds: 30);

  /// How long trip courses are cached.
  static const tripTtl = Duration(seconds: 30);

  /// Most cached answers kept at once.
  static const maxCacheEntries = 64;

  /// Message when the service cannot be reached or fails.
  static const unreachableMessage = 'Fahrplandienst nicht erreichbar';

  /// Message when the service limits requests.
  static const busyMessage = 'Fahrplandienst ausgelastet, bitte später';

  /// Message for an unknown trip.
  static const tripNotFoundMessage = 'Fahrt nicht gefunden';

  /// Message for an unreadable answer.
  static const unreadableMessage = 'Antwort des Fahrplandienstes unlesbar';

  static const _service = 'Fahrplandienst';
  static const _notFoundMarker = '#nicht-gefunden';
  static const _busyMarker = '#ausgelastet';

  final http.Client _client;
  final DateTime Function() _now;

  /// Server address (scheme, host, optional path prefix).
  final Uri baseUrl;

  /// Value of the `User-Agent` header sent with every request.
  final String userAgent;

  /// Limit per HTTP request.
  final Duration requestTimeout;

  final Map<String, ({DateTime expires, Object value})> _cache = {};

  @override
  Future<List<TransitStop>> findStops(
    String query, {
    int limit = 5,
    CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final text = query.trim();
    if (text.isEmpty) return const [];
    final url = _url('$geocodeApi/geocode', {
      'text': text,
      'type': 'STOP',
      'numResults': '$limit',
      'language': 'de',
    });
    return _cached(url, stopsTtl, () async {
      final json = await _get(url, cancel);
      if (json == null) return const <TransitStop>[];
      return _parse(() => _stops(json));
    });
  }

  @override
  Future<List<TransitStop>> nearbyStops(
    double lat,
    double lon, {
    int limit = 20,
    CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    // Safety net: only rounded coordinates leave the device.
    final url = _url('$geocodeApi/reverse-geocode', {
      'place': '${_round2(lat)},${_round2(lon)}',
      'type': 'STOP',
      'numResults': '$limit',
    });
    final stops = await _cached(url, stopsTtl, () async {
      final json = await _get(url, cancel);
      if (json == null) return const <TransitStop>[];
      return _parse(() => _stops(json));
    });
    double dist(TransitStop s) => _distance(lat, lon, s.lat, s.lon);
    return [...stops]..sort((a, b) => dist(a).compareTo(dist(b)));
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
    cancel?.throwIfCancelled();
    final url = _url('$timetableApi/plan', {
      'fromPlace': from.stopId,
      'toPlace': to.stopId,
      if (time != null) 'time': _iso(time),
      'arriveBy': '$arriveBy',
      'numItineraries': '$count',
      'detailedLegs': 'false',
    });
    return _cached(url, planTtl, () async {
      final json = await _get(url, cancel);
      if (json == null) return const <TransitItinerary>[];
      return _parse(() {
        final root = _map(json);
        return [for (final i in _maps(root['itineraries'])) _itinerary(i)];
      });
    });
  }

  @override
  Future<List<TransitDeparture>> departures(
    String stopId, {
    DateTime? time,
    int count = 10,
    Set<TransitMode>? modes,
    CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final url = _url('$timetableApi/stoptimes', {
      'stopId': stopId,
      'n': '$count',
      if (time != null) 'time': _iso(time),
      if (modes != null && modes.isNotEmpty) 'mode': _motisModes(modes),
      'withAlerts': 'false',
    });
    return _cached(url, departuresTtl, () async {
      final json = await _get(url, cancel);
      if (json == null) return const <TransitDeparture>[];
      return _parse(() {
        final root = _map(json);
        return [for (final s in _maps(root['stopTimes'])) _departure(s)];
      });
    });
  }

  @override
  Future<TransitTrip> trip(String tripId, {CancelToken? cancel}) async {
    cancel?.throwIfCancelled();
    final url = _url('$timetableApi/trip', {
      'tripId': tripId,
      'detailedLegs': 'false',
    });
    return _cached(url, tripTtl, () async {
      final json = await _get(url, cancel);
      final trip = json == null ? null : _parse(() => _trip(_map(json)));
      if (trip == null) {
        throw const PortException(PortErrorKind.notFound, tripNotFoundMessage);
      }
      return trip;
    });
  }

  // ---- HTTP and cache ----

  Uri _url(String path, Map<String, String> query) {
    var prefix = baseUrl.path;
    while (prefix.endsWith('/')) {
      prefix = prefix.substring(0, prefix.length - 1);
    }
    return baseUrl.replace(path: '$prefix$path', queryParameters: query);
  }

  Future<T> _cached<T extends Object>(
    Uri url,
    Duration ttl,
    Future<T> Function() load,
  ) async {
    final key = url.toString();
    final now = _now();
    final hit = _cache[key];
    if (hit != null && now.isBefore(hit.expires)) return hit.value as T;
    final value = await load();
    _cache.removeWhere((_, e) => !now.isBefore(e.expires));
    while (_cache.length >= maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = (expires: now.add(ttl), value: value);
    return value;
  }

  /// GETs [url]; `null` means the service does not know the stop or trip.
  Future<Object?> _get(Uri url, CancelToken? cancel) async {
    final request = http.Request('GET', url)
      ..headers.addAll({'Accept': 'application/json', 'User-Agent': userAgent});
    try {
      return await sendForJson(
        _client,
        request,
        service: _service,
        cancel: cancel,
        timeout: requestTimeout,
        statusMessages: const {
          400: _notFoundMarker,
          404: _notFoundMarker,
          422: _notFoundMarker,
          429: _busyMarker,
        },
      );
    } on PortException catch (e) {
      // The messages of `sendForJson` never contain the URL; still map them
      // to fixed texts.
      if (e.message.endsWith(_notFoundMarker)) return null;
      if (e.message.endsWith(_busyMarker)) {
        throw const PortException(PortErrorKind.unavailable, busyMessage);
      }
      if (e.kind == PortErrorKind.failed) throw _unreadable;
      throw const PortException(PortErrorKind.unavailable, unreachableMessage);
    }
  }

  static const _unreadable = PortException(
    PortErrorKind.failed,
    unreadableMessage,
  );

  static T _parse<T>(T Function() read) {
    try {
      return read();
    } on FormatException {
      throw _unreadable;
    }
  }

  // ---- JSON ----

  static List<TransitStop> _stops(Object json) {
    if (json is! List<Object?>) throw const FormatException('Liste');
    return [
      for (final m in json)
        TransitStop(
          id: _str(_map(m), 'id'),
          name: _str(_map(m), 'name'),
          lat: _num(_map(m), 'lat'),
          lon: _num(_map(m), 'lon'),
        ),
    ];
  }

  static TransitItinerary _itinerary(Map<String, Object?> i) {
    final legs = [for (final l in _maps(i['legs'])) _leg(l)];
    return TransitItinerary(
      start: _time(i, 'startTime'),
      end: _time(i, 'endTime'),
      duration: Duration(seconds: _num(i, 'duration').round()),
      transfers: _num(i, 'transfers').round(),
      legs: legs,
    );
  }

  static TransitLeg _leg(Map<String, Object?> l) {
    final from = _map(l['from']);
    final to = _map(l['to']);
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

  static TransitDeparture _departure(Map<String, Object?> s) {
    final place = _map(s['place']);
    final realtime = s['realTime'] == true;
    final scheduled =
        _optTime(place, 'scheduledDeparture') ??
        _time(place, 'scheduledArrival');
    final actual = _optTime(place, 'departure') ?? _optTime(place, 'arrival');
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

  static TransitTrip? _trip(Map<String, Object?> json) {
    final legs = _maps(json['legs']).where((l) => l['tripId'] is String);
    if (legs.isEmpty) return null;
    final stops = <TransitTripStop>[];
    for (final leg in legs) {
      final realtime = leg['realTime'] == true;
      final cancelled = leg['cancelled'] == true;
      final places = [
        if (stops.isEmpty) _map(leg['from']),
        ..._maps(leg['intermediateStops']),
        _map(leg['to']),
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

  static String _line(Map<String, Object?> m) =>
      _optStr(m, 'displayName') ??
      _optStr(m, 'routeShortName') ??
      _optStr(m, 'tripShortName') ??
      '';

  static Map<String, Object?> _map(Object? v) =>
      v is Map<String, Object?> ? v : throw const FormatException('Objekt');

  static List<Map<String, Object?>> _maps(Object? v) {
    if (v == null) return const [];
    if (v is! List<Object?>) throw const FormatException('Liste');
    return [for (final e in v) _map(e)];
  }

  static String _str(Map<String, Object?> m, String key) =>
      _optStr(m, key) ?? (throw FormatException(key));

  static String? _optStr(Map<String, Object?> m, String key) {
    final v = m[key];
    if (v == null) return null;
    if (v is! String) throw FormatException(key);
    return v.isEmpty ? null : v;
  }

  /// Track [key] of [m]; missing or blank gives `null`.
  static String? _track(Map<String, Object?> m, String key) {
    final t = _optStr(m, key)?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  static double _num(Map<String, Object?> m, String key) {
    final v = m[key];
    return v is num ? v.toDouble() : throw FormatException(key);
  }

  static DateTime _time(Map<String, Object?> m, String key) =>
      _optTime(m, key) ?? (throw FormatException(key));

  static DateTime? _optTime(Map<String, Object?> m, String key) {
    final v = _optStr(m, key);
    return v == null ? null : DateTime.parse(v).toUtc();
  }

  // ---- Modes, times, coordinates ----

  static TransitMode _mode(Object? mode) => switch (mode) {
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

  static const _modeNames = {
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
  static String _motisModes(Set<TransitMode> modes) => [
    for (final m in TransitMode.values)
      if (modes.contains(m)) ...?_modeNames[m],
  ].join(',');

  static String _iso(DateTime t) {
    final u = t.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}-${two(u.month)}-'
        '${two(u.day)}T${two(u.hour)}:${two(u.minute)}:${two(u.second)}Z';
  }

  static String _round2(double v) => v.toStringAsFixed(2);

  /// Approximate distance for sorting (equirectangular, fine for a few km).
  static double _distance(double lat1, double lon1, double lat2, double lon2) {
    const rad = math.pi / 180;
    final x = (lon2 - lon1) * rad * math.cos((lat1 + lat2) / 2 * rad);
    final y = (lat2 - lat1) * rad;
    return math.sqrt(x * x + y * y);
  }
}
