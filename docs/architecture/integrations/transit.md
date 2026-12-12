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
| DB-Abfahrtstafel (optional) | Port `RailBoardService` (`rail_board_service.dart`), Adapter `DbTimetablesService` (`db_timetables_service.dart`), Fake `FakeRailBoardService`; Zugang `SecretStoreDbTimetablesSecrets`, Provider `dbTimetablesSecretsProvider`/`railBoardCheckProvider` in `app/lib/di/transit.dart` |

## Tools

| Tool | Risiko | Zweck |
| --- | --- | --- |
| `transit__connections` | read | Verbindungen von A (oder „hier“) nach B |
| `transit__departures` | read | Abfahrtstafel einer Haltestelle |
| `transit__train_status` | read | Verspätung, letzter und nächster Halt eines Zugs, gesucht in Abfahrten und Ankünften eines Bahnhofs (auch Züge, die dort enden) |

Alle drei sind `NoNetworkTarget` (Argumente gehen nur an den eingestellten Dienst) und `TrustedContentSource`. `sensitive: false`: Start, Ziel und Uhrzeit gehen an den Dienst, an Cloud-Modelle jeder Stufe dürfen die Tools.

## Datenfluss

1. Das Modell ruft ein Tool mit Haltestellennamen oder ohne („hier“).
2. Haltestelle: aus der Frage (Suche beim Dienst, erster Treffer), sonst bei Verbindungen die nächste Haltestelle zur GPS-Position, sonst die Heimathaltestelle (bei Abfahrten und Zugstatus zuerst die Heimathaltestelle, dann GPS).
3. Uhrzeit: „HH:mm“ ohne Datum gilt heute, solange sie höchstens 60 min zurückliegt, sonst morgen (Wanduhrzeit des Folgetags in der Gerätezone, auch über Sommerzeitwechsel); ISO mit Datum unverändert. Liegt die Zeit nicht auf heute, nennt die Antwort den Tag („morgen, 17:30“).
4. Zugstatus: Abfahrten und Ankünfte des Bezugshalts parallel (je Zeitscheibe, je Anfrage 8 s); ein Zug nur mit Ankunft endet dort („endet in …“ mit Ankunft und Gleis), ein durchfahrender Zug zählt über die `tripId` einmal.
5. Der Dienst liefert Fahrplandaten; die Antwort steht als `<transit_data …>` im Gespräch, Namen maskiert.

**An den Dienst gehen:** Suchtexte für Haltestellen, Haltestellen-IDs, gewünschte Uhrzeit, Zugnummer (über die Abfahrtstafel), bei GPS nur auf zwei Nachkommastellen gerundete Koordinaten (Rahmen um den Punkt, mindestens etwa 1,5 km in jede Richtung). Jede Anfrage trägt den User-Agent `Wendelin/<Version> (+Projektseite)` ohne persönliche Daten. Kein Schlüssel, keine Kennung des Geräts.

## DB-Abfahrtstafel (optional)

Mit eigenem Zugang des Nutzers zur DB Timetables API (DB API Marketplace) ergänzen die Tools Gleise, Gleiswechsel und Ausfälle an DB-Bahnhöfen; ohne Zugang gilt nur Transitous, und an die DB geht keine Anfrage.

- **Zugang:** Client-ID und API-Key nur im `SecretStore`, Namensraum `transit.db.` (`client_id`, `api_key`), nie in `AppSettings`, Logs oder Fehlertexten. Die Einstellungsseite hat den Abschnitt „DB-Abfahrtstafel (optional)“ mit Speichern, Prüfen (eine Abfrage an einem festen Bahnhof, ohne zu speichern) und Entfernen. Der Adapter liest den Zugang bei jeder Anfrage.
- **Abfragen:** `station/<Name>` (Bahnhof zum Namen der Transitous-Haltestelle), `plan/<EVA>/<JJMMTT>/<HH>` je Plan-Stunde und `fchg/<EVA>` (Änderungen), zusammengeführt über die Halt-ID. Cache: Bahnhof und Plan 1 h, Änderungen 30 s.
- **Zeitgrenze:** Die DB-Abfrage läuft parallel zu Transitous und hat eigene 6 s (`TransitIntegration.railBoardTimeout`); danach antworten die Tools ohne DB-Daten. Fehler der DB (auch unlesbare Antworten oder ein nicht lesbarer Zugang) werden nie zum Tool-Fehler; ein Abbruch gilt über das Abbruch-Token des Tool-Aufrufs. Nur ein abgelehnter Zugang (401/403) erscheint als Hinweis in der Antwort.
- **Zuordnung:** Eine Transitous-Abfahrt bekommt den DB-Eintrag mit gleicher Kategorie und Zugnummer (sonst gleicher Kategorie und Linie) und einer Planzeit innerhalb von ± 2 min. `transit__departures` fragt die Tafel von t − 2 min bis t + 2 h; `transit__train_status` sucht den Zug zuerst in der DB-Tafel und nimmt Zeit und Verspätung aus der DB, wenn Transitous den Zug nicht kennt. Endet ein Zug am Bahnhof (`ar` ohne `dp`), liefert die DB einen Ankunftseintrag, der nur der Transitous-Ankunft zugeordnet wird (Gleiswechsel der Ankunft); Abfahrtstafeln bekommen ihn nicht.
- **An die DB gehen:** Bahnhofsname, EVA-Nummer, Datum und Stunde, dazu Client-ID und API-Key als Header. Keine Position.

## Standortregeln

- Nur mit Haken „GPS-Position verwenden“ (`TransitConfig.useGps`, Standard aus). Die Berechtigung fragt die Seite beim Anhaken (Erklärung, dann `LocationPort.requestPermission`), nie beim Start; verweigert zeigt die Seite den Weg in die Android-Einstellungen.
- `transitLocationPortProvider` liest die Position bei jeder Frage neu (12 s Zeitlimit, Abbruch), über `platformPortsProvider.location`, unabhängig davon, ob die Integration `location` eingeschaltet ist.
- Abfluss-Schutz wie beim Wetter (ADR 0023, `docs/architecture/privacy.md`): Position nur, wenn das Ziel der Frage die Mindeststufe für sensible Daten erreicht (Standard `tee`) oder `location` als nicht sensibel markiert ist. Sonst, ohne Berechtigung oder ohne Fix `null`, nie ein Fehler; dann gilt die Heimathaltestelle.
- Die nächste Haltestelle wählt das Gerät mit der genauen Position. Koordinaten, Haltestellen und Ziele stehen nie in Logs oder Fehlertexten.

## Cache

Im Dienst, je Anfrage: Haltestellensuche und Haltestellen in der Nähe 24 h, Verbindungen 60 s, Abfahrten und Ankünfte 30 s (Ankünfte mit eigenem Schlüssel über `arriveBy`), Fahrtverlauf 30 s. Eine neue Dienst-Adresse baut den Dienst (und damit den Cache) neu.

## Quellenpflicht

Transitous verlangt die Nennung der Datenquellen. Die Einstellungsseite zeigt „Fahrplandaten: Transitous und Datenquellen, Kartendaten © OpenStreetMap-Mitwirkende“ mit Link auf `https://transitous.org/sources/` (UI der App, kein Modelltext). Der Abschnitt der DB-Abfahrtstafel nennt die Deutsche Bahn als Quelle.

## Grenzen

- Kein Zug ohne Bahnhof: `transit__train_status` sucht in Abfahrten und Ankünften eines Bezugshalts (genannt, sonst Heimathaltestelle oder nächste Haltestelle), eine Suche nur nach Zugnummer bietet die API nicht.
- Gleiswechsel nur, wenn die Datenquelle sie liefert (in Deutschland die DB-Abfahrtstafel, nur mit eigenem Zugang).
