// Gerätetest Bahn und Nahverkehr: Fake-MOTIS-Dienst im Testprozess
// (MockClient), echte Einstellungsseiten, Texteingabe mit FakeLlmProvider.
// Kein echter Netzzugriff.
// Läuft über `tool/e2e_android.sh integration_test/transit_e2e_test.dart`.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:wendelin/di/providers.dart';
import 'package:wendelin/di/startup.dart';
import 'package:wendelin/di/transit.dart';
import 'package:wendelin/ui/design/w_switch.dart';
import 'package:wendelin/ui/routes.dart';
import 'package:wendelin/ui/screens/main_screen.dart';
import 'package:wendelin_core/fakes.dart';
import 'package:wendelin_core/wendelin_core.dart';

import 'support/e2e.dart';

const _kielId = 'e2e:stop:kiel-hbf';
const _hamburgId = 'e2e:stop:hamburg-hbf';

/// Minimal MOTIS server: stop search and connections.
final class FakeMotis {
  final requests = <Uri>[];

  http.Response _j(Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    200,
    headers: {'content-type': 'application/json; charset=UTF-8'},
  );

  Map<String, Object?> _stop(String id, String name, double lat, double lon) =>
      {'type': 'STOP', 'id': id, 'name': name, 'lat': lat, 'lon': lon};

  Map<String, Object?> _place(String name, String time, String track) => {
    'name': name,
    'scheduledTrack': track,
    'track': track,
    'departure': time,
    'scheduledDeparture': time,
  };

  Future<http.Response> handle(http.Request r) async {
    requests.add(r.url);
    final p = r.url.path;
    if (p.endsWith('/geocode')) {
      final text = r.url.queryParameters['text'] ?? '';
      return _j([
        if (text.contains('Kiel'))
          _stop(_kielId, 'Kiel Hbf', 54.3149, 10.1318)
        else if (text.contains('Hamburg'))
          _stop(_hamburgId, 'Hamburg Hbf', 53.553, 10.0069),
      ]);
    }
    if (p.endsWith('/plan')) {
      return _j({
        'itineraries': [
          {
            'startTime': '2030-03-12T07:30:00Z',
            'endTime': '2030-03-12T08:45:00Z',
            'duration': 4500,
            'transfers': 0,
            'legs': [
              {
                'mode': 'REGIONAL_RAIL',
                'tripId': 'e2e-trip-1',
                'displayName': 'RE 7',
                'headsign': 'Hamburg Hbf',
                'realTime': false,
                'scheduledStartTime': '2030-03-12T07:30:00Z',
                'startTime': '2030-03-12T07:30:00Z',
                'scheduledEndTime': '2030-03-12T08:45:00Z',
                'endTime': '2030-03-12T08:45:00Z',
                'from': _place('Kiel Hbf', '2030-03-12T07:30:00Z', '4'),
                'to': _place('Hamburg Hbf', '2030-03-12T08:45:00Z', '12'),
              },
            ],
          },
        ],
      });
    }
    return http.Response('not found', 404);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bahn und Nahverkehr: einschalten, Heimathaltestelle wählen, '
      'Verbindung über das Tool', (tester) async {
    final server = FakeMotis();
    final llm = FakeLlmProvider([
      ScriptedTurn.toolCalls([
        ToolCallBlock(
          id: 't1',
          name: 'transit__connections',
          argumentsJson: '{"to":"Hamburg"}',
        ),
      ]),
      ScriptedTurn.text('Um 07:30 fährt der RE 7 nach Hamburg Hbf.'),
    ]);
    final app = E2eApp(
      startup: const StartupSettings(setupWizardDone: true),
      extraOverrides: [
        httpClientProvider.overrideWithValue(MockClient(server.handle)),
        llmProviderFactoryProvider.overrideWithValue((p, _) => llm),
      ],
    );
    await app.storage.providerProfiles.save(
      ProviderProfile(
        id: 'standard',
        name: 'Standard',
        type: ProviderType.anthropic,
        defaultModel: 'm',
        privacy: PrivacyLevel.local,
        authMethod: const ApiKeyAuth('provider.standard.apiKey'),
      ),
    );
    await app.storage.providerProfiles.setDefault('standard');
    final c = await app.pump(tester);
    await pumpUntil(tester, find.byType(MainScreen));
    await tester.runAsync(() => c.read(toolRegistryReadyProvider.future));

    // Einschalten über die Integrationsliste.
    final nav = Navigator.of(tester.element(find.byType(MainScreen)));
    nav.pushNamed(AppRoutes.integrations);
    await pumpFor(tester);
    final toggle = find.byWidgetPredicate(
      (w) => w is WSwitch && w.semanticLabel == 'Bahn und Nahverkehr',
    );
    await tester.scrollUntilVisible(
      toggle,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(toggle);
    await pumpUntil(
      tester,
      find.byWidgetPredicate(
        (w) =>
            w is WSwitch && w.semanticLabel == 'Bahn und Nahverkehr' && w.value,
      ),
    );
    expect(c.read(enabledIntegrationsProvider), contains('transit'));

    // Heimathaltestelle über die Einstellungsseite.
    nav.pushNamed(AppRoutes.transit);
    await pumpFor(tester);
    await tester.enterText(
      find
          .descendant(
            of: find.byKey(const ValueKey('transitStopQuery')),
            matching: find.byType(EditableText),
          )
          .first,
      'Kiel',
    );
    await tester.tap(find.byKey(const ValueKey('transitStopSearch')));
    await pumpUntil(tester, find.byKey(const ValueKey('transitStop:$_kielId')));
    await tester.tap(find.byKey(const ValueKey('transitStop:$_kielId')));
    await pumpUntil(tester, find.byKey(const ValueKey('transitHomeStop')));
    expect(c.read(transitConfigProvider).homeStop?.id, _kielId);

    // Zurück in den Chat, Frage per Texteingabe.
    nav.popUntil((r) => r.isFirst);
    await pumpFor(tester);
    await send(tester, 'Welche Verbindungen gibt es nach Hamburg?');
    await pumpUntil(tester, find.textContaining('RE 7 nach Hamburg Hbf'));
    await waitIdle(tester);

    final plan = server.requests.where((u) => u.path.endsWith('/plan'));
    expect(plan, hasLength(1));
    expect(plan.single.queryParameters['fromPlace'], _kielId);
    expect(plan.single.queryParameters['toPlace'], _hamburgId);
    expect(
      server.requests.every((u) => u.host == 'api.transitous.org'),
      isTrue,
    );
    final toolResult = llm.requests.last.messages
        .expand((m) => m.content)
        .whereType<ToolResultBlock>()
        .single;
    expect(toolResult.isError, isFalse);
    expect(toolResult.content.toString(), contains('RE 7'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
