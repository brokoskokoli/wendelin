import 'dart:async';

import 'package:wendelin_core/wendelin_core.dart';

import '../src/transit/rail_board_service.dart';
import 'fake_failures.dart';

/// Scripted [RailBoardService]: stations and boards from prepared data,
/// counts the calls ([methodCalls]) and throws injected failures
/// ([failNext], [error]). [delay] holds every answer back (timeout tests).
final class FakeRailBoardService with FakeFailures implements RailBoardService {
  /// Creates the fake with prepared answers.
  FakeRailBoardService({
    Iterable<RailStation> stations = const [],
    Map<String, List<RailBoardEntry>> boards = const {},
    this.error,
    this.delay,
  }) : stations = [...stations],
       boards = {...boards};

  /// Stations for [findStation]: the first one whose name is the same
  /// station ([sameStationName]), else the first whose name starts with the
  /// query (ignoring case).
  final List<RailStation> stations;

  /// Boards by station number; [board] keeps the entries planned within
  /// the asked span. Unknown stations give an empty list.
  final Map<String, List<RailBoardEntry>> boards;

  /// If set, every call throws it.
  Object? error;

  /// If set, every answer comes after this time.
  Duration? delay;

  /// Names passed to [findStation], in order.
  final List<String> stationCalls = [];

  /// Arguments of the [board] calls, in order.
  final List<({String eva, DateTime from, DateTime to})> boardCalls = [];

  /// Number of calls of [method] (e.g. `'board'`).
  int calls(String method) => methodCalls.where((m) => m == method).length;

  Future<void> _enter(String method, CancelToken? cancel) async {
    cancel?.throwIfCancelled();
    enter(method);
    final wait = delay;
    if (wait != null) await Future<void>.delayed(wait);
    if (error != null) throw error!;
  }

  @override
  Future<RailStation?> findStation(String name, {CancelToken? cancel}) async {
    stationCalls.add(name);
    await _enter('findStation', cancel);
    for (final s in stations) {
      if (sameStationName(s.name, name)) return s;
    }
    final q = name.trim().toLowerCase();
    for (final s in stations) {
      if (q.isNotEmpty && s.name.toLowerCase().startsWith(q)) return s;
    }
    return null;
  }

  @override
  Future<List<RailBoardEntry>> board(
    String eva,
    DateTime from,
    DateTime to, {
    CancelToken? cancel,
  }) async {
    boardCalls.add((eva: eva, from: from, to: to));
    await _enter('board', cancel);
    return [
      for (final e in boards[eva] ?? const <RailBoardEntry>[])
        if (!e.scheduled.isBefore(from) && !e.scheduled.isAfter(to)) e,
    ];
  }
}
