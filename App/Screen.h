#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

/// Parses only an already-identified Calculator snapshot. Never returns arbitrary screen text.
enum { IOSUseReplay = -4, IOSUseOpenMode = -3, IOSUseConvert = -2, IOSUseClearStep = -1 };
FOUNDATION_EXPORT NSString * _Nonnull ReadCalculator(id _Nonnull root, NSInteger index, CGRect * _Nonnull target);
FOUNDATION_EXPORT NSString * _Nonnull InspectCalculator(id _Nonnull root);

// Returns fixed categories only. Source labels never leave this function.
FOUNDATION_EXPORT NSString * _Nonnull LiveScreenFact(id _Nonnull root, NSString * _Nonnull bundle, NSString * _Nonnull name, NSString * _Nonnull query);
// Returns status flags and, only for a single UberX row, a local price token.
FOUNDATION_EXPORT NSString * _Nonnull UberPreviewFact(id _Nonnull root, NSString * _Nonnull pickup, NSString * _Nonnull dropoff);

// Ephemeral, bounded accessibility observations. These must never be logged.
FOUNDATION_EXPORT NSDictionary<NSString *,id> * _Nonnull VisibleRows(id _Nonnull root);
FOUNDATION_EXPORT NSString * _Nonnull RidePreviewFact(id _Nonnull root, NSString * _Nonnull bundle, NSString * _Nonnull pickup, NSString * _Nonnull dropoff);
// A bounded, reversible choice on a recognized airport detail screen.
FOUNDATION_EXPORT NSString * _Nonnull AirportDetail(id _Nonnull root, CGRect * _Nonnull target);
FOUNDATION_EXPORT NSString * _Nullable VisualStandardFare(NSArray<NSDictionary *> * _Nonnull rows);
FOUNDATION_EXPORT NSString * _Nonnull DestinationSearch(id _Nonnull root, CGRect * _Nonnull target);
FOUNDATION_EXPORT CGRect VerifiedSkipFrame(id _Nonnull root, NSArray<NSDictionary *> * _Nonnull lines);
FOUNDATION_EXPORT NSString * _Nonnull PublicRouteFields(id _Nonnull root, CGRect * _Nullable pickup);
FOUNDATION_EXPORT NSString * _Nonnull PublicEditorAction(id _Nonnull root, CGRect * _Nonnull frame);
FOUNDATION_EXPORT NSString * _Nonnull PublicSearchResult(id _Nonnull root, BOOL origin, CGRect * _Nonnull target);
FOUNDATION_EXPORT CGRect InspectSkipFrame(id _Nonnull root, NSArray<NSDictionary *> * _Nonnull lines, NSString * _Nonnull * _Nonnull reason);
FOUNDATION_EXPORT NSString * _Nonnull WaymoLocationChoice(id _Nonnull root, CGRect * _Nonnull target);
FOUNDATION_EXPORT NSString * _Nullable WaymoItinerary(id _Nonnull root, BOOL city);
FOUNDATION_EXPORT NSString * _Nonnull WaymoPreviewBack(id _Nonnull root, BOOL city, CGRect * _Nonnull target);
FOUNDATION_EXPORT NSString * _Nonnull PublicResultForStop(id _Nonnull root, BOOL origin, BOOL city, CGRect * _Nonnull target);
FOUNDATION_EXPORT NSString * _Nonnull VisibleWaymoPickup(id _Nonnull root, NSArray<NSDictionary *> * _Nonnull lines, CGRect * _Nonnull target);
FOUNDATION_EXPORT NSString * _Nonnull WaymoStopLayout(id _Nonnull root, BOOL city);
FOUNDATION_EXPORT NSString * _Nonnull LyftHeader(NSArray<NSDictionary *> * _Nonnull lines, NSString * _Nonnull pickup, NSString * _Nonnull dropoff);
FOUNDATION_EXPORT NSString * _Nonnull PublicDestinationFocus(id _Nonnull root, BOOL city, CGRect * _Nonnull frame);
FOUNDATION_EXPORT NSString * _Nonnull VisualDestinationSearch(id _Nonnull root, NSArray<NSDictionary *> * _Nonnull lines, CGRect * _Nonnull target);
FOUNDATION_EXPORT NSString * _Nonnull LyftHeaderWithPlaces(NSArray<NSDictionary *> * _Nonnull lines, NSString * _Nonnull pickup, NSString * _Nonnull dropoff, NSArray<NSString *> * _Nonnull placeLabels);

FOUNDATION_EXPORT CGRect RideHeaderRegion(NSArray<NSDictionary *> * _Nonnull lines, NSString * _Nonnull dropoff);

// nil checks the button. Empty checks fresh focus. Otherwise compare exact text.
FOUNDATION_EXPORT NSString * _Nonnull CreationTarget(id _Nonnull root, BOOL camera, NSString * _Nullable expected, CGRect * _Nonnull frame);
