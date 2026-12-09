import 'package:test/test.dart';
import 'package:wendelin_core/wendelin_core.dart';

import '../src/common/port_exception.dart';
import '../src/transit/transit_location_port.dart' show distanceMeters;
import '../src/transit/transit_models.dart';
import '../src/transit/transit_service.dart';

/// Contract every [TransitService] must pass.
///
/// [create] returns a service (recorded answers or fake) that knows stops
/// matching [query] but none matching [unknownQuery], stops around
/// [lat]/[lon], connections from [from] to [to], departures and arrivals
/// at [stopId] whose first trip it can show, and no trip [unknownTripId].
void transitServiceContract(
  String name,
  TransitService Function() create, {
  required String query,
  required String unknownQuery,
  required double lat,
  required double lon,
  required TransitPlace from,
  required TransitPlace to,
  required String stopId,
  required String unknownTripId,
}) {
  group('transitServiceContract($name)', () {
    _stopTests(create, query, unknownQuery, lat, lon);
    _timetableTests(create, from, to, stopId, unknownTripId);
    test('Abbruch vorab ergibt CancelledException', () async {
      final token = CancelToken()..cancel();
      await expectLater(
        create().findStops(query, cancel: token),
        throwsA(isA<CancelledException>()),
      );
      await expectLater(
        create().departures(stopId, cancel: token),
        throwsA(isA<CancelledException>()),
      );
      await expectLater(
        create().departures(stopId, arrivals: true, cancel: token),
        throwsA(isA<CancelledException>()),
      );
    });
  });
}

void _stopTests(
  TransitService Function() create,
  String query,
  String unknownQuery,
  double lat,
  double lon,
) {
  test('findStops: Treffer mit ID, Name und Koordinaten', () async {
    final stops = await create().findStops(query);
    expect(stops, isNotEmpty);
    for (final s in stops) {
      expect(s.id, isNotEmpty);
      expect(s.name, isNotEmpty);
      expect(s.lat, inInclusiveRange(-90, 90));
      expect(s.lon, inInclusiveRange(-180, 180));
    }
  });

  test('findStops: kein Treffer ergibt eine leere Liste', () async {
    expect(await create().findStops(unknownQuery), isEmpty);
  });

  test('nearbyStops: nächste zuerst', () async {
    final stops = await create().nearbyStops(lat, lon);
    expect(stops, isNotEmpty);
    double d(TransitStop s) => distanceMeters(lat, lon, s.lat, s.lon);
    for (var i = 1; i < stops.length; i++) {
      expect(d(stops[i]), greaterThanOrEqualTo(d(stops[i - 1]) * 0.999));
    }
  });

  test('nearbyStops: alle im Umkreis, auch über limit hinaus', () async {
    final all = await create().nearbyStops(lat, lon, limit: 1000);
    final few = await create().nearbyStops(lat, lon, limit: 1);
    double d(TransitStop s) => distanceMeters(lat, lon, s.lat, s.lon);
    final inRadius = all.where(
      (s) => d(s) <= TransitService.nearbyRadiusMeters,
    );
    expect(few, containsAll(inRadius));
    expect(few.length, inRadius.isEmpty ? 1 : inRadius.length);
  });
}

void _timetableTests(
  TransitService Function() create,
  TransitPlace from,
  TransitPlace to,
  String stopId,
  String unknownTripId,
) {
  test('plan: Verbindungen mit Legs in UTC', () async {
    final plans = await create().plan(from: from, to: to);
    expect(plans, isNotEmpty);
    for (final p in plans) {
      expect(p.start.isUtc && p.end.isUtc, isTrue);
      expect(p.end.isBefore(p.start), isFalse);
      expect(p.transfers, greaterThanOrEqualTo(0));
      expect(p.legs, isNotEmpty);
      for (final l in p.legs) {
        expect(l.scheduledDeparture.isUtc, isTrue);
        if (!l.realtime) expect(l.departure, isNull);
      }
    }
  });

  test('departures und trip: Tafel, dann Fahrtverlauf', () async {
    final service = create();
    final board = await service.departures(stopId);
    expect(board, isNotEmpty);
    for (final d in board) {
      expect(d.tripId, isNotEmpty);
      expect(d.scheduledTime.isUtc, isTrue);
      if (!d.realtime) expect(d.time, isNull);
    }
    final trip = await service.trip(board.first.tripId);
    expect(trip.line, isNotEmpty);
    expect(trip.stops.length, greaterThanOrEqualTo(2));
  });

  test('departures(arrivals: true): Ankünfte, dann Fahrtverlauf', () async {
    final service = create();
    final board = await service.departures(stopId, arrivals: true);
    expect(board, isNotEmpty);
    for (final d in board) {
      expect(d.tripId, isNotEmpty);
      expect(d.scheduledTime.isUtc, isTrue);
      if (!d.realtime) expect(d.time, isNull);
    }
    final trip = await service.trip(board.first.tripId);
    expect(trip.stops.length, greaterThanOrEqualTo(2));
  });

  test('trip: unbekannte Fahrt ergibt notFound', () async {
    await expectLater(
      create().trip(unknownTripId),
      throwsA(
        isA<PortException>().having(
          (e) => e.kind,
          'kind',
          PortErrorKind.notFound,
        ),
      ),
    );
  });
}
