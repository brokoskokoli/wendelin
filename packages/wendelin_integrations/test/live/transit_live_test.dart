@Tags(['live'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

// Live-Test gegen Transitous ohne Schlüssel, je Endpunkt eine Anfrage. Start:
//   dart test -t live --run-skipped test/live/transit_live_test.dart

void main() {
  final client = http.Client();
  tearDownAll(client.close);
  final service = MotisTransitService(
    client,
    userAgent: transitUserAgent('live-test'),
  );

  late TransitStop hamburg;

  setUpAll(() async {
    hamburg = (await service.findStops('Hamburg Hbf', limit: 1)).single;
  });

  test('findStops Hamburg Hbf', () {
    expect(hamburg.name, contains('Hamburg'));
    expect(hamburg.lat, closeTo(53.55, 0.05));
  });

  test('departures Hamburg Hbf', () async {
    final board = await service.departures(hamburg.id, count: 5);
    expect(board, isNotEmpty);
    expect(board.first.line, isNotEmpty);
  });

  test('plan Hamburg Hbf → Berlin Hbf', () async {
    final berlin = (await service.findStops('Berlin Hbf', limit: 1)).single;
    final plans = await service.plan(
      from: TransitPlace.stop(hamburg),
      to: TransitPlace.stop(berlin),
      count: 2,
    );
    expect(plans, isNotEmpty);
    expect(plans.first.legs, isNotEmpty);
  });
}
