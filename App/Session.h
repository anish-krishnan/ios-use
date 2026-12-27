#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#if DEBUG
#import "Screen.h"
#endif
NS_ASSUME_NONNULL_BEGIN
// Only used on a physical iPhone. No raw coordinates or arbitrary text events from a model.
@interface Session : NSObject
@property (atomic) BOOL cancelled;
@property (nonatomic,copy) NSArray<NSString *> *pickupLabels;
- (NSDictionary<NSString *,id> *)readPage:(NSString *)bundle NS_SWIFT_NAME(readPage(_:));
- (NSString *)selectTab:(NSString *)bundle title:(NSString *)title NS_SWIFT_NAME(selectTab(_:title:));
- (nullable NSData *)fullScreen:(NSString *)bundle NS_SWIFT_NAME(fullScreen(_:));
- (nullable NSData *)screenCrop:(NSString *)bundle rect:(CGRect)rect NS_SWIFT_NAME(screenCrop(_:rect:));
- (NSString *)visualCheck:(NSString *)bundle pickup:(NSString *)pickup dropoff:(NSString *)dropoff NS_SWIFT_NAME(visualCheck(_:pickup:dropoff:));
- (NSString *)openIndexed:(NSString *)bundle title:(NSString *)title NS_SWIFT_NAME(openIndexed(_:title:));
#if DEBUG
- (BOOL)attachScrollFixture;
#endif
// Use only after a foreground route check. The native driver derives any text from these resolved stops.
- (BOOL)startPreview:(NSString *)bundle route:(NSDictionary<NSString *,NSString *> *)route NS_SWIFT_NAME(startPreview(_:route:));
// Configure the task before observing. Add a validated input only against its current native row.
- (BOOL)configureInteraction:(NSArray<NSDictionary<NSString *,NSString *> *> *)inputs NS_SWIFT_NAME(configureInteraction(_:));
- (NSString *)bindInteraction:(NSDictionary<NSString *,NSString *> *)grant row:(NSInteger)row bundle:(NSString *)bundle
    NS_SWIFT_NAME(bindInteraction(_:row:bundle:));
// Only the app verified by openIndexed or startPreview. Row IDs are zero-based in the last read.
- (NSDictionary<NSString *,id> *)readIndexed:(NSString *)bundle NS_SWIFT_NAME(readIndexed(_:));
- (NSString *)navigateIndexed:(NSString *)bundle row:(NSInteger)row NS_SWIFT_NAME(navigateIndexed(_:row:));
- (NSString *)createInOpenedApp:(nullable NSString *)text preview:(BOOL)preview NS_SWIFT_NAME(createInOpenedApp(_:preview:));
- (BOOL)returnToReader;
- (NSString *)begin;
- (NSString *)beginGuidedPreview;
- (NSString *)beginComparison:(BOOL)threeProviders;
- (NSString *)openCalculator;
- (BOOL)launchReader:(NSString *)bundle NS_SWIFT_NAME(launchReader(_:));
- (NSString *)observe:(NSString *)bundle name:(NSString *)name query:(NSString *)query NS_SWIFT_NAME(observe(_:name:query:));
- (NSString *)prepareStart;
- (NSString *)selectBasic;
- (NSString *)inspectCalculator;
- (NSString *)readDisplay;
- (NSString *)pressNext;
@property (nonatomic,readonly,copy) NSString *cleanupStatus;
- (BOOL)finish;
@end
NS_ASSUME_NONNULL_END
