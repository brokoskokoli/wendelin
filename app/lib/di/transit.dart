import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

import 'app_settings.dart';
import 'preferences.dart';
import 'providers.dart';
import 'transit_config.dart';
import 'weather.dart' show wendelinAppVersion;

/// Service address, home stop and GPS box of „Bahn und Nahverkehr“.
final transitConfigProvider =
    NotifierProvider<TransitConfigNotifier, TransitConfig>(
      TransitConfigNotifier.new,
    );

/// Transit setting.
final class TransitConfigNotifier extends Notifier<TransitConfig> {
  @override
  TransitConfig build() => ref.watch(startupProvider).transit;

  /// Stores [config].
  Future<void> set(TransitConfig config) async {
    state = config;
    await ref.read(storageProvider).settings.set(AppSettings.transit, config);
  }
}

/// The timetable service at [baseUrl] with the shared HTTP client.
MotisTransitService buildTransitService(http.Client client, String baseUrl) =>
    MotisTransitService(
      client,
      baseUrl: Uri.parse(baseUrl),
      userAgent: transitUserAgent(wendelinAppVersion),
    );

/// Stop search of the settings page (home stop), at the configured
/// service address.
final transitStopSearchProvider = Provider<TransitService>(
  (ref) => buildTransitService(
    ref.watch(httpClientProvider),
    ref.watch(transitConfigProvider.select((c) => c.baseUrl)),
  ),
);

/// The current position for „from here“: the device position while the
/// user ticked „GPS-Position verwenden“ on the transit page
/// ([TransitConfig.useGps]), independent of the `location` integration;
/// `null` while it is off. The port answers `null` without the permission,
/// without a fix within 8 s or on errors, and asks anew for every question.
///
/// Stop names near the position end up in the answer and so at the
/// provider: the position is only used for a target that meets the
/// sensitive minimum (default `tee` if none is set), or if the user marked
/// `location` as not sensitive. Any other target gets `null`.
final transitLocationPortProvider = Provider<TransitLocationPort?>((ref) {
  if (!ref.watch(transitConfigProvider.select((c) => c.useGps))) return null;
  final port = ref.watch(platformPortsProvider).location;
  if (port == null) return null;
  return GatedTransitLocation(port, () {
    final prefs = ref.read(toolPrefsProvider);
    return (
      minimum: prefs.sensitiveMinimum ?? PrivacyLevel.tee,
      notSensitive: prefs.sensitive['location'] == false,
    );
  });
});

/// Hands the device position only to targets that may see it ([rules]:
/// sensitive minimum, `location` marked as not sensitive); `null` instead
/// of an error, without permission, after [timeout] or when cancelled.
@visibleForTesting
final class GatedTransitLocation implements TransitLocationPort {
  /// Creates the gate over [port].
  const GatedTransitLocation(this._port, this._rules);

  /// Upper bound for one lookup.
  static const timeout = Duration(seconds: 8);

  final LocationPort _port;
  final ({PrivacyLevel minimum, bool notSensitive}) Function() _rules;

  @override
  Future<GeoFix?> current({CancelToken? cancel, PrivacyLevel? level}) async {
    final rules = _rules();
    final allowed =
        rules.notSensitive || (level != null && level.isAtLeast(rules.minimum));
    if (!allowed || (cancel?.isCancelled ?? false)) return null;
    final lookup = _lookup();
    // A lookup that loses against cancel or timeout may still fail later.
    unawaited(lookup.then<void>((_) {}, onError: (Object _) {}));
    return Future.any<GeoFix?>([
      lookup,
      Future<GeoFix?>.delayed(timeout),
      if (cancel != null) cancel.whenCancelled.then<GeoFix?>((_) => null),
    ]);
  }

  Future<GeoFix?> _lookup() async {
    try {
      if (!await _port.hasPermission()) return null;
      return await _port.current();
    } on Exception {
      // A failed lookup means „no position“ (home stop or error text).
      return null;
    }
  }
}
