import 'package:test/test.dart';
import 'package:wendelin_integrations/testing.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 8, 13);
  const hbf = TransitStop(
    id: 'hbf',
    name: 'Hamburg Hbf',
    lat: 53.553,
    lon: 10.007,
  );
  const dammtor = TransitStop(
    id: 'dammtor',
    name: 'Hamburg Dammtor',
    lat: 53.561,
    lon: 9.990,
  );
  final leg = TransitLeg(
    mode: TransitMode.highSpeed,
    line: 'ICE 603',
    headsign: 'München Hbf',
    fromName: 'Hamburg Hbf',
    toName: 'Berlin Hbf',
    scheduledDeparture: t0,
    departure: null,
    scheduledArrival: t0.add(const Duration(hours: 2)),
    arrival: null,
    track: '7',
    cancelled: false,
    realtime: false,
  );
  final departure = TransitDeparture(
    tripId: 'ice',
    line: 'ICE 603',
    headsign: 'München Hbf',
    scheduledTime: t0,
    time: t0.add(const Duration(minutes: 5)),
    track: '7',
    scheduledTrack: null,
    cancelled: false,
    realtime: true,
  );
  final trip = TransitTrip(
    line: 'ICE 603',
    stops: [
      TransitTripStop(
        name: 'Hamburg Hbf',
        scheduledArrival: null,
        arrival: null,
        scheduledDeparture: t0,
        departure: null,
        track: '7',
        cancelled: false,
      ),
      TransitTripStop(
        name: 'Berlin Hbf',
        scheduledArrival: t0.add(const Duration(hours: 2)),
        arrival: null,
        scheduledDeparture: null,
        departure: null,
        track: null,
        cancelled: false,
      ),
    ],
  );
  FakeTransitService make() => FakeTransitService(
    stops: [hbf, dammtor],
    itineraries: [
      TransitItinerary(
        start: t0,
        end: t0.add(const Duration(hours: 2)),
        duration: const Duration(hours: 2),
        transfers: 0,
        legs: [leg],
      ),
    ],
    boards: {
      'hbf': [departure],
    },
    arrivalBoards: {
      'hbf': [departure],
    },
    trips: {'ice': trip},
  );

  transitServiceContract(
    'FakeTransitService',
    make,
    query: 'Hamburg',
    unknownQuery: 'Gibtsnichtdorf',
    lat: 53.55,
    lon: 9.99,
    from: TransitPlace.stop(hbf),
    to: const TransitPlace.stopId('berlin'),
    stopId: 'hbf',
    unknownTripId: 'nix',
  );

  test('zählt Aufrufe und wirft eingespeiste Fehler', () async {
    final fake = make()..failNext('departures');
    await expectLater(fake.departures('hbf'), throwsA(isA<PortException>()));
    expect(await fake.departures('hbf'), [departure]);
    expect(fake.calls('departures'), 2);
    fake.error = const PortException(PortErrorKind.unavailable, 'weg');
    await expectLater(fake.findStops('x'), throwsA(isA<PortException>()));
  });

  test('Ankünfte aus arrivalBoards, Aufruf mit arrivals', () async {
    final fake = FakeTransitService(
      boards: {
        'a': [departure],
      },
    );
    expect(await fake.departures('a', arrivals: true), isEmpty);
    expect(fake.departureCalls.single.arrivals, isTrue);
    fake.arrivalBoards['a'] = [departure];
    expect(await fake.departures('a', arrivals: true), [departure]);
    expect(await fake.departures('a'), [departure]);
    expect(fake.departureCalls.last.arrivals, isFalse);
  });

  test('Modelle vergleichen nach Wert', () {
    expect(TransitPlace.stop(hbf), TransitPlace.stop(hbf));
    expect(TransitTrip(line: trip.line, stops: [...trip.stops]), trip);
    expect(departure.delay, const Duration(minutes: 5));
  });
}
