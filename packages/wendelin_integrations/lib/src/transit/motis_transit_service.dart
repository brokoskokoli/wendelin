import 'package:http/http.dart' as http;
import 'package:wendelin_core/wendelin_core.dart';

import '../common/port_exception.dart';
import '../web/web_search_backend.dart' show sendForJson;
import 'motis_json.dart';
import 'transit_location_port.dart' show distanceMeters, roundCoordinate;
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
      return List<TransitStop>.unmodifiable(_parse(() => motisStops(json)));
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
    // Safety net: only rounded coordinates leave the device; the box around
    // them depends on nothing else.
    final box = nearbyBox(roundCoordinate(lat), roundCoordinate(lon));
    final url = _url('$geocodeApi/map/stops', {
      'min': '${box.north},${box.west}',
      'max': '${box.south},${box.east}',
    });
    final stops = await _cached(url, stopsTtl, () async {
      final json = await _get(url, cancel);
      if (json == null) return const <TransitStop>[];
      return List<TransitStop>.unmodifiable(_parse(() => motisPlaces(json)));
    });
    double dist(TransitStop s) => distanceMeters(lat, lon, s.lat, s.lon);
    final sorted = [...stops]..sort((a, b) => dist(a).compareTo(dist(b)));
    return [
      for (final (i, s) in sorted.indexed)
        if (dist(s) <= TransitService.nearbyRadiusMeters || i < limit) s,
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
    cancel?.throwIfCancelled();
    final url = _url('$timetableApi/plan', {
      'fromPlace': from.stopId,
      'toPlace': to.stopId,
      if (time != null) 'time': motisTime(time),
      'arriveBy': '$arriveBy',
      'numItineraries': '$count',
      'detailedLegs': 'false',
    });
    return _cached(url, planTtl, () async {
      final json = await _get(url, cancel);
      if (json == null) return const <TransitItinerary>[];
      return _parse(() {
        final root = jsonMap(json);
        return List<TransitItinerary>.unmodifiable([
          for (final i in jsonMaps(root['itineraries'])) motisItinerary(i),
        ]);
      });
    });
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
    cancel?.throwIfCancelled();
    // `arriveBy=true` asks for arrivals; their default direction is
    // EARLIER, so `LATER` keeps "the next ones from time" like departures.
    // The parameters also give arrivals their own cache key.
    final url = _url('$timetableApi/stoptimes', {
      'stopId': stopId,
      'n': '$count',
      if (time != null) 'time': motisTime(time),
      if (modes != null && modes.isNotEmpty) 'mode': motisModes(modes),
      if (arrivals) ...{'arriveBy': 'true', 'direction': 'LATER'},
      'withAlerts': 'false',
    });
    return _cached(url, departuresTtl, () async {
      final json = await _get(url, cancel);
      if (json == null) return const <TransitDeparture>[];
      return _parse(() {
        final root = jsonMap(json);
        return List<TransitDeparture>.unmodifiable([
          for (final s in jsonMaps(root['stopTimes']))
            motisDeparture(s, arrival: arrivals),
        ]);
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
      final trip = json == null ? null : _parse(() => motisTrip(jsonMap(json)));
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

  /// Returns the cached answer for [url] or loads and stores it. Cached
  /// values are shared between callers, so [load] must return immutable
  /// values (unmodifiable lists of immutable models).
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
}
