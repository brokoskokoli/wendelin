import '../ha_words/de.dart';

/// German topic words per integration id (alphabetical). See README.md.
const topicWordsDe = <String, List<String>>{
  'alarms': [
    'wecker', 'alarm', 'weck mich', 'wecken', 'weckzeit', 'aufstehen', //
    'aufwachen', 'timer', 'stoppuhr', 'kurzzeitwecker', 'countdown',
  ],
  'bring': [
    'bring=', 'einkauf', 'einkaufsliste', 'einkaufszettel', 'besorg', //
    'supermarkt', 'lebensmittel', 'auf die liste',
  ],
  'calendar': [
    'kalender', 'termin', 'besprechung', 'meeting', 'verabredung', //
    'treffen mit',
    'treffen um',
    'treffen am',
    'veranstaltung',
    'geburtstag',
    'zahnarzt',
    'was steht an',
  ],
  'clipboard': [
    'zwischenablage', 'kopier', 'einfugen', 'paste', 'copy', //
    'in die ablage', 'was habe ich kopiert',
  ],
  'contacts': [
    'kontakt', 'telefonnummer', 'handynummer', 'nummer von', 'rufnummer', //
    'ruf mich', 'ruf mal', 'ruf bitte', 'anruf', 'anrufen', 'telefonier', 'sms',
    'eine nachricht', 'nachricht an', 'schreib an',
    'adressbuch', 'whatsapp',
  ],
  'flashlight': ['taschenlampe', 'handylampe', 'blitzlicht'],
  'gtasks': [
    'google tasks', 'google aufgaben', 'aufgabe', 'todo', 'to do', //
    'erledigen', 'faellig', 'uberfaellig', 'erinner',
  ],
  'ha': [
    'home assistant', 'smart home', 'heizung', 'licht', 'lampe', //
    'steckdose', 'thermostat', 'rolladen', 'rollo', 'jalousie',
    'schalt', 'wohnzimmer', 'schlafzimmer', 'ventilator',
    ...haTypeStemsDe, ...haTopicWordsDe,
  ],
  'lists': [
    'liste', 'listen', 'packliste', 'setz auf', 'streich von', //
    'einkaufsliste', 'merkliste', 'wunschliste', 'checkliste',
  ],
  'location': [
    'standort', 'wo bin ich', 'position', 'meine adresse', //
    'aktueller ort', 'gps', 'koordinaten', 'in der nahe',
  ],
  'maps': [
    'route', 'navigier', 'navigation', 'karte', 'wegbeschreibung', //
    'wie komme ich', 'weg nach', 'fahr nach', 'anfahrt', 'entfernung',
    'google maps', 'wie weit', 'fahrzeit',
    'waze',
  ],
  'media': [
    'pause', 'weiter abspielen', 'lauter', 'leiser', 'nachster titel', //
    'vorheriger titel', 'abspielen', 'wiedergabe', 'lautstarke',
    'naechstes lied', 'ueberspring', 'stopp die musik', 'ton aus',
    'stumm', 'was lauft',
  ],
  'memory': [
    'merk dir', 'merke dir', 'erinner dich', 'gedachtnis', 'vergiss', //
    'weisst du noch', 'hab ich dir gesagt', 'behalte', 'speicher dir',
  ],
  'obsidian': [
    'obsidian', 'notiz', 'vault', 'tagebuch', 'journal', 'memo', //
    'eintrag', 'aufschreiben', 'schreib auf', 'notier',
  ],
  'spotify': [
    'spotify', 'musik', 'lied', 'song', 'playlist', 'album', 'kunstler', //
    'spiel', 'horen', 'podcast', 'radio',
  ],
  'station': [
    'stationsmodus', 'station', 'ladestation', 'tischmodus', //
    'nachttisch', 'bilderrahmen', 'dauerbetrieb',
  ],
  'tasks': [
    'aufgabe', 'faellig', 'uberfaellig', 'todo', 'to do', 'erledigen', //
    'erinner', 'zu tun', 'abhaken', 'erledigt',
  ],
  'todoist': [
    'todoist', 'aufgabe', 'faellig', 'uberfaellig', 'todo', 'to do', //
    'erledigen', 'erinner', 'projekt',
  ],
  'transit': [
    'bahn=', 'bahnhof', 'bahnsteig', 'bahnverbindung', 'abfahrt', //
    'fahrplan', 'zugverbindung', 'umsteig', 'gleis', 'verspatung',
    'haltestelle', 'nahverkehr', 'opnv', 'regionalbahn', 'strassenbahn',
    'der zug=', 'mein zug=', 'zug= nach', 'zuges= nach', 'nachste zug=',
    'nachste zuge=', 'der bus=', 'bus= nach', 'buslinie', 'ice= nach',
  ],
  'waze': [
    'route', 'navigier', 'navigation', 'karte', 'wegbeschreibung', //
    'wie komme ich', 'weg nach', 'fahr nach', 'anfahrt', 'entfernung',
    'google maps', 'wie weit', 'fahrzeit',
    'waze',
  ],
  'weather': [
    'wetter', 'regen', 'temperatur', 'vorhersage', 'schnee', 'sonne', //
    'gewitter', 'wind', 'wie warm', 'wie kalt', 'regnet', 'schirm',
    'grad', 'unwetter',
  ],
  'web': [
    'internet', 'web', 'google', 'such im netz', 'recherchier', //
    'im netz', 'online', 'nachschlagen', 'wikipedia', 'nachrichten',
  ],
};
