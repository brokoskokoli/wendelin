import '../text/fold.dart';
import 'topic_words/de.dart';
import 'topic_words/en.dart';
import 'topic_words/fr.dart';

/// Topic words per language (key = language code), each map keyed by
/// integration id. One list for the routing condition `needsTool`
/// (`KeywordToolCategoryMatcher`), the tool search and the preloading of
/// tools before the first model call (WP119). New languages: see
/// `topic_words/README.md`.
const topicWordsByLanguage = <String, Map<String, List<String>>>{
  'de': topicWordsDe,
  'en': topicWordsEn,
  'fr': topicWordsFr,
};

/// Language used when a tag is unknown or empty.
const fallbackTopicLanguage = 'en';

/// The topic words for a BCP 47 tag such as `de-DE` or `fr`; an unknown
/// language gets [fallbackTopicLanguage].
Map<String, List<String>> topicWordsFor(String? languageTag) {
  final code = (languageTag ?? '').toLowerCase().split(RegExp('[-_]')).first;
  return topicWordsByLanguage[code] ??
      topicWordsByLanguage[fallbackTopicLanguage]!;
}

/// Integration ids whose topic words (in [languageTag]'s language) occur in
/// [text], in the order of the word list. Words are stems on word
/// boundaries unless marked as whole words ([wholeWordMarker]); case and
/// diacritics do not matter ([foldForMatch]).
List<String> topicIntegrationsIn(String text, {String? languageTag}) =>
    topicIntegrationsWith(text, topicWordsFor(languageTag));

/// Like [topicIntegrationsIn] with explicit [topics].
List<String> topicIntegrationsWith(
  String text,
  Map<String, List<String>> topics,
) {
  final folded = foldForMatch(text);
  if (folded.isEmpty) return const [];
  final words = folded.split(' ');
  final prepared = _prepared[topics] ??= {
    for (final MapEntry(:key, :value) in topics.entries)
      key: [for (final phrase in value) topicStems(phrase)],
  };
  return [
    for (final MapEntry(:key, :value) in prepared.entries)
      if (value.any((stems) => containsTopicStems(words, stems))) key,
  ];
}

/// Prepared phrases per topic map (the lists are constant, so each map is
/// folded once).
final _prepared = Expando<Map<String, List<List<TopicStem>>>>();

/// Appended to a word of a topic phrase, the word must match a whole word
/// of the request instead of its beginning: `'tram='` matches „tram“ but
/// not „trampoline“, `'der zug='` matches „der Zug“ but not „der Zugang“.
const wholeWordMarker = '=';

/// One prepared word of a topic phrase: [text] is folded, [whole] means
/// the request word must equal it (else it must start with it).
typedef TopicStem = ({String text, bool whole});

/// Splits [phrase] into its prepared words: the [wholeWordMarker] is taken
/// off before folding with [fold] (default [foldForMatch]). A word that
/// folds into several words (apostrophe, hyphen) keeps the marker on its
/// last part. An empty phrase gives no words (it never matches).
List<TopicStem> topicStems(
  String phrase, {
  String Function(String) fold = foldForMatch,
}) {
  final stems = <TopicStem>[];
  for (final token in phrase.split(' ')) {
    final whole = token.endsWith(wholeWordMarker);
    final body = whole
        ? token.substring(0, token.length - wholeWordMarker.length)
        : token;
    final folded = fold(body);
    if (folded.isEmpty) continue;
    final parts = folded.split(' ');
    for (var i = 0; i < parts.length; i++) {
      stems.add((text: parts[i], whole: whole && i == parts.length - 1));
    }
  }
  return stems;
}

/// Whether [words] (a folded text split at spaces) contains consecutive
/// words matching [stems] (see [TopicStem]); no [stems] never match.
bool containsTopicStems(List<String> words, List<TopicStem> stems) {
  if (stems.isEmpty) return false;
  for (var i = 0; i + stems.length <= words.length; i++) {
    var ok = true;
    for (var j = 0; j < stems.length && ok; j++) {
      final (:text, :whole) = stems[j];
      final word = words[i + j];
      ok = whole ? word == text : word.startsWith(text);
    }
    if (ok) return true;
  }
  return false;
}
