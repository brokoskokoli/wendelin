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

  /// Where the attribution links to.
  static final sourcesUrl = Uri.parse('https://transitous.org/sources/');

  @override
  ConsumerState<TransitScreen> createState() => _TransitState();
}

class _TransitState extends ConsumerState<TransitScreen> {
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
