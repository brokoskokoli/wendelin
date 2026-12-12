import 'dart:convert';

import 'package:wendelin_core/wendelin_core.dart';

import '../executor/result_shaper.dart';

/// A tool offered by an integration, with its integration (for search).
typedef CatalogEntry = ({Integration integration, Tool tool});

/// Meta tool `tools__search`, offered instead of all tools once many are
/// active. Finds tools by words and/or category (integration id). Returns
/// compact results and makes their specs available for the next model call
/// via [unlock].
final class ToolSearchTool
    implements Tool, NoNetworkTarget, ResultTrustAware, ResultOriginAware {
  /// Creates the meta tool over [candidates] (the active tools the current
  /// provider may see, sorted by name).
  ToolSearchTool({
    required List<CatalogEntry> candidates,
    required this.unlock,
    this.languageFor,
    this.maxResults = 10,
  }) : _candidates = candidates,
       categories = _categoriesOf(candidates),
       assert(maxResults > 0);

  // Keep the search definition small even with many custom integrations.
  static const _sampledCategories = 12;

  /// Reserved name of the meta tool.
  static const toolName = 'tools__search';

  final List<CatalogEntry> _candidates;

  /// Called with the session id and the names of the tools found.
  final void Function(String sessionId, List<String> names) unlock;

  /// Language of the current request of a session (as used for preloading);
  /// without it, or when it answers null, the device locale is used.
  final String? Function(String sessionId)? languageFor;

  /// At most this many tools per search.
  final int maxResults;

  /// Integration ids → display names of all candidates, sorted by id.
  final Map<String, String> categories;

  static Map<String, String> _categoriesOf(List<CatalogEntry> entries) {
    final byId = {
      for (final e in entries) e.integration.id: e.integration.displayName,
    };
    return {for (final id in byId.keys.toList()..sort()) id: byId[id]!};
  }

  /// Built-in network tools without a marker; their descriptions are ours.
  static const _builtInNetworkTools = {'web__search', 'web__fetch'};

  @override
  bool isResultTrusted(List<ContentBlock> content) {
    // The result names the matching tools. Foreign only if a hit comes from
    // an MCP server or HTTP tool ticked „may contain untrusted content“
    // (third parties write those descriptions). Fail-closed: unreadable
    // result, unknown name or unknown origin count as foreign.
    try {
      final decoded = _decode(content);
      if (decoded is! Map || decoded['tools'] is! List) return false;
      final byName = {for (final e in _candidates) e.tool.name: e.tool};
      for (final hit in decoded['tools'] as List) {
        final tool = hit is Map ? byName[hit['name']] : null;
        if (tool == null) return false;
        final safe = _isSafe(tool);
        if (!safe) return false;
      }
      return true;
    } on FormatException {
      return false;
    }
  }

  /// The result JSON; the executor's `<tool_data>` envelope is taken off
  /// first (the stored history holds the wrapped text). Throws
  /// [FormatException] for anything else (also text cut by the shaper).
  static Object? _decode(List<ContentBlock> content) {
    var text = content.whereType<TextBlock>().map((b) => b.text).join();
    final open = '${ResultShaper.openTag(toolName)}\n';
    const close = '\n${ResultShaper.closeTag}';
    if (text.startsWith(open) && text.endsWith(close)) {
      text = text.substring(open.length, text.length - close.length);
    }
    return jsonDecode(text);
  }

  bool _isSafe(Tool tool) => switch (tool) {
    ContentTrustAware(:final mayContainUntrustedContent) =>
      !mayContainUntrustedContent,
    TrustedContentSource() || NoNetworkTarget() => true,
    _ => _builtInNetworkTools.contains(tool.name),
  };

  @override
  ContentOrigin resultOrigin(List<ContentBlock> content) {
    // Same hit analysis as [isResultTrusted]; every foreign hit contributes
    // the origin of its tool (an MCP server id, else unknown). Only hits of
    // exactly one server stay that server; mixed, unreadable or unknown
    // results (also tools no longer in the candidates when the stored
    // history is read again) count as unknown (fail-closed).
    try {
      final decoded = _decode(content);
      if (decoded is! Map || decoded['tools'] is! List) {
        return ContentOrigin.unknown;
      }
      final byName = {for (final e in _candidates) e.tool.name: e.tool};
      var origin = ContentOrigin.none;
      for (final hit in decoded['tools'] as List) {
        final tool = hit is Map ? byName[hit['name']] : null;
        if (tool == null) return ContentOrigin.unknown;
        if (_isSafe(tool)) continue;
        origin = origin.merge(contentOriginOf(tool));
      }
      return origin;
    } on FormatException {
      return ContentOrigin.unknown;
    }
  }

  @override
  String get name => toolName;

  @override
  String get description {
    final sample = categories.entries
        .take(_sampledCategories)
        .map((e) => '${e.key} (${e.value})')
        .join(', ');
    final more = categories.length > _sampledCategories
        ? ' Weitere Kategorien sind in den Treffern aufgeführt.'
        : '';
    return 'Es gibt viele Tools; weitere schaltet diese Suche frei. '
        'Suche per Stichwort (query) und/oder Kategorie (category). '
        'Ohne Suchbegriff werden Tools aufgelistet. '
        'Für weitere Treffer mit derselben Suche und next_offset als offset '
        'erneut aufrufen. Kategorien: $sample.$more';
  }

  @override
  Map<String, Object?> get inputSchema => {
    'type': 'object',
    'properties': {
      'query': {
        'type': 'string',
        'description': 'Stichworte, z. B. „Termin anlegen“',
        'maxLength': 200,
      },
      'category': {
        'type': 'string',
        if (categories.length <= _sampledCategories)
          'enum': categories.keys.toList(),
        'description': 'Nur Tools dieser Kategorie',
      },
      'offset': {
        'type': 'integer',
        'minimum': 0,
        'description': 'next_offset der vorigen Seite derselben Suche',
      },
    },
    'additionalProperties': false,
  };

  @override
  RiskLevel get risk => RiskLevel.read;

  @override
  String describeForConfirmation(Map<String, Object?> args) => 'Tools suchen';

  @override
  Future<ToolOutcome> execute(
    Map<String, Object?> args,
    ToolContext ctx,
  ) async {
    final query = (args['query'] as String?)?.trim() ?? '';
    final category = args['category'] as String?;
    if (category != null && !categories.containsKey(category)) {
      return ToolOutcome.error('Unbekannte Tool-Kategorie.');
    }
    final offset = (args['offset'] as num?)?.toInt() ?? 0;
    final page = _ranked(
      query,
      category: category,
      languageTag: languageFor?.call(ctx.sessionId) ?? ctx.locale,
    ).skip(offset).take(maxResults + 1).toList();
    final hits = page.take(maxResults);
    unlock(ctx.sessionId, [for (final e in hits) e.tool.name]);
    final json = jsonEncode({
      'tools': [
        for (final e in hits)
          {'name': e.tool.name, 'category': e.integration.id},
      ],
      if (page.length > maxResults) 'next_offset': offset + maxResults,
      if (hits.isEmpty)
        'hinweis':
            'Keine passenden Tools. Andere Stichworte oder eine '
            'Kategorie versuchen.',
    });
    return ToolOutcome.text(
      json,
      summary: hits.isEmpty
          ? 'Keine Tools gefunden'
          : '${hits.length} Tools freigeschaltet',
    );
  }

  /// Tools matching [query] (any word, case-insensitive, in name,
  /// description or integration name, or topic word of the language of
  /// [languageTag]) and [category], best first.
  List<Tool> search(String query, {String? category, String? languageTag}) =>
      _ranked(
        query,
        category: category,
        languageTag: languageTag,
      ).take(maxResults).map((entry) => entry.tool).toList();

  Iterable<CatalogEntry> _ranked(
    String query, {
    String? category,
    String? languageTag,
  }) {
    final normalized = query.trim().toLowerCase();
    final words = normalized
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.length >= 2)
        .toSet();
    // German and French requests: the topic words of the integration count
    // as well (descriptions are English).
    final topical = topicIntegrationsIn(
      query,
      languageTag: languageTag,
    ).toSet();
    final scored = <(int, CatalogEntry)>[];
    for (final entry in _candidates) {
      final (:integration, :tool) = entry;
      if (category != null && integration.id != category) continue;
      if (normalized == tool.name.toLowerCase()) return [entry];
      final haystack = [
        tool.name,
        tool.description,
        integration.id,
        integration.displayName,
      ].join(' ').toLowerCase();
      final score =
          words.where(haystack.contains).length +
          (topical.contains(integration.id) ? 2 : 0);
      if (score > 0 || words.isEmpty) scored.add((score, entry));
    }
    scored.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      return byScore != 0 ? byScore : a.$2.tool.name.compareTo(b.$2.tool.name);
    });
    return scored.map((entry) => entry.$2);
  }
}
