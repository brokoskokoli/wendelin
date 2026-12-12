import 'dart:async';

import 'package:wendelin_core/wendelin_core.dart';

import 'integration_info.dart';
import 'tool_search.dart';

/// All integrations and their tools; decides which tools the model sees.
///
/// A tool is *active* if its integration is [IntegrationStatus.active] and
/// the tool itself is not switched off ([setToolEnabled]). Tools of
/// [Integration.sensitive] integrations are only offered to providers whose
/// privacy level is at least [sensitiveMinimum] (see [catalogFor]).
///
/// All active tools are offered directly when their definitions fit in one
/// request. Larger catalogs remain available through `tools__search` and
/// relevant tools are offered directly, up to [maxModelToolDefinitions].
///
/// The registry is no [ToolCatalog] itself: the agent always gets a view
/// for the privacy level of the provider in use and its session
/// ([catalogFor]), so sensitive tools cannot leak through an unfiltered
/// catalog.
final class ToolRegistry {
  /// Creates an empty registry for the device [platform] (no platform
  /// check if `null`).
  ToolRegistry({
    this.platform,
    this.metaToolThreshold = maxModelToolDefinitions + 1,
    this._sensitiveMinimum,
  }) : assert(
         metaToolThreshold > 0 &&
             metaToolThreshold <= maxModelToolDefinitions + 1,
       );

  /// Shared request ceiling for providers using Chat Completions.
  static const maxModelToolDefinitions = 128;

  /// Platform of this device.
  final AppPlatform? platform;

  /// From this many active tools on, offer `tools__search` and selected tools.
  final int metaToolThreshold;

  final Map<String, _Entry> _entries = {};
  final Map<String, _Entry> _toolOwner = {};
  final Set<String> _disabledTools = {};
  final Map<String, _ToolSession> _sessions = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Emits after every change of integrations, activation, status,
  /// privacy setting or unlocked tools.
  Stream<void> get changes => _changes.stream;

  PrivacyLevel? _sensitiveMinimum;

  /// Minimum provider privacy level for tools of sensitive integrations;
  /// `null` = no restriction (the user has not set one).
  PrivacyLevel? get sensitiveMinimum => _sensitiveMinimum;

  set sensitiveMinimum(PrivacyLevel? level) {
    _sensitiveMinimum = level;
    _changed();
  }

  /// Registers [integration] and checks availability and setup.
  ///
  /// Throws [ArgumentError] (before anything is registered) if the id is
  /// taken or invalid, or a tool name is invalid, reserved or already
  /// registered.
  Future<void> registerIntegration(
    Integration integration, {
    bool enabled = false,
  }) async {
    final id = integration.id;
    if (!Tool.isValidToolName(id)) {
      throw ArgumentError.value(id, 'integration.id', 'ungültige Id');
    }
    if (_entries.containsKey(id)) {
      throw ArgumentError.value(id, 'integration.id', 'bereits registriert');
    }
    final tools = List<Tool>.of(integration.tools);
    final names = <String>{};
    for (final tool in tools) {
      final name = tool.name;
      if (!Tool.isValidToolName(name)) {
        throw ArgumentError.value(name, 'tool.name', 'ungültiger Tool-Name');
      }
      if (name == ToolSearchTool.toolName) {
        throw ArgumentError.value(name, 'tool.name', 'reservierter Name');
      }
      // The same instance may belong to several integrations (a tool that
      // serves two apps, e.g. `maps__navigate` for Google Maps and Waze); a
      // different tool of the same name is still refused.
      final shared = _toolOwner[name]?.tools.any((t) => identical(t, tool));
      if (!names.add(name) ||
          (_toolOwner.containsKey(name) && shared != true)) {
        throw ArgumentError.value(name, 'tool.name', 'doppelter Tool-Name');
      }
    }
    final entry = _Entry(integration, tools, enabled: enabled);
    _entries[id] = entry;
    for (final tool in tools) {
      _toolOwner.putIfAbsent(tool.name, () => entry);
    }
    _changed();
    await _check(entry);
  }

  /// Removes the integration [id] and its tools; no-op if unknown.
  void unregister(String id) {
    final entry = _entries.remove(id);
    if (entry == null) return;
    for (final tool in entry.tools) {
      final other = _entries.values
          .where((e) => e.tools.any((t) => identical(t, tool)))
          .firstOrNull;
      if (other != null) {
        // Still offered by another integration.
        _toolOwner[tool.name] = other;
        continue;
      }
      _toolOwner.remove(tool.name);
      _disabledTools.remove(tool.name);
      for (final session in _sessions.values) {
        session.remove(tool.name);
      }
    }
    _changed();
  }

  /// Switches the integration [id] on or off.
  void setEnabled(String id, {required bool enabled}) {
    _entry(id).enabled = enabled;
    _changed();
  }

  /// Switches a single tool on or off (default: on).
  void setToolEnabled(String toolName, {required bool enabled}) {
    if (!_toolOwner.containsKey(toolName)) {
      throw ArgumentError.value(toolName, 'toolName', 'unbekanntes Tool');
    }
    enabled ? _disabledTools.remove(toolName) : _disabledTools.add(toolName);
    _changed();
  }

  /// Whether [toolName] is switched on.
  bool isToolEnabled(String toolName) => !_disabledTools.contains(toolName);

  /// Marks the integration [id] as failed (e.g. token expired); its tools
  /// are paused until [clearError].
  ///
  /// [kind] is the failure category the UI words in the app language.
  void reportError(String id, String message, {PortErrorKind? kind}) {
    _entry(id)
      ..reportedError = message
      ..reportedKind = kind;
    _changed();
  }

  /// Clears a failure set by [reportError].
  void clearError(String id) {
    _entry(id)
      ..reportedError = null
      ..reportedKind = null;
    _changed();
  }

  /// Re-checks availability and setup of [id], or of all integrations
  /// (on app start and on return to the app).
  Future<void> refresh([String? id]) async {
    final entries = id == null ? _entries.values.toList() : [_entry(id)];
    await Future.wait(entries.map(_check));
  }

  /// Snapshot of the integration [id]; throws [ArgumentError] if unknown.
  IntegrationInfo info(String id) => _entry(id).info(_platformOk);

  /// Snapshots of all integrations, sorted by id.
  List<IntegrationInfo> get integrations => [
    for (final id in _entries.keys.toList()..sort()) info(id),
  ];

  /// Status of the integration [id].
  IntegrationStatus status(String id) => info(id).status;

  /// Names of the tools unlocked by search or preloading in [sessionId].
  Set<String> unlockedTools(String sessionId) =>
      Set.unmodifiable(_sessions[sessionId]?.byRecency ?? const <String>{});

  /// Preloads the tools of active integrations named by [requestText]'s
  /// topic words when the full catalog does not fit. Only tools visible to
  /// [level] can be preloaded. Returns the matching integration ids.
  List<String> preloadForRequest(
    String requestText,
    PrivacyLevel level, {
    required String sessionId,
    String? languageTag,
  }) {
    final active = _active(level);
    final existing = _sessions[sessionId];
    if (active.length < metaToolThreshold && existing == null) return const [];
    final session =
        existing ?? _sessions.putIfAbsent(sessionId, _ToolSession.new);
    session.languageTag = languageTag;
    final topics = active.length < metaToolThreshold
        ? const <String>{}
        : topicIntegrationsIn(requestText, languageTag: languageTag).toSet();
    final selected = [
      for (final entry in active)
        if (topics.contains(entry.integration.id)) entry,
    ];
    if (session.preload(selected.map((entry) => entry.tool.name).toSet())) {
      _changed();
    }
    return {for (final entry in selected) entry.integration.id}.toList();
  }

  /// Forgets the tools unlocked in [sessionId] (session ended).
  void endSession(String sessionId) {
    if (_sessions.remove(sessionId) != null) _changed();
  }

  /// Specs visible to [level], sorted by name. Overflow catalogs reserve
  /// one slot for `tools__search` and select tools by recent relevance in
  /// the session.
  List<ToolSpec> activeSpecsFor(
    PrivacyLevel level, {
    required String sessionId,
  }) => [for (final tool in _offered(level, sessionId)) tool.spec];

  /// All active tools a provider with privacy [level] may see, sorted by
  /// name, also in meta mode (before `tools__search` unlocked them). For
  /// the locked path (WP154 L2), which offers a fixed subset.
  List<Tool> activeToolsFor(PrivacyLevel level) => [
    for (final e in _active(level)) e.tool,
  ];

  /// The [ToolCatalog] for a provider with privacy [level] in [sessionId].
  ToolCatalog catalogFor(PrivacyLevel level, {required String sessionId}) =>
      _LevelCatalog(this, level, sessionId);

  /// Closes [changes].
  Future<void> dispose() => _changes.close();

  // --- internals ---

  List<Tool> _offered(PrivacyLevel level, String sessionId) {
    final active = _active(level);
    if (active.length < metaToolThreshold) {
      return [for (final e in active) e.tool];
    }
    final visible = {for (final e in active) e.tool.name};
    final recent = _sessions[sessionId]?.byRecency.toList().reversed;
    final ranked = {
      ...?recent?.where(visible.contains),
      // Fill the provider's remaining slots in stable order at real overflow.
      if (active.length > maxModelToolDefinitions) ...visible,
    };
    final selected = ranked.take(maxModelToolDefinitions - 1).toSet();
    return [
      _searchTool(active),
      for (final e in active)
        if (selected.contains(e.tool.name)) e.tool,
    ];
  }

  Tool? _lookup(String name, PrivacyLevel level) {
    final active = _active(level);
    if (name == ToolSearchTool.toolName) {
      return active.length >= metaToolThreshold ? _searchTool(active) : null;
    }
    // In meta mode, active tools that are not unlocked yet may still be
    // called (the model guessed or remembered the name): they are enabled by
    // the user, pass the privacy filter, and validation and policy apply as
    // usual. Refusing them would only cost an extra search round.
    for (final e in active) {
      if (e.tool.name == name) return e.tool;
    }
    return null;
  }

  ToolSearchTool _searchTool(List<CatalogEntry> active) => ToolSearchTool(
    candidates: active,
    unlock: _unlock,
    languageFor: (sessionId) => _sessions[sessionId]?.languageTag,
  );

  void _unlock(String sessionId, List<String> names) {
    if (names.isEmpty) return;
    _sessions.putIfAbsent(sessionId, _ToolSession.new).unlock(names);
    _changed();
  }

  /// Active tools the provider with [level] may see, sorted by name.
  List<CatalogEntry> _active(PrivacyLevel level) {
    final minimum = _sensitiveMinimum;
    final seen = <String>{};
    final out = <CatalogEntry>[
      for (final entry in _entries.values)
        if (entry.info(_platformOk).status == IntegrationStatus.active &&
            (!entry.integration.sensitive ||
                minimum == null ||
                level.isAtLeast(minimum)))
          for (final tool in entry.tools)
            // A tool shared by several integrations is listed once.
            if (!_disabledTools.contains(tool.name) &&
                (tool is! ConditionalTool ||
                    (tool as ConditionalTool).offered) &&
                seen.add(tool.name))
              (integration: entry.integration, tool: tool),
    ];
    return out..sort((a, b) => a.tool.name.compareTo(b.tool.name));
  }

  bool _platformOk(Integration i) =>
      platform == null || i.platforms.contains(platform);

  _Entry _entry(String id) =>
      _entries[id] ??
      (throw ArgumentError.value(id, 'id', 'unbekannte Integration'));

  Future<void> _check(_Entry entry) async {
    if (!_platformOk(entry.integration)) return;
    try {
      final availability = await entry.integration.checkAvailability();
      final setup = await entry.integration.setupState();
      entry
        ..availability = availability
        ..setup = setup
        ..checkError = null;
    } on Object catch (e) {
      entry
        ..availability = Availability.yes
        ..checkError = 'Prüfung fehlgeschlagen: $e';
    }
    if (identical(_entries[entry.integration.id], entry)) _changed();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }
}

/// Search hits last for the session, while preloads are tied to the request.
final class _ToolSession {
  final Set<String> _unlocked = {};
  Set<String> _preloaded = {};
  final Set<String> byRecency = {};
  String? languageTag;

  bool preload(Set<String> names) {
    final oldOrder = byRecency.toList();
    byRecency.removeAll(_preloaded.difference(_unlocked));
    _preloaded = names;
    _prioritize(names);
    final order = byRecency.toList();
    return oldOrder.length != order.length ||
        order.indexed.any((entry) => oldOrder[entry.$1] != entry.$2);
  }

  void unlock(List<String> names) {
    _unlocked.addAll(names);
    // Keep the search's best hit newest so it wins if only a few slots fit.
    _prioritize(names.reversed);
  }

  void remove(String name) {
    _unlocked.remove(name);
    _preloaded.remove(name);
    byRecency.remove(name);
  }

  void _prioritize(Iterable<String> names) {
    byRecency
      ..removeAll(names)
      ..addAll(names);
  }
}

/// Mutable registry state of one integration.
final class _Entry {
  _Entry(this.integration, this.tools, {required this.enabled});

  final Integration integration;
  final List<Tool> tools;
  bool enabled;
  Availability? availability;
  SetupState setup = SetupState();
  String? checkError;
  String? reportedError;
  PortErrorKind? reportedKind;

  IntegrationInfo info(bool Function(Integration) platformOk) {
    final ok = platformOk(integration);
    final shown = !ok
        ? const Availability(
            available: false,
            reason: 'Auf diesem Gerät nicht unterstützt',
          )
        : availability ??
              const Availability(available: false, reason: 'Wird geprüft');
    final error = reportedError ?? checkError;
    return IntegrationInfo(
      integration: integration,
      enabled: enabled,
      availability: shown,
      setup: setup,
      error: error,
      errorKind: reportedKind,
      status: IntegrationInfo.deriveStatus(
        available: shown.available,
        enabled: enabled,
        hasError: error != null,
        setupComplete: setup.requiredComplete(integration.setup),
      ),
    );
  }
}

/// [ToolCatalog] of a registry for one privacy level and session.
final class _LevelCatalog implements ToolCatalog {
  _LevelCatalog(this._registry, this._level, this._sessionId);

  final ToolRegistry _registry;
  final PrivacyLevel _level;
  final String _sessionId;

  @override
  List<ToolSpec> activeSpecs() =>
      _registry.activeSpecsFor(_level, sessionId: _sessionId);

  @override
  Tool? lookup(String name) => _registry._lookup(name, _level);
}
