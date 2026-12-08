import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/fakes.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import '../helpers.dart';

/// Tue 2026-12-08 12:00 in Berlin (CET, UTC+1).
final now = DateTime.utc(2026, 12, 8, 11);

DateTime at(int h, int m) => DateTime.utc(2026, 12, 8, h, m);

const hamburg = TransitStop(
  id: 'hh',
  name: 'Hamburg Hbf',
  lat: 53.553,
  lon: 10.007,
);
const berlin = TransitStop(
  id: 'be',
  name: 'Berlin Hbf',
  lat: 52.525,
  lon: 13.369,
);

/// Exact position; rounded it is 53.55 / 10.01.
const exact = GeoFix(latitude: 53.5549, longitude: 10.0051);

/// Nearest to the rounded point, about 570 m from [exact].
const nearRounded = TransitStop(
  id: 'a',
  name: 'Steintorplatz',
  lat: 53.5505,
  lon: 10.0095,
);

/// Nearest to [exact] (about 60 m), about 600 m from the rounded point.
const nearExact = TransitStop(
  id: 'b',
  name: 'Lange Reihe',
  lat: 53.5545,
  lon: 10.0045,
);

TransitLeg ride(
  String line,
  String from,
  String to,
  DateTime dep,
  DateTime arr, {
  DateTime? realDep,
  DateTime? realArr,
  String? track,
  bool cancelled = false,
  TransitMode mode = TransitMode.highSpeed,
}) => TransitLeg(
  mode: mode,
  line: line,
  headsign: to,
  fromName: from,
  toName: to,
  scheduledDeparture: dep,
  departure: realDep,
  scheduledArrival: arr,
  arrival: realArr,
  track: track,
  cancelled: cancelled,
  realtime: realDep != null || realArr != null,
);

/// Three connections Hamburg → Berlin: direct and late, one change with a
/// walk, cancelled.
final itineraries = [
  TransitItinerary(
    start: at(11, 51),
    end: at(13, 40),
    duration: const Duration(minutes: 114),
    transfers: 0,
    legs: [
      ride(
        'ICE 603',
        'Hamburg Hbf',
        'Berlin Hbf',
        at(11, 46),
        at(13, 37),
        realDep: at(11, 51),
        realArr: at(13, 40),
        track: '7',
      ),
    ],
  ),
  TransitItinerary(
    start: at(12, 4),
    end: at(14, 20),
    duration: const Duration(minutes: 136),
    transfers: 1,
    legs: [
      ride(
        'RE 5',
        'Hamburg Hbf',
        'Ludwigslust',
        at(12, 4),
        at(13, 0),
        track: '5',
        mode: TransitMode.regional,
      ),
      TransitLeg(
        mode: TransitMode.other,
        line: '',
        headsign: '',
        fromName: 'Ludwigslust',
        toName: 'Ludwigslust',
        scheduledDeparture: at(13, 0),
        departure: null,
        scheduledArrival: at(13, 5),
        arrival: null,
        track: null,
        cancelled: false,
        realtime: false,
      ),
      ride('ICE 70', 'Ludwigslust', 'Berlin Hbf', at(13, 12), at(14, 20)),
    ],
  ),
  TransitItinerary(
    start: at(12, 30),
    end: at(14, 30),
    duration: const Duration(hours: 2),
    transfers: 0,
    legs: [
      ride(
        'IC 2073',
        'Hamburg Hbf',
        'Berlin Hbf',
        at(12, 30),
        at(14, 30),
        cancelled: true,
        mode: TransitMode.longDistance,
      ),
    ],
  ),
];

TransitDeparture dep(
  String line,
  String headsign,
  DateTime time, {
  DateTime? real,
  String? track,
  String? scheduledTrack,
  bool cancelled = false,
  String tripId = 'x',
}) => TransitDeparture(
  tripId: tripId,
  line: line,
  headsign: headsign,
  scheduledTime: time,
  time: real,
  track: track,
  scheduledTrack: scheduledTrack,
  cancelled: cancelled,
  realtime: real != null,
);

/// Board of Hamburg Hbf around [now].
final board = [
  dep('ICE 598', 'Berlin Hbf', at(10, 30), real: at(10, 35), tripId: 't598'),
  dep(
    'ICE 603',
    'Berlin Hbf',
    at(11, 46),
    real: at(11, 51),
    track: '8',
    scheduledTrack: '7',
  ),
  dep('S1', 'Wedel', at(11, 50), track: '1', cancelled: true),
  dep('S 1', 'Poppenbüttel', at(12, 0), real: at(12, 4), track: '2'),
  dep('ICE 5980', 'München Hbf', at(12, 10), tripId: 't5980'),
  dep('S11', 'Blankenese', at(12, 15)),
];

TransitTripStop stopOf(
  String name, {
  DateTime? arr,
  DateTime? realArr,
  DateTime? dep,
  DateTime? realDep,
  bool cancelled = false,
}) => TransitTripStop(
  name: name,
  scheduledArrival: arr,
  arrival: realArr,
  scheduledDeparture: dep,
  departure: realDep,
  track: null,
  cancelled: cancelled,
);

/// ICE 598 Hamburg → Berlin, at [now] between Ludwigslust and Wittenberge,
/// Büchen skipped.
final ice598 = TransitTrip(
  line: 'ICE 598',
  stops: [
    stopOf('Hamburg Hbf', dep: at(10, 30), realDep: at(10, 35)),
    stopOf('Büchen', arr: at(10, 50), dep: at(10, 52), cancelled: true),
    stopOf(
      'Ludwigslust',
      arr: at(10, 50),
      realArr: at(10, 56),
      dep: at(10, 52),
      realDep: at(10, 58),
    ),
    stopOf(
      'Wittenberge',
      arr: at(11, 20),
      realArr: at(11, 27),
      dep: at(11, 22),
      realDep: at(11, 29),
    ),
    stopOf(
      'Berlin-Spandau',
      arr: at(12, 0),
      realArr: at(12, 5),
      dep: at(12, 2),
      realDep: at(12, 7),
    ),
    stopOf('Berlin Hbf', arr: at(12, 12), realArr: at(12, 18)),
  ],
);

FakeTransitService fakeService() => FakeTransitService(
  stops: [hamburg, berlin, nearRounded, nearExact],
  itineraries: itineraries,
  boards: {'hh': board},
  trips: {'t598': ice598},
);

ToolContext ctxNow({CancelToken? cancel}) => ctxAt(now, cancel: cancel);

Tool toolOf(TransitIntegration i, String name) =>
    i.tools.singleWhere((t) => t.name == name);
