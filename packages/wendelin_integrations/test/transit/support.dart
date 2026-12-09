import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

String fixture(String name) =>
    File('test/fixtures/transit/$name').readAsStringSync();

const hamburgId = 'de-DELFI_de:02000:10950';
const berlinId = 'de-DELFI_de:11000:900003201';
const iceTripId = '20261208_12:46_de-DELFI_ICE1022';
const unknownQuery = 'Gibtsnichtdorf';
const unknownTripId = 'unbekannt';

/// Instance used by the tests (not the public default).
final testBase = Uri.parse('https://motis.example.org/sub/');

const testAgent = 'Wendelin/9.9.9 (+https://github.com/brokoskokoli/wendelin)';

http.Response json(String body, {int status = 200}) => http.Response.bytes(
  utf8.encode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// Answers like a MOTIS server from the fixtures: unknown search text and
/// unknown trips as the server does (empty list, 404), everything recorded
/// in [seen].
MockClient fixtureClient(List<http.Request> seen) => MockClient((r) async {
  seen.add(r);
  final q = r.url.queryParameters;
  final path = r.url.path.replaceFirst('/sub', '');
  return switch (path) {
    '/api/v1/geocode' =>
      q['text'] == unknownQuery ? json('[]') : json(fixture('geocode.json')),
    '/api/v1/map/stops' => json(fixture('map_stops.json')),
    '/api/v6/plan' => json(fixture('plan.json')),
    '/api/v6/stoptimes' =>
      q['stopId'] != hamburgId
          ? json('{"error":"stop not found"}', status: 404)
          : q['arriveBy'] == 'true'
          ? json(fixture('stoptimes_arrivals.json'))
          : json(fixture('stoptimes.json')),
    '/api/v6/trip' =>
      q['tripId'] == iceTripId
          ? json(fixture('trip.json'))
          : json('{"error":"trip not found"}', status: 404),
    _ => json('{"error":"not found"}', status: 404),
  };
});

/// Adapter on [client] with the test instance and a settable clock.
MotisTransitService motis(
  http.Client client, {
  DateTime Function()? now,
  Duration timeout = const Duration(seconds: 8),
}) => MotisTransitService(
  client,
  baseUrl: testBase,
  userAgent: testAgent,
  requestTimeout: timeout,
  now: now ?? () => DateTime.utc(2026, 12, 8, 13),
);
