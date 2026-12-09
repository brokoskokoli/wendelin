// Selbsttests von tool/e2e_ci.sh: Fake-adb und Fake-Runner statt
// tool/e2e_android.sh, kein echter Emulator.
import 'dart:io';

import 'e2e_ci_list_self_test.dart';
import 'self_check.dart';

const _fakeAdb = r'''#!/usr/bin/env bash
d="$(dirname "$0")"
if [ "$1" = devices ]; then echo "List of devices attached"; cat "$d/devices.txt"; exit 0; fi
[ "$1" = -s ] && shift 2
case "$*" in
  "shell getprop ro.kernel.qemu") cat "$d/qemu.txt" ;;
  "shell getprop sys.boot_completed") echo 1 ;;
esac
exit 0
''';

// Schreibt je Aufruf eine Zeile nach calls.txt; rot, wenn der Testname in
// red.txt steht.
const _fakeRunner = r'''#!/usr/bin/env bash
d="$FAKE_DIR"
t="$(basename "$1")"
echo "$t models=${WENDELIN_MODELS:-} keep=${E2E_KEEP_EMULATOR:-} allow=${E2E_ALLOW_DEVICE:-} live=${WENDELIN_LIVE:-} device=$DEVICE" >>"$d/calls.txt"
for i in $(seq 1 60); do echo "Zeile $i <&>"; done
if grep -qx "$t" "$d/red.txt" 2>/dev/null; then echo "Fehler in $t"; exit 3; fi
exit 0
''';

/// Selbsttests der CI-Liste (Format, Katalog) und von tool/e2e_ci.sh.
Future<void> e2eCiChecks(SelfCheck t) async {
  e2eCiListChecks(t);
  e2eCatalogChecks(t);
  t.group('e2e_ci.sh');
  final dir = Directory.systemTemp.createTempSync('e2e_ci_selftest_');
  try {
    File('${dir.path}/adb').writeAsStringSync(_fakeAdb);
    File('${dir.path}/runner').writeAsStringSync(_fakeRunner);
    Process.runSync('chmod', ['+x', '${dir.path}/adb', '${dir.path}/runner']);
    final c = _Ci(dir.path);
    _results(t, c);
    _devices(t, c);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// Ausgabe, Exit-Code, Artefakte und Umgebung der Läufe.
void _results(SelfCheck t, _Ci c) {
  // Zwei Tests, einer rot, einer mit Modellen.
  c.reset(red: 'overlay_e2e_test.dart');
  var r = c.run(['transit_e2e_test.dart', 'overlay_e2e_test.dart']);
  t.eq(r.exitCode, 1, 'ein roter Test: Exit 1');
  final out = '${r.stdout}';
  t.isTrue(
    RegExp(r'grün +transit_e2e_test\.dart').hasMatch(out),
    'grüne Zeile je Test: $out',
  );
  t.isTrue(
    RegExp(r'rot +overlay_e2e_test\.dart .*Exit 3').hasMatch(out),
    'rote Zeile mit Exit-Code',
  );
  t.isTrue(
    out.contains('    | Fehler in overlay_e2e_test.dart') &&
        !out.contains('Zeile 20 <&>') &&
        out.contains('Zeile 60 <&>'),
    'bei Rot nur die letzten E2E_TAIL Zeilen',
  );
  t.isTrue(out.contains('1 grün, 1 rot'), 'Zusammenfassung');
  final calls = c.read('calls.txt');
  t.isTrue(
    calls.contains(
          'transit_e2e_test.dart models= keep=1 allow= live= '
          'device=emulator-5554',
        ) &&
        calls.contains('overlay_e2e_test.dart models=/m keep=1'),
    'Modelle nur für models-Tests, Emulator bleibt, keine Freigaben: $calls',
  );
  t.isTrue(
    calls.indexOf('transit') < calls.indexOf('overlay'),
    'Reihenfolge der Liste',
  );
  final junit = c.read('art/junit.xml');
  t.isTrue(
    junit.contains('tests="2" failures="1"') &&
        junit.contains('<failure message="Exit 3">') &&
        junit.contains('Zeile 60 &lt;&amp;&gt;'),
    'junit.xml mit maskiertem Fehlertext',
  );
  t.isTrue(
    File('${c.dir}/art/transit_e2e_test.log').existsSync(),
    'Log je Test im Artefakt-Ordner',
  );

  c.reset();
  r = c.run(['transit_e2e_test.dart']);
  t.eq(r.exitCode, 0, 'alles grün: Exit 0');
}

/// Geräteauswahl, Schutz vor echten Geräten, Auswahl der Tests.
void _devices(SelfCheck t, _Ci c) {
  ProcessResult r;

  c.reset(qemu: '0');
  r = c.run(['transit_e2e_test.dart']);
  t.isTrue(
    r.exitCode == 1 && '${r.stderr}'.contains('ro.kernel.qemu'),
    'Gerät ohne ro.kernel.qemu=1 wird abgelehnt',
  );
  t.eq(c.read('calls.txt'), '', 'kein Lauf auf einem echten Gerät');

  c.reset(devices: 'R58ABC\tdevice\n');
  r = c.run(['transit_e2e_test.dart'], device: 'R58ABC');
  t.isTrue(
    r.exitCode == 1 && '${r.stderr}'.contains('kein Emulator'),
    'DEVICE mit fremder Seriennummer wird abgelehnt',
  );

  c.reset(devices: 'emulator-5554\tdevice\nemulator-5556\tdevice\n');
  r = c.run(['transit_e2e_test.dart'], device: null);
  t.isTrue(
    r.exitCode == 1 && '${r.stderr}'.contains('genau einen'),
    'ohne DEVICE und mit zwei Emulatoren: Abbruch',
  );

  c.reset(devices: 'R58ABC\tdevice\nemulator-5556\tdevice\n');
  r = c.run(['transit_e2e_test.dart'], device: null);
  t.isTrue(
    r.exitCode == 0 && c.read('calls.txt').contains('device=emulator-5556'),
    'ohne DEVICE: der einzige Emulator, echtes Gerät daneben stört nicht',
  );

  c.reset();
  r = c.run(['speaker_e2e_test.dart']);
  t.isTrue(
    r.exitCode == 1 && '${r.stderr}'.contains('nicht in der CI-Liste'),
    'ausgeschlossener Test wird nicht ausgeführt',
  );
}

final class _Ci {
  _Ci(this.dir);
  final String dir;

  void reset({
    String devices = 'emulator-5554\tdevice\n',
    String qemu = '1',
    String red = '',
  }) {
    File('$dir/devices.txt').writeAsStringSync(devices);
    File('$dir/qemu.txt').writeAsStringSync('$qemu\r\n');
    File('$dir/red.txt').writeAsStringSync(red.isEmpty ? '' : '$red\n');
    File('$dir/calls.txt').writeAsStringSync('');
    final art = Directory('$dir/art');
    if (art.existsSync()) art.deleteSync(recursive: true);
  }

  String read(String name) {
    final f = File('$dir/$name');
    return f.existsSync() ? f.readAsStringSync() : '';
  }

  ProcessResult run(List<String> tests, {String? device = 'emulator-5554'}) =>
      Process.runSync(
        'bash',
        ['tool/e2e_ci.sh', ...tests],
        environment: {
          'ADB': '$dir/adb',
          'E2E_RUNNER': '$dir/runner',
          'E2E_ARTIFACTS': '$dir/art',
          'E2E_TAIL': '5',
          'FAKE_DIR': dir,
          'WENDELIN_MODELS': '/m',
          'E2E_ALLOW_DEVICE': '1',
          'WENDELIN_LIVE': '1',
          'DEVICE': ?device,
        },
        includeParentEnvironment: true,
      );
}
