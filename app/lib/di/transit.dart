import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:wendelin_core/wendelin_core.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';
import 'package:wendelin_storage/wendelin_storage.dart';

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

/// [DbTimetablesSecrets] on the app's [SecretStore]: client id and API key
/// of the user's own DB API Marketplace account (keys `transit.db.*`).
/// Never settings JSON, SQLite, logs or exports.
final class SecretStoreDbTimetablesSecrets implements DbTimetablesSecrets {
  /// Creates the adapter.
  SecretStoreDbTimetablesSecrets(SecretStore store)
    : store = ScopedSecretStore(store, namespace);

  /// The DB part of the device secret store.
  final ScopedSecretStore store;

  /// Prefix of all DB keys in the device secret store.
  static const namespace = 'transit.db.';

  /// Key of the client id (`transit.db.client_id` on the device).
  static const clientIdKey = 'client_id';

  /// Key of the API key (`transit.db.api_key` on the device).
  static const apiKeyKey = 'api_key';

  @override
  Future<DbTimetablesAccess?> access() async {
    final id = await store.read(clientIdKey);
    final key = await store.read(apiKeyKey);
    if (id == null || id.isEmpty || key == null || key.isEmpty) return null;
    return DbTimetablesAccess(clientId: id, apiKey: key);
  }

  /// Stores [access].
  Future<void> save(DbTimetablesAccess access) async {
    await store.write(clientIdKey, access.clientId);
    await store.write(apiKeyKey, access.apiKey);
  }

  /// Deletes the access data.
  Future<void> clear() async {
    await store.delete(clientIdKey);
    await store.delete(apiKeyKey);
  }

  @override
  String toString() => 'SecretStoreDbTimetablesSecrets(<verborgen>)';
}

/// Where the DB access data lives.
final dbTimetablesSecretsProvider = Provider<SecretStoreDbTimetablesSecrets>(
  (ref) => SecretStoreDbTimetablesSecrets(ref.watch(secretStoreProvider)),
);

/// The rail board of the DB Timetables API with the access from [secrets]
/// (read anew for every request; without access it sends nothing).
RailBoardService buildRailBoardService(
  http.Client client,
  DbTimetablesSecrets secrets,
) => DbTimetablesService(client, secrets: secrets);

/// Rail board for „Prüfen“ on the settings page with the given access;
/// tests override it with a `FakeRailBoardService`.
final railBoardCheckProvider =
    Provider<RailBoardService Function(DbTimetablesAccess access)>((ref) {
      final client = ref.watch(httpClientProvider);
      return (access) => buildRailBoardService(client, _FixedAccess(access));
    });

final class _FixedAccess implements DbTimetablesSecrets {
  const _FixedAccess(this._access);
  final DbTimetablesAccess _access;
  @override
  Future<DbTimetablesAccess?> access() async => _access;
}

/// The current position for „from here“: the device position while the
/// user ticked „GPS-Position verwenden“ on the transit page
/// ([TransitConfig.useGps]), independent of the `location` integration;
/// `null` while it is off. The port answers `null` without the permission,
/// without a fix within 12 s or on errors, and asks anew for every question.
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
  static const timeout = LocationPort.lookupTimeout;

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
