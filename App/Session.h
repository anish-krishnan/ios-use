#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
NS_ASSUME_NONNULL_BEGIN
// Only used on a physical iPhone. No raw coordinates or arbitrary text events from a model.
@interface Session : NSObject
@property (atomic) BOOL cancelled;
@property (nonatomic,copy) NSArray<NSString *> *pickupLabels;
- (NSDictionary<NSString *,id> *)readPage:(NSString *)bundle NS_SWIFT_NAME(readPage(_:));
- (NSString *)selectTab:(NSString *)bundle title:(NSString *)title NS_SWIFT_NAME(selectTab(_:title:));
- (nullable NSData *)screenCrop:(NSString *)bundle rect:(CGRect)rect NS_SWIFT_NAME(screenCrop(_:rect:));
- (NSString *)visualCheck:(NSString *)bundle pickup:(NSString *)pickup dropoff:(NSString *)dropoff NS_SWIFT_NAME(visualCheck(_:pickup:dropoff:));
- (NSString *)advancePublicEditor:(BOOL)city NS_SWIFT_NAME(advancePublicEditor(city:));
- (NSString *)checkWaymoLocation;
- (NSString *)centerMenuCheck;
- (NSString *)airportDetailCheck;
- (NSString *)advanceAirportMenu;
- (NSString *)leaveOtherPreview:(BOOL)city NS_SWIFT_NAME(leaveOtherPreview(city:));
- (NSString *)openDestinationSearch;
- (NSString *)openIndexed:(NSString *)bundle title:(NSString *)title NS_SWIFT_NAME(openIndexed(_:title:));
- (NSString *)createInOpenedApp:(nullable NSString *)text preview:(BOOL)preview NS_SWIFT_NAME(createInOpenedApp(_:preview:));
- (BOOL)returnToReader;
- (NSString *)begin;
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
