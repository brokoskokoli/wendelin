// Bahn und Nahverkehr in der App: Einstellungen (TransitConfig), Standort
// mit Haken und Abfluss-Schutz, Dienst mit der eingestellten Adresse.
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wendelin/di/app_settings.dart';
import 'package:wendelin/di/integration_specs.dart';
import 'package:wendelin/di/preference_models.dart';
import 'package:wendelin/di/preferences.dart';
import 'package:wendelin/di/providers.dart';
import 'package:wendelin/di/startup.dart';
import 'package:wendelin/di/transit.dart';
import 'package:wendelin/di/transit_config.dart';
import 'package:wendelin/di/weather.dart' show wendelinAppVersion;
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import '../support/test_env.dart';

const _home = TransitStop(
  id: 'de:02000:10950',
  name: 'Hamburg Hbf',
  lat: 53.553,
  lon: 10.0069,
);

/// A location port whose fix never arrives.
final class _HangingLocation implements LocationPort {
  int currentCalls = 0;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<GeoFix> current() {
    currentCalls++;
    return Completer<GeoFix>().future;
  }
}

void main() {
  group('TransitConfig', () {
    test('Standardwerte', () {
      const c = TransitConfig();
      expect(c.baseUrl, 'https://api.transitous.org');
      expect(c.homeStop, isNull);
      expect(c.useGps, isFalse);
    });

    test('JSON-Round-Trip', () {
      const c = TransitConfig(
        baseUrl: 'https://motis.example.org',
        homeStop: _home,
        useGps: true,
      );
      expect(TransitConfig.fromJson(c.toJson()), c);
      // Über den Einstellungsschlüssel ebenso.
      final key = AppSettings.transit;
      expect(key.decode(jsonDecode(jsonEncode(key.encode(c)))), c);
      expect(key.name, 'transit.config');
    });

    test('altes JSON ohne Felder → Standard', () {
      expect(TransitConfig.fromJson(const {}), const TransitConfig());
      expect(
        TransitConfig.fromJson(const {'useGps': true}),
        const TransitConfig(useGps: true),
      );
    });

    test('ungültige Adresse im JSON → Standardadresse', () {
      expect(
        TransitConfig.fromJson(const {'baseUrl': 'http://motis.example.org'}),
        const TransitConfig(),
      );
    });

    test('falsche Typen: FormatException', () {
      for (final json in <Map<String, Object?>>[
        {'useGps': 'ja'},
        {'baseUrl': 3},
        {'homeStop': 'Hamburg'},
        {
          'homeStop': {'id': 'x', 'name': 'X'},
        },
      ]) {
        expect(
          () => TransitConfig.fromJson(json),
          throwsFormatException,
          reason: '$json',
        );
      }
    });

    test('copyWith, == und hashCode', () {
      const a = TransitConfig(homeStop: _home);
      expect(a.copyWith(), a);
      expect(a.copyWith().hashCode, a.hashCode);
      expect(a.copyWith(useGps: true), isNot(a));
      expect(a.copyWith(clearHomeStop: true), const TransitConfig());
      expect(
        a.copyWith(baseUrl: 'https://motis.example.org').baseUrl,
        'https://motis.example.org',
      );
    });

    test('Adressprüfung: nur https mit Host', () {
      expect(TransitConfig.isValidBaseUrl('https://api.transitous.org'), true);
      expect(TransitConfig.isValidBaseUrl('https://motis.example.org/x'), true);
      for (final bad in [
        '',
        'api.transitous.org',
        'http://api.transitous.org',
        'https://',
        'ftp://motis.example.org',
        'https://user@motis.example.org',
        'https://motis.example.org/?a=1',
      ]) {
        expect(TransitConfig.isValidBaseUrl(bad), isFalse, reason: bad);
      }
    });
  });

  group('Standort', () {
    TestEnv env({bool useGps = true}) => TestEnv(
      startup: StartupSettings(transit: TransitConfig(useGps: useGps)),
    );

    test('Haken aus: kein Standort, auch bei eingeschaltetem Standort', () {
      for (final e in [
        env(useGps: false),
        TestEnv(enabled: const {'location', 'transit'}),
      ]) {
        final c = e.container();
        addTearDown(c.dispose);
        expect(c.read(transitLocationPortProvider), isNull);
        expect(e.location.methodCalls, isEmpty);
      }
    });

    test('Haken an, Ziel unter der Mindeststufe: null', () async {
      final e = env();
      final c = e.container();
      addTearDown(c.dispose);
      final port = c.read(transitLocationPortProvider)!;
      for (final level in [PrivacyLevel.standard, PrivacyLevel.eu, null]) {
        expect(await port.current(level: level), isNull, reason: '$level');
      }
      expect(e.location.methodCalls, isNot(contains('current')));
    });

    test('Mindeststufe erfüllt: Position', () async {
      final e = env();
      final c = e.container();
      addTearDown(c.dispose);
      final port = c.read(transitLocationPortProvider)!;
      for (final level in [PrivacyLevel.tee, PrivacyLevel.local]) {
        final fix = (await port.current(level: level))!;
        expect((fix.latitude, fix.longitude), (53.5511, 9.9937));
      }
    });

    test('eigene Mindeststufe und „nicht sensibel“ zählen', () async {
      final e = env();
      final c = e.container();
      addTearDown(c.dispose);
      final port = c.read(transitLocationPortProvider)!;
      await c
          .read(toolPrefsProvider.notifier)
          .set(const ToolPrefs(sensitiveMinimum: PrivacyLevel.eu));
      expect(await port.current(level: PrivacyLevel.standard), isNull);
      expect(await port.current(level: PrivacyLevel.eu), isNotNull);
      await c
          .read(toolPrefsProvider.notifier)
          .set(const ToolPrefs(sensitive: {'location': false}));
      expect(await port.current(level: PrivacyLevel.standard), isNotNull);
    });

    test('bei jeder Frage neu, ohne Berechtigung oder Fix null', () async {
      final e = env();
      final c = e.container();
      addTearDown(c.dispose);
      final port = c.read(transitLocationPortProvider)!;
      expect((await port.current(level: PrivacyLevel.tee))!.latitude, 53.5511);
      e.location.fix = const GeoFix(latitude: 54.3233, longitude: 10.1228);
      expect((await port.current(level: PrivacyLevel.tee))!.latitude, 54.3233);
      e.location.fix = null;
      expect(await port.current(level: PrivacyLevel.tee), isNull);
      e.location.permission = false;
      expect(await port.current(level: PrivacyLevel.tee), isNull);
    });

    test('Haken umschalten baut den Port neu', () async {
      final e = env(useGps: false);
      final c = e.container();
      addTearDown(c.dispose);
      expect(c.read(transitLocationPortProvider), isNull);
      await c
          .read(transitConfigProvider.notifier)
          .set(const TransitConfig(useGps: true));
      expect(c.read(transitLocationPortProvider), isNotNull);
      expect(
        await e.storage.settings.get(AppSettings.transit),
        const TransitConfig(useGps: true),
      );
    });

    test('nach 12 s ohne Fix: null', () {
      fakeAsync((async) {
        final hanging = _HangingLocation();
        final port = GatedTransitLocation(
          hanging,
          () => (minimum: PrivacyLevel.tee, notSensitive: false),
        );
        GeoFix? result;
        var done = false;
        unawaited(
          port.current(level: PrivacyLevel.tee).then((f) {
            result = f;
            done = true;
          }),
        );
        async.elapse(const Duration(seconds: 11));
        expect(done, isFalse);
        async.elapse(const Duration(seconds: 1));
        expect(done, isTrue);
        expect(result, isNull);
        expect(hanging.currentCalls, 1);
      });
    });

    test('Abbruch: null', () async {
      final port = GatedTransitLocation(
        _HangingLocation(),
        () => (minimum: PrivacyLevel.tee, notSensitive: false),
      );
      final cancel = CancelToken();
      final pending = port.current(level: PrivacyLevel.tee, cancel: cancel);
      cancel.cancel();
      expect(await pending, isNull);
    });
  });

  group('Integration', () {
    test(
      'steht in der Liste, lässt sich einschalten, drei Tools im Katalog',
      () async {
        expect(builtInIntegrationSpecs.map((s) => s.id), contains('transit'));
        final c = TestEnv().container();
        addTearDown(c.dispose);
        final registry = c.read(toolRegistryProvider);
        await registry.refresh();
        expect(registry.status('transit'), IntegrationStatus.available);
        expect(
          registry
              .catalogFor(PrivacyLevel.standard, sessionId: 's')
              .lookup('transit__connections'),
          isNull,
        );
        expect(
          await c
              .read(integrationActivatorProvider)
              .setEnabled('transit', enabled: true),
          IntegrationStatus.active,
        );
        expect(c.read(enabledIntegrationsProvider), contains('transit'));
        expect(registry.status('transit'), IntegrationStatus.active);
        final catalog = registry.catalogFor(
          PrivacyLevel.standard,
          sessionId: 's',
        );
        for (final name in const [
          'transit__connections',
          'transit__departures',
          'transit__train_status',
        ]) {
          expect(catalog.lookup(name), isNotNull, reason: name);
        }
      },
    );
  });

  group('Dienst', () {
    test('Integration mit Heimathaltestelle, Standort und Standardadresse', () {
      final e = TestEnv(
        startup: const StartupSettings(
          enabledIntegrations: {'transit'},
          transit: TransitConfig(homeStop: _home, useGps: true),
        ),
      );
      final c = e.container();
      addTearDown(c.dispose);
      final t = c.read(integrationsProvider)['transit']! as TransitIntegration;
      expect(t.home, _home);
      expect(t.location, isNotNull);
      final service = t.service as MotisTransitService;
      expect(service.baseUrl, Uri.parse('https://api.transitous.org'));
      expect(service.userAgent, transitUserAgent(wendelinAppVersion));
    });

    test('geänderte Basis-URL baut den Dienst neu', () async {
      final seen = <http.Request>[];
      final e = TestEnv(
        startup: const StartupSettings(enabledIntegrations: {'transit'}),
        extraOverrides: [
          httpClientProvider.overrideWithValue(
            MockClient((r) async {
              seen.add(r);
              return http.Response('[]', 200);
            }),
          ),
        ],
      );
      final c = e.container();
      addTearDown(c.dispose);
      final before =
          c.read(integrationsProvider)['transit']! as TransitIntegration;
      await c
          .read(transitConfigProvider.notifier)
          .set(const TransitConfig(baseUrl: 'https://motis.example.org'));
      final after =
          c.read(integrationsProvider)['transit']! as TransitIntegration;
      expect(after, isNot(same(before)));
      expect(
        (after.service as MotisTransitService).baseUrl,
        Uri.parse('https://motis.example.org'),
      );

      // Werkzeug und Haltestellensuche der Seite fragen die neue Adresse.
      await after.service.findStops('Kiel');
      await c.read(transitStopSearchProvider).findStops('Kiel');
      expect(seen, hasLength(2));
      for (final r in seen) {
        expect(r.url.host, 'motis.example.org');
        expect(r.headers['User-Agent'], transitUserAgent(wendelinAppVersion));
      }
    });
  });
}
