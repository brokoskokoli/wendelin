import 'package:wendelin_integrations/wendelin_integrations.dart';

import '../transit.dart';
import '../transit_config.dart';
import 'integration_spec.dart';

/// What the transit spec prepares: everything that comes from settings.
typedef TransitParts = ({
  String baseUrl,
  TransitStop? home,
  TransitLocationPort? location,
  DbTimetablesSecrets railSecrets,
});

/// Trains and public transport: MOTIS service (Transitous by default), home
/// stop and GPS position from the settings, optionally the DB rail board
/// with the user's own access. A changed address builds the
/// service anew.
final transitSpec = IntegrationSpec(
  id: 'transit',
  prepare: (ref) {
    final config = ref.watch(transitConfigProvider);
    return (
      baseUrl: config.baseUrl,
      home: config.homeStop,
      location: ref.watch(transitLocationPortProvider),
      railSecrets: ref.watch(dbTimetablesSecretsProvider),
    );
  },
  create: (d) {
    final parts = d.extra<TransitParts>('transit');
    return TransitIntegration(
      service: buildTransitService(
        d.httpClient,
        parts?.baseUrl ?? TransitConfig.defaultBaseUrl,
      ),
      home: parts?.home,
      location: parts?.location,
      // Optional DB rail board; without stored access it sends nothing and
      // the tools answer from the timetable service alone.
      railBoard: parts == null
          ? null
          : buildRailBoardService(d.httpClient, parts.railSecrets),
    );
  },
);
