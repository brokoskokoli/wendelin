// Gate-Schritt: jede Gerätetest-Datei app/integration_test/*_e2e_test.dart
// steht genau einmal in tool/e2e_ci.yaml, unter `ci` oder unter `excluded`
// mit Grund (tool/src/e2e_ci_list.dart).
//
//   dart run tool/check_e2e_ci.dart          prüfen
//   dart run tool/check_e2e_ci.dart --list   CI-Liste für tool/e2e_ci.sh:
//                                            je Zeile "<datei> <0|1>" (1 = Modelle)
//   dart run tool/check_e2e_ci.dart --models Sprachmodelle der Tests mit
//                                            `models: true` aus dem Katalog der App:
//                                            je Zeile "<id> <datei> <sha256> <url>"
import 'dart:io';

import 'src/e2e_ci_list.dart';

const _listPath = 'tool/e2e_ci.yaml';
const _testDir = 'app/integration_test';
const _catalog =
    'packages/wendelin_voice/lib/src/models/speech_model_catalog.dart';

/// Modelle, die tool/e2e_android.sh mit WENDELIN_MODELS verlangt.
const e2eModelIds = ['whisper-base', 'whisper-small', 'silero-vad'];

void main(List<String> args) {
  if (args.contains('--models')) {
    final source = File(_catalog).readAsStringSync();
    for (final f in catalogFiles(source, e2eModelIds)) {
      stdout.writeln('${f.id} ${f.name} ${f.sha256} ${f.url}');
    }
    return;
  }
  final file = File(_listPath);
  if (!file.existsSync()) {
    stderr.writeln('check_e2e_ci: $_listPath fehlt');
    exitCode = 1;
    return;
  }
  final list = parseE2eCi(file.readAsStringSync());
  final tests = Directory(_testDir)
      .listSync()
      .whereType<File>()
      .map((f) => f.uri.pathSegments.last)
      .where((n) => n.endsWith('_e2e_test.dart'))
      .toSet();
  final problems = checkE2eCi(list, tests);
  if (problems.isNotEmpty) {
    for (final p in problems) {
      stderr.writeln('check_e2e_ci: $p');
    }
    exitCode = 1;
    return;
  }
  if (args.contains('--list')) {
    for (final e in list.entries.where((e) => e.section == 'ci')) {
      stdout.writeln('${e.test} ${e.models ? 1 : 0}');
    }
    return;
  }
  final ci = list.entries.where((e) => e.section == 'ci').length;
  stdout.writeln(
    'check_e2e_ci: ok (${tests.length} Tests, $ci in der CI, '
    '${tests.length - ci} ausgeschlossen)',
  );
}
