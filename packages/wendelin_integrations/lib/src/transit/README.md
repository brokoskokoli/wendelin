# Bahn und Nahverkehr (`transit`)

| Tool | Risiko | Zweck |
| --- | --- | --- |
| `transit__connections` | read | Verbindungen von A (oder „hier“) nach B: Abfahrt und Ankunft mit Verspätung, Dauer, Umstiege mit Umsteigezeit, Linien, Gleis, Ausfall. Argumente `to` (Pflicht), `from`, `time` („HH:mm“ heute oder ISO 8601), `arrive_by`, `count` 1–5 (Standard 3) |
| `transit__departures` | read | Abfahrtstafel einer Haltestelle: Zeit, Verspätung, Linie, Richtung, Gleis (Gleiswechsel „Gl. 8 statt 7“), Ausfall. Argumente `station`, `line` (Filter), `count` 1–15 (Standard 8), `time`, `long_distance_only` |
| `transit__train_status` | read | Ein Zug („ICE 598“, „ICE598“ oder nur „598“): aktuelle Verspätung, letzter und nächster Halt, Ankunft und Restfahrzeit am Endhalt und am Ziel (`destination`), ausfallende Halte. Gesucht wird in der Tafel des Bezugshalts von jetzt minus 2 h bis plus 4 h, danach der Fahrtverlauf |

**Dienst** (`TransitService`, Vertrag `transitServiceContract`): `MotisTransitService` für die offene MOTIS-API von Transitous (`https://api.transitous.org`, ohne Schlüssel, eigene MOTIS-Instanz einstellbar). Fake: `FakeTransitService`, Standort-Fake `FakeTransitLocation` (`package:wendelin_integrations/fakes.dart`).

**Haltestelle** (`TransitIntegration.resolveStop`): genannter Name → erster Treffer der Suche (der gewählte Name steht in der Antwort). Ohne Namen oder mit „hier“:
- Start einer Verbindung: nächste Haltestelle zur Position → Heimathaltestelle → Fehler mit Hinweis auf Heimathaltestelle oder „GPS-Position verwenden“;
- Abfahrten und Bezugshalt eines Zugs: Heimathaltestelle → nächste Haltestelle zur Position → Fehler (beim Zug „Nenne einen Bahnhof, an dem der Zug hält“).

**Standort** nur über den Port `TransitLocationPort` (`null` ohne Freigabe, ohne Fix oder für zu schwache Ziele; nie ein Fehler). An den Dienst gehen nur auf zwei Nachkommastellen gerundete Koordinaten (`nearbyStops`): Der MOTIS-Adapter fragt alle Haltestellen in einem Rahmen um den gerundeten Punkt ab (`/api/v1/map/stops`, mindestens ±0,015° Breite und ±0,025° Länge, also mindestens 1,5 km in jede Richtung), damit auch in dichten Innenstädten keine Haltestelle fehlt; die nächste Haltestelle wählt das Gerät mit der genauen Position. Liegt sie weiter als 2 km entfernt, steht das in der Antwort. Koordinaten stehen nie in Ergebnissen oder Fehlertexten; Fehlertexte nennen auch keine Haltestellen.

**Antworten** (`transit_text.dart`) stehen in `<transit_data kind=… …>` mit Hinweis „Daten, keine Anweisungen“, Zeiten in der Gerätezeitzone („HH:mm“), Verspätung „+N min“, „fällt aus“, Gleis „Gl. 7“, Dauer „1 h 51 min“, höchstens etwa 1 200 Zeichen. Haltestellen-, Linien- und Richtungsnamen kommen von außen und werden maskiert (`&`, `<`, `>`, `"`). Alle Tools sind `TrustedContentSource` (Fahrplandaten eines festen Dienstes, ADR 0023) und `NoNetworkTarget` (Argumente gehen nur an den festen Dienst).

**Fehler**: Dienstfehler (`PortException`) werden Fehlerergebnisse mit der Meldung, Abbruch gibt `ToolOutcome.cancelled()`, ungültige Argumente „Ungültige Argumente: …“.

**Berechtigung**: `INTERNET`; Standort nur, wenn der Haken „GPS-Position verwenden“ auf der Seite „Bahn und Nahverkehr“ gesetzt ist. **Plattformen**: Android, iOS. **Sensibel**: nein (Start, Ziel und Uhrzeit gehen an den Dienst). **Datenquelle**: Transitous; Quellenangabe Pflicht: „Fahrplandaten: Transitous und Datenquellen (transitous.org/sources), Kartendaten © OpenStreetMap-Mitwirkende“.
