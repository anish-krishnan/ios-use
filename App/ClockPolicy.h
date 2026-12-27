#import <Foundation/Foundation.h>

// Only for a verified Clock process. Returns permitted row annotations by index.
// No navigation sequence, element coordinates or gestures live in this policy.
FOUNDATION_EXPORT NSDictionary<NSNumber *, NSDictionary *> * _Nonnull
ClockTimerActions(NSArray<NSDictionary *> * _Nonnull rows, NSInteger seconds);
