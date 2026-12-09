// Selbsttests von src/e2e_ci_list.dart.
import 'dart:io';

import 'e2e_ci_list.dart';
import 'self_check.dart';

const _ok = '''
# Kopf
ci:
  - test: a_e2e_test.dart
    why: Fake
  - test: b_e2e_test.dart
    models: true
    why: WAV

excluded:
  - test: c_e2e_test.dart
    reason: Mikrofon
    why: echtes Mikrofon
''';

const _tests = {'a_e2e_test.dart', 'b_e2e_test.dart', 'c_e2e_test.dart'};

List<String> _check(String text, [Set<String> tests = _tests]) =>
    checkE2eCi(parseE2eCi(text), tests);

bool _has(List<String> problems, String part) =>
    problems.any((p) => p.contains(part));

void e2eCiListChecks(SelfCheck t) {
  t.group('e2e_ci.yaml');
  t.eq(_check(_ok), <String>[], 'gültige Liste');
  final parsed = parseE2eCi(_ok).entries;
  t.eq(parsed.map((e) => '${e.section}:${e.test}:${e.models}').toList(), [
    'ci:a_e2e_test.dart:false',
    'ci:b_e2e_test.dart:true',
    'excluded:c_e2e_test.dart:false',
  ], 'Einträge in Dateireihenfolge, models gelesen');
  t.isTrue(
    _has(_check(_ok, {..._tests, 'd_e2e_test.dart'}), 'd_e2e_test.dart fehlt'),
    'neuer Test ohne Eintrag wird gemeldet',
  );
  t.isTrue(
    _has(_check(_ok, {'a_e2e_test.dart', 'b_e2e_test.dart'}), 'keine Datei'),
    'Eintrag ohne Datei wird gemeldet',
  );
  final twice = _ok.replaceFirst(
    'c_e2e_test.dart\n    reason',
    'a_e2e_test.dart\n    reason',
  );
  t.isTrue(_has(_check(twice), 'doppelt'), 'doppelter Eintrag (ci + excluded)');
  t.isTrue(
    _has(
      _check(_ok.replaceFirst('    reason: Mikrofon\n', '')),
      'reason fehlt',
    ),
    'Ausschluss ohne Grund',
  );
  t.isTrue(
    _has(_check(_ok.replaceFirst('Mikrofon', 'keine Lust')), 'unbekannt'),
    'unbekannter Grund',
  );
  t.isTrue(
    _has(_check(_ok.replaceFirst('    why: Fake\n', '')), 'why fehlt'),
    'Eintrag ohne Begründung',
  );
  t.isTrue(
    _has(_check(_ok.replaceFirst('models: true', 'models: ja')), 'models muss'),
    'models nur true/false',
  );
  t.isTrue(
    _has(_check('${_ok}foo: bar\n'), 'unbekanntes Format'),
    'unbekannte Zeile wird gemeldet',
  );
  t.isTrue(
    _has(_check(_ok.replaceFirst('ci:\n', '')), 'vor `ci:`'),
    'Eintrag ohne Abschnitt',
  );
}

void e2eCatalogChecks(SelfCheck t) {
  t.group('e2e_ci Modellkatalog');
  final src = r'''
const _base =
    'https://example.invalid/a/'
    'b';
const _sha = '1111111111111111111111111111111111111111111111111111111111111111';
  static const one = SpeechModel(
    id: 'one',
    files: [
      ModelFile(
        name: 'x.onnx',
        url: '$_base/x.onnx',
        sizeBytes: 1,
        sha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      ),
      ModelFile(name: 'y.txt', url: '$_base/y.txt', sizeBytes: 2, sha256: _sha),
    ],
  );
  static const two = SpeechModel(id: 'two', files: []);
''';
  final files = catalogFiles(src, ['one']);
  t.eq(files.map((f) => '${f.name} ${f.url} ${f.sha256[0]}').toList(), [
    'x.onnx https://example.invalid/a/b/x.onnx a',
    'y.txt https://example.invalid/a/b/y.txt 1',
  ], 'Dateien mit eingesetzten Konstanten');
  var threw = false;
  try {
    catalogFiles(src, ['drei']);
  } on FormatException {
    threw = true;
  }
  t.isTrue(threw, 'fehlendes Modell wirft');
  final real = catalogFiles(
    File('packages/wendelin_voice/lib/src/models/speech_model_catalog.dart')
        .readAsStringSync(),
    ['whisper-base', 'whisper-small', 'silero-vad'],
  );
  t.eq(real.length, 7, 'echter Katalog: sieben Dateien der E2E-Modelle');
}
