#!/usr/bin/env bash
# Gerätetests der CI-Liste (tool/e2e_ci.yaml, Abschnitt `ci`) auf einem bereits
# laufenden Emulator, für Linux-Runner und lokal (Linux, macOS).
#
#   tool/e2e_ci.sh [<datei>_e2e_test.dart …]
#
# Ohne Argumente laufen alle Tests der Liste in ihrer Reihenfolge, mit
# Argumenten nur diese (sie müssen auf der Liste stehen). Jeder Test läuft
# einzeln über tool/e2e_android.sh (Kalender, Berechtigungen, Dateiauswahl,
# Fake-Server und Host-Aufträge kommen von dort), der Emulator bleibt dabei
# stehen (E2E_KEEP_EMULATOR=1): Starten und Beenden ist Sache des Aufrufers.
#
# Gerät: DEVICE (emulator-NNNN), sonst der einzige laufende `emulator-*`.
# Echte Geräte werden abgelehnt (Seriennummer emulator-* und ro.kernel.qemu=1),
# E2E_ALLOW_DEVICE, WENDELIN_LIVE und Schlüssel aus der Umgebung werden nicht
# weitergegeben.
#
# Sprachmodelle: Tests mit `models: true` brauchen Whisper base/small und
# Silero VAD. WENDELIN_MODELS=<dir> nimmt einen vorhandenen Ordner, sonst
# lädt das Skript die Dateien aus dem Modellkatalog der App
# (packages/wendelin_voice/…/speech_model_catalog.dart, SHA-256 geprüft) nach
# E2E_MODELS_DIR (Standard ~/.cache/wendelin-e2e-models, wiederverwendbar).
#
# Ausgabe: je Test eine Zeile „grün“/„rot“ mit Dauer, bei Rot die letzten
# E2E_TAIL Zeilen (Standard 40) des Logs. Exit-Code 1, wenn ein Test rot ist.
# Artefakte in E2E_ARTIFACTS (Standard ${TMPDIR:-/tmp}/wendelin-e2e-ci):
# <test>.log je Test und junit.xml.
#
# Umgebungsvariablen: ANDROID_SDK_ROOT, sonst ANDROID_HOME (Standard
# ~/Library/Android/sdk), E2E_LANG (an e2e_android.sh, Standard de).
# Überschreibbar (Selbsttest tool/src/e2e_ci_sh_self_test.dart): ADB,
# E2E_RUNNER (statt tool/e2e_android.sh).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
ADB="${ADB:-$SDK/platform-tools/adb}"
ARTIFACTS="${E2E_ARTIFACTS:-${TMPDIR:-/tmp}/wendelin-e2e-ci}"
TAIL="${E2E_TAIL:-40}"
RUNNER="${E2E_RUNNER:-$ROOT/tool/e2e_android.sh}"

die() {
  echo "e2e_ci: $*" >&2
  exit 1
}

# Nie weiterreichen: Freigabe echter Geräte, Live-Läufe, Schlüssel, Daten stehen lassen.
unset E2E_ALLOW_DEVICE WENDELIN_LIVE ANTHROPIC_API_KEY WENDELIN_KEEP E2E_SCRIPTS
export E2E_KEEP_EMULATOR=1

[ -x "$ADB" ] || die "adb nicht gefunden: $ADB (ANDROID_SDK_ROOT oder ANDROID_HOME setzen)"

# 1. Gerät: DEVICE oder der einzige laufende Emulator.
if [ -z "${DEVICE:-}" ]; then
  emus="$("$ADB" devices | awk 'NR>1 && $1 ~ /^emulator-/ && $2=="device" {print $1}')"
  n="$(printf '%s' "$emus" | grep -c . || true)"
  [ "$n" = 1 ] || die "erwartet genau einen laufenden Emulator, gefunden: $n. DEVICE=emulator-NNNN setzen."
  DEVICE="$emus"
fi
case "$DEVICE" in
  emulator-[0-9]*) ;;
  *) die "$DEVICE ist kein Emulator (nur emulator-NNNN)." ;;
esac
export DEVICE ANDROID_SERIAL="$DEVICE"
# shellcheck source=tool/android_device.sh
. "$ROOT/tool/android_device.sh"
is_emulator || die "$DEVICE meldet nicht ro.kernel.qemu=1 – echte Geräte sind ausgeschlossen."
[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ] ||
  die "$DEVICE ist nicht hochgefahren (sys.boot_completed)."

# 2. Liste (prüft zugleich die Vollständigkeit von tool/e2e_ci.yaml).
list="$(cd "$ROOT" && dart run tool/check_e2e_ci.dart --list)" ||
  die "tool/e2e_ci.yaml ist nicht in Ordnung (dart run tool/check_e2e_ci.dart)."
TESTS=()
NEEDS=()
while read -r t m; do
  [ -n "$t" ] || continue
  if [ $# -gt 0 ]; then
    want=0
    for a in "$@"; do [ "$(basename "$a")" = "$t" ] && want=1; done
    [ "$want" = 1 ] || continue
  fi
  TESTS+=("$t")
  NEEDS+=("$m")
done <<<"$list"
for a in "$@"; do
  grep -q "^$(basename "$a") " <<<"$list" || die "$(basename "$a") steht nicht in der CI-Liste."
done
[ ${#TESTS[@]} -gt 0 ] || die "keine Tests ausgewählt."

# 3. Sprachmodelle, falls ein ausgewählter Test sie braucht.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}
MODELS=""
case " ${NEEDS[*]} " in
  *" 1 "*)
    if [ -n "${WENDELIN_MODELS:-}" ]; then
      MODELS="$WENDELIN_MODELS"
    else
      MODELS="${E2E_MODELS_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/wendelin-e2e-models}"
      files="$(cd "$ROOT" && dart run tool/check_e2e_ci.dart --models)" ||
        die "Modellkatalog nicht lesbar."
      while read -r id name sha url; do
        [ -n "$id" ] || continue
        f="$MODELS/$id/$name"
        if [ -f "$f" ] && [ "$(sha256_of "$f")" = "$sha" ]; then continue; fi
        echo "Lade Modell $id/$name …"
        mkdir -p "$MODELS/$id"
        rm -f "$f"
        if ! curl -fsSL --retry 2 -o "$f.part" "$url" ||
          [ "$(sha256_of "$f.part")" != "$sha" ]; then
          rm -f "$f.part"
          die "Modell $id/$name nicht ladbar oder SHA-256 falsch ($url)."
        fi
        mv "$f.part" "$f"
      done <<<"$files"
    fi
    ;;
esac

# 4. Tests, je einzeln über e2e_android.sh.
mkdir -p "$ARTIFACTS"
xml_escape() {
  tr -d '\000-\010\013\014\016-\037' |
    sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}
CASES="$ARTIFACTS/.cases.xml"
: >"$CASES"
green=0
red=0
RED=()
echo "e2e_ci: ${#TESTS[@]} Tests auf $DEVICE, Logs in $ARTIFACTS"
for i in "${!TESTS[@]}"; do
  t="${TESTS[$i]}"
  log="$ARTIFACTS/${t%.dart}.log"
  t0=$SECONDS
  st=0
  if [ "${NEEDS[$i]}" = 1 ]; then
    WENDELIN_MODELS="$MODELS" bash "$RUNNER" "integration_test/$t" \
      >"$log" 2>&1 </dev/null || st=$?
  else
    env -u WENDELIN_MODELS bash "$RUNNER" "integration_test/$t" \
      >"$log" 2>&1 </dev/null || st=$?
  fi
  dt=$((SECONDS - t0))
  if [ "$st" = 0 ]; then
    green=$((green + 1))
    printf 'grün  %-46s %4ss\n' "$t" "$dt"
    printf '  <testcase classname="e2e" name="%s" time="%s"/>\n' "$t" "$dt" >>"$CASES"
  else
    red=$((red + 1))
    RED+=("$t")
    printf 'rot   %-46s %4ss (Exit %s, Log %s)\n' "$t" "$dt" "$st" "$log"
    tail -n "$TAIL" "$log" | cut -c 1-300 | sed 's/^/    | /'
    {
      printf '  <testcase classname="e2e" name="%s" time="%s">\n' "$t" "$dt"
      printf '    <failure message="Exit %s">' "$st"
      tail -n "$TAIL" "$log" | cut -c 1-300 | xml_escape
      printf '</failure>\n  </testcase>\n'
    } >>"$CASES"
  fi
done
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  printf '<testsuite name="e2e_ci" tests="%s" failures="%s">\n' "${#TESTS[@]}" "$red"
  cat "$CASES"
  echo '</testsuite>'
} >"$ARTIFACTS/junit.xml"
rm -f "$CASES"
echo "e2e_ci: $green grün, $red rot${RED[*]:+ (${RED[*]})}"
[ "$red" = 0 ]
