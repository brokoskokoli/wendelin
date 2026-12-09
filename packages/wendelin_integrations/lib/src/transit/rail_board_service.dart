import 'package:wendelin_core/wendelin_core.dart';

/// A station of the rail board service (DB station number and name).
final class RailStation {
  /// Creates the station.
  const RailStation({required this.eva, required this.name});

  /// Station number (EVA), e.g. `8002549`.
  final String eva;

  /// Station name as the service writes it, e.g. `Hamburg Hbf`.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is RailStation && other.eva == eva && other.name == name;

  @override
  int get hashCode => Object.hash(eva, name);

  @override
  String toString() => 'RailStation($eva, $name)';
}

/// One departure of a station's rail board, or the arrival of a train
/// ending there ([arrival]): plan merged with the known changes. Times are
/// UTC.
final class RailBoardEntry {
  /// Creates the entry.
  const RailBoardEntry({
    required this.category,
    required this.number,
    required this.line,
    required this.scheduled,
    required this.changed,
    required this.scheduledTrack,
    required this.changedTrack,
    required this.cancelled,
    required this.direction,
    this.arrival = false,
  });

  /// Train category, e.g. `ICE`, `RE`, `S`.
  final String category;

  /// Train number, e.g. `598`.
  final String number;

  /// Line indicator, e.g. `5` for `RE 5`; `null` if the service has none.
  final String? line;

  /// Planned departure (arrival if [arrival]).
  final DateTime scheduled;

  /// Changed (expected or actual) departure (arrival if [arrival]); `null`
  /// without a change.
  final DateTime? changed;

  /// Planned track; `null` if unknown.
  final String? scheduledTrack;

  /// Changed track; `null` without a change.
  final String? changedTrack;

  /// The departure is cancelled.
  final bool cancelled;

  /// Last station of the trip; `null` if unknown or if the train ends
  /// here.
  final String? direction;

  /// The train ends at this station: times, tracks and cancellation are
  /// those of its arrival.
  final bool arrival;

  /// The track the train actually uses.
  String? get track => changedTrack ?? scheduledTrack;

  /// The track differs from the plan.
  bool get trackChanged =>
      changedTrack != null &&
      scheduledTrack != null &&
      changedTrack != scheduledTrack;

  @override
  bool operator ==(Object other) =>
      other is RailBoardEntry &&
      other.category == category &&
      other.number == number &&
      other.line == line &&
      other.scheduled == scheduled &&
      other.changed == changed &&
      other.scheduledTrack == scheduledTrack &&
      other.changedTrack == changedTrack &&
      other.cancelled == cancelled &&
      other.direction == direction &&
      other.arrival == arrival;

  @override
  int get hashCode => Object.hash(
    category,
    number,
    line,
    scheduled,
    changed,
    scheduledTrack,
    changedTrack,
    cancelled,
    direction,
    arrival,
  );

  @override
  String toString() =>
      'RailBoardEntry($category $number, '
      '${arrival ? 'an ' : ''}${scheduled.toIso8601String()})';
}

/// Departure board of rail stations with real time (track changes,
/// cancellations, search by category and number), e.g. the DB Timetables
/// API with the user's own access.
///
/// Every method throws `PortException` for failures (German message
/// without the access data), [rejectedMessage] when the access is refused,
/// [missingAccessMessage] when no access is stored, and
/// [CancelledException] when [CancelToken] fires first.
abstract interface class RailBoardService {
  /// Message when the service refuses the access (HTTP 401/403).
  static const rejectedMessage = 'DB-Zugang abgelehnt, Schlüssel prüfen';

  /// Message when no access data is stored.
  static const missingAccessMessage = 'Kein DB-Zugang hinterlegt';

  /// The station for [name], preferring one whose name is the same
  /// station ([sameStationName]); `null` without any match.
  Future<RailStation?> findStation(String name, {CancelToken? cancel});

  /// Departures at the station [eva] planned from [from] to [to], and the
  /// arrivals of trains ending there ([RailBoardEntry.arrival]), with
  /// changes, ordered by planned time.
  Future<List<RailBoardEntry>> board(
    String eva,
    DateTime from,
    DateTime to, {
    CancelToken? cancel,
  });
}

String _stationKey(String name) => name
    .toLowerCase()
    .replaceAll('hauptbahnhof', 'hbf')
    .replaceAll('ä', 'ae')
    .replaceAll('ö', 'oe')
    .replaceAll('ü', 'ue')
    .replaceAll('ß', 'ss')
    .replaceAll(RegExp('[^a-z0-9]'), '');

/// Whether [a] and [b] name the same station, ignoring case, spaces,
/// punctuation and `Hauptbahnhof`/`Hbf` (`Frankfurt (Main) Hauptbahnhof` =
/// `Frankfurt(Main)Hbf`).
bool sameStationName(String a, String b) {
  final ka = _stationKey(a);
  return ka.isNotEmpty && ka == _stationKey(b);
}
