import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException, TlsException;

import 'package:http/http.dart' as http;
import 'package:timezone/timezone.dart' as tz;
import 'package:wendelin_core/wendelin_core.dart';
import 'package:xml/xml.dart';

import '../common/port_exception.dart';
import '../common/time.dart' show timeZoneLocation;
import '../web/web_search_backend.dart' show orCancel;
import 'rail_board_service.dart';

/// Access data of the DB Timetables API (DB API Marketplace): client id and
/// API key of the user's own account. [toString] never shows the values.
final class DbTimetablesAccess {
  /// Creates the access data.
  const DbTimetablesAccess({required this.clientId, required this.apiKey});

  /// Value of the `DB-Client-Id` header.
  final String clientId;

  /// Value of the `DB-Api-Key` header.
  final String apiKey;

  @override
  String toString() => 'DbTimetablesAccess(<verborgen>)';
}

/// Where the DB access data lives (in the app: the device secret store,
/// never settings, logs or exports).
abstract interface class DbTimetablesSecrets {
  /// The stored access data; `null` if none (or only half) is stored.
  Future<DbTimetablesAccess?> access();
}

/// Adapter for the DB Timetables API (XML): the planned hours (`plan`) plus
/// all known changes (`fchg`) of a station, merged by the stop id. Answers
/// are kept in a small memory cache, nothing is stored.
final class DbTimetablesService implements RailBoardService {
  /// Creates the adapter; the access data comes from [secrets] on every
  /// request and never leaves it except in the two headers.
  DbTimetablesService(
    this._client, {
    required this.secrets,
    Uri? baseUrl,
    this.requestTimeout = const Duration(seconds: 6),
    DateTime Function()? now,
  }) : baseUrl = baseUrl ?? defaultBaseUrl,
       _now = now ?? DateTime.now;

  /// Address of the API.
  static final Uri defaultBaseUrl = Uri.parse(
    'https://apis.deutschebahn.com/db-api-marketplace/apis/timetables/v1',
  );

  /// Time zone of the API's dates and times.
  static const zoneName = 'Europe/Berlin';

  /// How long station searches and planned hours are cached.
  static const planTtl = Duration(hours: 1);

  /// How long the known changes of a station are cached.
  static const changesTtl = Duration(seconds: 30);

  /// Most cached answers kept at once.
  static const maxCacheEntries = 64;

  /// Message when the API cannot be reached or fails.
  static const unreachableMessage = 'DB-Abfahrtstafel nicht erreichbar';

  /// Message when the API limits requests.
  static const busyMessage = 'DB-Abfahrtstafel ausgelastet, bitte später';

  /// Message for an unreadable answer.
  static const unreadableMessage = 'Antwort der DB-Abfahrtstafel unlesbar';

  final http.Client _client;
  final DateTime Function() _now;

  /// Source of the access data.
  final DbTimetablesSecrets secrets;

  /// Address of the API (scheme, host, path prefix).
  final Uri baseUrl;

  /// Limit per HTTP request.
  final Duration requestTimeout;

  final Map<String, ({DateTime expires, Object value})> _cache = {};

  @override
  Future<RailStation?> findStation(String name, {CancelToken? cancel}) async {
    cancel?.throwIfCancelled();
    final text = name.trim();
    if (text.isEmpty) return null;
    final url = _url(['station', text]);
    final stations = await _cached(url, planTtl, () async {
      final body = await _get(url, cancel);
      if (body == null) return const <RailStation>[];
      return List<RailStation>.unmodifiable(
        _parse(() => parseDbStations(body)),
      );
    });
    if (stations.isEmpty) return null;
    for (final s in stations) {
      if (sameStationName(s.name, text)) return s;
    }
    return stations.first;
  }

  @override
  Future<List<RailBoardEntry>> board(
    String eva,
    DateTime from,
    DateTime to, {
    CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final zone = timeZoneLocation(zoneName);
    final hours = dbPlanHours(from, to, zone);
    final results = await Future.wait([
      _changes(eva, cancel),
      for (final h in hours) _plan(eva, h.date, h.hour, cancel),
    ]);
    final changes = results.first;
    final plans = results.skip(1).toList();
    final merged = _parse(() => mergeDbBoard(plans, changes, zone));
    return List<RailBoardEntry>.unmodifiable(
      merged.where(
        (e) => !e.scheduled.isBefore(from) && !e.scheduled.isAfter(to),
      ),
    );
  }

  Future<Map<String, XmlElement>> _plan(
    String eva,
    String date,
    String hour,
    CancelToken? cancel,
  ) {
    final url = _url(['plan', eva, date, hour]);
    return _cached(url, planTtl, () async {
      final body = await _get(url, cancel);
      if (body == null) return const <String, XmlElement>{};
      return Map<String, XmlElement>.unmodifiable(
        _parse(() => dbStopsById(body)),
      );
    });
  }

  Future<Map<String, XmlElement>> _changes(String eva, CancelToken? cancel) {
    final url = _url(['fchg', eva]);
    return _cached(url, changesTtl, () async {
      final body = await _get(url, cancel);
      if (body == null) return const <String, XmlElement>{};
      return Map<String, XmlElement>.unmodifiable(
        _parse(() => dbStopsById(body)),
      );
    });
  }

  // ---- HTTP and cache ----

  Uri _url(List<String> segments) => baseUrl.replace(
    pathSegments: [
      ...baseUrl.pathSegments.where((s) => s.isNotEmpty),
      ...segments,
    ],
  );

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

  /// GETs [url]; `null` means the API has no data (404). Error messages are
  /// fixed texts: never the URL, the station or the access data.
  Future<String?> _get(Uri url, CancelToken? cancel) async {
    final access = await secrets.access();
    cancel?.throwIfCancelled();
    if (access == null) {
      throw const PortException(
        PortErrorKind.unavailable,
        RailBoardService.missingAccessMessage,
      );
    }
    final request = http.Request('GET', url)
      ..headers.addAll({
        'Accept': 'application/xml',
        'DB-Client-Id': access.clientId,
        'DB-Api-Key': access.apiKey,
      });
    final http.Response response;
    try {
      response = await orCancel(
        _client
            .send(request)
            .then(http.Response.fromStream)
            .timeout(requestTimeout),
        cancel,
      );
    } on TimeoutException {
      throw _unreachable;
    } on http.ClientException {
      throw _unreachable;
    } on SocketException {
      throw _unreachable;
    } on TlsException {
      throw _unreachable;
    }
    final status = response.statusCode;
    if (status == 401 || status == 403) {
      throw const PortException(
        PortErrorKind.unavailable,
        RailBoardService.rejectedMessage,
      );
    }
    if (status == 404) return null;
    if (status == 429) {
      throw const PortException(PortErrorKind.unavailable, busyMessage);
    }
    if (status < 200 || status >= 300) throw _unreachable;
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  static const _unreachable = PortException(
    PortErrorKind.unavailable,
    unreachableMessage,
  );

  static const _unreadable = PortException(
    PortErrorKind.failed,
    unreadableMessage,
  );

  static T _parse<T>(T Function() read) {
    try {
      return read();
    } on XmlException {
      throw _unreadable;
    } on FormatException {
      throw _unreadable;
    }
  }
}

/// The planned hours (`yyMMdd`, `HH` in [zone]) covering [from] … [to],
/// across midnight and daylight saving changes, without duplicates.
List<({String date, String hour})> dbPlanHours(
  DateTime from,
  DateTime to,
  tz.Location zone,
) {
  String two(int v) => v.toString().padLeft(2, '0');
  final seen = <String>{};
  final hours = <({String date, String hour})>[];
  final start = DateTime.utc(
    from.toUtc().year,
    from.toUtc().month,
    from.toUtc().day,
    from.toUtc().hour,
  );
  for (
    var t = start;
    !t.isAfter(to.toUtc());
    t = t.add(const Duration(hours: 1))
  ) {
    final local = tz.TZDateTime.from(t, zone);
    final date = '${two(local.year % 100)}${two(local.month)}${two(local.day)}';
    final hour = two(local.hour);
    if (seen.add('$date/$hour')) hours.add((date: date, hour: hour));
  }
  return hours;
}

/// `yyMMddHHmm` in [zone] as UTC; throws [FormatException] if malformed.
DateTime parseDbTime(String text, tz.Location zone) {
  if (!RegExp(r'^\d{10}$').hasMatch(text)) {
    throw FormatException('Zeit unlesbar', text);
  }
  int part(int i) => int.parse(text.substring(i, i + 2));
  final local = tz.TZDateTime(
    zone,
    2000 + part(0),
    part(2),
    part(4),
    part(6),
    part(8),
  );
  // A plain UTC DateTime, so values compare equal to other UTC times.
  return DateTime.fromMillisecondsSinceEpoch(
    local.millisecondsSinceEpoch,
    isUtc: true,
  );
}

/// The `<station>` elements of a `station` answer.
List<RailStation> parseDbStations(String body) => [
  for (final s in XmlDocument.parse(body).findAllElements('station'))
    if ((s.getAttribute('eva') ?? '').isNotEmpty)
      RailStation(
        eva: s.getAttribute('eva')!,
        name: s.getAttribute('name') ?? '',
      ),
];

/// The `<s>` elements of a `plan` or `fchg` answer by their id.
Map<String, XmlElement> dbStopsById(String body) => {
  for (final s in XmlDocument.parse(body).rootElement.findElements('s'))
    if ((s.getAttribute('id') ?? '').isNotEmpty) s.getAttribute('id')!: s,
};

String? _attr(XmlElement? e, String name) {
  final v = e?.getAttribute(name)?.trim();
  return v == null || v.isEmpty ? null : v;
}

/// Departures of the planned stops [plans] merged with [changes] (same
/// `s id`): changed time `ct`, changed track `cp`, cancellation `cs="c"`.
/// A stop without departure (`ar` without `dp`, the train ends there) gives
/// an arrival entry from `ar`. Stops only in [changes] (extra trains) count
/// if they carry a train label and a planned time. Ordered by planned time.
List<RailBoardEntry> mergeDbBoard(
  Iterable<Map<String, XmlElement>> plans,
  Map<String, XmlElement> changes,
  tz.Location zone,
) {
  final planned = <String, XmlElement>{};
  for (final p in plans) {
    planned.addAll(p);
  }
  final entries = <RailBoardEntry>[];
  void add(XmlElement? plan, XmlElement? change) {
    final label = plan?.getElement('tl') ?? change?.getElement('tl');
    final departs =
        _attr(plan?.getElement('dp'), 'pt') != null ||
        _attr(change?.getElement('dp'), 'pt') != null;
    final event = departs ? 'dp' : 'ar';
    final dp = plan?.getElement(event);
    final cdp = change?.getElement(event);
    final category = _attr(label, 'c');
    final number = _attr(label, 'n');
    final pt = _attr(dp, 'pt') ?? _attr(cdp, 'pt');
    if (category == null || number == null || pt == null) return;
    final ct = _attr(cdp, 'ct');
    final path = departs
        ? _attr(cdp, 'cpth') ?? _attr(dp, 'ppth') ?? _attr(cdp, 'ppth')
        : null;
    final direction = path?.split('|').last.trim();
    entries.add(
      RailBoardEntry(
        category: category,
        number: number,
        line: _attr(dp, 'l') ?? _attr(cdp, 'l'),
        scheduled: parseDbTime(pt, zone),
        changed: ct == null ? null : parseDbTime(ct, zone),
        scheduledTrack: _attr(dp, 'pp') ?? _attr(cdp, 'pp'),
        changedTrack: _attr(cdp, 'cp'),
        cancelled: _attr(cdp, 'cs') == 'c',
        direction: direction == null || direction.isEmpty ? null : direction,
        arrival: !departs,
      ),
    );
  }

  for (final MapEntry(:key, :value) in planned.entries) {
    add(value, changes[key]);
  }
  for (final MapEntry(:key, :value) in changes.entries) {
    if (!planned.containsKey(key)) add(null, value);
  }
  entries.sort((a, b) => a.scheduled.compareTo(b.scheduled));
  return entries;
}
