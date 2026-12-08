import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import '../../di/providers.dart';
import '../../di/transit.dart';
import '../../di/transit_config.dart';
import '../../l10n/l10n.dart';
import '../design/design.dart';
import '../voice/microphone_access.dart' show appSettingsOpenerProvider;
import 'settings_page.dart';

/// Settings → Bahn und Nahverkehr: home stop (searched at the timetable
/// service), whether the GPS position is used for questions without a
/// stop, the service address and the required attribution of the data.
///
/// Every change is stored at once.
class TransitScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const TransitScreen({super.key});

  /// Station searched by „Prüfen“ of the DB access.
  static const dbCheckStation = 'Frankfurt(Main)Hbf';

  /// Where the attribution links to.
  static final sourcesUrl = Uri.parse('https://transitous.org/sources/');

  @override
  ConsumerState<TransitScreen> createState() => _TransitState();
}

class _TransitState extends ConsumerState<TransitScreen> with _DbAccess {
  final _query = TextEditingController();
  final _url = TextEditingController();
  List<TransitStop> _results = const [];
  String? _searchError;
  String? _urlError;
  bool _searching = false;

  /// The location permission is missing while the GPS box is ticked.
  bool _gpsDenied = false;

  @override
  void initState() {
    super.initState();
    final config = ref.read(transitConfigProvider);
    _url.text = config.baseUrl;
    if (config.useGps) unawaited(_checkPermission());
  }

  @override
  void dispose() {
    _query.dispose();
    _url.dispose();
    super.dispose();
  }

  TransitConfig get _config => ref.read(transitConfigProvider);

  Future<void> _store(TransitConfig config) =>
      ref.read(transitConfigProvider.notifier).set(config);

  /// Shows the hint if the box is ticked but the permission went away.
  Future<void> _checkPermission() async {
    final port = ref.read(platformPortsProvider).location;
    if (port == null) return;
    final granted = await port.hasPermission();
    if (mounted && _config.useGps) setState(() => _gpsDenied = !granted);
  }

  /// Ticking asks for the location permission (foreground, explained
  /// first); unticking does not ask. A refusal keeps the box ticked and
  /// shows the hint; questions then fall back to the home stop.
  Future<void> _toggleGps(bool on) async {
    if (!on) {
      setState(() => _gpsDenied = false);
      await _store(_config.copyWith(useGps: false));
      return;
    }
    final port = ref.read(platformPortsProvider).location;
    if (port == null) {
      await _store(_config.copyWith(useGps: true));
      return;
    }
    if (!await port.hasPermission()) {
      if (!mounted) return;
      final ok = await confirm(
        context,
        title: context.l10n.integrationsPermission2,
        message: context.l10n.transitGpsRationale,
        yes: context.l10n.next,
      );
      if (!ok || !mounted) return;
    }
    final granted = await port.requestPermission();
    if (!mounted) return;
    setState(() => _gpsDenied = !granted);
    await _store(_config.copyWith(useGps: true));
  }

  Future<void> _search() async {
    final text = _query.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _searching = true;
      _searchError = null;
      _results = const [];
    });
    List<TransitStop> found;
    String? error;
    try {
      found = await ref.read(transitStopSearchProvider).findStops(text);
      if (found.isEmpty && mounted) {
        error = context.l10n.transitSearchNone(text);
      }
    } on PortException {
      found = const [];
      if (mounted) error = context.l10n.transitSearchFailed;
    }
    if (!mounted) return;
    setState(() {
      _searching = false;
      _results = found;
      _searchError = error;
    });
  }

  Future<void> _choose(TransitStop stop) async {
    setState(() {
      _results = const [];
      _query.clear();
    });
    await _store(_config.copyWith(homeStop: stop));
  }

  Future<void> _saveUrl() async {
    final text = _url.text.trim();
    if (!TransitConfig.isValidBaseUrl(text)) {
      setState(() => _urlError = context.l10n.transitServiceInvalid);
      return;
    }
    setState(() => _urlError = null);
    await _store(_config.copyWith(baseUrl: text));
  }

  Future<void> _resetUrl() async {
    setState(() {
      _url.text = TransitConfig.defaultBaseUrl;
      _urlError = null;
    });
    await _store(_config.copyWith(baseUrl: TransitConfig.defaultBaseUrl));
  }

  Future<void> _openSources() async {
    final url = TransitScreen.sourcesUrl;
    try {
      await ref.read(urlLauncherProvider)(url);
    } on PortException {
      if (mounted) showHint(context, url.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final config = ref.watch(transitConfigProvider);
    return SettingsPage(
      title: l.transitTitle,
      intro: l.transitIntro,
      children: [
        ..._stopChildren(l, config),
        ..._gpsChildren(l, config),
        ..._serviceChildren(l),
        SettingsSection(
          title: l.transitAttributionTitle,
          children: [
            SettingsRow(
              key: const ValueKey('transitAttribution'),
              title: l.transitAttribution,
            ),
          ],
        ),
        LinkButton(
          l.transitAttributionLink,
          key: const ValueKey('transitSourcesLink'),
          onPressed: () => unawaited(_openSources()),
        ),
        ..._dbChildren(l),
      ],
    );
  }

  List<Widget> _stopChildren(AppLocalizations l, TransitConfig config) {
    final home = config.homeStop;
    return [
      SettingsSection(
        title: l.transitHomeTitle,
        children: [
          SettingsRow(
            key: const ValueKey('transitHomeStop'),
            title: home?.name ?? l.transitHomeEmpty,
            trailing: home == null
                ? null
                : TextButton(
                    key: const ValueKey('transitHomeRemove'),
                    onPressed: () =>
                        unawaited(_store(config.copyWith(clearHomeStop: true))),
                    child: Text(l.transitHomeRemove),
                  ),
          ),
        ],
      ),
      TextField(
        key: const ValueKey('transitStopQuery'),
        controller: _query,
        style: WText.body,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => unawaited(_search()),
        decoration: InputDecoration(labelText: l.transitSearchLabel),
      ),
      WideButton(
        l.transitSearch,
        key: const ValueKey('transitStopSearch'),
        onPressed: _searching ? null : () => unawaited(_search()),
      ),
      if (_searchError != null) Text(_searchError!, style: WText.caption),
      if (_results.isNotEmpty)
        SectionCard(
          children: [
            for (final stop in _results)
              SettingsRow(
                key: ValueKey('transitStop:${stop.id}'),
                title: stop.name,
                onTap: () => unawaited(_choose(stop)),
              ),
          ],
        ),
      InfoBox(l.transitHomeHelp),
    ];
  }

  List<Widget> _gpsChildren(AppLocalizations l, TransitConfig config) => [
    SectionCard(
      children: [
        SettingsRow(
          title: l.transitUseGps,
          detail: l.transitUseGpsHelp,
          onTap: () => unawaited(_toggleGps(!config.useGps)),
          trailing: WSwitch(
            key: const ValueKey('transitUseGps'),
            value: config.useGps,
            semanticLabel: l.transitUseGps,
            onChanged: (on) => unawaited(_toggleGps(on)),
          ),
        ),
      ],
    ),
    if (config.useGps && _gpsDenied)
      StatusCard(
        key: const ValueKey('transitGpsDenied'),
        status: CheckStatus.pending,
        title: l.transitGpsDenied,
        detail: l.transitGpsDeniedDetail,
        actionBelow: true,
        action: LinkButton(
          l.transitGpsOpenSettings,
          onPressed: () => unawaited(ref.read(appSettingsOpenerProvider)()),
        ),
      ),
  ];

  List<Widget> _serviceChildren(AppLocalizations l) => [
    TextField(
      key: const ValueKey('transitBaseUrl'),
      controller: _url,
      style: WText.body,
      keyboardType: TextInputType.url,
      autocorrect: false,
      onSubmitted: (_) => unawaited(_saveUrl()),
      decoration: InputDecoration(
        labelText: l.transitServiceLabel,
        errorText: _urlError,
      ),
    ),
    InfoBox(l.transitServiceHelp),
    PrimaryButton(l.save, onPressed: () => unawaited(_saveUrl())),
    WideButton(
      l.transitServiceReset,
      key: const ValueKey('transitBaseUrlReset'),
      onPressed: () => unawaited(_resetUrl()),
    ),
  ];
}

/// Section „DB-Abfahrtstafel (optional)“: the user's own access to the DB
/// Timetables API, kept only in the secret store.
mixin _DbAccess on ConsumerState<TransitScreen> {
  final _dbClientId = TextEditingController();
  final _dbApiKey = TextEditingController();

  /// DB access data is stored (secret store).
  bool _dbStored = false;
  bool _dbBusy = false;

  /// Result of the last DB action: text and whether it is good news.
  ({String text, bool ok})? _dbStatus;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDb());
  }

  @override
  void dispose() {
    _dbClientId.dispose();
    _dbApiKey.dispose();
    super.dispose();
  }

  Future<void> _loadDb() async {
    final access = await ref.read(dbTimetablesSecretsProvider).access();
    if (mounted) setState(() => _dbStored = access != null);
  }

  /// The access typed in, if both fields are filled.
  DbTimetablesAccess? get _dbEntered {
    final id = _dbClientId.text.trim();
    final key = _dbApiKey.text.trim();
    if (id.isEmpty || key.isEmpty) return null;
    return DbTimetablesAccess(clientId: id, apiKey: key);
  }

  Future<void> _saveDb() async {
    final access = _dbEntered;
    if (access == null) {
      setState(
        () => _dbStatus = (text: context.l10n.transitDbNeedBoth, ok: false),
      );
      return;
    }
    await ref.read(dbTimetablesSecretsProvider).save(access);
    if (!mounted) return;
    setState(() {
      _dbClientId.clear();
      _dbApiKey.clear();
      _dbStored = true;
      _dbStatus = null;
    });
  }

  /// One station search with the typed access, else the stored one.
  Future<void> _checkDb() async {
    final l = context.l10n;
    final access =
        _dbEntered ?? await ref.read(dbTimetablesSecretsProvider).access();
    if (!mounted) return;
    if (access == null) {
      setState(() => _dbStatus = (text: l.transitDbNeedBoth, ok: false));
      return;
    }
    setState(() {
      _dbBusy = true;
      _dbStatus = null;
    });
    ({String text, bool ok}) status;
    try {
      await ref
          .read(railBoardCheckProvider)(access)
          .findStation(TransitScreen.dbCheckStation);
      status = (text: l.transitDbOk, ok: true);
    } on PortException catch (e) {
      status = e.message == RailBoardService.rejectedMessage
          ? (text: l.transitDbRejected, ok: false)
          : (text: l.transitDbFailed, ok: false);
    } catch (_) {
      // Any other failure (e.g. a header value the HTTP client rejects) is a
      // failed check too; the buttons must not stay disabled.
      status = (text: l.transitDbFailed, ok: false);
    }
    if (!mounted) return;
    setState(() {
      _dbBusy = false;
      _dbStatus = status;
    });
  }

  Future<void> _removeDb() async {
    await ref.read(dbTimetablesSecretsProvider).clear();
    if (!mounted) return;
    setState(() {
      _dbStored = false;
      _dbStatus = null;
    });
  }

  List<Widget> _dbChildren(AppLocalizations l) {
    final status = _dbStatus;
    return [
      SettingsSection(
        title: l.transitDbTitle,
        children: [
          SettingsRow(
            key: const ValueKey('transitDbState'),
            title: _dbStored ? l.transitDbStored : l.transitDbNone,
            trailing: _dbStored
                ? TextButton(
                    key: const ValueKey('transitDbRemove'),
                    onPressed: () => unawaited(_removeDb()),
                    child: Text(l.transitDbRemove),
                  )
                : null,
          ),
          SettingsRow(
            key: const ValueKey('transitDbAttribution'),
            title: l.transitDbAttribution,
          ),
        ],
      ),
      InfoBox(l.transitDbHelp),
      SecretField(
        key: const ValueKey('transitDbClientId'),
        controller: _dbClientId,
        label: l.transitDbClientId,
        autofillHints: const [],
        mono: true,
      ),
      SecretField(
        key: const ValueKey('transitDbApiKey'),
        controller: _dbApiKey,
        label: l.transitDbApiKey,
        autofillHints: const [],
        mono: true,
      ),
      if (status != null)
        Text(
          status.text,
          key: const ValueKey('transitDbStatus'),
          style: status.ok
              ? WText.caption
              : WText.caption.copyWith(color: WColors.error),
        ),
      PrimaryButton(
        l.save,
        key: const ValueKey('transitDbSave'),
        onPressed: _dbBusy ? null : () => unawaited(_saveDb()),
      ),
      WideButton(
        l.transitDbCheck,
        key: const ValueKey('transitDbCheck'),
        onPressed: _dbBusy ? null : () => unawaited(_checkDb()),
      ),
    ];
  }
}
