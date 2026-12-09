import 'package:wendelin_core/wendelin_core.dart'
    show
        TopicStem,
        containsTopicStems,
        topicStems,
        topicWordsByLanguage,
        topicWordsFor;

import 'routing_text.dart';

/// Decides whether a request needs a tool category (`needsTool`), without
/// a model call (ADR 0009 §2).
///
/// Categories are `<integration>` (any use) or `<integration>.read` /
/// `<integration>.edit`, e.g. `obsidian.edit`.
abstract interface class ToolCategoryMatcher {
  /// Whether [text] (the request, not normalized) needs [category].
  /// Unknown categories never match.
  bool matches(RoutingText text, String category);
}

/// Standard [ToolCategoryMatcher] with keyword lists (de/fr/en).
///
/// Without [topics] it uses the topic lists of all languages
/// ([defaultTopics]); `KeywordToolCategoryMatcher(topics:
/// KeywordToolCategoryMatcher.topicsOf('fr'))` only those of one language.
///
/// A request matches `<integration>` if it contains one of the
/// integration's topic words, and `<integration>.read|edit` if it also
/// contains a read or edit verb. Words are stems: „notiz“ matches
/// „Notizen“, „umschreib“ matches „umschreiben“.
final class KeywordToolCategoryMatcher implements ToolCategoryMatcher {
  /// Creates the matcher; [topics] and [verbs] replace the built-in lists
  /// (see [defaultTopics], [defaultVerbs]).
  KeywordToolCategoryMatcher({
    Map<String, List<String>>? topics,
    Map<String, List<String>>? verbs,
  }) : _topics = _prepare(topics ?? defaultTopics),
       _verbs = _prepare(verbs ?? defaultVerbs);

  final Map<String, List<List<TopicStem>>> _topics;
  final Map<String, List<List<TopicStem>>> _verbs;

  /// Topic stems per integration id, all languages merged (shared lists of
  /// `wendelin_core`, see `topic_words/README.md`); `alarm` stays as an alias
  /// of `alarms` for stored rules.
  static final defaultTopics = withAlarmAlias({
    for (final id in topicWordsFor('de').keys)
      id: [for (final lang in topicWordsByLanguage.values) ...?lang[id]],
  });

  /// The topic stems of one language ([languageTag] such as `de-DE`).
  static Map<String, List<String>> topicsOf(String languageTag) =>
      withAlarmAlias(topicWordsFor(languageTag));

  /// [topics] plus `alarm` as alias of `alarms`.
  static Map<String, List<String>> withAlarmAlias(
    Map<String, List<String>> topics,
  ) => {...topics, 'alarm': ?topics['alarms']};

  /// Verb stems per access kind.
  static const defaultVerbs = <String, List<String>>{
    'read': [
      'lies', 'lese', 'zeig', 'was steht', 'such', 'finde', 'offne', //
      'read', 'show', 'what does', 'find', 'open',
      'lis', 'montre', 'affiche', 'trouve', 'ouvre',
    ],
    'edit': [
      'umschreib', 'schreib', 'bearbeit', 'erganz', 'ander', //
      'trag',
      'eintrag',
      'fug',
      'loesch',
      'losch',
      'korrigier',
      'formulier',
      'leg',
      'rewrite', 'edit', 'add', 'append', 'update', 'change', 'delete',
      'write', 'fix',
      'reecri', 'modifi', 'ajout', 'supprim', 'corrig', 'ecri',
    ],
  };

  static Map<String, List<List<TopicStem>>> _prepare(
    Map<String, List<String>> lists,
  ) => {
    for (final MapEntry(:key, :value) in lists.entries)
      key: [
        for (final w in value)
          if (topicStems(w, fold: RoutingText.normalize) case final s
              when s.isNotEmpty)
            s,
      ],
  };

  @override
  bool matches(RoutingText text, String category) {
    final dot = category.indexOf('.');
    final integration = dot < 0 ? category : category.substring(0, dot);
    final topics = _topics[integration];
    if (topics == null) return false;
    final words = text.normalized.isEmpty
        ? const <String>[]
        : text.normalized.split(' ');
    if (!topics.any((t) => containsTopicStems(words, t))) return false;
    if (dot < 0) return true;
    final verbs = _verbs[category.substring(dot + 1)];
    if (verbs == null) return false;
    return verbs.any((v) => containsTopicStems(words, v));
  }
}
