import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import 'support.dart';

/// Answers from the cache are shared between callers: changing a returned
/// list must fail and must not affect the next caller.
void main() {
  final seen = <http.Request>[];
  late MotisTransitService service;
  setUp(() {
    seen.clear();
    service = motis(fixtureClient(seen));
  });

  final throwsUnsupported = throwsA(isA<UnsupportedError>());

  test('findStops liefert eine unveränderliche Liste', () async {
    final first = await service.findStops('Hamburg Hbf');
    expect(first, isNotEmpty);
    final copy = [...first];
    expect(() => first.add(first.first), throwsUnsupported);
    expect(
      () => first.sort((a, b) => b.name.compareTo(a.name)),
      throwsUnsupported,
    );
    expect(first.clear, throwsUnsupported);

    final second = await service.findStops('Hamburg Hbf');
    expect(seen, hasLength(1), reason: 'zweiter Aufruf aus dem Cache');
    expect(second, copy);
  });

  test('departures liefert eine unveränderliche Liste', () async {
    final first = await service.departures(hamburgId);
    expect(first, isNotEmpty);
    final copy = [...first];
    expect(() => first.removeAt(0), throwsUnsupported);
    expect(() => first[0] = first.last, throwsUnsupported);

    final second = await service.departures(hamburgId);
    expect(seen, hasLength(1), reason: 'zweiter Aufruf aus dem Cache');
    expect(second, copy);
  });

  test('plan liefert unveränderliche Verbindungen und Abschnitte', () async {
    Future<List<TransitItinerary>> plan() => service.plan(
      from: const TransitPlace.stopId(hamburgId),
      to: const TransitPlace.stopId(berlinId),
    );
    final first = await plan();
    expect(first, isNotEmpty);
    final copy = [...first];
    final legs = [...first.first.legs];
    expect(legs, isNotEmpty);
    expect(first.removeLast, throwsUnsupported);
    expect(() => first.first.legs.add(legs.first), throwsUnsupported);
    expect(first.first.legs.clear, throwsUnsupported);

    final second = await plan();
    expect(seen, hasLength(1), reason: 'zweiter Aufruf aus dem Cache');
    expect(second, copy);
    expect(second.first.legs, legs);
  });

  test('nearbyStops sortiert eine Kopie, der Cache bleibt nutzbar', () async {
    final first = await service.nearbyStops(53.55, 9.99);
    final second = await service.nearbyStops(53.55, 9.99);
    expect(seen, hasLength(1), reason: 'zweiter Aufruf aus dem Cache');
    expect(second, first);
  });
}
