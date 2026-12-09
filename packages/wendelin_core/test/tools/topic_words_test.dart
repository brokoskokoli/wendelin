import 'package:test/test.dart';
import 'package:wendelin_core/wendelin_core.dart';

/// All built-in integrations (`app/lib/di/integrations/registry.dart`; the
/// app test `topic_words_coverage_test.dart` keeps this list honest).
const _ids = [
  'alarms', 'bring', 'calendar', 'clipboard', 'contacts', 'flashlight', //
  'gtasks', 'ha', 'lists', 'location', 'maps', 'media', 'memory',
  'obsidian',
  'spotify',
  'station',
  'tasks',
  'todoist',
  'transit',
  'waze',
  'weather',
  'web',
];

void main() {
  group('Abdeckung', () {
    for (final MapEntry(:key, :value) in topicWordsByLanguage.entries) {
      test('$key deckt jede Integration ab, alphabetisch', () {
        expect(value.keys.toList(), _ids);
        for (final id in _ids) {
          expect(value[id], isNotEmpty, reason: '$key/$id');
          expect(
            value[id]!.every((w) => foldForMatch(w).isNotEmpty),
            isTrue,
            reason: '$key/$id: leeres Wort',
          );
          for (final phrase in value[id]!) {
            for (final word in phrase.split(' ')) {
              final body = word.endsWith(wholeWordMarker)
                  ? word.substring(0, word.length - 1)
                  : word;
              expect(
                body.contains(wholeWordMarker),
                isFalse,
                reason: '$key/$id: Markierung nur am Wortende ($phrase)',
              );
            }
          }
        }
      });
    }

    test('de, en und fr sind vorhanden', () {
      expect(topicWordsByLanguage.keys, containsAll(['de', 'en', 'fr']));
    });
  });

  group('topicWordsFor', () {
    test('Sprachcode aus BCP-47-Tag, unbekannt → Englisch', () {
      expect(topicWordsFor('de-DE'), same(topicWordsByLanguage['de']));
      expect(topicWordsFor('fr_CH'), same(topicWordsByLanguage['fr']));
      expect(topicWordsFor('xx'), same(topicWordsByLanguage['en']));
      expect(topicWordsFor(null), same(topicWordsByLanguage['en']));
    });
  });

  group('topicIntegrationsIn', () {
    final cases = <(String, String, String?)>[
      ('Stell mir einen Wecker um 7', 'de', 'alarms'),
      ('Ich will früh aufstehen', 'de', 'alarms'),
      ('Réveille-moi à sept heures', 'fr', 'alarms'),
      ('Wake me up at seven', 'en', 'alarms'),
      ('Wie wird das Wetter morgen?', 'de', 'weather'),
      ('Quelle météo demain ?', 'fr', 'weather'),
      ('Navigate to the station', 'en', 'maps'),
      ('Schreib das in meine Notizen', 'de', 'obsidian'),
      ('Ruf mich bitte an', 'de', 'contacts'),
      ('Send a text message to Anna', 'en', 'contacts'),
      ('Turn the fan on', 'en', 'ha'),
      ('Fan on in the bedroom', 'en', 'ha'),
      ('Schick Anna eine Nachricht', 'de', 'contacts'),
      ('Wann fährt der nächste Zug nach Hamburg?', 'de', 'transit'),
      ('Abfahrten am Hauptbahnhof', 'de', 'transit'),
      ('When is the next train to Leeds?', 'en', 'transit'),
      ('Prochain train pour Lyon', 'fr', 'transit'),
    ];
    for (final (text, lang, id) in cases) {
      test('„$text“ ($lang) → $id', () {
        expect(topicIntegrationsIn(text, languageTag: lang), contains(id));
      });
    }

    test('nur die aktuelle Sprache', () {
      expect(topicIntegrationsIn('Wecker', languageTag: 'fr'), isEmpty);
    });

    test('kein Treffer ohne Themenwort', () {
      expect(
        topicIntegrationsIn('Erzähl mir einen Witz', languageTag: 'de'),
        isEmpty,
      );
      expect(topicIntegrationsIn('', languageTag: 'de'), isEmpty);
    });

    test('zu allgemeine Stämme treffen nicht', () {
      const neg = <(String, String, String)>[
        ('That was fantastic', 'en', 'ha'),
        ('Eventually it worked', 'en', 'calendar'),
        ('Listen to this story', 'en', 'lists'),
        ('The text is long', 'en', 'contacts'),
        ('A duet of two singers', 'en', 'gtasks'),
        ('Gibt es Nachrichten?', 'de', 'contacts'),
        ('Die Rufbereitschaft', 'de', 'contacts'),
        ('Wir müssen uns treffen', 'de', 'calendar'),
        ('Je suis en train de cuisiner', 'fr', 'transit'),
        ('Kein Zugang zum Konto', 'de', 'transit'),
        ('Our business plan', 'en', 'transit'),
      ];
      for (final (text, lang, id) in neg) {
        expect(
          topicIntegrationsIn(text, languageTag: lang),
          isNot(contains(id)),
          reason: text,
        );
      }
      expect(
        topicIntegrationsIn('Gibt es Nachrichten?', languageTag: 'de'),
        contains('web'),
      );
    });

    group('ganze Wörter', () {
      const cases = <(String, String, String, bool)>[
        ('Wo ist der Zugang zum Keller?', 'de', 'transit', false),
        ('Wann kommt der Zug?', 'de', 'transit', true),
        ('Wann fährt der nächste Zug?', 'de', 'transit', true),
        ('Die nächsten Züge nach Köln', 'de', 'transit', true),
        ('Das ist bahnbrechend', 'de', 'transit', false),
        ('Wann kommt die Bahn?', 'de', 'transit', true),
        ('Wo ist der Bahnsteig?', 'de', 'transit', true),
        ('Wo ist der Busch?', 'de', 'transit', false),
        ('Kommt der Bus pünktlich?', 'de', 'transit', true),
        ('Das wird nichts bringen', 'de', 'bring', false),
        ('Setz Milch auf Bring', 'de', 'bring', true),
        ('buy a trampoline', 'en', 'transit', false),
        ('when is the next tram', 'en', 'transit', true),
        ('Are the trams running?', 'en', 'transit', true),
        ('My training starts at six', 'en', 'transit', false),
        ('When does my train leave?', 'en', 'transit', true),
        ('The business is closed', 'en', 'transit', false),
        ('A smooth transition', 'en', 'transit', false),
        ('Maple syrup pancakes', 'en', 'maps', false),
        ('Maple syrup pancakes', 'en', 'waze', false),
        ('Show it on the map', 'en', 'maps', true),
        ('Open maps', 'en', 'waze', true),
        ('où garer la voiture', 'fr', 'transit', false),
        ('Il est dans le garage', 'fr', 'transit', false),
        ('à quelle gare', 'fr', 'transit', true),
        ('Les gares de Paris', 'fr', 'transit', true),
        ('Le métronome est trop rapide', 'fr', 'transit', false),
        ('Le prochain métro', 'fr', 'transit', true),
        ('Ma collègue arrive', 'fr', 'clipboard', false),
        ('Colle le texte', 'fr', 'clipboard', true),
      ];
      for (final (text, lang, id, hit) in cases) {
        test('„$text“ ($lang) ${hit ? '→' : '↛'} $id', () {
          final found = topicIntegrationsIn(text, languageTag: lang);
          expect(found, hit ? contains(id) : isNot(contains(id)));
        });
      }

      test('ohne Markierung weiter Wortanfang', () {
        const topics = {
          'notes': ['notiz'],
          'x': ['weck mich'],
        };
        expect(topicIntegrationsWith('Lies meine Notizen', topics), ['notes']);
        expect(topicIntegrationsWith('Weckt mich bald', topics), ['x']);
        expect(
          topicIntegrationsIn(
            'Schreib das in meine Notizen',
            languageTag: 'de',
          ),
          contains('obsidian'),
        );
      });

      test('Mehrwortphrase: Markierung je Wort', () {
        const topics = {
          'a': ['zug= nach'],
          'b': ['der zug='],
        };
        expect(topicIntegrationsWith('Zug nach Bonn', topics), ['a']);
        expect(topicIntegrationsWith('Zug nachts', topics), ['a']);
        expect(topicIntegrationsWith('Zugang nach Bonn', topics), isEmpty);
        expect(topicIntegrationsWith('Derzeit der Zug', topics), ['b']);
        expect(topicIntegrationsWith('Derzeit der Zugang', topics), isEmpty);
      });

      test('mit Akzent- und Umlautfaltung', () {
        const topics = {
          'a': ['gare='],
          'b': ['zuge='],
          'c': ['tete='],
          'd': ['Straße='],
        };
        expect(topicIntegrationsWith('La Gare', topics), ['a']);
        expect(topicIntegrationsWith('Garé', topics), ['a']);
        expect(topicIntegrationsWith('Die Züge', topics), ['b']);
        expect(topicIntegrationsWith('Zügel', topics), isEmpty);
        expect(topicIntegrationsWith('En tête', topics), ['c']);
        expect(topicIntegrationsWith('Têtes', topics), isEmpty);
        expect(topicIntegrationsWith('Die Strasse', topics), ['d']);
        expect(topicIntegrationsWith('Straßenbahn', topics), isEmpty);
      });
    });

    test('topicStems trennt die Markierung vor dem Falten', () {
      expect(topicStems('Der Zug='), [
        (text: 'der', whole: false),
        (text: 'zug', whole: true),
      ]);
      expect(topicStems("qu'est="), [
        (text: 'qu', whole: false),
        (text: 'est', whole: true),
      ]);
      expect(topicStems('='), isEmpty);
      expect(containsTopicStems(['zug'], const []), isFalse);
    });

    test('Wortanfang, nicht Wortmitte', () {
      expect(
        topicIntegrationsIn('Eine Ruine', languageTag: 'de'),
        isNot(contains('alarms')),
      );
      expect(topicIntegrationsIn('Das Handtuch', languageTag: 'de'), isEmpty);
    });
  });
}
