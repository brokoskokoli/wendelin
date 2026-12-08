import 'package:timezone/timezone.dart' as tz;
import 'package:wendelin_core/wendelin_core.dart';

import '../common/port_exception.dart';
import '../common/time.dart';
import '../location/location_port.dart';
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

  /// The device time zone of [ctx].
  tz.Location zoneFor(ToolContext ctx) => timeZoneLocation(ctx.timeZone);

  /// [input] as an instant: `HH:mm` is today's wall time in [zone], other
  /// values ISO 8601 (without offset in [zone]); `null` for no input.
  DateTime? parseTime(String? input, tz.Location zone, DateTime now) {
    if (input == null || input.trim().isEmpty) return null;
    final text = input.trim();
    if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(text)) {
      return LocalDate.of(
        now,
        zone,
      ).atMinutes(parseClockTime(text, 'time'), zone);
    }
    return IsoInput.parse(text, 'time').instantIn(zone);
  }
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
