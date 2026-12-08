/// Trains and public transport: `TransitService` and the MOTIS adapter
/// (Transitous).
///
/// Entry point of one integration; `wendelin_integrations.dart` re-exports it.
library;

export 'src/transit/motis_transit_service.dart'
    show MotisTransitService, transitUserAgent;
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
