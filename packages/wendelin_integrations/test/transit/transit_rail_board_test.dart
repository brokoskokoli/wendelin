import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/fakes.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import 'tool_data.dart';

const eva = '8002549';
const hamburgDb = RailStation(eva: eva, name: 'Hamburg Hbf');

RailBoardEntry rail(
  String category,
  String number,
  DateTime scheduled, {
  String? line,
  DateTime? changed,
  String? track,
  String? changedTrack,
  bool cancelled = false,
  bool arrival = false,
}) => RailBoardEntry(
  category: category,
  number: number,
  line: line,
  scheduled: scheduled,
  changed: changed,
  scheduledTrack: track,
  changedTrack: changedTrack,
  cancelled: cancelled,
  direction: null,
  arrival: arrival,
);

/// Board of the timetable service without track changes or cancellations;
/// the ICE 598 carries only its category as line.
final plainBoard = [
  dep('ICE', 'Berlin Hbf', at(10, 30), real: at(10, 35), tripId: 't598'),
  dep('ICE 603', 'Berlin Hbf', at(11, 46), real: at(11, 51), track: '7'),
  dep('S1', 'Wedel', at(11, 50), track: '1'),
  dep('S11', 'Blankenese', at(12, 15)),
];

/// The same departures in the rail board: ICE 603 changes to track 8, the
/// S1 is cancelled.
final railBoard = [
  rail(
    'ICE',
    '598',
    at(10, 30),
    changed: at(10, 35),
    track: '7',
    changedTrack: '8',
  ),
  rail(
    'ICE',
    '603',
    at(11, 46),
    changed: at(11, 51),
    track: '7',
    changedTrack: '8',
  ),
  rail('S', '31050', at(11, 51), line: '1', track: '1', cancelled: true),
  rail('ICE', '777', at(11, 20), track: '5'),
];

void main() {
  late FakeTransitService service;
  late FakeRailBoardService db;

  setUp(() {
    service = FakeTransitService(
      stops: [hamburg, berlin],
      boards: {'hh': plainBoard},
      trips: {'t598': ice598},
    );
    db = FakeRailBoardService(stations: [hamburgDb], boards: {eva: railBoard});
  });

  TransitIntegration make({RailBoardService? rail}) =>
      TransitIntegration(service: service, railBoard: rail);

  Future<ToolOutcome> run(
    TransitIntegration i,
    String tool,
    Map<String, Object?> args,
  ) => toolOf(i, tool).execute(args, ctxNow());

  group('transit__departures', () {
    const args = {'station': 'Hamburg Hbf'};

    test('ergänzt Gleiswechsel und Ausfall aus der DB-Tafel', () async {
      final o = await run(make(rail: db), 'transit__departures', args);
      expect(o.isError, isFalse, reason: o.text);
      expect(
        o.text,
        contains('12:46 +5 min ICE 603 nach Berlin Hbf, Gl. 8 statt 7\n'),
      );
      expect(o.text, contains('12:50 S1 nach Wedel, Gl. 1, fällt aus\n'));
      expect(o.text, contains('13:15 S11 nach Blankenese\n'));
      expect(db.stationCalls, ['Hamburg Hbf']);
      expect(db.boardCalls.single.eva, eva);
      expect(
        db.boardCalls.single.from,
        now.subtract(const Duration(minutes: 2)),
      );
      expect(
        db.boardCalls.single.to,
        now.add(TransitDeparturesTool.railWindow),
      );
    });

    test('ohne Schlüssel identisch zu ohne DB-Tafel', () async {
      final plain = await run(make(), 'transit__departures', args);
      expect(plain.text, contains('ICE 603 nach Berlin Hbf, Gl. 7\n'));
      final missing = FakeRailBoardService(
        error: const PortException(
          PortErrorKind.unavailable,
          RailBoardService.missingAccessMessage,
        ),
      );
      final o = await run(make(rail: missing), 'transit__departures', args);
      expect(o.text, plain.text);
      expect(o.isError, isFalse);
    });

    test('kein DB-Bahnhof: keine Tafel, Ergebnis unverändert', () async {
      final plain = await run(make(), 'transit__departures', args);
      final other = FakeRailBoardService(
        stations: [const RailStation(eva: '1', name: 'Hamburg Hbf Süd')],
        boards: {'1': railBoard},
      );
      final o = await run(make(rail: other), 'transit__departures', args);
      expect(o.text, plain.text);
      expect(other.calls('board'), 0);
    });

    test(
      '401/403: Transitous-Ergebnis mit Hinweis auf den Schlüssel',
      () async {
        db.failNext(
          'board',
          const PortException(
            PortErrorKind.unavailable,
            RailBoardService.rejectedMessage,
          ),
        );
        final o = await run(make(rail: db), 'transit__departures', args);
        expect(o.isError, isFalse);
        expect(o.text, contains('DB-Zugang abgelehnt, Schlüssel prüfen'));
        expect(o.text, contains('ICE 603 nach Berlin Hbf, Gl. 7\n'));
      },
    );

    test('500: Transitous-Ergebnis ohne Hinweis', () async {
      final plain = await run(make(), 'transit__departures', args);
      db.failNext(
        'findStation',
        const PortException(
          PortErrorKind.unavailable,
          DbTimetablesService.unreachableMessage,
        ),
      );
      final o = await run(make(rail: db), 'transit__departures', args);
      expect(o.text, plain.text);
    });

    for (final (method, error) in [
      ('findStation', StateError('Secret Store nicht lesbar')),
      ('board', const FormatException('unerwartete Antwort')),
    ]) {
      test(
        'anderer Fehler in $method: Transitous-Ergebnis ohne Hinweis',
        () async {
          final plain = await run(make(), 'transit__departures', args);
          db.failNext(method, error);
          final o = await run(make(rail: db), 'transit__departures', args);
          expect(o.isError, isFalse, reason: o.text);
          expect(o.text, plain.text);
        },
      );
    }

    test('Abbruch während der DB-Abfrage bricht das Tool ab', () async {
      final cancel = CancelToken();
      final o = await toolOf(
        make(rail: _CancellingRailBoard(cancel)),
        'transit__departures',
      ).execute(args, ctxNow(cancel: cancel));
      expect(o.isError, isTrue);
      expect(o.text, ToolOutcome.cancelledText);
    });

    test('Zeitüberschreitung nach 6 s: Transitous-Ergebnis', () {
      fakeAsync((async) {
        String? plain;
        unawaited(
          run(make(), 'transit__departures', args).then((o) => plain = o.text),
        );
        async.flushMicrotasks();
        db.delay = const Duration(seconds: 30);
        ToolOutcome? outcome;
        unawaited(
          run(
            make(rail: db),
            'transit__departures',
            args,
          ).then((o) => outcome = o),
        );
        async.elapse(const Duration(seconds: 5));
        expect(outcome, isNull);
        async.elapse(const Duration(seconds: 2));
        expect(outcome?.text, plain);
        async.elapse(const Duration(seconds: 30));
      });
    });
  });

  group('transit__train_status', () {
    test('findet ICE 598 über Kategorie und Nummer, nennt das Gleis', () async {
      final without = await run(make(), 'transit__train_status', {
        'train': 'ICE 598',
        'station': 'Hamburg Hbf',
      });
      expect(without.isError, isTrue, reason: 'Linie heißt nur „ICE“');
      final o = await run(make(rail: db), 'transit__train_status', {
        'train': 'ICE 598',
        'station': 'Hamburg Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(
        o.text,
        contains('an Hamburg Hbf ab 11:30 +5 min, Gl. 8 statt 7\n'),
      );
      expect(o.text, contains('train="ICE 598"'));
      expect(o.text, contains('Endhalt: Berlin Hbf'));
      expect(service.tripCalls, ['t598']);
      expect(db.boardCalls.single.from, now.subtract(const Duration(hours: 2)));
      expect(db.boardCalls.single.to, now.add(const Duration(hours: 4)));
    });

    test('nur in der DB-Tafel: Abfahrt und Gleis ohne Verlauf', () async {
      final o = await run(make(rail: db), 'transit__train_status', {
        'train': 'ice777',
        'station': 'Hamburg Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(o.text, contains('ICE 777: an Hamburg Hbf ab 12:20, Gl. 5\n'));
      expect(o.text, contains('Fahrtverlauf und Restfahrzeit nicht verfügbar'));
      expect(service.calls('trip'), 0);
    });

    test('Endhalt: Gleiswechsel der Ankunft aus der DB-Tafel', () async {
      // ICE 598 endet in Hamburg: Transitous nur mit Ankunft, die DB-Tafel
      // mit `ar` ohne `dp` und Gleis 14 statt 13.
      service.boards['hh'] = [];
      service.arrivalBoards['hh'] = [
        dep(
          'ICE',
          'Hamburg Hbf',
          at(11, 4),
          real: at(11, 12),
          track: '13',
          tripId: 't598',
        ),
      ];
      db.boards[eva] = [
        rail(
          'ICE',
          '598',
          at(11, 4),
          changed: at(11, 12),
          track: '13',
          changedTrack: '14',
          arrival: true,
        ),
      ];
      final o = await run(make(rail: db), 'transit__train_status', {
        'train': 'ICE 598',
        'station': 'Hamburg Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(
        o.text,
        contains(
          'ICE 598: endet in Hamburg Hbf, Ankunft 12:04 +8 min (erwartet '
          '12:12), Gl. 14 statt 13\n',
        ),
      );
      expect(service.tripCalls, ['t598']);
    });

    test('Endhalt nur in der DB-Tafel: Ankunft ohne Verlauf', () async {
      db.boards[eva] = [
        rail(
          'IC',
          '2020',
          at(11, 40),
          changed: at(11, 43),
          track: '5',
          changedTrack: '6',
          arrival: true,
        ),
      ];
      final o = await run(make(rail: db), 'transit__train_status', {
        'train': 'IC 2020',
        'station': 'Hamburg Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(
        o.text,
        contains(
          'IC 2020: endet in Hamburg Hbf, Ankunft 12:40 +3 min (erwartet '
          '12:43), Gl. 6 statt 5\n',
        ),
      );
      expect(o.text, contains('Fahrtverlauf und Restfahrzeit nicht verfügbar'));
    });

    test('anderer Fehler der DB: Transitous-Ergebnis ohne Hinweis', () async {
      service.boards['hh'] = board;
      db.failNext('board', StateError('Secret Store nicht lesbar'));
      final o = await run(make(rail: db), 'transit__train_status', {
        'train': 'ICE 598',
        'station': 'Hamburg Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(o.text, contains('train="ICE 598"'));
      expect(o.text, isNot(contains('Schlüssel prüfen')));
    });

    test('401: Transitous-Ergebnis mit Hinweis', () async {
      service.boards['hh'] = board;
      db.failNext(
        'findStation',
        const PortException(
          PortErrorKind.unavailable,
          RailBoardService.rejectedMessage,
        ),
      );
      final o = await run(make(rail: db), 'transit__train_status', {
        'train': 'ICE 598',
        'station': 'Hamburg Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(o.text, contains('DB-Zugang abgelehnt, Schlüssel prüfen'));
      expect(o.text, contains('train="ICE 598"'));
    });
  });

  test('railEntryFor: Sollzeit ± 2 min und gleicher Zug', () {
    final d = dep('RE 5', 'Lübeck', at(11, 0));
    final re = rail('RE', '4711', at(11, 2), line: '5');
    expect(railEntryFor(d, [re]), re);
    expect(railEntryFor(d, [rail('RE', '4711', at(11, 3), line: '5')]), isNull);
    expect(railEntryFor(d, [rail('RE', '4711', at(11, 0), line: '6')]), isNull);
    expect(railTrainMatches(re, 'RE 4711'), isTrue);
    expect(railTrainMatches(re, '4711'), isTrue);
    expect(railTrainMatches(re, 'RE 47'), isFalse);
    // Die Ankunft eines Zugs, der dort endet, ist keine Abfahrt.
    expect(
      railEntryFor(d, [
        rail('RE', '4711', at(11, 0), line: '5', arrival: true),
      ]),
      isNull,
    );
  });
}

/// Cancels [token] inside the DB lookup, as a user abort would.
final class _CancellingRailBoard implements RailBoardService {
  _CancellingRailBoard(this.token);

  final CancelToken token;

  @override
  Future<RailStation?> findStation(String name, {CancelToken? cancel}) async {
    token.cancel();
    throw const CancelledException();
  }

  @override
  Future<List<RailBoardEntry>> board(
    String eva,
    DateTime from,
    DateTime to, {
    CancelToken? cancel,
  }) async => throw const CancelledException();
}
