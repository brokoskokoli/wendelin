import 'package:test/test.dart';
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/fakes.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import 'tool_data.dart';

void main() {
  late FakeTransitService service;

  setUp(() => service = fakeService());

  TransitIntegration make({TransitStop? home, TransitLocationPort? location}) =>
      TransitIntegration(service: service, home: home, location: location);

  group('transit__departures', () {
    Future<ToolOutcome> board(
      TransitIntegration i,
      Map<String, Object?> args, {
      ToolContext? ctx,
    }) => toolOf(i, 'transit__departures').execute(args, ctx ?? ctxNow());

    test(
      'Tafel: Zeit, Linie, Richtung, Gleiswechsel, Ausfall, Verspätung',
      () async {
        final o = await board(make(), {'station': 'Hamburg Hbf'});
        expect(o.isError, isFalse, reason: o.text);
        expect(service.departureCalls.single.stopId, 'hh');
        expect(service.departureCalls.single.count, 8);
        expect(service.departureCalls.single.modes, isNull);
        expect(
          o.text,
          contains('<transit_data kind="departures" stop="Hamburg Hbf">'),
        );
        expect(
          o.text,
          contains('12:46 +5 min ICE 603 nach Berlin Hbf, Gl. 8 statt 7\n'),
        );
        expect(o.text, contains('12:50 S1 nach Wedel, Gl. 1, fällt aus\n'));
        expect(o.text, contains('13:00 +4 min S 1 nach Poppenbüttel, Gl. 2\n'));
        expect(o.summary, 'Abfahrten: Hamburg Hbf');
      },
    );

    test('line filtert (S1 = S 1, nicht S11), count gilt danach', () async {
      final o = await board(make(), {
        'station': 'Hamburg',
        'line': 's1',
        'count': 1,
      });
      expect(
        service.departureCalls.single.count,
        TransitDeparturesTool.filterPool,
      );
      expect(o.text, contains('Abfahrten der Linie s1 an Hamburg Hbf'));
      expect(o.text, contains('S1 nach Wedel, Gl. 1, fällt aus'));
      expect(o.text, isNot(contains('Poppenbüttel')));
      expect(o.text, isNot(contains('ICE')));
      expect(o.text, isNot(contains('S11')));
      final all = await board(make(), {'station': 'Hamburg', 'line': 'S1'});
      expect(all.text, contains('Poppenbüttel'));
      expect(all.text, isNot(contains('Blankenese')));
    });

    test('leere Tafel: „Keine Abfahrten …“', () async {
      var o = await board(make(), {'station': 'Berlin'});
      expect(o.isError, isFalse);
      expect(o.text, contains('Keine Abfahrten an Berlin Hbf gefunden.'));
      o = await board(make(), {'station': 'Hamburg', 'line': 'U3'});
      expect(
        o.text,
        contains('Keine Abfahrten der Linie U3 an Hamburg Hbf gefunden.'),
      );
    });

    test('long_distance_only und time gehen an den Dienst', () async {
      await board(make(), {
        'station': 'Hamburg',
        'long_distance_only': true,
        'time': '18:05',
      });
      final call = service.departureCalls.single;
      expect(call.modes, {TransitMode.highSpeed, TransitMode.longDistance});
      expect(call.time, DateTime.utc(2026, 12, 8, 17, 5));
    });

    test('ohne station: Heimathaltestelle vor der Position', () async {
      final location = FakeTransitLocation(exact);
      await board(make(home: hamburg, location: location), {});
      expect(service.departureCalls.single.stopId, 'hh');
      expect(location.levels, isEmpty);
      expect(service.calls('nearbyStops'), 0);
    });

    test(
      'ohne station und Heimat: nächste Haltestelle, sonst Fehler',
      () async {
        await board(make(location: FakeTransitLocation(exact)), {});
        expect(service.departureCalls.single.stopId, nearExact.id);
        final o = await board(make(location: FakeTransitLocation()), {});
        expect(o.isError, isTrue);
        expect(o.text, contains('Heimathaltestelle'));
      },
    );

    test('Fehler, Abbruch und ungültige Argumente', () async {
      service.error = const PortException(
        PortErrorKind.unavailable,
        'Fahrplandienst antwortet nicht',
      );
      var o = await board(make(), {'station': 'Hamburg'});
      expect(o.isError, isTrue);
      expect(o.text, 'Fahrplandienst antwortet nicht');
      service.error = const CancelledException();
      o = await board(make(), {'station': 'Hamburg'});
      expect(o.text, ToolOutcome.cancelledText);
      service.error = null;
      for (final args in <Map<String, Object?>>[
        {'count': 16},
        {'line': 5},
        {'long_distance_only': 'ja'},
        {'time': '2026-13-01'},
      ]) {
        o = await board(make(home: hamburg), args);
        expect(o.text, startsWith('Ungültige Argumente'), reason: '$args');
      }
    });
  });

  group('transit__train_status', () {
    Future<ToolOutcome> status(
      TransitIntegration i,
      Map<String, Object?> args, {
      ToolContext? ctx,
    }) => toolOf(i, 'transit__train_status').execute(args, ctx ?? ctxNow());

    test('findet ICE598, ice 598 und 598 (nicht ICE 5980)', () async {
      for (final train in ['ICE598', 'ice 598', '598', 'ICE 598']) {
        final o = await status(make(), {
          'train': train,
          'station': 'Hamburg Hbf',
        });
        expect(o.isError, isFalse, reason: '$train: ${o.text}');
        expect(o.text, contains('train="ICE 598"'), reason: train);
        expect(o.text, isNot(contains('5980')), reason: train);
      }
      expect(service.calls('trip'), 4);
    });

    test('Tafel ab jetzt minus 2 h, Treffer nur bis plus 4 h', () async {
      service.boards['hh'] = [
        dep('ICE 598', 'Berlin Hbf', at(15, 30), tripId: 'spät'),
        ...board,
      ];
      await status(make(), {'train': 'ICE 598', 'station': 'Hamburg'});
      // Abfahrten und Ankünfte, je dieselben Teilabfragen.
      for (final arrivals in [false, true]) {
        expect(
          service.departureCalls
              .where((c) => c.arrivals == arrivals)
              .map((c) => c.time),
          [at(9, 0), at(10, 30), at(12, 0), at(13, 30)],
        );
      }
      for (final call in service.departureCalls) {
        expect(call.stopId, 'hh');
        expect(call.count, TransitTrainStatusTool.boardSize);
      }
      expect(service.methodCalls.last, 'trip');
      expect(service.tripCalls.single, 't598');
      service.boards['hh'] = [
        dep('ICE 598', 'Berlin Hbf', at(15, 30), tripId: 't598'),
      ];
      final o = await status(make(), {
        'train': 'ICE 598',
        'station': 'Hamburg',
      });
      expect(o.isError, isTrue, reason: o.text);
    });

    test(
      'volle Tafel an einem großen Knoten: Zug in 30 min gefunden',
      () async {
        // 300 dichte Abfahrten von jetzt minus 2 h bis jetzt füllen eine
        // einzelne Tafel; der Zug fährt erst danach.
        service.boards['hh'] = [
          for (var i = 0; i < TransitTrainStatusTool.boardSize; i++)
            dep('S 3', 'Stade', at(9, 0).add(Duration(seconds: 24 * i))),
          dep('ICE 598', 'Berlin Hbf', at(11, 30), tripId: 't598'),
        ];
        final o = await status(make(), {
          'train': 'ICE 598',
          'station': 'Hamburg Hbf',
        });
        expect(o.isError, isFalse, reason: o.text);
        expect(o.text, contains('train="ICE 598"'));
        expect(service.tripCalls.single, 't598');
      },
    );

    test(
      'Verspätung, letzter und nächster Halt, Endhalt, Restfahrzeit, Ausfall',
      () async {
        final o = await status(make(), {
          'train': 'ICE 598',
          'station': 'Hamburg Hbf',
        });
        expect(o.text, contains('kind="train_status"'));
        expect(
          o.text,
          contains('ICE 598 nach Berlin Hbf: an Hamburg Hbf ab 11:30 +5 min\n'),
        );
        expect(o.text, contains('Verspätung aktuell: +7 min\n'));
        expect(
          o.text,
          contains('Letzter Halt: Ludwigslust (ab 11:52 +6 min)\n'),
        );
        expect(
          o.text,
          contains('Nächster Halt: Wittenberge (an 12:20 +7 min)\n'),
        );
        expect(
          o.text,
          contains(
            'Endhalt: Berlin Hbf an 13:12 +6 min, noch 1 h 18 min bis '
            'Berlin Hbf\n',
          ),
        );
        expect(o.text, contains('Ausfall an: Büchen\n'));
        expect(o.summary, 'Zug: ICE 598');
      },
    );

    test('destination: Ankunft und Restfahrzeit am Ziel', () async {
      final o = await status(make(), {
        'train': '598',
        'station': 'Hamburg',
        'destination': 'Spandau',
      });
      expect(
        o.text,
        contains(
          'Ziel: Berlin-Spandau an 13:00 +5 min, noch 1 h 5 min bis '
          'Berlin-Spandau',
        ),
      );
      final off = await status(make(), {
        'train': '598',
        'station': 'Hamburg',
        'destination': 'Köln',
      });
      expect(off.text, contains('Ziel Köln liegt nicht auf dem Laufweg.'));
    });

    test('Zug endet am Bezugshalt: nur in den Ankünften gefunden', () async {
      service.arrivalBoards['be'] = [
        dep('S 5', 'Berlin Hbf', at(11, 40), tripId: 's5'),
        dep(
          'ICE 598',
          'Berlin Hbf',
          at(12, 12),
          real: at(12, 18),
          track: '14',
          scheduledTrack: '13',
          tripId: 't598',
        ),
      ];
      final o = await status(make(), {
        'train': 'ICE 598',
        'station': 'Berlin Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(
        o.text,
        contains(
          'ICE 598: endet in Berlin Hbf, Ankunft 13:12 +6 min (erwartet '
          '13:18), Gl. 14 statt 13\n',
        ),
      );
      expect(o.text, isNot(contains(' ab 13:12')));
      // Fahrtverlauf und Restfahrzeit wie bei einer Abfahrt.
      expect(o.text, contains('Nächster Halt: Wittenberge'));
      expect(o.text, contains('Endhalt: Berlin Hbf an 13:12 +6 min'));
      expect(service.tripCalls, ['t598']);
      expect(
        service.departureCalls.where((c) => c.arrivals).map((c) => c.stopId),
        everyElement('be'),
      );
    });

    test('durchfahrender Zug erscheint nur einmal, als Abfahrt', () async {
      // Die Ankunft liegt näher an jetzt als die Abfahrt; derselbe Zug
      // (gleiche tripId) zählt trotzdem nur als Abfahrt.
      service.boards['hh'] = [
        dep('ICE 598', 'Berlin Hbf', at(11, 10), tripId: 't598'),
      ];
      service.arrivalBoards['hh'] = [
        dep('ICE 598', 'Berlin Hbf', at(11, 0), tripId: 't598'),
      ];
      final o = await status(make(), {
        'train': 'ICE 598',
        'station': 'Hamburg Hbf',
      });
      expect(o.isError, isFalse, reason: o.text);
      expect(
        o.text,
        contains('ICE 598 nach Berlin Hbf: an Hamburg Hbf ab 12:10'),
      );
      expect(o.text, isNot(contains('endet in')));
      expect(service.tripCalls, ['t598']);
    });

    test(
      'Ankunft knapp vor dem Fensterende, Abfahrt danach: kein Endhalt',
      () async {
        service.boards['hh'] = [
          dep('ICE 598', 'Berlin Hbf', at(15, 2), tripId: 't598'),
        ];
        service.arrivalBoards['hh'] = [
          dep('ICE 598', 'Berlin Hbf', at(14, 58), tripId: 't598'),
        ];
        final o = await status(make(), {
          'train': 'ICE 598',
          'station': 'Hamburg Hbf',
        });
        expect(o.isError, isTrue, reason: o.text);
        expect(service.calls('trip'), 0);
      },
    );

    test('kein Treffer: Meldung mit Hinweis „Bahnhof nennen“', () async {
      final o = await status(make(), {
        'train': 'IC 2000',
        'station': 'Hamburg',
      });
      expect(o.isError, isTrue);
      expect(o.text, contains('IC 2000'));
      expect(o.text, contains('Bahnhof nennen'));
      expect(o.text, isNot(contains('Hamburg')));
      expect(service.calls('trip'), 0);
      final masked = await status(make(), {
        'train': 'IC <b>"1"',
        'station': 'Hamburg',
      });
      expect(masked.isError, isTrue);
      expect(masked.text, contains('IC &lt;b&gt;&quot;1&quot;'));
    });

    test(
      'Bezugshalt: Heimat, dann Position, sonst „Nenne einen Bahnhof“',
      () async {
        final location = FakeTransitLocation(exact);
        await status(make(home: hamburg, location: location), {'train': '598'});
        expect(service.departureCalls.last.stopId, 'hh');
        expect(location.levels, isEmpty);
        await status(make(location: location), {'train': '598'});
        expect(service.departureCalls.last.stopId, nearExact.id);
        expect(service.nearbyCalls.single, (53.55, 10.01));
        final o = await status(make(location: FakeTransitLocation()), {
          'train': '598',
        });
        expect(o.isError, isTrue);
        expect(o.text, 'Nenne einen Bahnhof, an dem der Zug hält');
      },
    );

    test('Fehler des Fahrtverlaufs, Abbruch, ungültige Argumente', () async {
      service.boards['hh'] = [
        dep('ICE 598', 'Berlin Hbf', at(10, 30), tripId: 'weg'),
      ];
      var o = await status(make(), {'train': '598', 'station': 'Hamburg'});
      expect(o.isError, isTrue);
      expect(o.text, 'Fahrt nicht gefunden');
      final cancel = CancelToken()..cancel();
      o = await status(make(), {
        'train': '598',
        'station': 'Hamburg',
      }, ctx: ctxNow(cancel: cancel));
      expect(o.text, ToolOutcome.cancelledText);
      for (final args in <Map<String, Object?>>[
        {},
        {'train': ' '},
        {'train': 598},
        {'train': '598', 'destination': 1},
      ]) {
        o = await status(make(home: hamburg), args);
        expect(o.text, startsWith('Ungültige Argumente'), reason: '$args');
      }
    });

    test('noch nicht abgefahren, ohne Echtzeit, Zugname maskiert', () async {
      service.boards['hh'] = [
        dep('ICE <598>', '"Nord"', at(12, 0), tripId: 'n'),
      ];
      service.trips['n'] = TransitTrip(
        line: 'ICE <598>',
        stops: [
          stopOf('Hamburg Hbf', dep: at(12, 0)),
          stopOf('Kiel Hbf', arr: at(13, 15)),
        ],
      );
      final o = await status(make(), {'train': '598', 'station': 'Hamburg'});
      expect(o.isError, isFalse, reason: o.text);
      expect(o.text, contains('train="ICE &lt;598&gt;"'));
      expect(o.text, contains('ICE &lt;598&gt; nach &quot;Nord&quot;'));
      expect(o.text, contains('Verspätung aktuell: keine Echtzeitdaten'));
      expect(o.text, contains('Noch nicht abgefahren.'));
      expect(o.text, contains('Nächster Halt: Hamburg Hbf (ab 13:00)'));
      expect(o.text, contains('noch 2 h 15 min bis Kiel Hbf'));
    });
  });

  test('lineMatches', () {
    expect(lineMatches('ICE 598', 'ICE598'), isTrue);
    expect(lineMatches('ICE 598', 'ice 598'), isTrue);
    expect(lineMatches('ICE 598', '598'), isTrue);
    expect(lineMatches('ICE 5980', '598'), isFalse);
    expect(lineMatches('ICE 598', 'IC 598'), isFalse);
    expect(lineMatches('ICE 598', ''), isFalse);
  });
}
