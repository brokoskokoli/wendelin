// Liste der Gerätetests für die CI (`tool/e2e_ci.yaml`): Einlesen und
// Abgleich mit den Testdateien unter `app/integration_test/`.
//
// Das Root-Paket hat keine YAML-Abhängigkeit; die Datei hat darum ein festes,
// schlichtes Format (siehe Kopf von `tool/e2e_ci.yaml`), das hier Zeile für
// Zeile gelesen wird. Abweichungen sind Fehler, keine stillen Auslassungen.

/// Erlaubte Gründe für einen Ausschluss.
const e2eExcludeReasons = {
  'Mikrofon',
  'Live-Schlüssel',
  'Netz',
  'Fremd-App',
  'echtes Gerät',
  'Weckwort-Modell',
  'Modell',
  'Host-Vorbereitung',
  'Zeitabhängig',
};

/// Ein Eintrag der Liste.
final class E2eEntry {
  E2eEntry(this.section, this.test, this.line);

  /// `ci` oder `excluded`.
  final String section;

  /// Dateiname unter `app/integration_test/`.
  final String test;

  /// Zeile in der Datei (ab 1) für Meldungen.
  final int line;
  bool models = false;
  String? reason;
  String? why;
}

/// Ergebnis von [parseE2eCi]: Einträge in Dateireihenfolge und Formfehler.
typedef E2eCiList = ({List<E2eEntry> entries, List<String> problems});

final _section = RegExp(r'^(ci|excluded):\s*$');
final _item = RegExp(r'^  - test: (\S+)\s*$');
final _field = RegExp(r'^    (models|reason|why): (.+)$');

/// Liest den Inhalt von `tool/e2e_ci.yaml`.
E2eCiList parseE2eCi(String text) {
  final entries = <E2eEntry>[];
  final problems = <String>[];
  String? section;
  E2eEntry? cur;
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final raw = lines[i];
    final n = i + 1;
    if (raw.trim().isEmpty || raw.trimLeft().startsWith('#')) continue;
    if (_section.firstMatch(raw) case final m?) {
      section = m[1];
      cur = null;
      continue;
    }
    if (_item.firstMatch(raw) case final m?) {
      if (section == null) {
        problems.add('Zeile $n: Eintrag vor `ci:`/`excluded:`');
        continue;
      }
      cur = E2eEntry(section, m[1]!, n);
      entries.add(cur);
      continue;
    }
    if (_field.firstMatch(raw) case final m?) {
      if (cur == null) {
        problems.add('Zeile $n: Feld ohne Eintrag');
        continue;
      }
      final value = m[2]!.trim();
      switch (m[1]) {
        case 'models':
          if (value != 'true' && value != 'false') {
            problems.add('Zeile $n: models muss true oder false sein');
          }
          cur.models = value == 'true';
        case 'reason':
          cur.reason = value;
        case 'why':
          cur.why = value;
      }
      continue;
    }
    problems.add('Zeile $n: unbekanntes Format: "${raw.trim()}"');
  }
  return (entries: entries, problems: problems);
}

/// Prüft [list] gegen die Testdateien [tests] (nur Dateinamen).
List<String> checkE2eCi(E2eCiList list, Set<String> tests) {
  final out = [...list.problems];
  final seen = <String, E2eEntry>{};
  for (final e in list.entries) {
    final where = 'Zeile ${e.line} (${e.test})';
    if (seen[e.test] case final prev?) {
      out.add('$where: doppelt, schon in Zeile ${prev.line} (${prev.section})');
    }
    seen[e.test] = e;
    if (!tests.contains(e.test)) {
      out.add('$where: keine Datei app/integration_test/${e.test}');
    }
    if (e.why == null || e.why!.isEmpty) out.add('$where: why fehlt');
    if (e.section == 'excluded') {
      if (e.reason == null) {
        out.add('$where: reason fehlt');
      } else if (!e2eExcludeReasons.contains(e.reason)) {
        out.add(
          '$where: reason "${e.reason}" unbekannt '
          '(erlaubt: ${e2eExcludeReasons.join(', ')})',
        );
      }
      if (e.models) out.add('$where: models nur unter ci');
    } else if (e.reason != null) {
      out.add('$where: reason nur unter excluded');
    }
  }
  final missing = tests.difference(seen.keys.toSet()).toList()..sort();
  for (final t in missing) {
    out.add(
      '$t fehlt in tool/e2e_ci.yaml (unter ci oder excluded mit reason eintragen)',
    );
  }
  return out;
}

/// Eine Modelldatei aus dem Katalog der App.
typedef CatalogFile = ({String id, String name, String url, String sha256});

final _const = RegExp(r"^const (_\w+) =\s*((?:'[^']*'\s*)+);", multiLine: true);
final _literal = RegExp(r"'([^']*)'");
final _file = RegExp(
  r"ModelFile\(\s*name: '([^']+)',\s*url: '([^']+)',"
  r"[^)]*?sha256:\s*(?:'([0-9a-f]{64})'|(_\w+))\s*,?\s*\)",
);

/// Liest die Dateien der Modelle [ids] aus `speech_model_catalog.dart`
/// ([source]): Name, URL (Konstanten eingesetzt) und SHA-256. Fehlt ein Modell
/// oder lässt sich ein Eintrag nicht auflösen, wirft die Funktion.
List<CatalogFile> catalogFiles(String source, List<String> ids) {
  final consts = {
    for (final m in _const.allMatches(source))
      m[1]!: _literal.allMatches(m[2]!).map((l) => l[1]).join(),
  };
  String resolve(String s) => s.replaceAllMapped(
    RegExp(r'\$(_\w+)'),
    (m) => consts[m[1]] ?? (throw FormatException('Konstante ${m[1]} fehlt')),
  );
  final out = <CatalogFile>[];
  for (final id in ids) {
    final start = source.indexOf("id: '$id',");
    if (start < 0) throw FormatException('Modell $id nicht im Katalog');
    final next = source.indexOf('static const', start);
    final block = source.substring(start, next < 0 ? source.length : next);
    final files = _file.allMatches(block).toList();
    if (files.isEmpty) throw FormatException('Modell $id ohne Dateien');
    for (final f in files) {
      final sha = f[3] ?? consts[f[4]];
      final url = resolve(f[2]!);
      if (sha == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
        throw FormatException('SHA-256 von $id/${f[1]} nicht lesbar');
      }
      if (!url.startsWith('https://')) {
        throw FormatException('URL von $id/${f[1]} nicht https');
      }
      out.add((id: id, name: f[1]!, url: url, sha256: sha));
    }
  }
  return out;
}
