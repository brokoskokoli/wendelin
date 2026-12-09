import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

/// Placeholders, never real access data.
const clientId = 'platzhalter-client-id-1234';
const apiKey = 'platzhalter-api-key-5678';
const hamburgEva = '8002549';

final testBase = Uri.parse('https://db.example.org/timetables/v1');

String dbFixture(String name) =>
    File('test/fixtures/transit/db/$name').readAsStringSync();

http.Response xml(String body, {int status = 200}) => http.Response.bytes(
  utf8.encode(body),
  status,
  headers: {'content-type': 'application/xml; charset=utf-8'},
);

/// Answers like the API from the fixtures; everything recorded in [seen].
MockClient dbClient(List<http.Request> seen) => MockClient((r) async {
  seen.add(r);
  final p = r.url.pathSegments.skip(2).toList();
  return switch (p) {
    ['station', _] => xml(dbFixture('station.xml')),
    ['plan', hamburgEva, '261208', '23'] => xml(dbFixture('plan_23.xml')),
    ['plan', hamburgEva, '261209', '00'] => xml(dbFixture('plan_00.xml')),
    ['fchg', hamburgEva] => xml(dbFixture('fchg.xml')),
    _ => xml('', status: 404),
  };
});

final class _Secrets implements DbTimetablesSecrets {
  _Secrets([this.value]);
  DbTimetablesAccess? value;
  @override
  Future<DbTimetablesAccess?> access() async => value;
}

DbTimetablesService db(
  http.Client client, {
  DbTimetablesAccess? access = const DbTimetablesAccess(
    clientId: clientId,
    apiKey: apiKey,
  ),
  DateTime Function()? now,
}) => DbTimetablesService(
  client,
  secrets: _Secrets(access),
  baseUrl: testBase,
  now: now,
);

DateTime utc(int day, int h, int m) => DateTime.utc(2026, 12, day, h, m);

Matcher port(String message) =>
    throwsA(isA<PortException>().having((e) => e.message, 'message', message));

void main() {
  final seen = <http.Request>[];
  setUp(seen.clear);

  group('findStation', () {
    test('liefert EVA und Namen, sendet die Zugangs-Header', () async {
      final station = await db(dbClient(seen)).findStation('Hamburg Hbf');
      expect(station, const RailStation(eva: hamburgEva, name: 'Hamburg Hbf'));
      final r = seen.single;
      expect(r.url.path, '/timetables/v1/station/Hamburg%20Hbf');
      expect(r.headers['DB-Client-Id'], clientId);
      expect(r.headers['DB-Api-Key'], apiKey);
      expect(r.headers['Accept'], 'application/xml');
      expect(r.url.toString(), isNot(contains(apiKey)));
    });

    test('bevorzugt den Treffer mit gleichem Namen', () async {
      final station = await db(dbClient(seen)).findStation('Hamburg-Harburg');
      expect(station?.eva, '8000147');
    });

    test('kein Treffer (404) gibt null', () async {
      final client = MockClient((_) async => xml('', status: 404));
      expect(await db(client).findStation('Gibtsnichtdorf'), isNull);
    });
  });

  group('board', () {
    test('führt Soll und Änderungen über Mitternacht zusammen', () async {
      final board = await db(dbClient(seen))
          .board(hamburgEva, utc(8, 22, 30), utc(8, 23, 30));
      expect(seen.map((r) => r.url.path).toSet(), {
        '/timetables/v1/fchg/$hamburgEva',
        '/timetables/v1/plan/$hamburgEva/261208/23',
        '/timetables/v1/plan/$hamburgEva/261209/00',
      });
      expect(board, [
        // Verspätung und Gleiswechsel (cp 8 statt pp 7).
        RailBoardEntry(
          category: 'ICE',
          number: '598',
          line: null,
          scheduled: utc(8, 22, 46),
          changed: utc(8, 22, 51),
          scheduledTrack: '7',
          changedTrack: '8',
          cancelled: false,
          direction: 'München Hbf',
        ),
        // Endet hier: nur Ankunft (ar ohne dp), Gleiswechsel der Ankunft.
        RailBoardEntry(
          category: 'S',
          number: '31023',
          line: '1',
          scheduled: utc(8, 22, 50),
          changed: utc(8, 22, 53),
          scheduledTrack: '1',
          changedTrack: '2',
          cancelled: false,
          direction: null,
          arrival: true,
        ),
        RailBoardEntry(
          category: 'RE',
          number: '4711',
          line: '5',
          scheduled: utc(8, 22, 55),
          changed: null,
          scheduledTrack: '3',
          changedTrack: null,
          cancelled: false,
          direction: 'Lübeck Hbf',
        ),
        // Zusatzzug nur in den Änderungen.
        RailBoardEntry(
          category: 'ICE',
          number: '1999',
          line: null,
          scheduled: utc(8, 22, 58),
          changed: null,
          scheduledTrack: '9',
          changedTrack: null,
          cancelled: false,
          direction: 'Berlin Hbf',
        ),
        // Ausfall (cs="c") in der Stunde nach Mitternacht.
        RailBoardEntry(
          category: 'IC',
          number: '2020',
          line: null,
          scheduled: utc(8, 23, 12),
          changed: null,
          scheduledTrack: '12',
          changedTrack: null,
          cancelled: true,
          direction: 'Köln Hbf',
        ),
      ]);
      expect(board.first.trackChanged, isTrue);
      expect(board.first.track, '8');
      expect(board.first.arrival, isFalse);
      expect(board[1].trackChanged, isTrue);
    });

    test('lässt Abfahrten außerhalb der Spanne weg', () async {
      final board = await db(dbClient(seen))
          .board(hamburgEva, utc(8, 22, 50), utc(8, 23, 0));
      expect(board.map((e) => e.number), ['31023', '4711', '1999']);
    });

    test('Stunde ohne Daten (404) zählt als leer', () async {
      final board = await db(dbClient(seen))
          .board(hamburgEva, utc(9, 3, 0), utc(9, 3, 30));
      expect(board, isEmpty);
    });

    test('cacht plan 1 h und fchg 30 s', () async {
      var now = utc(8, 22, 0);
      final service = db(dbClient(seen), now: () => now);
      Future<void> read() =>
          service.board(hamburgEva, utc(8, 22, 30), utc(8, 22, 50));
      await read();
      expect(seen, hasLength(2));
      now = now.add(const Duration(seconds: 20));
      await read();
      expect(seen, hasLength(2));
      now = now.add(const Duration(seconds: 15));
      await read();
      expect(seen.skip(2).map((r) => r.url.pathSegments[2]), ['fchg']);
      now = now.add(const Duration(hours: 1));
      await read();
      expect(seen.skip(3).map((r) => r.url.pathSegments[2]).toSet(), {
        'fchg',
        'plan',
      });
    });
  });

  group('Stunden und Zeiten', () {
    test('über Mitternacht wechselt das Datum', () {
      final zone = timeZoneLocation(DbTimetablesService.zoneName);
      expect(dbPlanHours(utc(8, 22, 10), utc(9, 0, 5), zone), [
        (date: '261208', hour: '23'),
        (date: '261209', hour: '00'),
        (date: '261209', hour: '01'),
      ]);
    });

    test('Sommerzeit: Uhrzeit in Ortszeit', () {
      final zone = timeZoneLocation(DbTimetablesService.zoneName);
      expect(parseDbTime('2607011437', zone), DateTime.utc(2026, 7, 1, 12, 37));
      expect(() => parseDbTime('26070114', zone), throwsFormatException);
    });
  });

  group('Fehler', () {
    for (final status in [401, 403]) {
      test('$status → Zugang abgelehnt, ohne Schlüssel im Text', () async {
        final logs = <String>[];
        Object? error;
        await runZoned(
          () async {
            try {
              await db(
                MockClient((_) async => xml('Unauthorized', status: status)),
              ).findStation('Hamburg Hbf');
            } on PortException catch (e) {
              error = e;
            }
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => logs.add(line),
          ),
        );
        expect(
          error,
          isA<PortException>().having(
            (e) => e.message,
            'message',
            'DB-Zugang abgelehnt, Schlüssel prüfen',
          ),
        );
        for (final text in [error.toString(), ...logs]) {
          expect(text, isNot(contains(clientId)));
          expect(text, isNot(contains(apiKey)));
        }
      });
    }

    test('500 → nicht erreichbar', () async {
      final client = MockClient((_) async => xml('', status: 500));
      await expectLater(
        db(client).board(hamburgEva, utc(8, 22, 30), utc(8, 22, 40)),
        port(DbTimetablesService.unreachableMessage),
      );
    });

    test('Zeitüberschreitung → nicht erreichbar', () {
      fakeAsync((async) {
        final client = MockClient((_) => Completer<http.Response>().future);
        Object? error;
        unawaited(
          db(client)
              .findStation('Hamburg Hbf')
              .then<void>((_) {}, onError: (Object e) => error = e),
        );
        async.elapse(const Duration(seconds: 7));
        expect(
          error,
          isA<PortException>().having(
            (e) => e.message,
            'message',
            DbTimetablesService.unreachableMessage,
          ),
        );
      });
    });

    test('unlesbares XML → unlesbar', () async {
      final client = MockClient((_) async => xml('<stations><station'));
      await expectLater(
        db(client).findStation('Hamburg Hbf'),
        port(DbTimetablesService.unreadableMessage),
      );
    });

    group('unlesbare Zeit → unlesbar', () {
      Future<void> expectUnreadable({String? plan, String? changes}) async {
        final client = MockClient((r) async {
          final p = r.url.pathSegments.skip(2).toList();
          return switch (p) {
            ['plan', hamburgEva, '261208', '23'] => xml(
              plan ?? dbFixture('plan_23.xml'),
            ),
            ['fchg', hamburgEva] => xml(changes ?? dbFixture('fchg.xml')),
            _ => xml('', status: 404),
          };
        });
        await expectLater(
          db(client).board(hamburgEva, utc(8, 22, 30), utc(8, 22, 50)),
          port(DbTimetablesService.unreadableMessage),
        );
      }

      test('im Sollfahrplan (pt)', () async {
        await expectUnreadable(plan: dbFixture('plan_bad_time.xml'));
      });

      test('in den Änderungen (ct)', () async {
        await expectUnreadable(
          changes:
              '<timetable station="Hamburg Hbf">'
              '<s id="-1001-2612082346-5"><dp ct="morgen"/></s>'
              '</timetable>',
        );
      });
    });

    test('ohne Zugang keine Anfrage', () async {
      await expectLater(
        db(dbClient(seen), access: null).findStation('Hamburg Hbf'),
        port(RailBoardService.missingAccessMessage),
      );
      expect(seen, isEmpty);
    });

    test('Abbruch vor dem Aufruf', () async {
      final cancel = CancelToken()..cancel();
      await expectLater(
        db(dbClient(seen)).findStation('Hamburg Hbf', cancel: cancel),
        throwsA(isA<CancelledException>()),
      );
      expect(seen, isEmpty);
    });

    test('Zugangsdaten zeigen sich nicht in toString', () {
      const access = DbTimetablesAccess(clientId: clientId, apiKey: apiKey);
      expect(access.toString(), isNot(contains(apiKey)));
      expect(access.toString(), isNot(contains(clientId)));
    });
  });

  test('sameStationName', () {
    expect(
      sameStationName('Frankfurt (Main) Hauptbahnhof', 'Frankfurt(Main)Hbf'),
      isTrue,
    );
    expect(sameStationName('Hamburg Hbf', 'Hamburg-Harburg'), isFalse);
    expect(sameStationName('', ''), isFalse);
  });
}
