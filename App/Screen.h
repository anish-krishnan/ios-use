#import "WaymoPolicy.h"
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
// A navigation marker requires native structure. Ordinary rows are evidence only.
FOUNDATION_EXPORT NSDictionary<NSString *,id> * _Nonnull IndexedPage(id _Nonnull root);
// A task can carry a user-supplied search and choice on clarification. This
// allows only a unique matching suggestion while the existing query is visible.
FOUNDATION_EXPORT NSDictionary * _Nullable InteractionScope(NSArray<NSDictionary<NSString *,NSString *> *> * _Nonnull grants, BOOL clock);
// Bind only a verified user source to a matching, newly observed candidate.
// This changes authorization, never dispatches an event, and invalidates row IDs.
FOUNDATION_EXPORT NSDictionary * _Nullable BindInteraction(NSDictionary * _Nonnull expected, NSDictionary * _Nonnull fresh,
    NSInteger index, NSDictionary * _Nonnull scope, NSDictionary<NSString *,NSString *> * _Nonnull grant);
FOUNDATION_EXPORT NSDictionary<NSString *,id> * _Nonnull InteractionPage(id _Nonnull root, NSDictionary * _Nullable inputs);
// Only a trusted, locally resolved route can authorize preview editor actions.
FOUNDATION_EXPORT NSDictionary<NSString *,id> * _Nonnull PreviewPage(id _Nonnull root, NSDictionary<NSString *,NSString *> * _Nonnull route);
FOUNDATION_EXPORT NSDictionary<NSString *,id> * _Nonnull PreviewPageWithSelections(id _Nonnull root,
    NSDictionary<NSString *,NSString *> * _Nonnull route, NSString * _Nonnull bundle, NSSet<NSString *> * _Nonnull selections);
FOUNDATION_EXPORT NSString * _Nonnull RidePreviewFact(id _Nonnull root, NSString * _Nonnull bundle, NSString * _Nonnull pickup, NSString * _Nonnull dropoff);
FOUNDATION_EXPORT NSString * _Nullable FareWithCorrectedBadge(NSArray<NSDictionary *> * _Nonnull rows, NSArray<NSDictionary *> * _Nonnull badges);
FOUNDATION_EXPORT NSString * _Nullable VisualStandardFare(NSArray<NSDictionary *> * _Nonnull rows);
// A directed itinerary and one current footer fare. Never returns a target.
FOUNDATION_EXPORT NSString * _Nullable SingleFareItinerary(id _Nonnull root, NSString * _Nonnull pickupName, NSString * _Nonnull dropoffName);
FOUNDATION_EXPORT NSString * _Nonnull LyftHeader(NSArray<NSDictionary *> * _Nonnull lines, NSString * _Nonnull pickup, NSString * _Nonnull dropoff);
FOUNDATION_EXPORT NSString * _Nonnull LyftHeaderWithPlaces(NSArray<NSDictionary *> * _Nonnull lines, NSString * _Nonnull pickup, NSString * _Nonnull dropoff, NSArray<NSString *> * _Nonnull placeLabels);

FOUNDATION_EXPORT CGRect RideHeaderRegion(NSArray<NSDictionary *> * _Nonnull lines, NSString * _Nonnull dropoff);

// nil checks the button. Empty checks fresh focus. Otherwise compare exact text.
FOUNDATION_EXPORT NSString * _Nonnull CreationTarget(id _Nonnull root, BOOL camera, NSString * _Nullable expected, CGRect * _Nonnull frame);

// Shared driver check against a new native observation, once per verification pass.
FOUNDATION_EXPORT NSArray * _Nullable CheckedNavigation(NSDictionary * _Nonnull expected, NSDictionary * _Nonnull fresh,
    NSInteger index, NSDictionary * _Nullable values, NSSet * _Nonnull attempts, NSString * _Nullable * _Nonnull text);
FOUNDATION_EXPORT NSArray * _Nullable CheckedInteraction(NSDictionary * _Nonnull expected, NSDictionary * _Nonnull fresh,
    NSInteger index, NSDictionary * _Nonnull inputs, NSSet * _Nonnull attempts, NSString * _Nullable * _Nonnull text);
// Validate the hit-test snapshot against a marked native control.
FOUNDATION_EXPORT NSString * _Nullable CheckedPreviewHit(id _Nullable hit, NSDictionary * _Nonnull action);
