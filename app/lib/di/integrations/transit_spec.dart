import 'package:wendelin_integrations/wendelin_integrations.dart';

import '../transit.dart';
import '../transit_config.dart';
import 'integration_spec.dart';

/// What the transit spec prepares: everything that comes from settings.
typedef TransitParts = ({
  String baseUrl,
  TransitStop? home,
  TransitLocationPort? location,
});

/// Trains and public transport: MOTIS service (Transitous by default), home
/// stop and GPS position from the settings. A changed address builds the
/// service anew.
final transitSpec = IntegrationSpec(
  id: 'transit',
  prepare: (ref) {
    final config = ref.watch(transitConfigProvider);
    return (
      baseUrl: config.baseUrl,
      home: config.homeStop,
      location: ref.watch(transitLocationPortProvider),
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
    );
  },
);
