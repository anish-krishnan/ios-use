#import <Foundation/Foundation.h>

// Only the location sheet can consume a pair of verified itinerary selections.
// The returned native target still requires hit tests and visual corroboration.
FOUNDATION_EXPORT BOOL WaymoPickupAuthorized(NSString * _Nonnull bundle, NSSet * _Nullable selections);
FOUNDATION_EXPORT id _Nullable WaymoPickupChoice(NSArray * _Nonnull rows, NSArray * _Nonnull sources,
    NSString * _Nonnull pickup, id _Nullable * _Nonnull covered);
FOUNDATION_EXPORT BOOL VisibleLocationChoice(NSArray * _Nonnull lines, NSDictionary * _Nonnull page,
    NSDictionary * _Nonnull action, NSString * _Nonnull pickup);
