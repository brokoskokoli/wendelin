# Bahn und Nahverkehr (`transit`)

Verbindungen, Abfahrten und Zugstatus über die offene MOTIS-API von Transitous (`https://api.transitous.org`, ohne Schlüssel, ohne Google-Dienste). Tools, Dienst und Antwortformat: `packages/wendelin_integrations/lib/src/transit/README.md`.

| Teil | Ort |
| --- | --- |
| Tools, Dienst (`MotisTransitService`), Fakes | `packages/wendelin_integrations/lib/src/transit/` |
| Spec | `app/lib/di/integrations/transit_spec.dart` |
| Konfiguration | `app/lib/di/transit_config.dart` (`TransitConfig`, Schlüssel `transit.config` in `AppSettings`), Provider `app/lib/di/transit.dart` |
| Einstellungen | `app/lib/ui/settings/transit_screen.dart`, Route `AppRoutes.transit` |
| Texte | `app/lib/l10n/src/transit/` |
| Vertrauen | `app/test/trust/transit.json` (alle drei Tools vertrauenswürdig: Fahrplandaten eines festen Dienstes) |

## Tools

| Tool | Risiko | Zweck |
| --- | --- | --- |
| `transit__connections` | read | Verbindungen von A (oder „hier“) nach B |
| `transit__departures` | read | Abfahrtstafel einer Haltestelle |
| `transit__train_status` | read | Verspätung, letzter und nächster Halt eines Zugs, gesucht in der Tafel eines Bahnhofs |

Alle drei sind `NoNetworkTarget` (Argumente gehen nur an den eingestellten Dienst) und `TrustedContentSource`. `sensitive: false`: Start, Ziel und Uhrzeit gehen an den Dienst, an Cloud-Modelle jeder Stufe dürfen die Tools.

## Datenfluss

1. Das Modell ruft ein Tool mit Haltestellennamen oder ohne („hier“).
2. Haltestelle: aus der Frage (Suche beim Dienst, erster Treffer), sonst bei Verbindungen die nächste Haltestelle zur GPS-Position, sonst die Heimathaltestelle (bei Abfahrten und Zugstatus zuerst die Heimathaltestelle, dann GPS).
3. Der Dienst liefert Fahrplandaten; die Antwort steht als `<transit_data …>` im Gespräch, Namen maskiert.

**An den Dienst gehen:** Suchtexte für Haltestellen, Haltestellen-IDs, gewünschte Uhrzeit, Zugnummer (über die Abfahrtstafel), bei GPS nur auf zwei Nachkommastellen gerundete Koordinaten (Rahmen um den Punkt, mindestens etwa 1,5 km in jede Richtung). Jede Anfrage trägt den User-Agent `Wendelin/<Version> (+Projektseite)` ohne persönliche Daten. Kein Schlüssel, keine Kennung des Geräts.

## Standortregeln

- Nur mit Haken „GPS-Position verwenden“ (`TransitConfig.useGps`, Standard aus). Die Berechtigung fragt die Seite beim Anhaken (Erklärung, dann `LocationPort.requestPermission`), nie beim Start; verweigert zeigt die Seite den Weg in die Android-Einstellungen.
- `transitLocationPortProvider` liest die Position bei jeder Frage neu (8 s Zeitlimit, Abbruch), über `platformPortsProvider.location`, unabhängig davon, ob die Integration `location` eingeschaltet ist.
- Abfluss-Schutz wie beim Wetter (ADR 0023, `docs/architecture/privacy.md`): Position nur, wenn das Ziel der Frage die Mindeststufe für sensible Daten erreicht (Standard `tee`) oder `location` als nicht sensibel markiert ist. Sonst, ohne Berechtigung oder ohne Fix `null`, nie ein Fehler; dann gilt die Heimathaltestelle.
- Die nächste Haltestelle wählt das Gerät mit der genauen Position. Koordinaten, Haltestellen und Ziele stehen nie in Logs oder Fehlertexten.

## Cache

Im Dienst, je Anfrage: Haltestellensuche und Haltestellen in der Nähe 24 h, Verbindungen 60 s, Abfahrten 30 s, Fahrtverlauf 30 s. Eine neue Dienst-Adresse baut den Dienst (und damit den Cache) neu.

## Quellenpflicht

Transitous verlangt die Nennung der Datenquellen. Die Einstellungsseite zeigt „Fahrplandaten: Transitous und Datenquellen, Kartendaten © OpenStreetMap-Mitwirkende“ mit Link auf `https://transitous.org/sources/` (UI der App, kein Modelltext).

## Grenzen

- Kein Zug ohne Bahnhof: `transit__train_status` sucht in der Tafel eines Bezugshalts (genannt, sonst Heimathaltestelle oder nächste Haltestelle), eine Suche nur nach Zugnummer bietet die API nicht.
- Gleiswechsel nur, wenn die Datenquelle sie liefert (in Deutschland die DB-Abfahrtstafel).
