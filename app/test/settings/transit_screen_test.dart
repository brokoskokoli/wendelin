import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wendelin/di/app_settings.dart';
import 'package:wendelin/di/providers.dart';
import 'package:wendelin/di/startup.dart';
import 'package:wendelin/di/transit.dart';
import 'package:wendelin/di/transit_config.dart';
import 'package:wendelin/ui/design/design.dart';
import 'package:wendelin/ui/routes.dart';
import 'package:wendelin/ui/settings/integration_routes.dart';
import 'package:wendelin/ui/settings/settings_page.dart';
import 'package:wendelin/ui/settings/settings_routes.dart';
import 'package:wendelin/ui/settings/transit_screen.dart';
import 'package:wendelin/ui/voice/microphone_access.dart';
import 'package:wendelin_integrations/fakes.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import '../support/test_env.dart';
import 'integrations_screen_test.dart' show settle;
import 'lists_and_web_test.dart' show pumpPage;

const _hbf = TransitStop(
  id: 'de:01002:49320',
  name: 'Kiel Hbf',
  lat: 54.3149,
  lon: 10.1318,
);
const _dreieck = TransitStop(
  id: 'de:01002:49401',
  name: 'Kiel Dreiecksplatz',
  lat: 54.3302,
  lon: 10.1339,
);

void main() {
  Finder key(String k) => find.byKey(ValueKey(k));

  test('Route und Einrichtungsseite', () {
    expect(setupPageFor('transit'), AppRoutes.transit);
    expect(integrationRoutes(), contains(AppRoutes.transit));
  });

  group('Heimathaltestelle', () {
    testWidgets('suchen und wählen speichert homeStop', (tester) async {
      final service = FakeTransitService(stops: const [_hbf, _dreieck]);
      final env = TestEnv(
        enabled: const {'transit'},
        extraOverrides: [transitStopSearchProvider.overrideWithValue(service)],
      );
      final c = await pumpPage(tester, env, const TransitScreen());
      expect(find.text('Keine Heimathaltestelle gewählt'), findsOneWidget);

      await tester.enterText(key('transitStopQuery'), 'Kiel');
      await tester.tap(key('transitStopSearch'));
      await settle(tester);
      expect(find.text('Kiel Hbf'), findsOneWidget);
      expect(find.text('Kiel Dreiecksplatz'), findsOneWidget);

      await tester.tap(find.text('Kiel Dreiecksplatz'));
      await settle(tester);
      const expected = TransitConfig(homeStop: _dreieck);
      expect(c.read(transitConfigProvider), expected);
      expect(await env.storage.settings.get(AppSettings.transit), expected);
      // Die Liste ist zu, die Wahl steht oben.
      expect(key('transitStop:${_hbf.id}'), findsNothing);
      expect(find.text('Kiel Dreiecksplatz'), findsOneWidget);
    });

    testWidgets('Entfernen löscht die Heimathaltestelle', (tester) async {
      final env = TestEnv(
        startup: const StartupSettings(
          enabledIntegrations: {'transit'},
          transit: TransitConfig(homeStop: _hbf),
        ),
      );
      final c = await pumpPage(tester, env, const TransitScreen());
      expect(find.text('Kiel Hbf'), findsOneWidget);
      await tester.tap(key('transitHomeRemove'));
      await settle(tester);
      expect(c.read(transitConfigProvider).homeStop, isNull);
      expect(find.text('Keine Heimathaltestelle gewählt'), findsOneWidget);
    });

    testWidgets('nichts gefunden: Hinweis, nichts gespeichert', (tester) async {
      final env = TestEnv(
        enabled: const {'transit'},
        extraOverrides: [
          transitStopSearchProvider.overrideWithValue(FakeTransitService()),
        ],
      );
      final c = await pumpPage(tester, env, const TransitScreen());
      await tester.enterText(key('transitStopQuery'), 'Xyzzy');
      await tester.tap(key('transitStopSearch'));
      await settle(tester);
      expect(find.text('Keine Haltestelle zu „Xyzzy“ gefunden.'), findsOne);
      expect(c.read(transitConfigProvider), const TransitConfig());
    });

    testWidgets('Dienst nicht erreichbar: Hinweis', (tester) async {
      final env = TestEnv(
        enabled: const {'transit'},
        extraOverrides: [
          transitStopSearchProvider.overrideWithValue(
            FakeTransitService(
              error: const PortException(PortErrorKind.unavailable, 'weg'),
            ),
          ),
        ],
      );
      await pumpPage(tester, env, const TransitScreen());
      await tester.enterText(key('transitStopQuery'), 'Kiel');
      await tester.tap(key('transitStopSearch'));
      await settle(tester);
      expect(
        find.text('Haltestellensuche nicht erreichbar, später erneut.'),
        findsOneWidget,
      );
    });
  });

  group('Haken „GPS-Position verwenden“', () {
    bool gpsOn(WidgetTester tester) =>
        tester.widget<WSwitch>(key('transitUseGps')).value;
    final denied = find.text('Kein Zugriff auf den Standort');

    testWidgets('Hilfezeile sichtbar, Anhaken fragt genau einmal', (
      tester,
    ) async {
      final env = TestEnv(enabled: const {'transit'});
      final c = await pumpPage(tester, env, const TransitScreen());
      expect(find.text('GPS-Position verwenden'), findsOneWidget);
      expect(
        find.text(
          'Nur für Fragen ohne Haltestelle. Die Position geht nur ungefähr '
          'an den Fahrplandienst, die nächste Haltestelle wählt das Gerät.',
        ),
        findsOneWidget,
      );
      // Beim Öffnen wird nicht gefragt.
      expect(env.location.requests, 0);

      await tester.tap(key('transitUseGps'));
      await settle(tester);
      expect(gpsOn(tester), isTrue);
      expect(env.location.requests, 1);
      expect(denied, findsNothing);
      expect(c.read(transitConfigProvider).useGps, isTrue);
      expect(
        await env.storage.settings.get(AppSettings.transit),
        const TransitConfig(useGps: true),
      );

      // Abhaken fragt nicht.
      await tester.tap(key('transitUseGps'));
      await settle(tester);
      expect(gpsOn(tester), isFalse);
      expect(env.location.requests, 1);
      expect(c.read(transitConfigProvider).useGps, isFalse);
    });

    testWidgets('verweigert: Hinweis mit Weg in die Einstellungen', (
      tester,
    ) async {
      final opened = <int>[];
      final env = TestEnv(
        enabled: const {'transit'},
        extraOverrides: [
          appSettingsOpenerProvider.overrideWithValue(
            () async => opened.add(1),
          ),
        ],
      );
      env.location
        ..permission = false
        ..grantOnRequest = false;
      final c = await pumpPage(tester, env, const TransitScreen());

      await tester.tap(key('transitUseGps'));
      await settle(tester);
      // Erst die Erklärung, dann fragt Android.
      expect(find.textContaining('Standortzugriff'), findsOneWidget);
      expect(env.location.requests, 0);
      await tester.tap(find.text('Weiter'));
      await settle(tester);

      expect(env.location.requests, 1);
      expect(gpsOn(tester), isTrue);
      expect(c.read(transitConfigProvider).useGps, isTrue);
      expect(denied, findsOneWidget);
      await tester.tap(find.text('Android-Einstellungen'));
      await settle(tester);
      expect(opened, [1]);
    });

    testWidgets('Erklärung abgebrochen: Haken bleibt aus, keine Anfrage', (
      tester,
    ) async {
      final env = TestEnv(enabled: const {'transit'});
      env.location.permission = false;
      final c = await pumpPage(tester, env, const TransitScreen());
      await tester.tap(key('transitUseGps'));
      await settle(tester);
      await tester.tap(find.text('Abbrechen'));
      await settle(tester);
      expect(env.location.requests, 0);
      expect(gpsOn(tester), isFalse);
      expect(c.read(transitConfigProvider).useGps, isFalse);
    });

    testWidgets('Berechtigung später entzogen: Hinweis beim Öffnen', (
      tester,
    ) async {
      final env = TestEnv(
        startup: const StartupSettings(
          enabledIntegrations: {'transit'},
          transit: TransitConfig(useGps: true),
        ),
      );
      env.location.permission = false;
      await pumpPage(tester, env, const TransitScreen());
      expect(denied, findsOneWidget);
      expect(env.location.requests, 0);
    });
  });

  group('Dienst-Adresse', () {
    testWidgets('ungültige Adresse wird abgelehnt', (tester) async {
      final env = TestEnv(enabled: const {'transit'});
      final c = await pumpPage(tester, env, const TransitScreen());
      expect(find.text('https://api.transitous.org'), findsOneWidget);
      for (final bad in ['http://motis.example.org', 'motis', 'https://']) {
        await tester.enterText(key('transitBaseUrl'), bad);
        await tester.tap(find.text('Speichern'));
        await settle(tester);
        expect(
          find.text('Bitte eine Adresse mit https:// eingeben.'),
          findsOneWidget,
          reason: bad,
        );
        expect(c.read(transitConfigProvider), const TransitConfig());
      }
      expect(await env.storage.settings.get(AppSettings.transit), isNull);
    });

    testWidgets('gültige Adresse speichern, zurücksetzen', (tester) async {
      final env = TestEnv(enabled: const {'transit'});
      final c = await pumpPage(tester, env, const TransitScreen());
      await tester.enterText(
        key('transitBaseUrl'),
        ' https://motis.example.org ',
      );
      await tester.tap(find.text('Speichern'));
      await settle(tester);
      expect(
        find.text('Bitte eine Adresse mit https:// eingeben.'),
        findsNothing,
      );
      expect(
        c.read(transitConfigProvider).baseUrl,
        'https://motis.example.org',
      );

      await tester.ensureVisible(key('transitBaseUrlReset'));
      await tester.tap(key('transitBaseUrlReset'));
      await settle(tester);
      expect(c.read(transitConfigProvider), const TransitConfig());
      expect(find.text('https://api.transitous.org'), findsOneWidget);
    });
  });

  testWidgets('Quellenangabe sichtbar, Link öffnet die Quellenseite', (
    tester,
  ) async {
    final opened = <Uri>[];
    final env = TestEnv(
      enabled: const {'transit'},
      extraOverrides: [
        urlLauncherProvider.overrideWithValue((u) async => opened.add(u)),
      ],
    );
    await pumpPage(tester, env, const TransitScreen());
    final attribution = find.text(
      'Fahrplandaten: Transitous und Datenquellen, '
      'Kartendaten © OpenStreetMap-Mitwirkende',
    );
    await tester.ensureVisible(attribution);
    expect(attribution, findsOneWidget);
    await tester.ensureVisible(key('transitSourcesLink'));
    await tester.tap(key('transitSourcesLink'));
    await settle(tester);
    expect(opened, [Uri.parse('https://transitous.org/sources/')]);
  });

  group('DB-Abfahrtstafel', () {
    const id = 'platzhalter-id';
    const apiKey = 'platzhalter-key';

    ({TestEnv env, List<DbTimetablesAccess> checked}) setup(
      FakeRailBoardService fake,
    ) {
      final checked = <DbTimetablesAccess>[];
      final env = TestEnv(
        enabled: const {'transit'},
        extraOverrides: [
          railBoardCheckProvider.overrideWithValue((access) {
            checked.add(access);
            return fake;
          }),
        ],
      );
      return (env: env, checked: checked);
    }

    Future<void> show(WidgetTester tester, String k) =>
        tester.scrollUntilVisible(
          key(k),
          200,
          scrollable: find.byType(Scrollable).first,
        );

    Future<void> tapKey(WidgetTester tester, String k) async {
      await show(tester, k);
      await tester.tap(key(k));
      await settle(tester);
    }

    Future<void> enter(WidgetTester tester) async {
      await show(tester, 'transitDbApiKey');
      await tester.enterText(
        find.descendant(
          of: key('transitDbClientId'),
          matching: find.byType(EditableText),
        ),
        id,
      );
      await tester.enterText(
        find.descendant(
          of: key('transitDbApiKey'),
          matching: find.byType(EditableText),
        ),
        apiKey,
      );
    }

    testWidgets('Felder verdeckt, Speichern legt den Zugang ab', (
      tester,
    ) async {
      final s = setup(FakeRailBoardService());
      await pumpPage(tester, s.env, const TransitScreen());
      await show(tester, 'transitDbAttribution');
      expect(find.text('DB-Abfahrtstafel (optional)'), findsOneWidget);
      expect(find.text('Kein DB-Zugang hinterlegt'), findsOneWidget);
      expect(
        find.text('Echtzeit an DB-Bahnhöfen: Deutsche Bahn (Timetables API)'),
        findsOneWidget,
      );
      for (final k in ['transitDbClientId', 'transitDbApiKey']) {
        await show(tester, k);
        final field = tester.widget<EditableText>(
          find.descendant(of: key(k), matching: find.byType(EditableText)),
        );
        expect(field.obscureText, isTrue, reason: k);
      }
      await tapKey(tester, 'transitDbSave');
      expect(
        find.text('Bitte Client-ID und API-Key eintragen.'),
        findsOneWidget,
      );
      expect(await s.env.secrets.listKeys(), isEmpty);

      await enter(tester);
      await tapKey(tester, 'transitDbSave');
      expect(await s.env.secrets.listKeys(), {
        'transit.db.client_id',
        'transit.db.api_key',
      });
      expect(await s.env.secrets.read('transit.db.api_key'), apiKey);
      expect(find.text('DB-Zugang hinterlegt'), findsOneWidget);
      // Nichts davon in den Einstellungen.
      expect(
        (await s.env.storage.settings.get(AppSettings.transit)).toString(),
        isNot(contains(apiKey)),
      );
    });

    testWidgets('Prüfen: Erfolg mit dem gespeicherten Zugang', (tester) async {
      final fake = FakeRailBoardService(
        stations: const [
          RailStation(eva: '8000105', name: 'Frankfurt(Main)Hbf'),
        ],
      );
      final s = setup(fake);
      await s.env.secrets.write('transit.db.client_id', id);
      await s.env.secrets.write('transit.db.api_key', apiKey);
      await pumpPage(tester, s.env, const TransitScreen());
      expect(find.text('DB-Zugang hinterlegt'), findsOneWidget);
      await tapKey(tester, 'transitDbCheck');
      expect(fake.stationCalls, [TransitScreen.dbCheckStation]);
      expect(s.checked.single.clientId, id);
      expect(s.checked.single.apiKey, apiKey);
      expect(find.text('DB-Zugang funktioniert.'), findsOneWidget);
    });

    testWidgets('Prüfen: abgelehnt und nicht erreichbar', (tester) async {
      final fake = FakeRailBoardService(
        error: const PortException(
          PortErrorKind.unavailable,
          RailBoardService.rejectedMessage,
        ),
      );
      final s = setup(fake);
      await pumpPage(tester, s.env, const TransitScreen());
      await enter(tester);
      await tapKey(tester, 'transitDbCheck');
      expect(s.checked.single.apiKey, apiKey);
      expect(
        find.text('DB-Zugang abgelehnt, Schlüssel prüfen.'),
        findsOneWidget,
      );
      // Prüfen speichert nicht.
      expect(await s.env.secrets.listKeys(), isEmpty);

      fake.error = const PortException(
        PortErrorKind.unavailable,
        DbTimetablesService.unreachableMessage,
      );
      await tapKey(tester, 'transitDbCheck');
      expect(
        find.text('DB-Abfahrtstafel nicht erreichbar, später erneut prüfen.'),
        findsOneWidget,
      );
    });

    testWidgets('Prüfen: unerwarteter Fehler gibt die Knöpfe frei', (
      tester,
    ) async {
      final fake = FakeRailBoardService(
        error: ArgumentError('ungültiger Header-Wert'),
      );
      final s = setup(fake);
      await pumpPage(tester, s.env, const TransitScreen());
      await enter(tester);
      await tapKey(tester, 'transitDbCheck');
      expect(
        find.text('DB-Abfahrtstafel nicht erreichbar, später erneut prüfen.'),
        findsOneWidget,
      );
      expect(
        tester.widget<PrimaryButton>(key('transitDbSave')).onPressed,
        isNotNull,
      );
      expect(
        tester.widget<WideButton>(key('transitDbCheck')).onPressed,
        isNotNull,
      );
    });

    testWidgets('Entfernen löscht den Zugang', (tester) async {
      final s = setup(FakeRailBoardService());
      await s.env.secrets.write('transit.db.client_id', id);
      await s.env.secrets.write('transit.db.api_key', apiKey);
      await s.env.secrets.write('todoist.token', 'anderes');
      await pumpPage(tester, s.env, const TransitScreen());
      await tapKey(tester, 'transitDbRemove');
      expect(await s.env.secrets.listKeys(), {'todoist.token'});
      expect(find.text('Kein DB-Zugang hinterlegt'), findsOneWidget);
      expect(key('transitDbRemove'), findsNothing);
    });
  });
}
