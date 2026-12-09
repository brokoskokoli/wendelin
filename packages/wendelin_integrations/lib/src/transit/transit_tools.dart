import 'package:timezone/timezone.dart' as tz;
import 'package:wendelin_core/wendelin_core.dart';

import '../common/base_tool.dart';
import '../common/port_exception.dart';
import '../common/tool_args.dart';
import 'rail_board_service.dart';
import 'transit_integration.dart';
import 'transit_models.dart';
import 'transit_text.dart';

const _noStop =
    'Keine Haltestelle bekannt: eine Haltestelle nennen oder in den '
    'Einstellungen (Bahn und Nahverkehr) eine Heimathaltestelle festlegen '
    'oder „GPS-Position verwenden“ einschalten';

const _timeProperty = {
  'type': 'string',
  'description':
      'Time as "HH:mm" (local time: today, or tomorrow if more than 60 '
      'minutes ago) or ISO 8601 with date, e.g. "2026-12-24T17:30". Leave '
      'out for now.',
};

/// `transit__connections` (read): connections from A (or here) to B.
final class TransitConnectionsTool extends IntegrationTool
    implements NoNetworkTarget, TrustedContentSource {
  /// Creates the tool.
  const TransitConnectionsTool(this.integration);

  /// Owner.
  final TransitIntegration integration;

  @override
  String get name => 'transit__connections';

  @override
  String get description =>
      'Train and public transport connections in Germany with real-time '
      'delays: departure, arrival, duration, changes, lines, track. Example: '
      'from "Hamburg Hbf", to "Berlin" for "Wie komme ich von Hamburg nach '
      'Berlin?". Without from the current location or the home stop is used. '
      'A bare time more than 60 minutes ago means tomorrow.';

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'properties': {
      'to': {'type': 'string', 'description': 'Destination stop or city.'},
      'from': {
        'type': 'string',
        'description':
            'Start stop or city. Leave out for the current location or the '
            'home stop.',
      },
      'time': _timeProperty,
      'arrive_by': {
        'type': 'boolean',
        'description': 'true: time is the latest arrival (default false).',
      },
      'count': {
        'type': 'integer',
        'minimum': 1,
        'maximum': 5,
        'description': 'Number of connections (default 3).',
      },
    },
    'required': ['to'],
  };

  @override
  RiskLevel get risk => RiskLevel.read;

  @override
  Future<ToolOutcome> run(ToolArgs args, ToolContext ctx) async {
    final to = args.requireString('to');
    final from = args.optString('from');
    final arriveBy = args.optBool('arrive_by') ?? false;
    final count = args.optInt('count', min: 1, max: 5) ?? 3;
    final zone = integration.zoneFor(ctx);
    final now = integration.nowFor(ctx);
    final time = integration.parseTime(args.optString('time'), zone, now);
    try {
      final ends = await Future.wait([
        integration.resolveStop(
          from,
          ctx,
          role: 'Start',
          missing:
              'Kein Start bekannt: Start nennen oder in den Einstellungen '
              '(Bahn und Nahverkehr) eine Heimathaltestelle festlegen oder '
              '„GPS-Position verwenden“ einschalten',
        ),
        integration.resolveStop(to, ctx, role: 'Ziel', missing: _noStop),
      ]);
      final start = ends[0].stop;
      final end = ends[1].stop;
      final plans = await integration.service.plan(
        from: TransitPlace.stop(start),
        to: TransitPlace.stop(end),
        time: time,
        arriveBy: arriveBy,
        count: count,
        cancel: ctx.cancel,
      );
      return ToolOutcome.text(
        describeConnections(
          from: start.name,
          to: end.name,
          itineraries: plans.take(count).toList(),
          zone: zone,
          notes: [...ends[0].notes, ...ends[1].notes],
          day: askedDayText(time, now, zone),
          arriveBy: arriveBy,
        ),
        summary:
            'Verbindungen: ${ellipsize(start.name, 30)} → '
            '${ellipsize(end.name, 30)}',
      );
    } on CancelledException {
      return ToolOutcome.cancelled();
    }
  }

  @override
  String describe(ToolArgs args) =>
      'Verbindungen suchen nach ${ellipsize(args.requireString('to'), 40)}';

  @override
  String get fallbackDescription => 'Verbindungen suchen';
}

/// `transit__departures` (read): the departure board of a stop.
final class TransitDeparturesTool extends IntegrationTool
    implements NoNetworkTarget, TrustedContentSource {
  /// Creates the tool.
  const TransitDeparturesTool(this.integration);

  /// Owner.
  final TransitIntegration integration;

  /// Departures fetched when filtering by line.
  static const filterPool = 60;

  /// How far ahead of the asked time the rail board is read.
  static const railWindow = Duration(hours: 2);

  @override
  String get name => 'transit__departures';

  @override
  String get description =>
      'Next departures at a stop with real-time delays, cancellations and '
      'tracks. Example: station "Hamburg Hbf", line "S1" for "Wann fährt '
      'die nächste S1 ab Hamburg Hbf?". Without station the home stop or the '
      'nearest stop is used. A bare time more than 60 minutes ago means '
      'tomorrow.';

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'properties': {
      'station': {
        'type': 'string',
        'description':
            'Stop or station. Leave out for the home stop or the nearest '
            'stop.',
      },
      'line': {
        'type': 'string',
        'description': 'Only this line, e.g. "S1", "RE 5", "ICE 598".',
      },
      'count': {
        'type': 'integer',
        'minimum': 1,
        'maximum': 15,
        'description': 'Number of departures (default 8).',
      },
      'time': _timeProperty,
      'long_distance_only': {
        'type': 'boolean',
        'description': 'Only long-distance trains (ICE, IC, EC).',
      },
    },
    'required': <String>[],
  };

  @override
  RiskLevel get risk => RiskLevel.read;

  @override
  Future<ToolOutcome> run(ToolArgs args, ToolContext ctx) async {
    final station = args.optString('station');
    final line = args.optString('line');
    final filter = line == null || line.isEmpty ? null : line;
    final count = args.optInt('count', min: 1, max: 15) ?? 8;
    final longDistance = args.optBool('long_distance_only') ?? false;
    final zone = integration.zoneFor(ctx);
    final now = integration.nowFor(ctx);
    final time = integration.parseTime(args.optString('time'), zone, now);
    try {
      final resolved = await integration.resolveStop(
        station,
        ctx,
        role: 'Haltestelle',
        missing: _noStop,
        fallback: StopFallback.homeFirst,
      );
      final stop = resolved.stop;
      final start = time ?? now;
      final rail = integration.railBoardAt(
        stop,
        start.subtract(TransitIntegration.railMatchTolerance),
        start.add(railWindow),
        ctx,
      );
      final List<TransitDeparture> board;
      try {
        board = await integration.service.departures(
          stop.id,
          time: time,
          count: filter == null ? count : filterPool,
          modes: longDistance
              ? const {TransitMode.highSpeed, TransitMode.longDistance}
              : null,
          cancel: ctx.cancel,
        );
      } on Object {
        // The rail board lookup must not end as an uncaught error.
        rail.ignore();
        rethrow;
      }
      final shown = board
          .where((d) => filter == null || lineMatches(d.line, filter))
          .take(count)
          .toList();
      final extra = await rail;
      ctx.cancel.throwIfCancelled();
      return ToolOutcome.text(
        describeDepartures(
          stop: stop.name,
          departures: mergeRailBoard(shown, extra.entries),
          zone: zone,
          line: filter,
          notes: [...resolved.notes, ?extra.note],
          day: askedDayText(time, now, zone),
        ),
        summary: 'Abfahrten: ${ellipsize(stop.name, 40)}',
      );
    } on CancelledException {
      return ToolOutcome.cancelled();
    }
  }

  @override
  String describe(ToolArgs args) =>
      'Abfahrten abfragen: '
      '${ellipsize(args.optString('station') ?? 'nächste Haltestelle', 40)}';

  @override
  String get fallbackDescription => 'Abfahrten abfragen';
}

/// A departure of the timetable service at a stop, or with [ends] the
/// arrival of a trip ending there (times are then arrival times).
typedef _StopEvent = ({TransitDeparture event, bool ends});

/// `transit__train_status` (read): delay, position and remaining time of a
/// train.
final class TransitTrainStatusTool extends IntegrationTool
    implements NoNetworkTarget, TrustedContentSource {
  /// Creates the tool.
  const TransitTrainStatusTool(this.integration);

  /// Owner.
  final TransitIntegration integration;

  /// The board searched for the train: from now minus [before] …
  static const before = Duration(hours: 2);

  /// … to now plus [after].
  static const after = Duration(hours: 4);

  /// The window is fetched in parallel slices of this length, so that a
  /// busy hub (S-Bahn, U-Bahn and regional trains) does not use up one
  /// board before the train shows up.
  static const slice = Duration(minutes: 90);

  /// Departures fetched per slice (covers up to 200 departures per hour).
  static const boardSize = 300;

  /// Start times of the slices covering [from] … [from] + [before] +
  /// [after].
  static List<DateTime> sliceStarts(DateTime from) => [
    for (var t = from; t.isBefore(from.add(before + after)); t = t.add(slice))
      t,
  ];

  @override
  String get name => 'transit__train_status';

  @override
  String get description =>
      'Status of one train: current delay, last and next stop, arrival and '
      'remaining travel time, skipped stops. Example: train "ICE 598", '
      'destination "Berlin Hbf" for "Wie lange fährt der ICE 598 noch bis '
      'Berlin?". The train is looked up at station, else at the home stop '
      'or the nearest stop.';

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'properties': {
      'train': {
        'type': 'string',
        'description': 'Train as shown to passengers, e.g. "ICE 598".',
      },
      'station': {
        'type': 'string',
        'description':
            'A station where the train stops. Leave out for the home stop '
            'or the nearest stop.',
      },
      'destination': {
        'type': 'string',
        'description':
            'Stop the user travels to, for arrival and remaining '
            'time.',
      },
    },
    'required': ['train'],
  };

  @override
  RiskLevel get risk => RiskLevel.read;

  @override
  Future<ToolOutcome> run(ToolArgs args, ToolContext ctx) async {
    final train = args.requireString('train');
    final station = args.optString('station');
    final destination = args.optString('destination');
    final now = integration.nowFor(ctx);
    final zone = integration.zoneFor(ctx);
    try {
      final resolved = await integration.resolveStop(
        station,
        ctx,
        role: 'Bahnhof',
        missing: 'Nenne einen Bahnhof, an dem der Zug hält',
        fallback: StopFallback.homeFirst,
      );
      final stop = resolved.stop;
      final from = now.subtract(before);
      final until = now.add(after);
      final rail = integration.railBoardAt(stop, from, until, ctx);
      final window = await _window(stop, from, until, rail, ctx);
      final extra = await rail;
      ctx.cancel.throwIfCancelled();
      final notes = [...resolved.notes, ?extra.note];
      Duration off(DateTime t) => t.difference(now).abs();
      // First the rail board: category and number are more precise than
      // the line name of the timetable service.
      final railMatches =
          extra.entries.where((e) => railTrainMatches(e, train)).toList()..sort(
            (a, b) =>
                off(a.changed ?? a.scheduled)
                    .compareTo(off(b.changed ?? b.scheduled)),
          );
      if (railMatches.isNotEmpty) {
        return await _railStatus(
          railMatches.first,
          window,
          train: train,
          stop: stop,
          now: now,
          zone: zone,
          destination: destination,
          notes: notes,
          ctx: ctx,
        );
      }
      final matches = window
          .where((s) => lineMatches(s.event.line, train))
          .toList();
      if (matches.isEmpty) {
        throw PortException(
          PortErrorKind.notFound,
          'Zug ${transitEscape(ellipsize(train, 30))} hält an dieser Haltestelle zwischen '
          'vor 2 Stunden und in 4 Stunden nicht. Bahnhof nennen, an dem '
          'der Zug hält',
        );
      }
      matches.sort(
        (a, b) =>
            off(a.event.time ?? a.event.scheduledTime)
                .compareTo(off(b.event.time ?? b.event.scheduledTime)),
      );
      return await _status(
        matches.first,
        stop: stop,
        now: now,
        zone: zone,
        destination: destination,
        notes: notes,
        ctx: ctx,
      );
    } on CancelledException {
      return ToolOutcome.cancelled();
    }
  }

  /// Departures and arrivals of the timetable service at [stop] between
  /// [from] and [until], fetched in parallel, without duplicates: a trip
  /// that arrives and departs there counts once, as departure; a trip that
  /// only arrives ends there. [rail] is ignored if the lookup fails.
  Future<List<_StopEvent>> _window(
    TransitStop stop,
    DateTime from,
    DateTime until,
    Future<({List<RailBoardEntry> entries, String? note})> rail,
    ToolContext ctx,
  ) async {
    final starts = sliceStarts(from);
    final List<List<TransitDeparture>> pages;
    try {
      pages = await Future.wait([
        for (final arrivals in const [false, true])
          for (final start in starts)
            integration.service.departures(
              stop.id,
              time: start,
              count: boardSize,
              arrivals: arrivals,
              cancel: ctx.cancel,
            ),
      ]);
    } on Object {
      // The rail board lookup must not end as an uncaught error.
      rail.ignore();
      rethrow;
    }
    final departures = pages.take(starts.length).expand((p) => p).toList();
    final arrivals = pages.skip(starts.length).expand((p) => p);
    // All fetched departures, also those past the window, so that a train
    // arriving shortly before [until] and leaving after it is not taken as
    // ending here.
    final departing = {for (final d in departures) d.tripId};
    bool inWindow(TransitDeparture d) =>
        !d.scheduledTime.isBefore(from) && !d.scheduledTime.isAfter(until);
    final seen = <(bool, String, DateTime)>{};
    return [
      for (final d in departures)
        if (inWindow(d) && seen.add((false, d.tripId, d.scheduledTime)))
          (event: d, ends: false),
      for (final a in arrivals)
        if (!departing.contains(a.tripId) &&
            inWindow(a) &&
            seen.add((true, a.tripId, a.scheduledTime)))
          (event: a, ends: true),
    ];
  }

  /// Status of the train found in the rail board as [entry]; with the
  /// matching departure of the timetable service if there is one.
  Future<ToolOutcome> _railStatus(
    RailBoardEntry entry,
    List<_StopEvent> window, {
    required String train,
    required TransitStop stop,
    required DateTime now,
    required tz.Location zone,
    required String? destination,
    required List<String> notes,
    required ToolContext ctx,
  }) async {
    final departure = _departureFor(entry, window, train);
    if (departure == null) {
      return ToolOutcome.text(
        describeRailStatus(stop: stop, entry: entry, zone: zone, notes: notes),
        summary: 'Zug: ${ellipsize('${entry.category} ${entry.number}', 30)}',
      );
    }
    return _status(
      (event: withRailBoard(departure.event, entry), ends: departure.ends),
      stop: stop,
      now: now,
      zone: zone,
      destination: destination,
      notes: notes,
      ctx: ctx,
    );
  }

  /// The departure (or, for an arrival [entry] of a train ending there,
  /// the arrival) of the timetable service for the rail board [entry]:
  /// planned within [TransitIntegration.railMatchTolerance] and the same
  /// train by line name; else the only one at that time whose line starts
  /// with the category (e.g. a bare `ICE`).
  static _StopEvent? _departureFor(
    RailBoardEntry entry,
    List<_StopEvent> window,
    String train,
  ) {
    final near = window
        .where(
          (s) =>
              s.ends == entry.arrival &&
              s.event.scheduledTime.difference(entry.scheduled).abs() <=
                  TransitIntegration.railMatchTolerance,
        )
        .toList();
    for (final s in near) {
      final line = s.event.line;
      if (railLineMatches(line, entry) || lineMatches(line, train)) {
        return s;
      }
    }
    final category = entry.category.toLowerCase();
    final same = near
        .where(
          (s) => s.event.line.toLowerCase().trimLeft().startsWith(category),
        )
        .toList();
    return same.length == 1 ? same.single : null;
  }

  Future<ToolOutcome> _status(
    _StopEvent found, {
    required TransitStop stop,
    required DateTime now,
    required tz.Location zone,
    required String? destination,
    required List<String> notes,
    required ToolContext ctx,
  }) async {
    final departure = found.event;
    final trip = await integration.service.trip(
      departure.tripId,
      cancel: ctx.cancel,
    );
    return ToolOutcome.text(
      describeTrainStatus(
        stop: stop,
        departure: departure,
        endsHere: found.ends,
        trip: trip,
        now: now,
        zone: zone,
        destination: destination,
        notes: notes,
      ),
      summary: 'Zug: ${ellipsize(departure.line, 30)}',
    );
  }

  @override
  String describe(ToolArgs args) =>
      'Zugstatus abfragen: ${ellipsize(args.requireString('train'), 40)}';

  @override
  String get fallbackDescription => 'Zugstatus abfragen';
}
