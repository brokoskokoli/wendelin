import '../ha_words/fr.dart';

/// French topic words per integration id (alphabetical). See README.md.
const topicWordsFr = <String, List<String>>{
  'alarms': [
    'reveil', 'alarme', 'reveille', 'reveiller', 'minuteur', //
    'chronometre', 'compte a rebours', 'lever', 'sonner',
  ],
  'bring': [
    'bring', 'courses', 'liste de courses', 'epicerie', 'supermarche', //
    'acheter', 'ajoute a la liste',
  ],
  'calendar': [
    'calendrier', 'rendez vous', 'agenda', 'reunion', 'evenement', //
    'anniversaire', 'dentiste', 'planning', 'qu est ce qui est prevu',
  ],
  'clipboard': [
    'presse papiers', 'copie', 'colle=', 'coller', 'copier', //
    'qu est ce que j ai copie',
  ],
  'contacts': [
    'contact', 'numero', 'telephone', 'appelle', 'appel', 'sms', //
    'message', 'envoie un message', 'repertoire', 'whatsapp', 'texto',
  ],
  'flashlight': ['lampe de poche', 'lampe torche', 'torche', 'flash'],
  'gtasks': [
    'google tasks', 'tache', 'a faire', 'echeance', 'en retard', //
    'rappelle', 'todo',
  ],
  'ha': [
    'home assistant', 'maison connectee', 'chauffage', 'lumiere', //
    'lampe', 'prise', 'thermostat', 'volet', 'store', 'allume',
    'eteins', 'salon', 'chambre', 'ventilateur',
    ...haTypeStemsFr, ...haTopicWordsFr,
  ],
  'lists': [
    'liste', 'listes', 'liste de voyage', 'mets sur', 'raye de', //
    'liste d envies', 'checklist', 'ajoute a ma liste',
  ],
  'location': [
    'position', 'ou suis je', 'localisation', 'mon adresse', //
    'gps', 'coordonnees', 'pres d ici', 'a proximite',
  ],
  'maps': [
    'itineraire', 'naviguer', 'navigation', 'carte', 'trajet', //
    'comment aller', 'va a', 'distance', 'google maps', 'a quelle distance',
    'duree du trajet', 'indications',
    'waze',
  ],
  'media': [
    'mets en pause', 'pause', 'reprends la lecture', 'volume', //
    'plus fort', 'moins fort', 'piste suivante', 'piste precedente',
    'lecture', 'saute', 'arrete la musique', 'coupe le son', 'muet',
    'qu est ce qui joue',
  ],
  'memory': [
    'souviens toi', 'retiens', 'memoire', 'oublie', 'tu te souviens', //
    'je t ai dit', 'garde en tete', 'rappelle toi',
  ],
  'obsidian': [
    'obsidian', 'note', 'notes', 'carnet', 'journal', 'memo', 'coffre', //
    'ecris', 'prends en note', 'consigne',
  ],
  'spotify': [
    'spotify', 'musique', 'chanson', 'morceau', 'playlist', 'album', //
    'artiste', 'ecouter', 'mets du', 'podcast', 'radio',
  ],
  'station': [
    'mode station', 'station', 'station de charge', 'mode bureau', //
    'chevet', 'cadre photo',
  ],
  'tasks': [
    'tache', 'a faire', 'echeance', 'en retard', 'todo', 'rappelle', //
    'coche', 'corvee',
  ],
  'todoist': [
    'todoist', 'tache', 'a faire', 'echeance', 'en retard', 'todo', //
    'rappelle', 'projet',
  ],
  'transit': [
    'le train=', 'mon train=', 'train= pour', 'prochain train=', 'gare=', //
    'gares=', 'horaire', 'correspondance', 'quai', 'transports en commun',
    'metro=', 'metros=', 'tramway', 'le bus=', 'prochain bus=',
    'arret de bus=', 'tgv',
    'prochain depart',
  ],
  'waze': [
    'itineraire', 'naviguer', 'navigation', 'carte', 'trajet', //
    'comment aller', 'va a', 'distance', 'google maps', 'a quelle distance',
    'duree du trajet', 'indications',
    'waze',
  ],
  'weather': [
    'meteo', 'pluie', 'temperature', 'previsions', 'neige', 'soleil', //
    'orage', 'vent', 'il fait chaud', 'il fait froid', 'parapluie',
    'degres',
  ],
  'web': [
    'internet', 'web', 'google', 'cherche sur', 'recherche', //
    'en ligne', 'wikipedia', 'actualites',
    'dernieres nouvelles', 'renseigne toi',
  ],
};
