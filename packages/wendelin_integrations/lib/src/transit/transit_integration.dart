import 'dart:async';

import 'package:timezone/timezone.dart' as tz;
import 'package:wendelin_core/wendelin_core.dart';

import '../common/port_exception.dart';
import '../common/time.dart';
import '../location/location_port.dart';
import 'rail_board_service.dart';
import 'transit_location_port.dart';
import 'transit_models.dart';
import 'transit_service.dart';
import 'transit_text.dart' show transitEscape;
import 'transit_tools.dart';

/// Order of the fallbacks when no stop is named.
enum StopFallback {
  /// Nearest stop to the position, then the home stop (start of a
  /// connection).
  locationFirst,

  /// Home stop, then the nearest stop to the position (departures, the
  /// reference stop of a train).
  homeFirst,
}

/// A stop chosen for a question, with remarks for the answer (e.g. the
/// nearest stop is far away). Remarks are escaped already.
final class ResolvedStop {
  /// Creates the result.
  const ResolvedStop(this.stop, [this.notes = const []]);

  /// The stop.
  final TransitStop stop;

  /// Remarks for the answer.
  final List<String> notes;
}

/// Trains and public transport: `transit__connections`,
/// `transit__departures`, `transit__train_status` (all read).
///
/// Stops come from the question, else from the position ([location], only
/// rounded coordinates go to the service) or the home stop ([home]).
final class TransitIntegration implements Integration {
  /// Creates the integration.
  TransitIntegration({
    required this.service,
    this.home,
    this.location,
    this.now,
    this.railBoard,
  });

  /// Id of the setup step for the home stop.
  static const homeStep = 'home_stop';

  /// Beyond this distance the answer says how far the nearest stop is.
  static const farStopMeters = 2000.0;

  /// Timetable service.
  final TransitService service;

  /// Home stop from the settings.
  final TransitStop? home;

  /// Current position, if the user allowed it.
  final TransitLocationPort? location;

  /// Clock for the tools; `null` = the clock of the tool context.
  final DateTime Function()? now;

  /// Optional rail board with the user's own access (DB Timetables API):
  /// track changes, cancellations and the search by category and number at
  /// DB stations. Failures never fail a tool.
  final RailBoardService? railBoard;

  /// Upper bound for the rail board lookup of one tool call; afterwards the
  /// tool answers without its data.
  static const railBoardTimeout = Duration(seconds: 6);

  /// A rail board entry and a departure belong together if their planned
  /// times differ by at most this.
  static const railMatchTolerance = Duration(minutes: 2);

  /// Note when the rail board refuses the access.
  static const railRejectedNote =
      'Hinweis: ${RailBoardService.rejectedMessage} (Einstellungen, Bahn und '
      'Nahverkehr). Ohne DB-Daten geantwortet.';

  /// The current time for [ctx].
  DateTime nowFor(ToolContext ctx) => (now ?? ctx.clock.now)();

  @override
  String get id => 'transit';

  @override
  String get displayName => 'Bahn und Nahverkehr';

  @override
  String get iconId => 'transit';

  @override
  Set<AppPlatform> get platforms => const {
    AppPlatform.android,
    AppPlatform.ios,
  };

  @override
  bool get sensitive => false;

  @override
  Future<Availability> checkAvailability() async => Availability.yes;

  @override
  List<SetupStep> get setup => const [
    SetupStep(
      id: homeStep,
      kind: SetupStepKind.config,
      label: 'Heimathaltestelle wählen',
      optional: true,
    ),
  ];

  @override
  Future<SetupState> setupState() async =>
      SetupState(missingSteps: [if (home == null) homeStep]);

  @override
  late final List<Tool> tools = List.unmodifiable(<Tool>[
    TransitConnectionsTool(this),
    TransitDeparturesTool(this),
    TransitTrainStatusTool(this),
  ]);

  static const _here = {
    'hier',
    'von hier',
    'ab hier',
    'aktueller standort',
    'mein standort',
    'standort',
  };

  /// The stop for [text]: the first match of the search (named in the
  /// answer), for an empty text or „hier“ the position or the home stop in
  /// the order of [fallback]. Throws [PortException] with [role] (e.g.
  /// `Start`) if the search finds nothing, with [missing] if no stop is
  /// known at all. Error texts never contain names or coordinates.
  Future<ResolvedStop> resolveStop(
    String? text,
    ToolContext ctx, {
    required String role,
    required String missing,
    StopFallback fallback = StopFallback.locationFirst,
  }) async {
    final query = text?.trim() ?? '';
    if (query.isNotEmpty && !_here.contains(query.toLowerCase())) {
      final found = await service.findStops(query, cancel: ctx.cancel);
      if (found.isEmpty) {
        throw PortException(
          PortErrorKind.notFound,
          '$role nicht gefunden: Namen anders schreiben oder einen größeren '
          'Bahnhof nennen',
        );
      }
      return ResolvedStop(found.first);
    }
    final home = this.home;
    if (fallback == StopFallback.homeFirst && home != null) {
      return ResolvedStop(home);
    }
    final near = await nearestStop(ctx);
    if (near != null) return near;
    if (home != null) return ResolvedStop(home);
    throw PortException(PortErrorKind.notFound, missing);
  }

  /// The stop nearest to the position, or `null` without position or
  /// without stops around. The service only sees the coordinates rounded to
  /// two decimals; the choice among its candidates uses the exact position.
  Future<ResolvedStop?> nearestStop(ToolContext ctx) async {
    final port = location;
    if (port == null) return null;
    GeoFix? fix;
    try {
      fix = await port.current(cancel: ctx.cancel, level: ctx.privacyLevel);
    } on PortException {
      // The port should answer null; a failure means no position as well.
      fix = null;
    }
    ctx.cancel.throwIfCancelled();
    if (fix == null) return null;
    final here = fix;
    final candidates = await service.nearbyStops(
      roundCoordinate(fix.latitude),
      roundCoordinate(fix.longitude),
      cancel: ctx.cancel,
    );
    if (candidates.isEmpty) return null;
    double dist(TransitStop s) =>
        distanceMeters(here.latitude, here.longitude, s.lat, s.lon);
    var best = candidates.first;
    var bestDist = dist(best);
    for (final s in candidates.skip(1)) {
      final d = dist(s);
      if (d < bestDist) {
        best = s;
        bestDist = d;
      }
    }
    if (bestDist <= farStopMeters) return ResolvedStop(best);
    final km = (bestDist / 1000).toStringAsFixed(1).replaceAll('.', ',');
    return ResolvedStop(best, [
      'Hinweis: Die nächste Haltestelle ${transitEscape(best.name)} ist '
          'etwa $km km entfernt.',
    ]);
  }

  /// The rail board departures at [stop] planned from [from] to [to], if a
  /// rail board is set up and [stop] is one of its stations (same name).
  /// Never fails, not even when cancelled (callers check `ctx.cancel`):
  /// without access, on any error or after [railBoardTimeout] the entries
  /// are empty; [note] is set only if the access was refused.
  Future<({List<RailBoardEntry> entries, String? note})> railBoardAt(
    TransitStop stop,
    DateTime from,
    DateTime to,
    ToolContext ctx,
  ) async {
    const none = (entries: <RailBoardEntry>[], note: null);
    final board = railBoard;
    if (board == null) return none;
    Future<List<RailBoardEntry>> lookup() async {
      final station = await board.findStation(stop.name, cancel: ctx.cancel);
      if (station == null || !sameStationName(station.name, stop.name)) {
        return const [];
      }
      return board.board(station.eva, from, to, cancel: ctx.cancel);
    }

    try {
      final entries = await lookup().timeout(railBoardTimeout);
      return (entries: entries, note: null);
    } on TimeoutException {
      return none;
    } on PortException catch (e) {
      if (e.message == RailBoardService.rejectedMessage) {
        return (entries: const <RailBoardEntry>[], note: railRejectedNote);
      }
      return none;
    } catch (_) {
      // The DB board only supplements Transitous: any other failure (secret
      // store, unexpected response) means "no DB data", never a tool error.
      // This future never fails, so it may finish before anyone awaits it;
      // a cancellation is reported by the caller via `ctx.cancel`.
      return none;
    }
  }

  /// The device time zone of [ctx].
  tz.Location zoneFor(ToolContext ctx) => timeZoneLocation(ctx.timeZone);

  /// How long a bare `HH:mm` may lie in the past and still mean today.
  static const pastTimeGrace = Duration(minutes: 60);

  /// [input] as an instant: `HH:mm` is a wall time in [zone], today while
  /// it is at most [pastTimeGrace] before [now], else tomorrow (wall time of
  /// the next day, so across daylight saving changes too); other values ISO
  /// 8601 (without offset in [zone]), unchanged; `null` for no input.
  DateTime? parseTime(String? input, tz.Location zone, DateTime now) {
    if (input == null || input.trim().isEmpty) return null;
    final text = input.trim();
    if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(text)) {
      final minutes = parseClockTime(text, 'time');
      final today = LocalDate.of(now, zone);
      final at = today.atMinutes(minutes, zone);
      if (now.difference(at) <= pastTimeGrace) return at;
      return today.addDays(1).atMinutes(minutes, zone);
    }
    return IsoInput.parse(text, 'time').instantIn(zone);
  }
}

/// Whether the departure line [line] (e.g. `ICE 598`, `RE5`, `S1`) is the
/// train of [entry]: category plus number, or category plus line.
bool railLineMatches(String line, RailBoardEntry entry) =>
    lineMatches(line, '${entry.category} ${entry.number}') ||
    (entry.line != null &&
        lineMatches(line, '${entry.category} ${entry.line}'));

/// Whether [query] (e.g. `ICE 598`, `ice598`, `598`, `RE 5`) names the train
/// of [entry] by category and number (or category and line).
bool railTrainMatches(RailBoardEntry entry, String query) =>
    lineMatches('${entry.category} ${entry.number}', query) ||
    (entry.line != null &&
        lineMatches('${entry.category} ${entry.line}', query));

/// The rail board departure for the departure [d]: same train
/// ([railLineMatches]) planned at most
/// [TransitIntegration.railMatchTolerance] apart; arrivals of trains ending
/// there never match. `null` if none.
RailBoardEntry? railEntryFor(TransitDeparture d, List<RailBoardEntry> board) {
  RailBoardEntry? best;
  Duration? bestOff;
  for (final e in board) {
    if (e.arrival) continue;
    final off = e.scheduled.difference(d.scheduledTime).abs();
    if (off > TransitIntegration.railMatchTolerance) continue;
    if (!railLineMatches(d.line, e)) continue;
    if (bestOff == null || off < bestOff) {
      best = e;
      bestOff = off;
    }
  }
  return best;
}

/// [d] with track, track change and cancellation of the rail board entry
/// [e] (of the same kind: both departures or both arrivals); the times stay
/// those of [d].
TransitDeparture withRailBoard(TransitDeparture d, RailBoardEntry e) =>
    TransitDeparture(
      tripId: d.tripId,
      line: d.line,
      headsign: d.headsign,
      scheduledTime: d.scheduledTime,
      time: d.time,
      track: e.track ?? d.track,
      scheduledTrack: e.scheduledTrack ?? d.scheduledTrack,
      cancelled: d.cancelled || e.cancelled,
      realtime: d.realtime,
    );

/// [departures] completed from [board] ([railEntryFor], [withRailBoard]).
List<TransitDeparture> mergeRailBoard(
  List<TransitDeparture> departures,
  List<RailBoardEntry> board,
) {
  if (board.isEmpty) return departures;
  return [
    for (final d in departures)
      switch (railEntryFor(d, board)) {
        final e? => withRailBoard(d, e),
        null => d,
      },
  ];
}

String _normLine(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// Whether the line [line] (e.g. `ICE 598`) is what the user said in
/// [query]: equal ignoring case and spaces (`ICE598`, `ice 598`), or, if
/// [query] is only a number, one of the numbers in [line] (`598`).
bool lineMatches(String line, String query) {
  final q = _normLine(query);
  if (q.isEmpty) return false;
  if (_normLine(line) == q) return true;
  if (!RegExp(r'^\d+$').hasMatch(q)) return false;
  return RegExp(r'\d+').allMatches(line).any((m) => m[0] == q);
}
