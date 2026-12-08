/// Trains and public transport: `TransitService`, the MOTIS adapter
/// (Transitous) and the integration `transit` with its tools.
///
/// Entry point of one integration; `wendelin_integrations.dart` re-exports it.
library;

export 'src/transit/motis_transit_service.dart'
    show MotisTransitService, transitUserAgent;
export 'src/transit/transit_integration.dart'
    show ResolvedStop, StopFallback, TransitIntegration, lineMatches;
export 'src/transit/transit_location_port.dart'
    show TransitLocationPort, distanceMeters, roundCoordinate;
export 'src/transit/transit_models.dart'
    show
        TransitDeparture,
        TransitItinerary,
        TransitLeg,
        TransitMode,
        TransitPlace,
        TransitStop,
        TransitTrip,
        TransitTripStop;
export 'src/transit/transit_service.dart' show TransitService;
export 'src/transit/transit_tools.dart'
    show TransitConnectionsTool, TransitDeparturesTool, TransitTrainStatusTool;
