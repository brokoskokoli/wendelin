import 'dart:convert';

import 'package:test/test.dart';
import 'package:wendelin_core/testing.dart';
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_tools/wendelin_tools.dart';

final _cal = FakeIntegration(id: 'cal', displayName: 'Kalender', tools: []);
final _shop = FakeIntegration(id: 'shop', displayName: 'Einkauf', tools: []);

CatalogEntry _e(Integration i, String name, String description) =>
    (integration: i, tool: FakeTool(name: name, description: description));

final _candidates = [
  _e(_cal, 'cal__create', 'Termin anlegen'),
  _e(_cal, 'cal__delete', 'Termin löschen'),
  _e(_cal, 'cal__list', 'Termine auflisten'),
  _e(_shop, 'shop__add', 'Artikel auf die Einkaufsliste setzen'),
];

ToolContext _ctx() => ToolContext(
  sessionId: 's',
  clock: const SystemClock(),
  locale: 'de-DE',
  timeZone: 'Europe/Berlin',
);

void main() {
  late List<(String, List<String>)> unlocked;
  late ToolSearchTool search;

  setUp(() {
    unlocked = [];
    search = ToolSearchTool(
      candidates: _candidates,
      unlock: (s, names) => unlocked.add((s, names)),
      maxResults: 2,
    );
  });

  test('Eigenschaften', () {
    expect(search.name, 'tools__search');
    expect(Tool.isValidToolName(search.name), isTrue);
    expect(search.risk, RiskLevel.read);
    expect(search.describeForConfirmation(const {}), 'Tools suchen');
    expect(search.categories, {'cal': 'Kalender', 'shop': 'Einkauf'});
  });

  test('Ergebnis (MCP-Beschreibungen) ist nicht vertrauenswürdig (WP41)', () {
    expect(search, isNot(isA<TrustedContentSource>()));
  });

  test('Trefferzahl entscheidet, dann Name; maxResults', () {
    expect(
      [for (final t in search.search('Termin löschen')) t.name],
      ['cal__delete', 'cal__create'],
    );
  });

  test('Groß-/Kleinschreibung egal, Integrationsname zählt', () {
    expect([for (final t in search.search('EINKAUF')) t.name], ['shop__add']);
  });

  test('Kategorie filtert; ohne Stichwort alle der Kategorie', () {
    expect(
      [for (final t in search.search('', category: 'shop')) t.name],
      ['shop__add'],
    );
    expect(search.search('Artikel', category: 'cal'), isEmpty);
  });

  test('execute liefert kompakte Treffer und schaltet frei', () async {
    final o = await search.execute({'query': 'Einkaufsliste'}, _ctx());
    final json = jsonDecode(o.text) as Map<String, Object?>;
    final tools = json['tools']! as List;
    expect(tools.single, {'name': 'shop__add', 'category': 'shop'});
    expect(json, isNot(contains('next_offset')));
    expect(o.summary, '1 Tools freigeschaltet');
    expect(unlocked.single.$1, 's');
    expect(unlocked.single.$2, ['shop__add']);
  });

  test('keine Treffer: Hinweis', () async {
    final o = await search.execute({'query': 'Spotify'}, _ctx());
    expect(o.isError, isFalse);
    expect(o.text, contains('hinweis'));
    expect(o.summary, 'Keine Tools gefunden');
  });

  test('ohne Stichwort alle Kategorien seitenweise auflisten', () async {
    final first = await search.execute(const {}, _ctx());
    final firstPage = jsonDecode(first.text) as Map<String, Object?>;
    expect(firstPage['tools'], [
      {'name': 'cal__create', 'category': 'cal'},
      {'name': 'cal__delete', 'category': 'cal'},
    ]);
    final nextOffset = firstPage['next_offset'];
    expect(nextOffset, 2);

    final second = await search.execute({'offset': nextOffset}, _ctx());
    final secondPage = jsonDecode(second.text) as Map<String, Object?>;
    expect(secondPage['tools'], [
      {'name': 'cal__list', 'category': 'cal'},
      {'name': 'shop__add', 'category': 'shop'},
    ]);
    expect(secondPage, isNot(contains('next_offset')));
    expect(unlocked.last.$2, ['cal__list', 'shop__add']);
  });

  test('nicht angezeigte Kategorien bleiben abfragbar', () async {
    final larger = ToolSearchTool(
      candidates: [
        for (var i = 0; i < 20; i++)
          _e(
            FakeIntegration(id: 'test_$i', tools: []),
            'test_${i}__tool',
            'Tool',
          ),
      ],
      unlock: (_, _) {},
    );
    expect(larger.description, isNot(contains('test_9')));
    final props = larger.inputSchema['properties']! as Map;
    expect(props['category'], isNot(contains('enum')));
    final result = await larger.execute({'category': 'test_9'}, _ctx());
    expect(result.text, contains('test_9__tool'));
    final invalid = await larger.execute({'category': 'unknown'}, _ctx());
    expect(invalid.isError, isTrue);
  });

  test('exakter Name steht vor anderen Treffern mit denselben Wörtern', () {
    final exact = ToolSearchTool(
      candidates: [
        _e(_cal, 'cal__a_delete', 'Delete event'),
        _e(_cal, 'cal__delete', 'Delete event'),
      ],
      unlock: (_, _) {},
      maxResults: 1,
    );
    expect(exact.search(' CAL__DELETE ').single.name, 'cal__delete');
  });

  test('Schema validiert Kategorie', () {
    expect(
      const ArgumentValidator().validate({
        'category': 'nix',
      }, search.inputSchema),
      contains('erlaubt sind nur'),
    );
    expect(
      const ArgumentValidator().validate({
        'query': 'a',
        'category': 'cal',
      }, search.inputSchema),
      isNull,
    );
  });

  group('Wortliste (WP119)', () {
    final alarms = FakeIntegration(id: 'alarms', displayName: 'Uhr', tools: []);
    final other = FakeIntegration(id: 'x', displayName: 'Sonst', tools: []);
    final s = ToolSearchTool(
      candidates: [
        _e(alarms, 'alarms__set_alarm', 'Set an alarm clock'),
        _e(other, 'x__do', 'Does something'),
      ],
      unlock: (_, _) {},
    );

    for (final (q, lang) in [
      ('Wecker', 'de-DE'),
      ('Weck mich', 'de'),
      ('réveil', 'fr-FR'),
      ('wake me up', 'en-US'),
    ]) {
      test('„$q“ ($lang) findet alarms__*', () {
        expect(s.search(q, languageTag: lang).first.name, 'alarms__set_alarm');
      });
    }

    test('nur die aktuelle Sprache zählt', () {
      expect(s.search('réveil', languageTag: 'de-DE'), isEmpty);
    });

    test('Wort ohne Bezug findet nichts', () {
      expect(s.search('Zebra', languageTag: 'de'), isEmpty);
    });
  });

  group('WP201: Herkunft des Ergebnisses', () {
    final xTool = _OriginTool('mcp_x__a', 'X');
    final xTool2 = _OriginTool('mcp_x__b', 'X');
    final yTool = _OriginTool('mcp_y__a', 'Y');
    final plain = FakeTool(name: 'other__plain');
    final s = ToolSearchTool(
      candidates: [
        for (final t in [
          xTool,
          xTool2,
          yTool,
          plain,
          FakeTool(name: 'web__search'),
        ])
          (
            integration: FakeIntegration(
              id: t.name.split('__').first,
              tools: [],
            ),
            tool: t,
          ),
      ],
      unlock: (_, _) {},
    );

    ContentOrigin of(List<String> names, {bool envelope = false}) {
      var text = jsonEncode({
        'tools': [
          for (final n in names) {'name': n},
        ],
      });
      if (envelope) {
        text = '<tool_data tool="tools__search">\n$text\n</tool_data>';
      }
      return s.resultOrigin([TextBlock(text)]);
    }

    test('alle Treffer von X: Herkunft X', () {
      expect(of(['mcp_x__a', 'mcp_x__b']), const ContentOrigin.server('X'));
    });
    test('Treffer von X und Y: unbekannt', () {
      expect(of(['mcp_x__a', 'mcp_y__a']), ContentOrigin.unknown);
    });
    test('Treffer von X und Tool ohne Herkunft: unbekannt', () {
      expect(of(['mcp_x__a', 'other__plain']), ContentOrigin.unknown);
    });
    test(
      'Treffer von X und eingebaute Websuche: X (Beschreibung ist unsere)',
      () {
        expect(
          of(['mcp_x__a', 'web__search']),
          const ContentOrigin.server('X'),
        );
      },
    );
    test('Name nicht im Katalog: unbekannt', () {
      expect(of(['mcp_x__a', 'weg__tool']), ContentOrigin.unknown);
    });
    test('unlesbar, kein JSON, leer: unbekannt', () {
      expect(
        s.resultOrigin([const TextBlock('kein json')]),
        ContentOrigin.unknown,
      );
      expect(s.resultOrigin(const []), ContentOrigin.unknown);
    });
    test('im <tool_data>-Umschlag des Executors wird gleich gelesen', () {
      expect(of(['mcp_x__a'], envelope: true), const ContentOrigin.server('X'));
      expect(
        of(['mcp_x__a', 'mcp_y__a'], envelope: true),
        ContentOrigin.unknown,
      );
      expect(
        s.isResultTrusted([
          const TextBlock(
            '<tool_data tool="tools__search">\n{"tools":[]}\n</tool_data>',
          ),
        ]),
        isTrue,
      );
    });
  });
}

/// Stands in for an `McpTool`.
final class _OriginTool implements Tool, ContentTrustAware, ContentOriginAware {
  _OriginTool(String name, this.serverId) : inner = FakeTool(name: name);

  final FakeTool inner;

  @override
  String get name => inner.name;
  @override
  String get description => inner.description;
  @override
  Map<String, Object?> get inputSchema => inner.inputSchema;
  @override
  RiskLevel get risk => inner.risk;
  @override
  Future<ToolOutcome> execute(Map<String, Object?> args, ToolContext ctx) =>
      inner.execute(args, ctx);
  @override
  String describeForConfirmation(Map<String, Object?> args) =>
      inner.describeForConfirmation(args);

  final String serverId;

  @override
  bool get mayContainUntrustedContent => true;

  @override
  ContentOrigin get contentOrigin => ContentOrigin.server(serverId);
}
