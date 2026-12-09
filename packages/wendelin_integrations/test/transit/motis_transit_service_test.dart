import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/testing.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import 'support.dart';

DateTime utc(int h, int m) => DateTime.utc(2026, 12, 8, h, m);

Matcher port(PortErrorKind kind, String message) => throwsA(
  isA<PortException>()
      .having((e) => e.kind, 'kind', kind)
      .having((e) => e.message, 'message', message),
);

void main() {
  final seen = <http.Request>[];
  setUp(seen.clear);

  transitServiceContract(
    'MotisTransitService',
    () => motis(fixtureClient(seen)),
    query: 'Hamburg Hbf',
    unknownQuery: unknownQuery,
    lat: 53.55,
    lon: 9.99,
    from: const TransitPlace.stopId(hamburgId),
    to: const TransitPlace.stopId(berlinId),
    stopId: hamburgId,
    unknownTripId: unknownTripId,
  );

  group('findStops', () {
    test('liefert ID, Name und Koordinaten', () async {
      final stops = await motis(fixtureClient(seen)).findStops('Hamburg Hbf');
      expect(stops, const [
        TransitStop(
          id: hamburgId,
          name: 'Hamburg Hbf',
          lat: 53.553032,
          lon: 10.006908,
        ),
        TransitStop(
          id: 'de-DELFI_de:02000:10951',
          name: 'Hamburg Dammtor',
          lat: 53.560751,
          lon: 9.989566,
        ),
      ]);
      final url = seen.single.url;
      expect(url.path, '/sub/api/v1/geocode');
      expect(url.queryParameters, {
        'text': 'Hamburg Hbf',
        'type': 'STOP',
        'numResults': '5',
        'language': 'de',
      });
    });

    test('leeres Ergebnis ergibt eine leere Liste', () async {
      expect(await motis(fixtureClient(seen)).findStops(unknownQuery), isEmpty);
    });

    test('leere Suche fragt den Dienst nicht', () async {
      expect(await motis(fixtureClient(seen)).findStops('  '), isEmpty);
      expect(seen, isEmpty);
    });
  });

  group('nearbyStops', () {
    test(
      'fragt den Rahmen um den gerundeten Punkt, nie genaue Werte',
      () async {
        await motis(fixtureClient(seen)).nearbyStops(53.5546, 9.9946);
        final url = seen.single.url;
        expect(url.path, '/sub/api/v1/map/stops');
        expect(url.queryParameters, {
          'min': '53.565,9.965',
          'max': '53.535,10.015',
        });
        expect(url.toString(), isNot(contains('5546')));
        expect(url.toString(), isNot(contains('9946')));
      },
    );

    test('Rahmen deckt 1,5 km auch weit im Norden ab', () async {
      await motis(fixtureClient(seen)).nearbyStops(69.6512, 18.9561);
      final q = seen.single.url.queryParameters;
      expect(q['min'], '69.665,18.918');
      expect(q['max'], '69.635,19.002');
      // 0,042° Länge sind dort gut 1,6 km.
      expect(distanceMeters(69.65, 18.96, 69.65, 19.002), greaterThan(1600));
    });

    test('dichte Innenstadt: mehr als 20 Halte näher am gerundeten Punkt, '
        'der zur genauen Position nächste ist trotzdem dabei', () async {
      const exactLat = 53.5546, exactLon = 9.9946;
      final stops = await motis(fixtureClient(seen))
          .nearbyStops(roundCoordinate(exactLat), roundCoordinate(exactLon));
      double fromRounded(TransitStop s) =>
          distanceMeters(53.55, 9.99, s.lat, s.lon);
      final target = stops.singleWhere((s) => s.id == 'test_target');
      final closerToRounded = stops.where(
        (s) => fromRounded(s) < fromRounded(target),
      );
      expect(closerToRounded.length, greaterThan(20));
      // Nach Entfernung zum gerundeten Punkt sortiert, Orte ohne Halt
      // fehlen, die Ecke jenseits von 1,5 km fällt über limit weg.
      expect(stops, hasLength(25));
      expect(stops.map((s) => s.id), isNot(contains('test_corner')));
      expect(stops.map((s) => s.name), isNot(contains('Ohne Halt')));
      for (var i = 1; i < stops.length; i++) {
        expect(
          fromRounded(stops[i]),
          greaterThanOrEqualTo(fromRounded(stops[i - 1])),
        );
      }
      // Die Integration wählt mit der genauen Position den richtigen Halt;
      // an den Dienst gingen nur gerundete Werte.
      seen.clear();
      final integration = TransitIntegration(
        service: motis(fixtureClient(seen)),
        location: FakeTransitLocation(
          const GeoFix(latitude: exactLat, longitude: exactLon),
        ),
      );
      final chosen = await integration.nearestStop(
        ToolContext(
          sessionId: 's',
          clock: FixedClock(DateTime.utc(2026)),
          locale: 'de-DE',
          timeZone: 'Europe/Berlin',
        ),
      );
      expect(chosen?.stop.id, 'test_target');
      expect(chosen?.notes, isEmpty);
      expect(seen.single.url.queryParameters, {
        'min': '53.565,9.965',
        'max': '53.535,10.015',
      });
    });
  });

  group('plan', () {
    test('Anfrage mit Stop-IDs, Zeit, arriveBy und Anzahl', () async {
      await motis(fixtureClient(seen)).plan(
        from: const TransitPlace.stopId(hamburgId),
        to: const TransitPlace.stopId(berlinId),
        time: DateTime.utc(2026, 12, 8, 13, 5, 0, 123),
        arriveBy: true,
        count: 2,
      );
      final url = seen.single.url;
      expect(url.path, '/sub/api/v6/plan');
      expect(url.queryParameters, {
        'fromPlace': hamburgId,
        'toPlace': berlinId,
        'time': '2026-12-08T13:05:00Z',
        'arriveBy': 'true',
        'numItineraries': '2',
        'detailedLegs': 'false',
      });
    });

    test('bildet Start, Ende, Dauer, Umstiege und Legs ab', () async {
      final plans = await motis(fixtureClient(seen)).plan(
        from: const TransitPlace.stopId(hamburgId),
        to: const TransitPlace.stopId(berlinId),
      );
      expect(plans, hasLength(2));
      final direct = plans.first;
      expect(direct.start, utc(13, 15));
      expect(direct.end, utc(15, 14));
      expect(direct.duration, const Duration(minutes: 119));
      expect(direct.transfers, 0);
      expect(direct.legs, [
        TransitLeg(
          mode: TransitMode.other,
          line: '',
          headsign: '',
          fromName: 'Hamburg Hbf',
          toName: 'Hamburg Hbf',
          scheduledDeparture: utc(13, 15),
          departure: null,
          scheduledArrival: utc(13, 17),
          arrival: null,
          track: null,
          cancelled: false,
          realtime: false,
        ),
        TransitLeg(
          mode: TransitMode.highSpeed,
          line: 'ICE 603',
          headsign: 'München Hbf',
          fromName: 'Hamburg Hbf',
          toName: 'Berlin Hbf',
          scheduledDeparture: utc(13, 12),
          departure: utc(13, 17),
          scheduledArrival: utc(15, 3),
          arrival: utc(15, 14),
          track: '7',
          cancelled: false,
          realtime: true,
        ),
      ]);
      final change = plans[1];
      expect(change.transfers, 1);
      expect(change.duration, const Duration(minutes: 173));
      final rb = change.legs.first;
      expect(rb.mode, TransitMode.regional);
      expect(rb.line, 'RB 31');
      expect(rb.realtime, isFalse);
      expect(rb.departure, isNull);
      expect(rb.arrival, isNull);
      expect(rb.scheduledDeparture, utc(13, 38));
      expect(rb.track, '12');
      expect(change.legs[1].arrival, utc(16, 31));
    });
  });

  group('departures', () {
    test('Verspätung, Ausfall, Gleis', () async {
      final board = await motis(fixtureClient(seen)).departures(hamburgId);
      expect(board, hasLength(3));
      final ice = board[0];
      expect(ice.line, 'ICE 1022');
      expect(ice.tripId, iceTripId);
      expect(ice.headsign, 'Berlin Ostbahnhof');
      expect(ice.scheduledTime, utc(12, 52));
      expect(ice.time, utc(13, 21));
      expect(ice.delay, const Duration(minutes: 29));
      expect(ice.realtime, isTrue);
      expect(ice.cancelled, isFalse);
      expect(ice.track, '7');
      expect(ice.scheduledTrack, isNull);
      final re = board[1];
      expect(re.cancelled, isTrue);
      expect(re.delay, Duration.zero);
      expect(re.track, '12');
      expect(re.scheduledTrack, '11');
      final s1 = board[2];
      expect(s1.realtime, isFalse);
      expect(s1.time, isNull);
      expect(s1.delay, isNull);
      expect(s1.track, isNull);
    });

    test('Anfrage mit Anzahl, Zeit und Verkehrsmitteln', () async {
      await motis(fixtureClient(seen)).departures(
        hamburgId,
        time: utc(14, 0),
        count: 4,
        modes: {TransitMode.longDistance, TransitMode.highSpeed},
      );
      final url = seen.single.url;
      expect(url.path, '/sub/api/v6/stoptimes');
      expect(url.queryParameters, {
        'stopId': hamburgId,
        'n': '4',
        'time': '2026-12-08T14:00:00Z',
        'mode': 'HIGHSPEED_RAIL,LONG_DISTANCE,NIGHT_RAIL',
        'withAlerts': 'false',
      });
    });

    test('ohne Filter kein mode-Parameter', () async {
      await motis(fixtureClient(seen)).departures(hamburgId);
      expect(seen.single.url.queryParameters.containsKey('mode'), isFalse);
    });

    test('unbekannte Haltestelle ergibt eine leere Liste', () async {
      expect(await motis(fixtureClient(seen)).departures('nix'), isEmpty);
    });

    test('Ankünfte: arriveBy=true und Richtung LATER in der URL', () async {
      await motis(fixtureClient(seen))
          .departures(hamburgId, time: utc(14, 0), count: 4, arrivals: true);
      final url = seen.single.url;
      expect(url.path, '/sub/api/v6/stoptimes');
      expect(url.queryParameters, {
        'stopId': hamburgId,
        'n': '4',
        'time': '2026-12-08T14:00:00Z',
        'arriveBy': 'true',
        'direction': 'LATER',
        'withAlerts': 'false',
      });
    });

    test('Abfahrten fragen ohne arriveBy', () async {
      await motis(fixtureClient(seen)).departures(hamburgId);
      final q = seen.single.url.queryParameters;
      expect(q.containsKey('arriveBy'), isFalse);
      expect(q.containsKey('direction'), isFalse);
    });

    test('Ankünfte: Zeiten und Gleis der Ankunft', () async {
      final board = await motis(fixtureClient(seen))
          .departures(hamburgId, arrivals: true);
      expect(board, hasLength(3));
      final ends = board[1];
      expect(ends.line, 'ICE 598');
      expect(ends.tripId, '20261208_06:16_de-DELFI_ICE598');
      expect(ends.headsign, 'Hamburg Hbf');
      expect(ends.scheduledTime, utc(13, 4));
      expect(ends.time, utc(13, 12));
      expect(ends.delay, const Duration(minutes: 8));
      expect(ends.track, '14');
      expect(ends.scheduledTrack, '13');
      // A train that goes on: arrival times, not departure times.
      final through = board[0];
      expect(through.tripId, iceTripId);
      expect(through.scheduledTime, utc(12, 46));
      expect(through.time, utc(13, 15));
      final re = board[2];
      expect(re.realtime, isFalse);
      expect(re.time, isNull);
      expect(re.scheduledTime, utc(13, 30));
    });

    test('Ankünfte und Abfahrten haben getrennte Cache-Einträge', () async {
      final s = motis(fixtureClient(seen));
      final dep = await s.departures(hamburgId);
      final arr = await s.departures(hamburgId, arrivals: true);
      expect(seen, hasLength(2));
      expect(dep.first.line, 'ICE 1022');
      expect(arr[1].line, 'ICE 598');
      expect(() => arr.add(arr.first), throwsUnsupportedError);
      await s.departures(hamburgId, arrivals: true);
      expect(seen, hasLength(2));
    });
  });

  group('trip', () {
    test('liefert alle Halte mit Soll und Ist', () async {
      final trip = await motis(fixtureClient(seen)).trip(iceTripId);
      expect(seen.single.url.path, '/sub/api/v6/trip');
      expect(seen.single.url.queryParameters['tripId'], iceTripId);
      expect(trip.line, 'ICE 1022');
      expect(trip.stops.map((s) => s.name), [
        'Hamburg Hbf',
        'Ludwigslust',
        'Berlin-Spandau',
        'Berlin Hbf',
        'Berlin Ostbahnhof',
      ]);
      expect(
        trip.stops[1],
        TransitTripStop(
          name: 'Ludwigslust',
          scheduledArrival: utc(13, 34),
          arrival: utc(13, 58),
          scheduledDeparture: utc(13, 36),
          departure: utc(14, 0),
          track: '1',
          cancelled: false,
        ),
      );
      expect(trip.stops.first.scheduledArrival, isNull);
      expect(trip.stops.first.scheduledDeparture, utc(12, 52));
      expect(trip.stops.first.departure, utc(13, 21));
      expect(trip.stops[2].cancelled, isTrue);
      expect(trip.stops.last.arrival, utc(15, 16));
      expect(trip.stops.last.scheduledArrival, utc(14, 59));
      expect(trip.stops.last.scheduledDeparture, isNull);
    });

    test('unbekannte Fahrt: Fahrt nicht gefunden', () async {
      await expectLater(
        motis(fixtureClient(seen)).trip(unknownTripId),
        port(PortErrorKind.notFound, 'Fahrt nicht gefunden'),
      );
    });
  });

  group('Dienst', () {
    test('jeder Aufruf trägt den User-Agent und nutzt die Basis-URL', () async {
      final s = motis(fixtureClient(seen));
      await s.findStops('Hamburg Hbf');
      await s.nearbyStops(53.55, 9.99);
      await s.plan(
        from: const TransitPlace.stopId(hamburgId),
        to: const TransitPlace.stopId(berlinId),
      );
      await s.departures(hamburgId);
      await s.trip(iceTripId);
      expect(seen, hasLength(5));
      for (final r in seen) {
        expect(r.headers['User-Agent'], testAgent);
        expect(r.url.scheme, 'https');
        expect(r.url.host, 'motis.example.org');
        expect(r.url.path, startsWith('/sub/api/'));
      }
    });

    test('Standard ist die öffentliche Transitous-Instanz', () async {
      final s = MotisTransitService(
        fixtureClient(seen),
        userAgent: transitUserAgent('1.2.3'),
      );
      await s.findStops('Hamburg Hbf');
      expect(seen.single.url.host, 'api.transitous.org');
      expect(seen.single.url.path, '/api/v1/geocode');
      expect(
        seen.single.headers['User-Agent'],
        'Wendelin/1.2.3 (+https://github.com/brokoskokoli/wendelin)',
      );
    });
  });

  group('Cache', () {
    late DateTime now;
    setUp(() => now = utc(13, 0));
    MotisTransitService cached() => motis(fixtureClient(seen), now: () => now);

    test(
      'Abfahrten: innerhalb von 30 s kein neuer Aufruf, danach wieder',
      () async {
        final s = cached();
        await s.departures(hamburgId);
        now = now.add(const Duration(seconds: 29));
        await s.departures(hamburgId);
        expect(seen, hasLength(1));
        now = now.add(const Duration(seconds: 1));
        await s.departures(hamburgId);
        expect(seen, hasLength(2));
      },
    );

    test('andere Parameter sind ein anderer Eintrag', () async {
      final s = cached();
      await s.departures(hamburgId);
      await s.departures(hamburgId, count: 3);
      await s.departures(hamburgId, modes: {TransitMode.bus});
      expect(seen, hasLength(3));
    });

    test('TTLs: Haltestellen 24 h, Verbindungen 60 s, Fahrt 30 s', () async {
      final s = cached();
      Future<void> all() async {
        await s.findStops('Hamburg Hbf');
        await s.plan(
          from: const TransitPlace.stopId(hamburgId),
          to: const TransitPlace.stopId(berlinId),
        );
        await s.trip(iceTripId);
      }

      int count(String p) => seen.where((r) => r.url.path.endsWith(p)).length;
      await all();
      now = now.add(const Duration(seconds: 30));
      await all();
      expect((count('geocode'), count('plan'), count('trip')), (1, 1, 2));
      now = now.add(const Duration(seconds: 30));
      await all();
      expect((count('geocode'), count('plan'), count('trip')), (1, 2, 3));
      now = now.add(const Duration(hours: 24));
      await all();
      expect((count('geocode'), count('plan'), count('trip')), (2, 3, 4));
    });

    test('Fehler werden nicht gecacht', () async {
      var fail = true;
      final client = MockClient((r) async {
        seen.add(r);
        return fail
            ? json('{"error":"x"}', status: 500)
            : json(fixture('stoptimes.json'));
      });
      final s = motis(client, now: () => now);
      await expectLater(s.departures(hamburgId), throwsA(isA<PortException>()));
      fail = false;
      expect(await s.departures(hamburgId), hasLength(3));
      expect(await s.departures(hamburgId), hasLength(3));
      expect(seen, hasLength(2));
    });
  });

  group('Fehler', () {
    // Search text and coordinates of the calls below must never show up.
    const secretText = 'Geheimweg';
    void noLeak(PortException e) {
      expect(e.message, isNot(contains(secretText)));
      expect(e.message, isNot(contains('53')));
      expect(e.message, isNot(contains('9.99')));
    }

    Future<void> expectFailure(
      http.Client client,
      PortErrorKind kind,
      String message,
    ) async {
      final s = motis(client);
      for (final call in <Future<Object?> Function()>[
        () => s.findStops(secretText),
        () => s.nearbyStops(53.5511, 9.9937),
        () => s.departures(hamburgId),
      ]) {
        try {
          await call();
          fail('keine PortException');
        } on PortException catch (e) {
          expect((e.kind, e.message), (kind, message));
          noLeak(e);
        }
      }
    }

    test('429: Fahrplandienst ausgelastet', () async {
      await expectFailure(
        MockClient((_) async => json('{"error":"slow down"}', status: 429)),
        PortErrorKind.unavailable,
        'Fahrplandienst ausgelastet, bitte später',
      );
    });

    test('500: Fahrplandienst nicht erreichbar', () async {
      await expectFailure(
        MockClient((_) async => json('{"error":"boom"}', status: 500)),
        PortErrorKind.unavailable,
        'Fahrplandienst nicht erreichbar',
      );
    });

    test('Verbindungsfehler: Fahrplandienst nicht erreichbar', () async {
      await expectFailure(
        MockClient((_) async => throw http.ClientException('kaputt')),
        PortErrorKind.unavailable,
        'Fahrplandienst nicht erreichbar',
      );
    });

    test('kaputtes JSON: Antwort unlesbar', () async {
      await expectFailure(
        MockClient((_) async => json('{"stopTimes": [')),
        PortErrorKind.failed,
        'Antwort des Fahrplandienstes unlesbar',
      );
    });

    test('falsche Struktur: Antwort unlesbar', () async {
      await expectFailure(
        MockClient((_) async => json('{"stopTimes": 5}')),
        PortErrorKind.failed,
        'Antwort des Fahrplandienstes unlesbar',
      );
      final s = motis(MockClient((_) async => json('[{"name": 5}]')));
      await expectLater(
        s.findStops('x'),
        port(PortErrorKind.failed, 'Antwort des Fahrplandienstes unlesbar'),
      );
      final p = motis(
        MockClient(
          (_) async => json('{"itineraries": [{"legs": [], "duration": 1}]}'),
        ),
      );
      await expectLater(
        p.plan(
          from: const TransitPlace.stopId('a'),
          to: const TransitPlace.stopId('b'),
        ),
        port(PortErrorKind.failed, 'Antwort des Fahrplandienstes unlesbar'),
      );
    });

    test('Zeitüberschreitung nach 8 s: Fahrplandienst nicht erreichbar', () {
      fakeAsync((async) {
        final never = MockClient((_) => Completer<http.Response>().future);
        final results = <Object?>[];
        unawaited(
          motis(never)
              .nearbyStops(53.5511, 9.9937)
              .then(results.add, onError: results.add),
        );
        async.elapse(const Duration(milliseconds: 7999));
        expect(results, isEmpty);
        async.elapse(const Duration(milliseconds: 1));
        final e = results.single;
        expect(
          e,
          isA<PortException>()
              .having((e) => e.kind, 'kind', PortErrorKind.unavailable)
              .having(
                (e) => e.message,
                'message',
                'Fahrplandienst nicht erreichbar',
              ),
        );
        noLeak(e! as PortException);
      });
    });

    test('Abbruch während der Anfrage', () async {
      final never = MockClient((_) => Completer<http.Response>().future);
      final token = CancelToken();
      final f = motis(never).plan(
        from: const TransitPlace.stopId(hamburgId),
        to: const TransitPlace.stopId(berlinId),
        cancel: token,
      );
      token.cancel();
      await expectLater(f, throwsA(isA<CancelledException>()));
    });

    test('Abbruch vorab: kein HTTP-Aufruf', () async {
      final token = CancelToken()..cancel();
      await expectLater(
        motis(fixtureClient(seen)).trip(iceTripId, cancel: token),
        throwsA(isA<CancelledException>()),
      );
      expect(seen, isEmpty);
    });
  });
}
