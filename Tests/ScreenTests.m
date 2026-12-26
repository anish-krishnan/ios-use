#import <XCTest/XCTest.h>
#import "../App/Screen.h"

@interface MockElement : NSObject
@property (copy) NSString *label;
@property (copy) NSString *value;
@property (assign) NSUInteger elementType;
@property (assign) CGRect frame;
@property (assign) BOOL enabled;
@property (assign) BOOL hasKeyboardFocus;
@property (copy) NSString *placeholderValue;
@property (strong) NSMutableArray *children;
@end
@implementation MockElement
@end

@interface ScreenTests : XCTestCase
@end
@implementation ScreenTests
- (MockElement *)makeRoot {
    MockElement *root = [MockElement new];
    root.frame = CGRectMake(0,0,400,880);
    root.children = [NSMutableArray new];
    const CGRect frames[] = {
        {30,600,55,55}, {110,600,55,55}, {270,600,55,55}, {30,440,55,55},
        {270,680,55,55}, {270,440,55,55}, {270,230,55,55}
    };
    for (NSString *name in @[@"1",@"2",@"plus",@"7",@"equals",@"multiply",@"0"]) {
        MockElement *child = [MockElement new];
        child.label = name;
        child.enabled = YES;
        child.elementType = [name isEqual:@"0"] ? 48 : 9;
        child.frame = frames[root.children.count];
        [root.children addObject:child];
    }
    return root;
}

- (void)testClearRequiresDistinctEnabledAC {
    MockElement *root = [self makeRoot];
    [(MockElement *)root.children.lastObject setLabel:@"pending"];
    CGRect target;
    XCTAssertTrue([ReadCalculator(root,IOSUseClearStep,&target) hasPrefix:@"!"]);
    MockElement *ac = [MockElement new];
    ac.elementType = 20;
    ac.frame = CGRectMake(30,360,55,55);
    ac.enabled = YES;
    ac.label = @"Clear";
    [root.children addObject:ac];
    XCTAssertTrue([ReadCalculator(root,IOSUseClearStep,&target) hasPrefix:@"!"]);
    ac.label = @"All Clear";
    XCTAssertEqualObjects(ReadCalculator(root,IOSUseClearStep,&target), @"AC");
    XCTAssertTrue(CGRectEqualToRect(ac.frame,target));
    XCTAssertTrue([ReadCalculator(root,0,&target) hasPrefix:@"!"]);
    ac.enabled = NO;
    XCTAssertTrue([ReadCalculator(root,IOSUseClearStep,&target) hasPrefix:@"!"]);
    ac.enabled = YES;
    [root.children addObject:ac];
    XCTAssertTrue([ReadCalculator(root,IOSUseClearStep,&target) hasPrefix:@"!"]);
    XCTAssertTrue(CGRectIsEmpty(target));
}
- (void)testUnrelatedOverlayCoversTap {
    MockElement *root = [self makeRoot];
    MockElement *overlay = [MockElement new];
    overlay.elementType = 9;
    overlay.frame = [(MockElement *)root.children.firstObject frame];
    overlay.label = @"Other";
    [root.children addObject:overlay];
    CGRect target;
    XCTAssertTrue([ReadCalculator(root,0,&target) hasPrefix:@"!"]);
    XCTAssertTrue(CGRectIsEmpty(target));
}
- (void)testConversionRequiresTwoZeroFieldsAndSwap {
    MockElement *root = [self makeRoot];
    CGRect target;
    for (NSString *name in @[@"Change Mode", @"Swap units", @"Input", @"Input"]) {
        MockElement *node = [MockElement new];
        node.elementType = [name isEqual:@"Input"] ? 48 : 9;
        node.label = name;
        node.value = @"0";
        node.frame = CGRectMake(220, 50 + (root.children.count-6)*70, 60, 55);
        node.enabled = YES;
        [root.children addObject:node];
    }
    XCTAssertTrue([ReadCalculator(root,0,&target) hasPrefix:@"!"]);
    XCTAssertEqualObjects(ReadCalculator(root,IOSUseOpenMode,&target), @"Change Mode");
    [(MockElement *)root.children.lastObject setValue:@"1"];
    XCTAssertTrue([ReadCalculator(root,IOSUseOpenMode,&target) hasPrefix:@"!"]);
    XCTAssertTrue(CGRectIsEmpty(target));
}
- (void)testCompletedExpressionAboveAnswer {
    MockElement *root = [self makeRoot];
    MockElement *answer = root.children.lastObject;
    answer.label = @"19";
    answer.frame = CGRectMake(285,262,51,79);
    MockElement *container = [MockElement new];
    container.elementType = 1;
    container.value = @"19";
    container.frame = CGRectMake(272,256,74,90);
    [root.children addObject:container];
    MockElement *expression = [MockElement new];
    expression.elementType = 48;
    expression.label = @"12 + 7";
    expression.frame = CGRectMake(264,225,72,34);
    [root.children addObject:expression];
    CGRect target;
    XCTAssertEqualObjects(ReadCalculator(root,5,&target), @"19");
    XCTAssertTrue(CGRectIsEmpty(target));
    XCTAssertTrue([ReadCalculator(root,4,&target) hasPrefix:@"!"]);
    XCTAssertTrue([ReadCalculator(root,IOSUseReplay,&target) hasPrefix:@"!"]);
    MockElement *reset = [MockElement new];
    reset.elementType = 20;
    reset.label = @"AC";
    reset.enabled = YES;
    reset.frame = CGRectMake(20,360,50,50);
    [root.children addObject:reset];
    XCTAssertEqualObjects(ReadCalculator(root, IOSUseReplay, &target), @"AC");
    XCTAssertTrue(CGRectEqualToRect(reset.frame,target));
    expression.label = @"Different calculation";
    XCTAssertTrue([ReadCalculator(root,IOSUseReplay,&target) hasPrefix:@"!"]);
    XCTAssertTrue(CGRectIsEmpty(target));
    expression.label = @"12 + 7";
    expression.frame = CGRectOffset(expression.frame,0,150);
    XCTAssertTrue([ReadCalculator(root,5,&target) hasPrefix:@"!"]);
    expression.frame = CGRectOffset(expression.frame,0,-150);
    answer.label = @"7";
    XCTAssertTrue([ReadCalculator(root,5,&target) hasPrefix:@"!"]);
}
- (void)testEachPressAndFinalRead {
    MockElement *root = [self makeRoot];
    NSArray *values = @[@"0",@"1",@"12",@"12 +",@"12 + 7",@"19"];
    for (NSInteger i=0; i<6; i++) {
        [root.children.lastObject setLabel:values[i]];
        CGRect target;
        XCTAssertEqualObjects(ReadCalculator(root,i,&target),[values[i] stringByReplacingOccurrencesOfString:@" " withString:@""]);
        XCTAssertTrue(CGRectEqualToRect(target, i==5 ? CGRectZero : [(MockElement *)root.children[i] frame]));
    }
}
- (void)testSystemKeysAndMirroredDisplay {
    MockElement *root = [self makeRoot];
    for (MockElement *node in root.children) if (node.elementType == 9) node.elementType = 20;
    MockElement *text = root.children.lastObject;
    text.label = @"Display";
    text.value = @"0";
    MockElement *container = [MockElement new];
    container.elementType = 1;
    container.frame = CGRectInset(text.frame,-4,-4);
    container.value = @"0";
    [root.children addObject:container];
    CGRect target;
    XCTAssertEqualObjects(ReadCalculator(root,0,&target), @"0");
    container.value = @"1";
    XCTAssertTrue([ReadCalculator(root,0,&target) hasPrefix:@"!"]);
    container.value = @"0";
    container.frame = CGRectOffset(text.frame,0,110);
    XCTAssertTrue([ReadCalculator(root,0,&target) hasPrefix:@"!"]);
}
- (void)testRefusesNonzeroStart {
    MockElement *root = [self makeRoot];
    MockElement *display = root.children.lastObject;
    display.label = @"Input";
    display.value = @"1";
    CGRect target;
    XCTAssertTrue([ReadCalculator(root,0,&target) hasPrefix:@"!"]);
    XCTAssertTrue(CGRectIsEmpty(target));
    display.value = @"\u200e0\u200f";
    XCTAssertEqualObjects(ReadCalculator(root,0,&target), @"0");
}
- (void)testAmbiguityAndAlertsBlockInput {
    for (NSInteger failure = 0; failure < 7; ++failure) {
        MockElement *root = [self makeRoot];
        MockElement *first = root.children.firstObject;
        switch (failure) {
            case 0: [root.children addObject:first]; break;
            case 1: first.enabled = NO; break;
            case 2: [root.children addObject:root.children.lastObject]; break;
            case 3: first.elementType = 7; break;
            case 4: first.frame = [(MockElement *)root.children[3] frame]; break;
            case 5: [root.children.lastObject setLabel:@"private screen string"]; break;
            case 6: [root.children removeObjectAtIndex:2]; break;
        }
        CGRect target;
        NSString *status = ReadCalculator(root,0,&target);
        XCTAssertTrue([status hasPrefix:@"!"]);
        XCTAssertFalse([status containsString:@"private"]);
        XCTAssertTrue(CGRectIsEmpty(target));
    }
}
- (void)testInspectionUsesClosedVocabulary {
    MockElement *root = [self makeRoot];
    [root.children.lastObject setLabel:@"12 +"];
    XCTAssertTrue([InspectCalculator(root) containsString:@"Expected pending sum"]);
    [root.children.lastObject setLabel:@"private value"];
    XCTAssertFalse([InspectCalculator(root) containsString:@"private"]);
    for (NSString *name in @[@"Swap units",@"Sin",@"Cos"]) {
        MockElement *node = [MockElement new];
        node.elementType = 9;
        node.label = name;
        [root.children addObject:node];
    }
    XCTAssertTrue([InspectCalculator(root) containsString:@"Swap units"]);
    XCTAssertTrue([InspectCalculator(root) containsString:@"Scientific keys"]);
}
- (void)testOperatorPositionMustAgreeWithLabel {
    for (NSInteger mode = 0; mode < 4; mode++) {
        MockElement *root = [self makeRoot];
        MockElement *plus = root.children[2], *times = root.children[5];
        [root.children.lastObject setLabel:@"12"];
        switch (mode) {
            case 0: plus.label = @"multiply"; times.label = @"plus"; break;
            case 1: plus.frame = CGRectOffset(plus.frame,0,-80); break;
            case 2: [root.children removeObject:times]; break;
            case 3: [root.children addObject:times]; break;
        }
        CGRect target;
        XCTAssertTrue([ReadCalculator(root,2,&target) hasPrefix:@"!"]);
        XCTAssertTrue(CGRectIsEmpty(target));
    }
}
- (void)testWrongOperatorLeavesNoTarget {
    MockElement *root = [self makeRoot];
    CGRect target;
    for (NSString *text in @[@"12 ×", @"12 x", @"12*", @"12 X"]) {
        [root.children.lastObject setLabel:text];
        XCTAssertTrue([ReadCalculator(root,3,&target) hasPrefix:@"!Unexpected multiplication"]);
        XCTAssertTrue(CGRectIsEmpty(target));
    }
}
- (void)testInspectGridEvenWithUnexpectedDisplay {
    MockElement *root = [self makeRoot];
    [root.children.lastObject setLabel:@"12 ×"];
    XCTAssertTrue([InspectCalculator(root) containsString:@"Basic grid matched"]);
    XCTAssertTrue([InspectCalculator(root) containsString:@"Unexpected multiplication"]);
    [root.children[2] setLabel:@"multiply"];
    [root.children[5] setLabel:@"plus"];
    XCTAssertTrue([InspectCalculator(root) containsString:@"positions reversed"]);
    [root.children removeObjectAtIndex:2];
    XCTAssertTrue([InspectCalculator(root) containsString:@"Multiply label missing"]);
}
- (void)testMapTitleAndPrivacy {
    MockElement *root = [self makeRoot];
    MockElement *text = root.children.lastObject;
    text.label = @"A private suggestion";
    XCTAssertEqualObjects(LiveScreenFact(root,@"com.apple.Maps",@"City Park",@"park"),@"maps");
    text.label = @"City Park";
    XCTAssertEqualObjects(LiveScreenFact(root,@"com.apple.Maps",@"City Park",@"park"),@"place");
    text.elementType = 7;
    XCTAssertEqualObjects(LiveScreenFact(root,@"com.apple.Maps",@"City Park",@"park"),@"prompt");
    XCTAssertEqualObjects(LiveScreenFact(root,@"other",@"City Park",@"park"),@"blocked");
}
- (void)testRideObservationCannotClaimQuote {
    MockElement *root = [self makeRoot];
    MockElement *text = root.children.lastObject;
    text.label = @"Where to?";
    XCTAssertEqualObjects(LiveScreenFact(root,@"com.ubercab.UberClient",@"",@""),@"destination");
    text.label = @"$19.95";
    XCTAssertEqualObjects(LiveScreenFact(root,@"com.ubercab.UberClient",@"",@""),@"priceUnverified");
    text.label = @"Sign in";
    XCTAssertEqualObjects(LiveScreenFact(root,@"com.ubercab.UberClient",@"",@""),@"prompt");
}
- (void)testFareNeedsBothEndpointsAndSingleClassPrice {
    MockElement *root = [self makeRoot];
    MockElement *row = root.children.lastObject;
    row.label = @"UberX, 5 min, $21.49";
    XCTAssertTrue([UberPreviewFact(root,@"Station",@"Point") hasPrefix:@"preview."]);
    MockElement *from = [MockElement new], *to = [MockElement new];
    from.frame = CGRectMake(10,100,100,30);
    to.frame = CGRectMake(10,150,100,30);
    from.elementType = to.elementType = 48;
    from.label = @"Pickup: Station";
    to.label = @"Destination: Point";
    [root.children addObjectsFromArray:@[from,to]];
    XCTAssertEqualObjects(UberPreviewFact(root,@"Station",@"Point"),@"bound:$21.49");
    XCTAssertTrue([UberPreviewFact(root,@"Point",@"Station") hasPrefix:@"preview."]);
    row.label = @"UberX, $13.00 or $20.00";
    XCTAssertTrue([UberPreviewFact(root,@"Station",@"Point") hasPrefix:@"preview."]);
    row.label = @"UberX, save $4.00";
    XCTAssertTrue([UberPreviewFact(root,@"Station",@"Point") hasPrefix:@"preview."]);
}

- (void)testInvalidTripStatusOverridesMatchingAndPartialFares {
    NSDictionary *fares = @{@"com.ubercab.UberClient":@"UberX, $11.00",
                             @"com.zimride.instant":@"Lyft, $11.00",
                             @"com.waymo.client":@"Waymo, $11.00"};
    for (NSString *bundle in fares) {
        MockElement *root = [self makeRoot];
        [root.children[0] setLabel:@"Pickup: Station"];
        [root.children[1] setLabel:@"Destination: Point"];
        [root.children.lastObject setLabel:fares[bundle]];
        MockElement *banner = root.children[2];
        banner.elementType = 75;
        for (NSString *text in @[@"Estimated arrival in 3 min", @"Schedule a ride",
                                 @"Schedule for later", @"Promo expired", @"Prices may change"]) {
            banner.label = text;
            XCTAssertEqualObjects(RidePreviewFact(root,bundle,@"Station",@"Point"),@"bound:$11.00", @"%@",text);
        }
        for (NSString *text in @[@"Your price has expired.", @"Fare no longer valid", @"Refresh prices",
                                 @"Your trip is in progress", @"Ride confirmed", @"Driver assigned",
                                 @"Your car is on the way", @"Cancel ride", @"Trip completed"]) {
            banner.label = text;
            XCTAssertEqualObjects(RidePreviewFact(root,bundle,@"Station",@"Point"),@"blocked", @"%@",text);
        }
        banner.label = @"Quote";
        banner.value = @"Expired";
        XCTAssertEqualObjects(RidePreviewFact(root,bundle,@"Station",@"Point"),@"blocked");
        [root.children[1] setLabel:@""];
        XCTAssertEqualObjects(RidePreviewFact(root,bundle,@"Station",@"Point"),@"blocked");
        banner.frame = CGRectMake(0,900,100,40);
        XCTAssertTrue([RidePreviewFact(root,bundle,@"Station",@"Point") hasPrefix:@"preview."]);
    }
}

- (void)testReaderRejectsSensitiveAndHiddenRows {
    MockElement *root = [self makeRoot];
    MockElement *row = root.children.lastObject;
    row.label = @"name@example.org";
    XCTAssertEqual([VisibleRows(root)[@"rows"] count],6u);
    row.label = @"hidden";
    row.frame = CGRectMake(10,900,100,50);
    XCTAssertEqual([VisibleRows(root)[@"rows"] count],6u);
    row.elementType = 50;
    XCTAssertEqualObjects(VisibleRows(root)[@"error"],@"prompt");
}

- (void)testProviderSpecificStandardFare {
    MockElement *root = [self makeRoot];
    MockElement *row = root.children.lastObject;
    row.label = @"Lyft, $15.99";
    [root.children[0] setLabel:@"Pickup: Terminal"];
    [root.children[1] setLabel:@"Destination: City Park"];
    XCTAssertEqualObjects(RidePreviewFact(root,@"com.zimride.instant",@"Terminal",@"City Park"),@"bound:$15.99");
    XCTAssertFalse([UberPreviewFact(root,@"Terminal",@"City Park") hasPrefix:@"bound:"]);
    row.label = @"Lyft XL, $18.99";
    XCTAssertFalse([RidePreviewFact(root,@"com.zimride.instant",@"Terminal",@"City Park") hasPrefix:@"bound:"]);
}

- (void)testOnlyOptionalAirportSkip {
    MockElement *root = [self makeRoot];
    [root.children.lastObject setLabel:@"San Francisco International Airport drop-off. Select airline"];
    MockElement *button = root.children[1];
    button.label = @"Skip";
    CGRect target;
    XCTAssertEqualObjects(AirportDetail(root,&target),@"eligible");
    XCTAssertTrue(CGRectEqualToRect(target,button.frame));
    for (NSString *title in @[@"Confirm",@"Pay now",@"Request Lyft",@"$5.00"]) {
        [root.children[2] setLabel:title];
        XCTAssertNotEqualObjects(AirportDetail(root,&target),@"eligible");
        XCTAssertTrue(CGRectIsEmpty(target));
    }
    [root.children[2] setLabel:@"Skip"];
    XCTAssertNotEqualObjects(AirportDetail(root,&target),@"eligible");
    [root.children[2] setLabel:@"Other"];
    button.enabled = NO;
    XCTAssertNotEqualObjects(AirportDetail(root,&target),@"eligible");
    button.enabled = YES;
    button.label = @"Any terminal";
    XCTAssertEqualObjects(AirportDetail(root,&target),@"general");
    button.label = @"Terminal 1";
    XCTAssertEqualObjects(AirportDetail(root,&target),@"example");
    [root.children[2] setLabel:@"View prices"];
    XCTAssertEqualObjects(AirportDetail(root,&target),@"view");
    [root.children[2] setLabel:@"Other"];
    button.label = @"Skip";
    [root.children.lastObject setLabel:@"Skip setup?"];
    XCTAssertNotEqualObjects(AirportDetail(root,&target),@"eligible");
}

- (void)testVisualPriceAlignmentAndAmbiguity {
    NSDictionary *standard = @{@"label":@"Lyft",@"x":@0.25,@"y":@0.4};
    NSDictionary *price = @{@"label":@"$14.49",@"x":@0.85,@"y":@0.407};
    XCTAssertEqualObjects(VisualStandardFare(@[standard,price]),@"$14.49");
    XCTAssertNil(VisualStandardFare(@[standard,price,price]));
    XCTAssertNil(VisualStandardFare(@[price]));
    XCTAssertNil(VisualStandardFare(@[standard,@{@"label":@"$8.00",@"x":@0.92,@"y":@0.18}]));
    XCTAssertNil(VisualStandardFare(@[standard,price,@{@"label":@"Save 5%",@"x":@0.55,@"y":@0.41}]));
}

- (void)testDestinationSearchRejectsUnrelatedControls {
    MockElement *root = [self makeRoot];
    MockElement *button = root.children[0];
    button.frame = CGRectMake(30,300,300,56);
    button.label = @"Where to?";
    CGRect target;
    XCTAssertEqualObjects(DestinationSearch(root,&target),@"destination");
    for (NSString *bad in @[@"Where to?",@"$12.99",@"Confirm ride",@"Request ride",@"Payment"]) {
        [root.children[1] setLabel:bad];
        XCTAssertNotEqualObjects(DestinationSearch(root,&target),@"destination");
        XCTAssertTrue(CGRectIsEmpty(target));
    }
    [root.children[1] setLabel:@"Other"];
    button.label = @"Where to? Order";
    XCTAssertNotEqualObjects(DestinationSearch(root,&target),@"destination");
}

- (void)testPersonalizedWaymoSearchNeedsHomeContext {
    MockElement *root = [self makeRoot];
    NSDictionary *greeting = @{@"label":@"Where to, Sam?",@"x":@0.43,@"y":@0.67};
    NSArray *lines = @[greeting,@{@"label":@"Your car can arrive in",@"y":@0.82},
        @{@"label":@"Add work",@"y":@0.58},@{@"label":@"San Francisco City Hall"},@{@"label":@"Ferry Building"}];
    CGRect target;
    XCTAssertEqualObjects(VisualDestinationSearch(root,lines,&target),@"visibleSearch");
    XCTAssertTrue(CGRectContainsPoint(target,CGPointMake(172,290)));
    NSArray *shortcuts = @[greeting,@{@"label":@"Add home",@"y":@0.58},@{@"label":@"Add work",@"y":@0.58}];
    XCTAssertEqualObjects(VisualDestinationSearch(root,shortcuts,&target),@"visibleSearch");
    XCTAssertEqualObjects(VisualDestinationSearch(root,[shortcuts subarrayWithRange:NSMakeRange(0,2)],&target),@"noHomeContext");
    XCTAssertTrue(CGRectIsEmpty(target));
    for (NSArray *bad in @[@[greeting],[lines arrayByAddingObject:greeting],[lines arrayByAddingObject:@{@"label":@"Request ride"}]]) {
        XCTAssertNotEqualObjects(VisualDestinationSearch(root,bad,&target),@"visibleSearch");
        XCTAssertTrue(CGRectIsEmpty(target));
    }
    [root.children[0] setFrame:CGRectMake(85,250,210,75)];
    [root.children[0] setLabel:@"Add home"];
    XCTAssertEqualObjects(VisualDestinationSearch(root,lines,&target),@"conflict");
    XCTAssertTrue(CGRectIsEmpty(target));
}

- (void)testSkipRequiresVisualAndSemanticAgreement {
    MockElement *root = [self makeRoot];
    MockElement *skip = root.children[0];
    skip.label = @"Skip";
    skip.frame = CGRectMake(100,410,200,60);
    NSArray *lines = @[@{@"label":@"Choose drop-off at SFO"},@{@"label":@"Rental Car Center"},@{@"label":@"Skip",@"x":@0.5,@"y":@0.5}];
    XCTAssertTrue(CGRectEqualToRect(VerifiedSkipFrame(root,lines),skip.frame));
    XCTAssertTrue(CGRectIsEmpty(VerifiedSkipFrame(root,[lines arrayByAddingObject:@{@"label":@"Confirm"}])));
    XCTAssertTrue(CGRectIsEmpty(VerifiedSkipFrame(root,[lines subarrayWithRange:NSMakeRange(1,2)])));
    skip.frame = CGRectOffset(skip.frame,0,50);
    XCTAssertTrue(CGRectIsEmpty(VerifiedSkipFrame(root,lines)));
    skip.frame = CGRectMake(100,410,200,60);
    skip.enabled = NO;
    XCTAssertTrue(CGRectIsEmpty(VerifiedSkipFrame(root,lines)));
}

- (void)testPublicFieldsRequireUnambiguousFocus {
    MockElement *root = [self makeRoot];
    MockElement *from = root.children[0], *to = root.children[1], *keyboard = root.children[2];
    keyboard.elementType = 19;
    from.frame = CGRectMake(55,95,260,46);
    to.frame = CGRectMake(55,150,260,46);
    from.elementType = to.elementType = 49;
    from.label = @"Pickup"; to.label = @"Where to?";
    from.value = @"Current location"; to.hasKeyboardFocus = YES;
    CGRect frame;
    XCTAssertEqualObjects(PublicEditorAction(root,&frame),@"focusPickup");
    from.value = @"Someone's address";
    XCTAssertEqualObjects(PublicEditorAction(root,&frame),@"inspect");
    from.value = nil; from.hasKeyboardFocus = YES;
    XCTAssertEqualObjects(PublicEditorAction(root,&frame),@"inspect");
    to.hasKeyboardFocus = NO;
    XCTAssertEqualObjects(PublicEditorAction(root,&frame),@"enterPickup");
    from.value = @"Current location";
    MockElement *clear = root.children[3];
    clear.label = @"Clear text";
    clear.frame = CGRectMake(295,106,24,24);
    XCTAssertEqualObjects(PublicEditorAction(root,&frame),@"clearDefault");
    from.value = @"Current location at another address";
    XCTAssertEqualObjects(PublicEditorAction(root,&frame),@"inspect");
    from.value = nil;
    [root.children.lastObject setLabel:@"Confirm"];
    XCTAssertEqualObjects(PublicEditorAction(root,&frame),@"blocked");
}

- (void)testPublicSearchNeedsExactTitleAndAddress {
    MockElement *root = [self makeRoot];
    MockElement *from = root.children[0], *to = root.children[1], *kb = root.children[2], *option = root.children[3];
    kb.elementType = 19;
    from.elementType = to.elementType = 49;
    from.frame = CGRectMake(55,95,260,46);
    to.frame = CGRectMake(55,150,260,46);
    from.label = @"Pickup"; to.label = @"Where to?";
    from.value = @"Ferry Building San Francisco";
    from.hasKeyboardFocus = YES;
    option.label = @"Ferry Building, 1 Ferry Building, San Francisco";
    option.frame = CGRectMake(0,220,390,65);
    MockElement *title = root.children.lastObject;
    title.label = @"Ferry Building";
    title.frame = CGRectMake(40,230,160,20);
    CGRect target;
    XCTAssertEqualObjects(PublicSearchResult(root,YES,&target),@"pickedOrigin");
    title.label = @"Ferry Building Books";
    XCTAssertEqualObjects(PublicSearchResult(root,YES,&target),@"noResult");
    title.label = @"Ferry Building";
    option.label = @"Ferry Building, 201 Ferry Building, San Francisco";
    XCTAssertEqualObjects(PublicSearchResult(root,YES,&target),@"noResult");
    option.label = @"Ferry Building, 1 Ferry Building, San Francisco, Confirm";
    XCTAssertEqualObjects(PublicSearchResult(root,YES,&target),@"blocked");
    from.value = @"Ferry Building"; from.hasKeyboardFocus = NO;
    to.value = @"SFO Rental Car Center"; to.hasKeyboardFocus = YES;
    title.label = @"SFO Rental Car Center";
    option.label = @"SFO Rental Car Center, 780 N McDonnell Rd, San Francisco";
    XCTAssertEqualObjects(PublicSearchResult(root,NO,&target),@"pickedDestination");
    option.label = @"SFO Rental Car Center, 123 Main Street";
    XCTAssertEqualObjects(PublicSearchResult(root,NO,&target),@"noResult");
    title.label = @"San Francisco City Hall";
    to.value = @"San Francisco City Hall";
    option.label = @"San Francisco City Hall, 1 Dr Carlton B Goodlett Place, San Francisco";
    XCTAssertEqualObjects(PublicResultForStop(root,NO,YES,&target),@"pickedDestination");
    XCTAssertEqualObjects(PublicResultForStop(root,NO,NO,&target),@"queryMismatch");
    title.label = @"San Francisco City Hall Photography";
    XCTAssertEqualObjects(PublicResultForStop(root,NO,YES,&target),@"noResult");
}

- (void)testUberAirportAddressAliasAndSavings {
    MockElement *root = [self makeRoot];
    [root.children[0] setLabel:@"Pickup: Ferry Building"];
    [root.children[1] setLabel:@"Drop off: 780 N McDonnell Rd"];
    MockElement *row = root.children.lastObject;
    row.label = @"UberX, 12% cheaper than usual, $31.90";
    NSString *dest = @"San Francisco Airport Rental Car Center Station";
    XCTAssertEqualObjects(UberPreviewFact(root,@"Ferry Building",dest),@"bound:$31.90");
    for (NSString *wrong in @[@"1780 N McDonnell Rd",@"780 Other Street",@"780 N McDonnellshire"]) {
        [root.children[1] setLabel:[@"Drop off: " stringByAppendingString:wrong]];
        XCTAssertFalse([UberPreviewFact(root,@"Ferry Building",dest) hasPrefix:@"bound:"]);
    }
    [root.children[1] setLabel:@"Drop off: 780 North McDonnell Road"];
    XCTAssertFalse([UberPreviewFact(root,@"Ferry Building",@"San Francisco International Airport") hasPrefix:@"bound:"]);
    row.label = @"UberX, $4.00 cheaper";
    XCTAssertFalse([UberPreviewFact(root,@"Ferry Building",dest) hasPrefix:@"bound:"]);
    row.label = @"UberX, $24.50, originally $30.00";
    XCTAssertFalse([UberPreviewFact(root,@"Ferry Building",dest) hasPrefix:@"bound:"]);
}

- (void)testWaymoRequiresVisiblePickupAndHiddenDisabledRequest {
    MockElement *root = [self makeRoot];
    MockElement *location = root.children[0], *request = root.children[1], *heading = root.children[2];
    location.frame = CGRectMake(40,765,320,54);
    location.label = @"Confirm pickup";
    request.frame = CGRectOffset(location.frame,0,4);
    request.label = @"Request ride"; request.enabled = NO;
    heading.elementType = 48; heading.label = @"Choose pickup";
    [root.children.lastObject setLabel:@"Ferry Building"];
    NSDictionary *label = @{@"label":@"Confirm pickup",@"x":@0.50,@"y":@0.10};
    NSArray *context = @[@{@"label":@"Choose pickup",@"x":@0.4,@"y":@0.45},@{@"label":@"Ferry Building",@"x":@0.4,@"y":@0.38}];
    NSArray *visible = [context arrayByAddingObject:label];
    CGRect target;
    XCTAssertEqualObjects(VisibleWaymoPickup(root,visible,&target),@"visiblePickup");
    XCTAssertTrue(CGRectEqualToRect(target,location.frame));
    for (NSArray *bad in @[context,@[label],[visible arrayByAddingObject:label],
        [visible arrayByAddingObject:@{@"label":@"Request ride"}],
        [visible arrayByAddingObject:@{@"label":@"$21.00"}],
        [context arrayByAddingObject:@{@"label":@"Confirm pickup",@"x":@0.50,@"y":@0.20}]]) {
        XCTAssertNotEqualObjects(VisibleWaymoPickup(root,bad,&target),@"visiblePickup");
        XCTAssertTrue(CGRectIsEmpty(target));
    }
    request.enabled = YES;
    XCTAssertEqualObjects(VisibleWaymoPickup(root,visible,&target),@"requestActive");
    XCTAssertTrue(CGRectIsEmpty(target));
    request.enabled = NO;
    [root.children removeObject:request];
    XCTAssertEqualObjects(VisibleWaymoPickup(root,visible,&target),@"notPicker");
    XCTAssertTrue(CGRectIsEmpty(target));
}

- (void)testWaymoLocationRequiresSeparateDisabledRequest {
    MockElement *root = [self makeRoot];
    MockElement *location = root.children[0], *request = root.children[1], *heading = root.children[2];
    location.frame = CGRectMake(40,510,300,50);
    location.label = @"Confirm pickup";
    request.frame = CGRectMake(40,770,300,50);
    request.label = @"Request ride";
    request.enabled = NO;
    heading.elementType = 48; heading.label = @"Choose pickup";
    [root.children.lastObject setLabel:@"Ferry Building"];
    CGRect target;
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"locationPickup");
    XCTAssertTrue(CGRectEqualToRect(target,location.frame));
    MockElement *back = root.children[3];
    back.label = @"Back"; back.frame = CGRectMake(15,48,44,44);
    XCTAssertEqualObjects(WaymoPreviewBack(root,YES,&target),@"back");
    XCTAssertTrue(CGRectEqualToRect(target,back.frame));
    request.enabled = YES;
    XCTAssertNotEqualObjects(WaymoPreviewBack(root,YES,&target),@"back");
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"requestActive");
    XCTAssertTrue(CGRectIsEmpty(target));
    request.enabled = NO;
    location.label = @"Confirm ride";
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"notLocation");
    location.label = @"Confirm dropoff";
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"unverifiedLandmark");
    heading.label = @"Choose dropoff";
    [root.children.lastObject setLabel:@"SFO Rental Car Center"];
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"locationDropoff");
    request.frame = location.frame;
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"requestSame");
    XCTAssertTrue(CGRectIsEmpty(target));
    [root.children removeObject:request];
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"notPicker");
}

- (void)testStackedStandardRequiresActionAndUniquePrice {
    NSDictionary *label = @{@"label":@"standard 4",@"x":@0.79,@"y":@0.53};
    NSDictionary *price = @{@"label":@"$21.89",@"x":@0.84,@"y":@0.50};
    NSDictionary *select = @{@"label":@"select standard",@"x":@0.4,@"y":@0.09};
    XCTAssertEqualObjects(VisualStandardFare(@[label,price,select]),@"$21.89");
    XCTAssertNil(VisualStandardFare(@[label,price]));
    XCTAssertNil(VisualStandardFare(@[label,price,select,price]));
    XCTAssertNil(VisualStandardFare(@[label,select,@{@"label":@"$3.09",@"x":@0.85,@"y":@0.59}]));
}

- (void)testWaymoRequiresTwoAlignedItineraryRows {
    MockElement *root = [self makeRoot];
    MockElement *action = root.children[0], *from = root.children[1], *to = root.children[2], *total = root.children[3];
    MockElement *pickup = root.children[4], *dropoff = root.children[5], *extra = root.children[6];
    action.label = @"Request ride";
    from.elementType = to.elementType = 48;
    from.label = @"Ferry Building"; from.frame = CGRectMake(20,420,120,25);
    to.label = @"San Francisco City Hall"; to.frame = CGRectMake(20,485,185,25);
    extra.label = to.label;
    pickup.label = @"Pickup"; pickup.frame = CGRectMake(240,420,110,25);
    dropoff.label = @"Dropoff"; dropoff.frame = CGRectMake(240,485,110,25);
    total.label = @"$14.12"; total.frame = CGRectMake(20,720,110,40);
    XCTAssertFalse([WaymoItinerary(root,YES) hasPrefix:@"bound:"]);
    MockElement *first = [MockElement new], *second = [MockElement new];
    first.children = [@[from,pickup] mutableCopy];
    second.children = [@[to,dropoff] mutableCopy];
    root.children = [@[first,second,action,total,extra] mutableCopy];
    XCTAssertEqualObjects(WaymoItinerary(root,YES),@"bound:$14.12");
    XCTAssertNil(WaymoItinerary(root,NO));
    extra.label = from.label;
    [second.children addObject:extra];
    XCTAssertFalse([WaymoItinerary(root,YES) hasPrefix:@"bound:"]);
    extra.label = @"Map";
    pickup.label = @"Dropoff"; dropoff.label = @"Pickup";
    XCTAssertFalse([WaymoItinerary(root,YES) hasPrefix:@"bound:"]);
}

- (void)testFlattenedCardsNeedConsistentOrderAndSpacing {
    MockElement *root = [self makeRoot];
    MockElement *pickup = root.children[1], *drop = root.children[2], *from = root.children[3], *to = root.children[4];
    pickup.label = @"Pickup"; pickup.frame = CGRectMake(40,400,90,42);
    drop.label = @"Dropoff"; drop.frame = CGRectMake(40,520,90,42);
    from.elementType = to.elementType = 48;
    from.label = @"Ferry Building"; from.frame = CGRectMake(34,335,100,22);
    to.label = @"San Francisco City Hall"; to.frame = CGRectMake(10,455,150,22);
    MockElement *first = root.children[5], *second = root.children[6];
    first.elementType = second.elementType = 48;
    first.label = from.label; second.label = to.label;
    first.frame = CGRectMake(50,650,260,40); second.frame = CGRectZero;
    XCTAssertNotEqualObjects(WaymoStopLayout(root,YES),@"matchedRows");
    second.frame = CGRectMake(50,590,260,40);
    XCTAssertNotEqualObjects(WaymoStopLayout(root,YES),@"matchedRows");
    second.frame = CGRectMake(50,710,260,40);
    MockElement *price = [MockElement new];
    price.frame = CGRectMake(40,810,90,32); price.label = @"$19.99"; price.elementType = 48;
    [root.children addObject:price];
    [root.children[0] setLabel:@"Request ride"];
    XCTAssertEqualObjects(WaymoStopLayout(root,YES),@"matchedRows");
    XCTAssertNotEqualObjects(WaymoStopLayout(root,NO),@"matchedRows");
    to.frame = CGRectOffset(to.frame,0,34);
    XCTAssertNotEqualObjects(WaymoStopLayout(root,YES),@"matchedRows");
    to.frame = CGRectOffset(to.frame,0,-34);
    from.label = @"San Francisco City Hall"; to.label = @"Ferry Building";
    XCTAssertNotEqualObjects(WaymoStopLayout(root,YES),@"matchedRows");
}

- (void)testOnlyLeaveKnownOtherPreviewViaBack {
    MockElement *root = [self makeRoot];
    MockElement *request = root.children[0], *back = root.children[4];
    request.label = @"Request ride"; request.frame = CGRectMake(25,790,350,52);
    [root.children[1] setLabel:@"Pickup: Ferry Building"];
    [root.children[2] setLabel:@"Dropoff: San Francisco City Hall"];
    [root.children[3] setLabel:@"$14.20"];
    [root.children[3] setFrame:CGRectMake(80,710,90,41)];
    back.label = @"Back"; back.frame = CGRectMake(20,50,44,44);
    CGRect target;
    XCTAssertEqualObjects(WaymoPreviewBack(root,NO,&target),@"back");
    XCTAssertTrue(CGRectEqualToRect(target,back.frame));
    XCTAssertEqualObjects(WaymoPreviewBack(root,YES,&target),@"notOtherRoute");
    XCTAssertTrue(CGRectIsEmpty(target));
    request.frame = back.frame;
    XCTAssertEqualObjects(WaymoPreviewBack(root,NO,&target),@"unsafe");
    XCTAssertTrue(CGRectIsEmpty(target));
    request.label = @"Cancel ride";
    XCTAssertEqualObjects(WaymoPreviewBack(root,NO,&target),@"notOtherRoute");
}

- (void)testWaymoQuoteIsReadOnlyAndNeedsBothStops {
    MockElement *root = [self makeRoot];
    MockElement *action = root.children[0], *from = root.children[1], *to = root.children[2], *total = root.children[3];
    action.label = @"Request ride";
    from.label = @"Pickup: Ferry Building";
    to.label = @"Dropoff: SFO Rental Car Center";
    total.label = @"$40.15";
    total.frame = CGRectMake(30,720,110,50);
    XCTAssertEqualObjects(WaymoItinerary(root,NO),@"bound:$40.15");
    XCTAssertNil(WaymoItinerary(root,YES));
    to.label = @"Dropoff: San Francisco City Hall";
    XCTAssertEqualObjects(WaymoItinerary(root,YES),@"bound:$40.15");
    XCTAssertNil(WaymoItinerary(root,NO));
    to.label = @"Dropoff: SFO Rental Car Center";
    CGRect target;
    XCTAssertEqualObjects(WaymoLocationChoice(root,&target),@"blocked");
    XCTAssertTrue(CGRectIsEmpty(target));
    action.enabled = NO;
    XCTAssertNil(WaymoItinerary(root,NO));
    action.enabled = YES;
    from.label = @"Dropoff: Ferry Building";
    XCTAssertNil(WaymoItinerary(root,NO));
    from.label = @"Ferry Building";
    XCTAssertEqualObjects(WaymoItinerary(root,NO),@"preview.waymo.twoLandmarks.oneClassPrice|$40.15");
    to.label = @"Dropoff: elsewhere";
    XCTAssertNil(WaymoItinerary(root,NO));
    to.label = @"Dropoff: SFO Rental Car Center";
    total.label = @"$30.00 or $40.00";
    XCTAssertNil(WaymoItinerary(root,NO));
}

- (void)testRouteCropFollowsUniqueDestination {
    NSDictionary *anchor = @{@"label":@"Library",@"x":@.7,@"y":@.52};
    CGRect region = RideHeaderRegion(@[anchor],@"Library");
    XCTAssertEqualWithAccuracy(CGRectGetMidY(region),.52,.001);
    XCTAssertTrue(CGRectContainsPoint(region,CGPointMake(.17,.52)));
    XCTAssertTrue(CGRectIsEmpty(RideHeaderRegion(@[anchor,anchor],@"Library")));
    XCTAssertTrue(CGRectIsEmpty(RideHeaderRegion(@[anchor],@"Park")));
}

- (void)testOrderedLyftHeaderRequiresWholeLabels {
    NSDictionary *from = @{@"label":@"Tsar Nicoulai Caviar",@"x":@0.33,@"y":@0.89};
    NSDictionary *to = @{@"label":@"San Francisco City Hall",@"x":@0.72,@"y":@0.89};
    NSDictionary *combined = @{@"label":@"Tsar Nicoulai Caviar → San Francisco City Hall",@"x":@0.54,@"y":@0.89};
    XCTAssertEqualObjects(LyftHeaderWithPlaces(@[to,from],@"Ferry Building",@"San Francisco City Hall",@[@"tsar nicoulai caviar"]),@"site0");
    NSDictionary *split = @{@"label":@"Tsar Nicoulai Caviar →",@"x":@0.33,@"y":@0.89};
    XCTAssertEqualObjects(LyftHeaderWithPlaces(@[split,to],@"Ferry Building",@"San Francisco City Hall",@[@"tsar nicoulai caviar"]),@"site0");
    NSArray *moved = @[@{@"label":@"Museum",@"x":@0.25,@"y":@0.52},@{@"label":@"→",@"x":@0.5,@"y":@0.52},@{@"label":@"Library",@"x":@0.75,@"y":@0.52}];
    XCTAssertEqualObjects(LyftHeader(moved,@"Museum",@"Library"),@"orderedStops");
    XCTAssertEqualObjects(LyftHeader(moved,@"Library",@"Museum"),@"unmatched");
    XCTAssertEqualObjects(LyftHeaderWithPlaces(@[combined],@"Ferry Building",@"San Francisco City Hall",@[@"tsar nicoulai caviar"]),@"site0");
    XCTAssertEqualObjects(LyftHeader(@[combined],@"Ferry Building",@"San Francisco City Hall"),@"unmatched");
    XCTAssertEqualObjects(LyftHeaderWithPlaces(@[combined],@"Ferry Building",@"San Francisco City Hall",@[@"tsar nicoulai caviar",@"tsar nicoulai caviar"]),@"unmatched");
    XCTAssertEqualObjects(LyftHeader(@[combined],@"Ferry Building",@"SFO"),@"unmatched");
    XCTAssertEqualObjects(LyftHeader(@[to,from],@"San Francisco City Hall",@"Tsar Nicoulai Caviar"),@"unmatched");
    XCTAssertEqualObjects(LyftHeader(@[to,from,from],@"Ferry Building",@"San Francisco City Hall"),@"unmatched");
    XCTAssertEqualObjects(LyftHeader(@[to],@"Ferry Building",@"San Francisco City Hall"),@"unmatched");
    XCTAssertEqualObjects(LyftHeader(@[to,from],@"Tsar Nicoulai Caviar",@"San Francisco City Hall"),@"orderedStops");
}

- (void)testRefocusOnlyTheRequestedPublicDestination {
    MockElement *root = [self makeRoot];
    MockElement *from = root.children[0], *to = root.children[1];
    from.elementType = to.elementType = 49;
    from.label = @"Pickup"; from.value = @"Ferry Building";
    to.label = @"Destination"; to.value = @"San Francisco City Hall";
    from.frame = CGRectMake(60,80,260,45);
    to.frame = CGRectMake(60,150,260,45);
    CGRect target;
    XCTAssertEqualObjects(PublicDestinationFocus(root,YES,&target),@"focusDestination");
    XCTAssertTrue(CGRectEqualToRect(target,to.frame));
    XCTAssertEqualObjects(PublicDestinationFocus(root,NO,&target),@"otherDestination");
    XCTAssertTrue(CGRectIsEmpty(target));
    to.value = @"Someone else's City Hall";
    XCTAssertNotEqualObjects(PublicDestinationFocus(root,YES,&target),@"focusDestination");
    XCTAssertTrue(CGRectIsEmpty(target));
}

- (void)testSeparateCurrentFareFromAverage {
    NSDictionary *label = @{@"label":@"Standard : 4",@"x":@.785,@"y":@.535};
    NSDictionary *select = @{@"label":@"Select Standard",@"x":@.41,@"y":@.09};
    NSDictionary *current = @{@"label":@"W $17.30",@"x":@.822,@"y":@.504};
    NSDictionary *average = @{@"label":@"avg. $25.18",@"x":@.817,@"y":@.482};
    NSDictionary *other = @{@"label":@"$8.00",@"x":@.87,@"y":@.37};
    NSArray *tile = @[label,select,other,average];
    XCTAssertEqualObjects(VisualStandardFare([tile arrayByAddingObject:current]),@"$17.30");
    XCTAssertNil(VisualStandardFare(tile));
    XCTAssertNil(VisualStandardFare(@[label,select,current]));
    XCTAssertNil(VisualStandardFare(@[label,current,average]));
    XCTAssertNil(VisualStandardFare(@[label,select,current,average,current]));
    XCTAssertNil(VisualStandardFare(@[label,select,current,average,average]));
    XCTAssertNil(VisualStandardFare(@[label,select,current,@{@"label":@"avg. $19.00",@"x":@.817,@"y":@.519}]));
    for (NSString *text in @[@"Save $9.99",@"from $5.00",@"$5.00 off",@"− $4.00",@"$4.01 $5.00",@"$4.1"]) {
        XCTAssertNil(VisualStandardFare([tile arrayByAddingObject:@{@"label":text,@"x":@.822,@"y":@.504}]));
    }
}

- (void)testTagIconDoesNotObscureVerifiedDiscount {
    NSArray *base = @[@{@"label":@"Standard : 4",@"x":@.785,@"y":@.540},
                      @{@"label":@"$10.01",@"x":@.849,@"y":@.508},
                      @{@"label":@"$12.51",@"x":@.853,@"y":@.483},
                      @{@"label":@"Select Standard",@"x":@.42,@"y":@.09}];
    NSDictionary *badge = @{@"label":@"• 20% off",@"x":@.71,@"y":@.483};
    XCTAssertEqualObjects(VisualStandardFare([base arrayByAddingObject:badge]),@"$10.01");
    XCTAssertNil(VisualStandardFare(base));
    XCTAssertNil(VisualStandardFare([base arrayByAddingObjectsFromArray:@[badge,badge]]));
    for (NSString *text in @[@"• 10% off",@"up to 20% off",@"1 20% off",@"20% off next ride",@"+20%",@"120%"]) {
        XCTAssertNil(VisualStandardFare([base arrayByAddingObject:@{@"label":text,@"x":@.71,@"y":@.483}]));
    }
}

- (void)testDiscountedStandardNeedsConsistentAmounts {
    NSDictionary *label = @{@"label":@"Standard 4",@"x":@0.79,@"y":@0.56};
    NSDictionary *price = @{@"label":@"$18.00",@"x":@0.84,@"y":@0.52};
    NSDictionary *old = @{@"label":@"$20.00",@"x":@0.84,@"y":@0.50};
    NSDictionary *select = @{@"label":@"Select Standard",@"x":@0.45,@"y":@0.09};
    NSDictionary *discount = @{@"label":@"10%",@"x":@0.74,@"y":@0.50};
    XCTAssertEqualObjects(VisualStandardFare(@[label,price,select,discount,old]),@"$18.00");
    XCTAssertNil(VisualStandardFare(@[label,price,select,discount]));
    XCTAssertNil(VisualStandardFare(@[label,price,select,old,@{@"label":@"25%",@"x":@0.74,@"y":@0.50}]));
}

- (void)testVerifiedShutterOnly {
    MockElement *root = [self makeRoot];
    MockElement *button = root.children[0], *mode = root.children[1], *extra = root.children[2];
    button.label = @"Take Picture";
    CGRect frame;
    XCTAssertEqualObjects(CreationTarget(root, YES, nil, &frame), @"mode");
    mode.value = @"Photo";
    XCTAssertEqualObjects(CreationTarget(root, YES, nil, &frame), @"ready");
    XCTAssertTrue(CGRectEqualToRect(frame,button.frame));
    extra.label = @"Take Picture";
    XCTAssertEqualObjects(CreationTarget(root, YES, nil, &frame), @"button");
    extra.label = @"Other";
    extra.frame = button.frame;
    XCTAssertEqualObjects(CreationTarget(root, YES, nil, &frame), @"overlap");
    extra.elementType = 7;
    XCTAssertEqualObjects(CreationTarget(root, YES, nil, &frame), @"prompt");
}
- (void)testNewNoteIsBlankFocusedAndVerified {
    MockElement *root = [self makeRoot];
    MockElement *button = root.children[0], *editor = root.children[1], *preview = root.children[2];
    button.label = @"New Note";
    editor.elementType = preview.elementType = 52;
    editor.value = @"old";
    CGRect frame;
    XCTAssertEqualObjects(CreationTarget(root, NO, nil, &frame), @"ready");
    XCTAssertEqualObjects(CreationTarget(root, NO, @"", &frame), @"missing editor");
    editor.hasKeyboardFocus = YES;
    XCTAssertEqualObjects(CreationTarget(root, NO, nil, &frame), @"already editing");
    XCTAssertEqualObjects(CreationTarget(root, NO, @"", &frame), @"occupied");
    editor.value = @"";
    XCTAssertEqualObjects(CreationTarget(root, NO, @"", &frame), @"blank");
    editor.value = @"hey";
    XCTAssertEqualObjects(CreationTarget(root, NO, @"Hey", &frame), @"different");
    XCTAssertEqualObjects(CreationTarget(root, NO, @"hey", &frame), @"verified");
    preview.hasKeyboardFocus = YES;
    XCTAssertEqualObjects(CreationTarget(root, NO, @"hey", &frame), @"multiple editors");
    button.label = @"Shared folder";
    XCTAssertEqualObjects(CreationTarget(root, NO, @"hey", &frame), @"restricted");
}
@end
