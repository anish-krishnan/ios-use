#import "Session.h"
#import "Screen.h"
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <dlfcn.h>

#if !TARGET_OS_SIMULATOR
// Private developer interfaces, isolated to this file. Every call depends on the
// OS granting a UI testing session. An unsupported interface stops the run.
@protocol TestingSurface
+ (void)initiateSessionWithCompletion:(void (^)(id session, NSError *error))completion;
- (BOOL)enableAutomationModeWithError:(NSError **)error;
- (BOOL)disableAutomationModeWithError:(NSError **)error;
- (void)invalidate;
- (id)connection;
- (id)registerInvalidationHandler:(void (^)(void))callback;
- (void)cancel;
- (id)daemonProxy;
- (void)_XCT_requestBundleIDForPID:(int)pid reply:(void (^)(NSString *,NSError *))reply;
- (void)_XCT_launchApplicationWithBundleID:(NSString *)name arguments:(NSArray *)args environment:(NSDictionary *)env completion:(void (^)(NSError *))done;
+ (id)sharedDevice;
+ (id)mainScreen;
- (id)screenshot;
- (UIImage *)image;
- (id)accessibilityInterface;
- (id)hitTestElement:(id)element withPoint:(CGPoint)point error:(NSError **)error;
- (NSArray *)activeApplications;
- (int)processIdentifier;
+ (id)axAttributesForElementSnapshotKeyPaths:(NSArray *)paths isMacOS:(BOOL)mac;
- (NSDictionary *)defaultParameters;
- (id)requestSnapshotForElement:(id)element attributes:(NSArray *)attributes parameters:(NSDictionary *)params error:(NSError **)error;
- (CGRect)frame;
- (NSUInteger)elementType;
- (id)initForTextInput;
- (void)typeText:(NSString *)string atOffset:(double)offset typingSpeed:(NSUInteger)speed shouldRedact:(BOOL)redact;
- (id)initForTouchAtPoint:(CGPoint)point offset:(double)offset;
- (void)moveToPoint:(CGPoint)point atOffset:(double)offset;
- (void)liftUpAtOffset:(double)offset;
- (id)initWithName:(NSString *)name interfaceOrientation:(NSInteger)orientation;
- (void)addPointerEventPath:(id)path;
- (void)_XCT_synthesizeEvent:(id)event implicitConfirmationInterval:(double)time completion:(void (^)(NSError *))done;
@end

static NSString *const calculator = @"com.apple.calculator";
static NSString *const clockBundle = @"com.apple.mobiletimer";
static BOOL waitFor(dispatch_semaphore_t signal) {
    return dispatch_semaphore_wait(signal, dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC)) == 0;
}
static id field(id object, NSString *key) {
    @try { return [object valueForKey:key]; } @catch (NSException *e) { return nil; }
}
static double clockNow(void) { return NSProcessInfo.processInfo.systemUptime; }
// XCUI reads can stall. A late answer is discarded and cannot send input.
static id boundedRead(id (^read)(void)) {
    __block id result = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [NSThread detachNewThreadWithBlock:^{
        @autoreleasepool {
            NSPort *port = [NSPort port];
            [[NSRunLoop currentRunLoop] addPort:port forMode:NSDefaultRunLoopMode];
            @try { result = read(); } @catch (NSException *exception) { result = nil; }
            [port invalidate];
            dispatch_semaphore_signal(done);
        }
    }];
    return dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 4*NSEC_PER_SEC)) == 0 ? result : nil;
}

@implementation Session {
    id<TestingSurface> _session, _ax, _proxy;
    NSInteger _index;
    int _pid;
    CGRect _button;
    NSString *_previous;
    double _deadline;
    BOOL _authorized, _closed, _cleanupConfirmed;
    BOOL _clearAttempted, _readOnly;
    NSString *_readProblem;
    NSString *_lastVerified;
    NSString *_indexedBundle;
    NSDictionary *_indexedPage, *_inputs;
    NSMutableSet<NSArray *> *_consumed;
    BOOL _timerAttempted;
    NSDictionary<NSString *,NSString *> *_previewRoute;
    NSMutableSet *_attempts;
    NSMutableSet<NSString *> *_selectedPlaces;
    BOOL _inspecting, _navigationStopped;
    BOOL _creationAttempted;
    int _lastPID;
}

- (BOOL)waitForApprovalStep:(dispatch_semaphore_t)signal seconds:(double)seconds {
    double until = clockNow() + seconds;
    while (!self.cancelled && clockNow() < until) {
        if (!dispatch_semaphore_wait(signal,dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC))) return YES;
    }
    return NO;
}

- (NSString *)begin {
    return [self beginComparison:NO];
}

- (NSString *)beginGuidedPreview {
    NSString *failure = [self begin];
    if (failure.length == 0) _deadline = clockNow() + 85;
    return failure;
}

- (NSString *)beginComparison:(BOOL)threeProviders {
    @try {
        for (NSString *part in @[@"Library/PrivateFrameworks/XCTestSupport.framework/XCTestSupport",
                                  @"usr/lib/lib_TestingInterop.dylib",
                                  @"Library/PrivateFrameworks/XCTestCore.framework/XCTestCore",
                                  @"Library/Frameworks/XCUIAutomation.framework/XCUIAutomation"]) {
            NSString *file = [@"/System/Developer/" stringByAppendingString:part];
            if (!dlopen(file.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL) && ![part hasSuffix:@".dylib"])
                return [@"Developer image unavailable · " stringByAppendingString:part.lastPathComponent];
        }
        Class<TestingSurface> runner = NSClassFromString(@"XCTRunnerDaemonSession");
        // The process-wide shared ticket can retain a previously disconnected
        // runner. Each task owns its connection and still requires iOS approval.
        if (![(id)runner respondsToSelector:@selector(initiateSessionWithCompletion:)]) return @"Session unavailable";
        dispatch_semaphore_t connected = dispatch_semaphore_create(0);
        __block id<TestingSurface> handle = nil;
        [runner initiateSessionWithCompletion:^(id session, NSError *error) {
            if (session && [session isKindOfClass:runner]) handle = session;
            dispatch_semaphore_signal(connected);
        }];
        if (![self waitForApprovalStep:connected seconds:5] || !handle) return @"ios-use couldn’t start a new automation session.";
        _session = handle;
        if (self.cancelled) return @"Session cancelled";
        dispatch_semaphore_t approved = dispatch_semaphore_create(0);
        __block BOOL granted = NO;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            @try {
                NSError *error = nil;
                if (!self.cancelled) granted = [handle enableAutomationModeWithError:&error] && !error;
            } @catch (NSException *exception) { granted = NO; }
            dispatch_semaphore_signal(approved);
        });
        // Passcode entry is user-paced. The UI action deadline starts only
        // after approval, and Stop remains available throughout this wait.
        if (![self waitForApprovalStep:approved seconds:90]) {
            self.cancelled = YES;
            return @"ios-use stopped waiting for approval. No app was opened.";
        }
        if (!granted || self.cancelled) return @"iOS didn’t authorize automation for ios-use.";
        _authorized = YES;
        _proxy = _session.daemonProxy;
        Class<TestingSurface> device = NSClassFromString(@"XCUIDevice");
        _ax = [[device sharedDevice] accessibilityInterface];
        if (!_proxy || !_ax) return @"Testing interface unavailable";
        _deadline = clockNow() + (threeProviders ? 48 : 38);
        return @"";
    } @catch (NSException *e) { return @"Incompatible testing interface"; }
}

- (BOOL)allowed {
    if (!_authorized || self.cancelled || clockNow() >= _deadline) return NO;
    __block BOOL unlocked = NO;
    dispatch_sync(dispatch_get_main_queue(), ^{
        unlocked = UIApplication.sharedApplication.isProtectedDataAvailable;
    });
    return unlocked && !self.cancelled && clockNow() < _deadline;
}

- (NSString *)bundle:(int)pid {
    dispatch_semaphore_t signal = dispatch_semaphore_create(0);
    __block NSString *answer;
    [_proxy _XCT_requestBundleIDForPID:pid reply:^(NSString *name, NSError *error) {
        if (!error) answer = name;
        dispatch_semaphore_signal(signal);
    }];
    return waitFor(signal) ? answer : nil;
}

- (id)tree:(id)app {
    return [self tree:app withTabSelection:NO];
}

- (id)tree:(id)app withTabSelection:(BOOL)tabs {
    _readProblem = @"attributes unavailable";
    NSArray *names = @[@"elementType",@"frame",@"identifier",@"label",@"value",@"enabled",@"children"];
    if (tabs) names = [names arrayByAddingObject:@"selected"];
    if (_inputs || _previewRoute || [_lastVerified isEqual:@"com.apple.mobilenotes"]) names = [names arrayByAddingObjectsFromArray:@[@"hasKeyboardFocus",@"placeholderValue"]];
    Class<TestingSurface> snapshot = NSClassFromString(@"XCElementSnapshot");
    id attributes = [snapshot axAttributesForElementSnapshotKeyPaths:names isMacOS:NO];
    if ([attributes isKindOfClass:NSSet.class]) attributes = [attributes allObjects];
    if (![attributes isKindOfClass:NSArray.class] || ![attributes count]) return nil;
    NSMutableArray *lightweight = [NSMutableArray array];
    for (id property in attributes) {
        // Selection can be encoded as an accessibility trait on native tab buttons.
        if (tabs && [[property description] hasSuffix:@"Traits"]) {
            [lightweight addObject:property];
            continue;
        }
        for (NSString *suffix in @[@"Label", @"Value", @"Identifier", @"ElementType", @"Frame", @"Enabled", @"Focus", @"Selected"]) {
            if ([[property description] hasSuffix:suffix]) { [lightweight addObject:property]; break; }
        }
    }
    if (lightweight.count) attributes = lightweight.copy;
    NSMutableDictionary *options = [NSMutableDictionary dictionaryWithDictionary:_ax.defaultParameters];
    [options addEntriesFromDictionary:@{@"maxDepth":@24,@"maxChildren":@180,@"maxArrayCount":@180,
                                        @"traverseFromParentsToChildren":@YES}];
    id<TestingSurface> ax = _ax;
    id reply = boundedRead(^id{
        NSError *error = nil;
        id response = [ax requestSnapshotForElement:app attributes:attributes parameters:options.copy error:&error];
        return error ? nil : response;
    });
    _readProblem = @"Incomplete or unavailable screen";
    if (!reply || [field(reply,@"isTruncated") boolValue] || [field(reply,@"isPartial") boolValue]) return nil;
    _readProblem = nil;
    return field(reply,@"_rootElementSnapshot") ?: reply;
}

- (NSString *)openCalculator {
    @try {
        if (![self allowed]) return @"Session stopped";
        // Check our own foreground state through UIKit. A test framework query
        // directed back to its host process can block the host until a timeout.
        __block BOOL own = NO;
        double until = clockNow() + 3;
        do {
            [NSThread sleepForTimeInterval:0.20];
            if (![self allowed]) return @"Stopped before opening Calculator";
            dispatch_sync(dispatch_get_main_queue(), ^{
                for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                    if (scene.activationState == UISceneActivationStateForegroundActive &&
                        [scene isKindOfClass:UIWindowScene.class] &&
                        ((UIWindowScene *)scene).keyWindow != nil) own = YES;
                }
            });
        } while (!own && clockNow()<until);
        if (!own || ![self allowed]) return @"ios-use lost focus before launch";
        dispatch_semaphore_t signal = dispatch_semaphore_create(0);
        __block BOOL success = NO;
        [_proxy _XCT_launchApplicationWithBundleID:calculator arguments:@[] environment:@{} completion:^(NSError *error) {
            success = error == nil;
            dispatch_semaphore_signal(signal);
        }];
        if (!waitFor(signal) || !success) return @"Could not open Calculator";
        [NSThread sleepForTimeInterval:0.75];
        return @"";
    } @catch (NSException *e) { return @"Could not start screen reading"; }
}

// The model cannot provide a bundle identifier or a raw action.
- (BOOL)approvedReader:(NSString *)bundle {
    return [@[@"com.apple.Maps",calculator,@"com.apple.weather",@"com.apple.mobiletimer",@"com.ubercab.UberClient",@"com.zimride.instant",@"com.waymo.client"] containsObject:bundle];
}

- (id)soleApp:(NSString *)expected pid:(int)pid {
    if (![self allowed] || (![self approvedReader:expected] && ![expected isEqual:_indexedBundle])) return nil;
    id<TestingSurface> ax = _ax;
    NSArray *apps = boundedRead(^id{ return ax.activeApplications; });
    if (apps.count != 1) return nil;
    id<TestingSurface> front = apps.firstObject;
    int actual = front.processIdentifier;
    if (actual <= 0 || (pid && actual != pid) || ![[self bundle:actual] isEqual:expected]) return nil;
    return front;
}

- (BOOL)launchReader:(NSString *)bundle {
    @try {
        if ((![self approvedReader:bundle] && ![bundle isEqual:_indexedBundle]) || ![self allowed]) return NO;
        _readOnly = YES;
        if (_lastVerified) {
            if (![self soleApp:_lastVerified pid:_lastPID]) return NO;
        } else {
            __block BOOL own = NO;
            dispatch_sync(dispatch_get_main_queue(), ^{
                own = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
            });
            if (!own) return NO;
        }
        if (![self allowed]) return NO;
        dispatch_semaphore_t signal = dispatch_semaphore_create(0);
        __block BOOL success = NO;
        [_proxy _XCT_launchApplicationWithBundleID:bundle arguments:@[] environment:@{} completion:^(NSError *error) {
            success = error == nil;
            dispatch_semaphore_signal(signal);
        }];
        return waitFor(signal) && success && [self allowed];
    } @catch (NSException *exception) { return NO; }
}

// Launch is scoped to one entry in the device-derived index. A generic
// launch verifies just the foreground process and does not inspect content.
- (NSString *)openIndexed:(NSString *)bundle title:(NSString *)title {
    @try {
        if (_indexedBundle || _lastVerified || ![self allowed]) return @"blocked";
        NSURL *dir = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        NSData *data = [NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"ios-use-apps.json"]];
        if (!data || data.length > 2000000) return @"index";
        NSArray *apps = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        NSUInteger matches = 0;
        for (NSDictionary *app in apps)
            if ([app[@"name"] isEqual:title] && [app[@"bundle"] isEqual:bundle]) matches++;
        if (matches != 1 || [bundle isEqual:NSBundle.mainBundle.bundleIdentifier]) return @"index";
        _indexedBundle = [bundle copy];
        if (![self launchReader:bundle]) return @"launch";
        for (int i=0; i<10 && [self allowed]; i++) {
            [NSThread sleepForTimeInterval:0.24];
            id<TestingSurface> app = [self soleApp:bundle pid:0];
            if (!app) continue;
            _lastPID = app.processIdentifier;
            _lastVerified = _indexedBundle;
            return @"opened";
        }
        return @"unverified";
    } @catch (NSException *error) { return @"unverified"; }
}

- (id)toolRoot {
    if (![_lastVerified isEqual:_indexedBundle] ||
        ![@[@"com.apple.mobilenotes",@"com.apple.camera"] containsObject:_indexedBundle]) return nil;
    id active = [self soleApp:_lastVerified pid:_lastPID];
    if (!active) return nil;
    id root = [self tree:active];
    return [self soleApp:_lastVerified pid:_lastPID] ? root : nil;
}

- (NSString *)enterLiteral:(NSString *)text observed:(double)start success:(NSString *)action {
    id<TestingSurface> path = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTextInput];
    id<TestingSurface> event = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"Enter verified text" interfaceOrientation:1];
    if (!path || !event) return @"unavailable";
    [path typeText:text atOffset:0 typingSpeed:(_indexedBundle ? 100 : 26) shouldRedact:YES];
    [event addPointerEventPath:path];
    if (![self soleApp:_lastVerified pid:_lastPID] || ![self allowed] || clockNow()-start > 3) return @"focus";
    dispatch_semaphore_t signal = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    [_proxy _XCT_synthesizeEvent:event implicitConfirmationInterval:0 completion:^(NSError *error) {
        success = !error;
        dispatch_semaphore_signal(signal);
    }];
    BOOL completed = _indexedBundle ? dispatch_semaphore_wait(signal,dispatch_time(DISPATCH_TIME_NOW,18*NSEC_PER_SEC)) == 0 : waitFor(signal);
    return completed && success ? action : @"uncertain";
}

// Two successive snapshots must agree. Retry observations only, never events.
- (NSString *)stableCreation:(BOOL)camera expected:(NSString *)expected target:(CGRect *)target {
    NSString *goal = !expected ? @"ready" : expected.length ? @"verified" : @"blank";
    NSString *state = @"focus";
    CGRect prior = CGRectZero;
    for (int i=0; i<7 && [self allowed]; i++) {
        [NSThread sleepForTimeInterval:0.18];
        CGRect current;
        state = CreationTarget([self toolRoot],camera,expected,&current);
        if ([state isEqual:goal]) {
            if (!CGRectIsEmpty(prior) && CGRectEqualToRect(prior,current)) {
                *target = current;
                return goal;
            }
            prior = current;
            state = @"changing";
        } else {
            if ([@[@"prompt",@"focus",@"restricted",@"already editing",@"multiple editors",@"video"] containsObject:state]) break;
            prior = CGRectZero;
        }
    }
    return state;
}

- (NSString *)createInOpenedApp:(NSString *)text preview:(BOOL)preview {
    @try {
        BOOL camera = [_indexedBundle isEqual:@"com.apple.camera"];
        if (_creationAttempted || _inspecting || ![self allowed] || ![_lastVerified isEqual:_indexedBundle] ||
            (camera ? text != nil : ![_indexedBundle isEqual:@"com.apple.mobilenotes"])) return @"blocked";
        if (!camera && !preview && (!text.length || text.length > 1500 ||
            [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)) return @"invalid";
        _creationAttempted = YES;
        CGRect target;
        double start = clockNow();
        NSString *state = [self stableCreation:camera expected:nil target:&target];
        if (![state isEqual:@"ready"] || preview) return state;
        state = [self dispatchCheckedOption:target observed:start];
        if (![state isEqual:@"sent"]) return @"uncertain";
        if (camera) return @"shutter";
        [NSThread sleepForTimeInterval:0.55];
        start = clockNow();
        state = [self stableCreation:NO expected:@"" target:&target];
        if (![state isEqual:@"blank"]) return [@"editor " stringByAppendingString:state];
        state = [self enterLiteral:text observed:start success:@"entered"];
        if (![state isEqual:@"entered"]) return @"uncertain";
        [NSThread sleepForTimeInterval:0.35];
        state = [self stableCreation:NO expected:text target:&target];
        return [state isEqual:@"verified"] ? state : [@"typed " stringByAppendingString:state];
    } @catch (NSException *error) { return @"uncertain"; }
}

// Keep the label separate from any accessibility value. Only actual buttons
// descended from a tab bar may acquire a tab action or a selected state.
static NSDictionary *clockPage(id root, CGRect *bar, NSString *title, CGRect *target) {
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) return page;
    CGRect screen = [(id<TestingSurface>)root frame];
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    NSHashTable *inBar = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableDictionary<NSValue *,id> *tabs = [NSMutableDictionary dictionary];
    NSMutableArray<id<TestingSurface>> *controls = [NSMutableArray array];
    CGRect strip = CGRectZero;
    NSUInteger seen = 0;
    while (todo.count) {
        id<TestingSurface> node = todo.lastObject;
        [todo removeLastObject];
        NSUInteger type = node.elementType;
        CGRect frame = node.frame;
        BOOL visible = !CGRectIsEmpty(frame) && CGRectIntersectsRect(frame,screen);
        if (visible && (type == 5 || type == 6 || type == 18 || type == 19)) return @{@"error":@"prompt"};
        if (type == 22 && visible) {
            if (!CGRectIsEmpty(strip)) return @{@"error":@"ambiguous"};
            strip = frame;
        }
        NSArray *children = field(node,@"children");
        if (++seen > 6000 || children.count + todo.count > 6000) return @{@"error":@"complex"};
        if (children.count) {
            if (type == 22 || [inBar containsObject:node])
                for (id child in children) [inBar addObject:child];
            [todo addObjectsFromArray:children];
        }
        if (!visible) continue;
        NSValue *key = [NSValue valueWithCGRect:frame];
        if (type == 9 && [inBar containsObject:node]) {
            if (tabs[key]) return @{@"error":@"ambiguous"};
            tabs[key] = node;
        }
        // Include controls that VisibleRows omits, even unlabeled buttons.
        if (target && ((type >= 9 && type <= 17) || type == 20 || type == 27 ||
                       (type >= 33 && type <= 42) || type == 45 || type == 49 ||
                       type == 51 || type == 52 || type == 75 || type == 79 || type == 80))
            [controls addObject:node];
    }
    NSMutableArray *rows = [NSMutableArray array];
    CGRect match = CGRectZero;
    for (NSDictionary *row in page[@"rows"]) {
        if (![row[@"role"] isEqual:@"tab"]) { [rows addObject:row]; continue; }
        CGRect frame = CGRectMake([row[@"x"] doubleValue],[row[@"y"] doubleValue],
                                  [row[@"w"] doubleValue],[row[@"h"] doubleValue]);
        id node = tabs[[NSValue valueWithCGRect:frame]];
        NSString *label = field(node,@"label");
        if ([label isKindOfClass:NSAttributedString.class]) label = [(NSAttributedString *)label string];
        if (![label isKindOfClass:NSString.class] || !label.length) continue;
        NSMutableDictionary *tab = row.mutableCopy;
        tab[@"text"] = label;
        NSNumber *selected = field(node,@"selected");
        if ([selected isKindOfClass:NSNumber.class]) tab[@"selected"] = @(selected.boolValue);
        [rows addObject:tab];
        if (target && [label isEqualToString:title]) {
            if (!CGRectIsEmpty(match) || ![tab[@"enabled"] boolValue]) return @{@"error":@"ambiguous"};
            match = frame;
        }
    }
    if (bar || target) {
        if (!CGPointEqualToPoint(screen.origin,CGPointZero) || screen.size.width >= screen.size.height ||
            tabs.count < 2 || !CGRectContainsRect(screen,strip) || CGRectGetMinY(strip) < CGRectGetMidY(screen) ||
            strip.size.height < 30 || strip.size.height > 130) return @{@"error":@"layout"};
        if (bar) *bar = strip;
    }
    if (target) {
        if (CGRectIsEmpty(match)) return @{@"error":@"missing"};
        CGRect hit = CGRectMake(CGRectGetMidX(match)-12,CGRectGetMidY(match)-12,24,24);
        if (!CGRectContainsRect(screen,match) || !CGRectContainsRect(match,hit) || !CGRectContainsRect(strip,hit) ||
            match.size.width > strip.size.width/2) return @{@"error":@"layout"};
        // Test an inset patch of the selected tab. An adjacent control may
        // overlap one edge. Never dispatch inside a shared patch.
        BOOL clear = NO;
        for (NSNumber *offset in @[@0, @0.18, @(-0.18)]) {
            CGRect patch = CGRectOffset(hit,0,offset.doubleValue * match.size.height);
            if (!CGRectContainsRect(match,patch) || !CGRectContainsRect(strip,patch)) continue;
            NSUInteger hits = 0;
            for (id<TestingSurface> control in controls)
                if (CGRectIntersectsRect(control.frame,patch)) hits++;
            if (hits == 1) { clear = YES; *target = patch; break; }
        }
        if (!clear) {
            // Cells can continue underneath a floating tab bar. Never
            // infer z-order from rectangles. Require a fresh system hit test
            // to distinguish covered list cells from the actual tab.
            for (id<TestingSurface> control in controls) {
                if (!CGRectIntersectsRect(control.frame,hit) || control == tabs[[NSValue valueWithCGRect:match]]) continue;
                if (control.elementType != 75 || [inBar containsObject:control]) return @{@"error":@"overlap"};
            }
            *target = match;
            return @{@"verifyHit":@YES};
        }
    }
    NSMutableDictionary *result = page.mutableCopy;
    result[@"rows"] = rows;
    return result;
}

- (NSDictionary<NSString *,id> *)readPage:(NSString *)bundle {
    @try {
        if (![self approvedReader:bundle]) return @{@"error":@"unsupported"};
        _readOnly = YES;
        id<TestingSurface> front = [self soleApp:bundle pid:([_lastVerified isEqual:bundle] ? _lastPID : 0)];
        if (!front) return @{@"error":@"focus"};
        int pid = front.processIdentifier;
        BOOL clock = [bundle isEqual:clockBundle];
        id root = [self tree:front withTabSelection:clock];
        if (!root) return @{@"error":@"unreadable"};
        NSDictionary *result = clock ? clockPage(root,NULL,nil,NULL) : VisibleRows(root);
        if (![self soleApp:bundle pid:pid] || ![self allowed]) return @{@"error":@"focus"};
        if (!result[@"error"]) {
            _lastVerified = [bundle copy];
            _lastPID = pid;
        }
        return result;
    } @catch (NSException *exception) { return @{@"error":@"unreadable"}; }
}

- (NSString *)verifyButtonTarget:(CGRect)target title:(NSString *)title front:(id)front {
    CGPoint point = CGPointMake(CGRectGetMidX(target),CGRectGetMidY(target));
    return [self verifyHit:point frame:target button:title front:front];
}

// A scroll may start only on the exact observed cell or its static text.
// Requiring a hit in the foreground app also catches overlays outside the list.
- (NSString *)verifyHit:(CGPoint)point frame:(CGRect)target button:(NSString *)title front:(id)front {
    return [self verifyHit:point frame:target button:title front:front preview:nil];
}

- (NSString *)verifyHit:(CGPoint)point frame:(CGRect)target button:(NSString *)title front:(id)front preview:(NSDictionary *)action {
    id<TestingSurface> ax = _ax;
    if (![(id)ax respondsToSelector:@selector(hitTestElement:withPoint:error:)]) return @"no app hit test";
    id<TestingSurface> element = boundedRead(^id{
        NSError *error = nil;
        id found = [ax hitTestElement:front withPoint:point error:&error];
        if (error) return (id)@(error.code);
        return found ?: (id)@"empty";
    });
    if (!element) return @"hit test unavailable";
    if ([(id)element isKindOfClass:NSNumber.class]) return [NSString stringWithFormat:@"hit test error %@",element];
    if ([(id)element isKindOfClass:NSString.class]) return @"no control at point";
    if (element.processIdentifier != _lastPID) return @"hit test focus";
    id<TestingSurface> hit = [self tree:element];
    if (action) return CheckedPreviewHit(hit,action);
    if (!title) {
        if (!hit || !CGRectContainsPoint(hit.frame,point)) return @"scroll hit bounds";
        if (hit.elementType == 75 && CGRectEqualToRect(hit.frame,target)) return nil;
        if (hit.elementType == 48 && CGRectContainsRect(target,hit.frame)) return nil;
        return @"scroll hit role";
    }
    if (!hit || hit.elementType != 9) return @"hit test role";
    if (!CGRectEqualToRect(hit.frame,target)) return @"hit test bounds";
    if (![[field(hit,@"label") description] isEqual:title] || ![field(hit,@"enabled") boolValue])
        return @"hit test identity";
    return nil;
}

#if DEBUG
// The diagnostic is separate from normal app selection. Require this
// process, the dedicated launch mode, and the same iOS authorization.
- (BOOL)attachScrollFixture {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"--check-scroll"] ||
        _indexedBundle || _lastVerified || ![self allowed]) return NO;
    _indexedBundle = NSBundle.mainBundle.bundleIdentifier;
    _lastPID = NSProcessInfo.processInfo.processIdentifier;
    if (![self soleApp:_indexedBundle pid:_lastPID]) return NO;
    _lastVerified = _indexedBundle;
    _inspecting = YES;
    return YES;
}
#endif

- (BOOL)startPreview:(NSString *)bundle route:(NSDictionary<NSString *,NSString *> *)route {
    if (NSThread.isMainThread || !_readOnly || _indexedBundle || _previewRoute || !_lastPID ||
        ![_lastVerified isEqual:bundle] || ![@[@"com.ubercab.UberClient",@"com.zimride.instant",@"com.waymo.client"] containsObject:bundle] ||
        ![self soleApp:bundle pid:_lastPID]) return NO;
    for (NSString *key in @[@"pickupQuery",@"dropoffQuery"]) {
        NSString *text = route[key];
        if (!text.length || text.length > 140 || [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
            [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return NO;
    }
    _previewRoute = route.copy;
    _selectedPlaces = [NSMutableSet set];
    _attempts = [NSMutableSet set];
    _indexedPage = nil;
    return YES;
}

- (BOOL)configureInteraction:(NSArray<NSDictionary<NSString *,NSString *> *> *)inputs {
    if (_inputs || _previewRoute || _inspecting || _creationAttempted || !_indexedBundle ||
        ![_indexedBundle isEqual:_lastVerified] || ![self allowed]) return NO;
    // The only initial write capability is a separately approved duration
    // for this verified Clock process. Every general input needs a fresh row.
    NSDictionary *scope = InteractionScope(inputs,[_indexedBundle isEqual:clockBundle]);
    if (!scope || scope[@"entries"] || scope[@"pickers"] || scope[@"targets"]) return NO;
    _inputs = scope;
    _consumed = [NSMutableSet set];
    return YES;
}

- (NSDictionary *)navigationPage:(id)root {
    if (_inputs) return InteractionPage(root,_inputs);
    return _previewRoute ? PreviewPageWithSelections(root,_previewRoute,_lastVerified,_selectedPlaces ?: [NSSet set]) : IndexedPage(root);
}

- (BOOL)inspectingBundle:(NSString *)bundle {
    // Keep observation available after uncertain input while dispatch stays locked.
    return !NSThread.isMainThread && !_creationAttempted && _lastPID > 0 &&
           (_previewRoute || [_indexedBundle isEqual:bundle]) && [_lastVerified isEqual:bundle];
}

- (NSDictionary<NSString *,id> *)readIndexed:(NSString *)bundle {
    _indexedPage = nil;
    @try {
        if (![self inspectingBundle:bundle]) return @{@"error":@"blocked"};
        _inspecting = YES;
        id front = [self soleApp:bundle pid:_lastPID];
        if (!front) return @{@"error":@"focus"};
        id root = [self tree:front withTabSelection:YES];
        if (!root) return @{@"error":@"unreadable"};
        NSDictionary *page = [self navigationPage:root];
        if (![self soleApp:bundle pid:_lastPID] || ![self allowed]) return @{@"error":@"focus"};
        if (!page[@"error"]) _indexedPage = page;
        return page;
    } @catch (NSException *e) { return @{@"error":@"unreadable"}; }
}

- (NSString *)bindInteraction:(NSDictionary<NSString *,NSString *> *)grant row:(NSInteger)row bundle:(NSString *)bundle {
    @try {
        NSDictionary *expected = _indexedPage;
        _indexedPage = nil;
        if (!expected || !_inputs[@"task"] || _navigationStopped || _timerAttempted ||
            ![self inspectingBundle:bundle] || ![self allowed]) return @"denied";
        NSDictionary *fresh = [self readIndexed:bundle];
        _indexedPage = nil; // Bindings invalidate even matching row IDs.
        if (fresh[@"error"]) return @"denied";
        if (![expected isEqual:fresh]) return @"stale";
        NSDictionary *scope = BindInteraction(expected,fresh,row,_inputs,grant);
        if (!scope) return @"denied";
        _inputs = scope;
        return @"bound";
    } @catch (NSException *e) { return @"denied"; }
}

- (UIImage *)captureScreen {
    __block UIImage *image = nil;
    dispatch_sync(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            @try {
                if (self.cancelled || !UIApplication.sharedApplication.isProtectedDataAvailable) return;
                Class<TestingSurface> screen = NSClassFromString(@"XCUIScreen");
                id<TestingSurface> main = [screen mainScreen];
                id<TestingSurface> capture = [main screenshot];
                image = capture.image;
            } @catch (NSException *e) {}
        }
    });
    return image;
}

// A location selection must agree with what the user actually sees. Do
// this on device, even in text-only mode. No pixels or OCR text are saved.
- (BOOL)checkLocationImage:(NSDictionary *)action page:(NSDictionary *)page {
    UIImage *image = [self captureScreen];
    if (!image.CGImage || image.imageOrientation != UIImageOrientationUp) return NO;
    VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection = NO;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image.CGImage options:@{}];
    if (![handler performRequests:@[request] error:nil]) return NO;
    NSMutableArray *lines = [NSMutableArray array];
    for (VNRecognizedTextObservation *box in request.results) {
        VNRecognizedText *candidate = [box topCandidates:1].firstObject;
        if (!candidate) continue;
        [lines addObject:@{@"label":candidate.string,@"confidence":@(candidate.confidence),
                           @"x":@(CGRectGetMidX(box.boundingBox)),@"y":@(CGRectGetMidY(box.boundingBox))}];
    }
    return VisibleLocationChoice(lines,page,action,_previewRoute[@"pickup"]);
}

// Re-observe after an ambiguous event, but never resume dispatch in this session.
- (NSString *)lockUncertainDispatch {
    _navigationStopped = YES;
    _indexedPage = nil;
    return @"uncertain";
}

// A wheel adjustment is one bounded tool call. Only a change before the
// first motion is recoverable as stale. Later loss of evidence is uncertain.
- (NSString *)navigateIndexed:(NSString *)bundle row:(NSInteger)row {
    BOOL moved = NO;
    @try {
        NSArray *rows = _indexedPage[@"rows"];
        if (row < 0 || row >= (NSInteger)rows.count || ![rows[row][@"navigation"] isEqual:@"adjust"])
            return [self sendIndexed:bundle row:row];
        NSDictionary *first = rows[row];
        NSArray *wheel = @[@"adjust",first[@"key"] ?: @""];
        if ([_consumed containsObject:wheel]) return @"blocked";
        NSInteger desired = [first[@"desired"] integerValue];
        NSInteger previous = [first[@"current"] integerValue];
        for (int i=0;i<32;i++) {
            NSString *result = [self sendIndexed:bundle row:row];
            if (![result isEqual:@"sent"]) return moved ? [self lockUncertainDispatch] : result;
            moved = YES;
            [_consumed addObject:wheel];
            [NSThread sleepForTimeInterval:0.43];
            NSDictionary *fresh = [self readIndexed:bundle];
            NSArray *updated = fresh[@"rows"];
            if (row >= (NSInteger)updated.count) return [self lockUncertainDispatch];
            NSDictionary *next = updated[row];
            for (NSString *key in @[@"role",@"type",@"component",@"key",@"nativeID",@"desired",@"x",@"y",@"w",@"h"])
                if (![next[key] isEqual:first[key]]) return [self lockUncertainDispatch];
            if (!next[@"current"]) return [self lockUncertainDispatch];
            NSInteger current = [next[@"current"] integerValue];
            if (current == desired) { _indexedPage = nil; return @"verified"; }
            if (![next[@"navigation"] isEqual:@"adjust"] || labs(current-desired) >= labs(previous-desired))
                return [self lockUncertainDispatch];
            previous = current;
        }
        return [self lockUncertainDispatch];
    } @catch (NSException *e) { return moved ? [self lockUncertainDispatch] : @"blocked"; }
}

- (NSString *)sendIndexed:(NSString *)bundle row:(NSInteger)row {
    BOOL attempted = NO;
    @try {
        NSDictionary *expected = _indexedPage;
        _indexedPage = nil; // Consume even on refusal. Never repeat an event on an unchanged page.
        NSArray *rows = expected[@"rows"];
        if (_navigationStopped || ![self inspectingBundle:bundle] || ![self allowed]) return @"blocked";
        if (row < 0 || row >= (NSInteger)rows.count || !rows[row][@"navigation"]) return @"denied";
        NSDictionary *action = rows[row];
        if (!_attempts) _attempts = [NSMutableSet set];
        NSArray *attempt = nil;
        NSString *text = nil;
        BOOL scroll = [action[@"role"] isEqual:@"scroll"];
        CGPoint start = CGPointZero;
        CGFloat endY = 0, endX = 0;
        NSString *op = action[@"navigation"];
        BOOL adjust = [op isEqual:@"adjust"], startTimer = [op isEqual:@"startTimer"];
        BOOL named = [action[@"binding"] isEqual:@"target"] || [action[@"binding"] isEqual:@"result"];
        NSArray *bound = @[action[@"binding"] ?: @"",action[@"key"] ?: @""];
        NSArray *clear = @[@"clear",action[@"key"] ?: @""];
        if (_timerAttempted || [_consumed containsObject:bound] ||
            ([op isEqual:@"clearField"] && [_consumed containsObject:clear])) return @"blocked";
        CGRect target = CGRectZero;
        if (scroll) {
            NSArray *cell = action[@"cell"];
            if (cell.count != 4) return @"denied";
            target = CGRectMake([cell[0] doubleValue],[cell[1] doubleValue],[cell[2] doubleValue],[cell[3] doubleValue]);
            start = CGPointMake([action[@"startX"] doubleValue],[action[@"startY"] doubleValue]);
            endY = [action[@"endY"] doubleValue];
            endX = action[@"endX"] ? [action[@"endX"] doubleValue] : start.x;
            BOOL down = [op isEqual:@"scrollDown"];
            if ([op isEqual:@"swipeLeft"] || [op isEqual:@"swipeRight"]) {
                if (!_inputs || !CGRectContainsPoint(target,start) || !CGRectContainsPoint(target,CGPointMake(endX,endY)) ||
                    endY != start.y || MIN(start.x,endX) < 40 || MAX(start.x,endX) > [expected[@"width"] doubleValue]-40 ||
                    ([op isEqual:@"swipeLeft"] ? start.x-endX : endX-start.x) < 80) return @"denied";
            } else if ((!down && ![action[@"navigation"] isEqual:@"scrollUp"]) ||
                !CGRectContainsPoint(target,start) || !isfinite(endY) || endY < 50 ||
                endY > [expected[@"height"] doubleValue] - 50 ||
                (down ? start.y - endY : endY - start.y) < 80) return @"denied";
        } else {
            target = CGRectMake([action[@"x"] doubleValue],[action[@"y"] doubleValue],
                                [action[@"w"] doubleValue],[action[@"h"] doubleValue]);
        }
        if (adjust) {
            NSInteger delta = [action[@"desired"] integerValue] - [action[@"current"] integerValue];
            CGFloat offset = MIN(40, target.size.height * .19) * (delta > 0 ? 1 : -1);
            endX = CGRectGetMidX(target);
            // Tap an adjacent row for small differences. For larger
            // differences drag by a few rows and observe the actual result.
            start = CGPointMake(endX,CGRectGetMidY(target)+offset);
            if (labs(delta) >= 3) {
                start.y = CGRectGetMidY(target)+offset*1.6;
                endY = CGRectGetMidY(target)-offset*1.6;
            }
            if (!CGRectContainsPoint(target,start) || (endY && !CGRectContainsPoint(target,CGPointMake(endX,endY))))
                return @"denied";
        }
        BOOL location = [action[@"locationOnly"] boolValue];
        if (location && (![_lastVerified isEqual:@"com.waymo.client"] || _selectedPlaces.count != 2)) return @"blocked";
        double observed = 0;
        for (int pass = 0; pass < 2; pass++) {
            if (pass) [NSThread sleepForTimeInterval:0.2];
            id front = [self soleApp:bundle pid:_lastPID];
            if (!front) return @"blocked";
            if (location && (![self checkLocationImage:action page:expected] ||
                ![self soleApp:bundle pid:_lastPID])) return @"denied";
            observed = clockNow();
            id root = [self tree:front withTabSelection:YES];
            if (!root) return @"blocked";
            NSDictionary *page = [self navigationPage:root];
            if (page[@"error"]) return @"blocked";
            if (![expected isEqual:page]) return @"stale";
            attempt = _inputs ? CheckedInteraction(expected,page,row,_inputs,_attempts,&text)
                              : CheckedNavigation(expected,page,row,_previewRoute,_attempts,&text);
            if (!attempt) return @"denied";
            CGPoint center = CGPointMake(CGRectGetMidX(target),CGRectGetMidY(target));
            NSString *issue = scroll ? [self verifyHit:start frame:target button:nil front:front]
                                     : (_previewRoute || action[@"type"]) ? [self verifyHit:adjust ? start : center frame:target button:nil front:front preview:action]
                                     : [self verifyButtonTarget:target title:action[@"text"] front:front];
            if (issue) return [@[@"target changed",@"wheel changed",@"field changed",@"hit test identity",@"hit test bounds"] containsObject:issue]
                              ? @"stale" : @"blocked";
        }
        [_attempts addObject:attempt];
        _navigationStopped = YES;
        if (startTimer) _timerAttempted = YES;
        if (_inputs && (named || text)) [_consumed addObject:bound];
        if ([op isEqual:@"clearField"]) [_consumed addObject:clear];
        attempted = YES;
        NSString *status = text ? [self enterLiteral:text observed:observed success:@"sent"]
                                  : (scroll || adjust) ? [self dispatchFrom:start to:CGPointMake(endX,endY) observed:observed]
                                  : [self dispatchCheckedOption:target observed:observed];
        if ([status isEqual:@"sent"]) {
            _navigationStopped = NO;
            // Remember successful exact suggestion taps in either order.
            // Editing a value invalidates its selection. A location-only
            // tap consumes this capability for the rest of the session.
            NSString *kind = action[@"navigation"], *binding = action[@"binding"];
            if (location) _selectedPlaces = nil;
            else if ([kind isEqual:@"tap"] && binding) [_selectedPlaces addObject:binding];
            else if ([kind isEqual:@"type"]) [_selectedPlaces removeObject:binding];
            else if ([kind isEqual:@"back"] || [kind isEqual:@"tap"]) [_selectedPlaces removeAllObjects];
        }
        // These two conditions are returned only before event synthesis.
        if ([status isEqual:@"focus"] || [status isEqual:@"unavailable"]) return @"blocked";
        return [status isEqual:@"sent"] ? status : [self lockUncertainDispatch];
    } @catch (NSException *e) { return attempted ? [self lockUncertainDispatch] : @"blocked"; }
}

- (NSString *)selectTab:(NSString *)bundle title:(NSString *)title {
    @try {
        if (![bundle isEqual:clockBundle] || ![_lastVerified isEqual:bundle] || !_lastPID ||
            !title.length || title.length > 80 || NSThread.isMainThread) return @"blocked";
        CGRect prior = CGRectZero;
        BOOL neededHit = NO;
        double observed = 0;
        for (int i=0; i<2; i++) {
            if (i) [NSThread sleepForTimeInterval:0.2];
            id front = [self soleApp:bundle pid:_lastPID];
            if (!front) return @"focus";
            observed = clockNow();
            id root = [self tree:front withTabSelection:YES];
            if (!root) return @"unreadable";
            CGRect target = CGRectZero;
            NSDictionary *page = clockPage(root,NULL,title,&target);
            if (page[@"error"]) return page[@"error"];
            BOOL hit = [page[@"verifyHit"] boolValue];
            if (i && hit != neededHit) return @"changed";
            neededHit = hit;
            if (hit) {
                NSString *issue = [self verifyButtonTarget:target title:title front:front];
                if (issue) return issue;
            }
            if (i && !CGRectEqualToRect(target,prior)) return @"changed";
            prior = target;
        }
        return [self dispatchCheckedOption:prior observed:observed];
    } @catch (NSException *e) { return @"unsupported"; }
}

// Called only for a user-approved turn. Capture between two matching
// foreground reads. Keep the native frame in memory, never in diagnostics.
- (NSData *)fullScreen:(NSString *)bundle {
    @autoreleasepool {
        @try {
            if (!_readOnly || ![self inspectingBundle:bundle] || !_indexedPage) return nil;
            NSDictionary *previous = nil;
            UIImage *image = nil;
            for (int pass=0; pass<2; pass++) {
                id front = [self soleApp:bundle pid:_lastPID];
                if (!front) return nil;
                id root = [self tree:front withTabSelection:YES];
                if (!root) return nil;
                NSDictionary *page = [self navigationPage:root];
                if (page[@"error"] || ![page isEqual:_indexedPage] ||
                    (previous && ![page isEqual:previous])) return nil;
                if (![self soleApp:bundle pid:_lastPID]) return nil;
                if (pass) break;
                previous = page;
                image = [self captureScreen];
                if (!image.CGImage) return nil;
            }
            NSData *data = UIImagePNGRepresentation(image);
            return data.length <= 12000000 && [self allowed] ? data : nil;
        } @catch (NSException *e) { return nil; }
    }
}

// Only the navigation strip is relevant in Clock. Never include an alarm list.
// The caller supplies a proposed point rect, not a pixel rect or a tap target.
- (NSData *)screenCrop:(NSString *)bundle rect:(CGRect)rect {
    @autoreleasepool {
        @try {
            BOOL clock = [bundle isEqual:clockBundle];
            if ((!clock && ![bundle isEqual:@"com.apple.weather"]) || ![_lastVerified isEqual:bundle] ||
                !_lastPID || NSThread.isMainThread || CGRectIsEmpty(rect) || !isfinite(rect.origin.x) ||
                !isfinite(rect.origin.y) || !isfinite(rect.size.width) || !isfinite(rect.size.height)) return nil;
            CGRect screen = CGRectZero, area = CGRectZero;
            __block UIImage *image = nil;
            for (int pass=0; pass<2; pass++) {
                id front = [self soleApp:bundle pid:_lastPID];
                if (!front) return nil;
                id<TestingSurface> root = [self tree:front withTabSelection:clock];
                if (!root) return nil;
                CGRect bounds = root.frame;
                if (!CGPointEqualToPoint(bounds.origin,CGPointZero) || bounds.size.width >= bounds.size.height ||
                    bounds.size.height <= 80) return nil;
                CGRect content = UIEdgeInsetsInsetRect(bounds,UIEdgeInsetsMake(80,0,0,0));
                CGRect bar = CGRectZero;
                NSDictionary *page = clock ? clockPage(root,&bar,nil,NULL) : VisibleRows(root);
                if (page[@"error"] || ![page[@"rows"] count]) return nil;
                if (clock) content = CGRectIntersection(content,bar);
                CGRect clip = CGRectIntersection(rect,content);
                if (CGRectIsEmpty(clip) || clip.size.width < 8 || clip.size.height < 8 ||
                    ![self soleApp:bundle pid:_lastPID] || ![self allowed]) return nil;
                if (pass) {
                    if (!CGRectEqualToRect(bounds,screen) || !CGRectEqualToRect(clip,area)) return nil;
                    break;
                }
                screen = bounds;
                area = clip;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    @try {
                        if (self.cancelled || !UIApplication.sharedApplication.isProtectedDataAvailable) return;
                        Class<TestingSurface> surface = NSClassFromString(@"XCUIScreen");
                        id<TestingSurface> capture = [[surface mainScreen] screenshot];
                        image = capture.image;
                    } @catch (NSException *e) { image = nil; }
                });
                if (!image.CGImage || image.imageOrientation != UIImageOrientationUp) return nil;
            }
            CGFloat sx = CGImageGetWidth(image.CGImage)/screen.size.width;
            CGFloat sy = CGImageGetHeight(image.CGImage)/screen.size.height;
            if (sx < 1 || fabs(sx-sy) > 0.01) return nil;
            CGFloat scale = MIN(sx,MIN(560/area.size.width,300/area.size.height));
            CGSize size = CGSizeMake(floor(area.size.width*scale),floor(area.size.height*scale));
            if (size.width < 1 || size.height < 1) return nil;
            UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
            format.scale = 1;
            format.opaque = YES;
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
            NSData *data = [renderer JPEGDataWithCompressionQuality:0.86 actions:^(UIGraphicsImageRendererContext *context) {
                [image drawInRect:CGRectMake(-area.origin.x*scale,-area.origin.y*scale,
                                             screen.size.width*scale,screen.size.height*scale)];
            }];
            return [self allowed] ? data : nil;
        } @catch (NSException *exception) { return nil; }
    }
}

// Images and raw rows stay in this pool. Only fixed flags and an optional
// unverified price token return to the local UI. OCR never grants permission.
- (NSString *)visualCheck:(NSString *)bundle pickup:(NSString *)pickup dropoff:(NSString *)dropoff {
    @autoreleasepool {
        @try {
            if (![_lastVerified isEqual:bundle] || ![@[@"com.ubercab.UberClient",@"com.zimride.instant",@"com.waymo.client"] containsObject:bundle])
                return @"blocked";
            id front = [self soleApp:bundle pid:_lastPID];
            if (!front) return @"focus";
            id root = [self tree:front];
            if (!root) return @"unreadable";
            NSString *check = RidePreviewFact(root,bundle,pickup,dropoff);
            if (![check hasPrefix:@"preview."] && ![check hasPrefix:@"bound:"]) return check;
            if (![self soleApp:bundle pid:_lastPID]) return @"focus";
            UIImage *image = [self captureScreen];
            if (![self soleApp:bundle pid:_lastPID]) return @"focus";
            if (!image.CGImage) return @"noImage";
            VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
            request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
            request.usesLanguageCorrection = NO;
            request.regionOfInterest = CGRectMake(0,0,1,1);
            VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image.CGImage options:@{}];
            if (![handler performRequests:@[request] error:nil]) return @"visionUnavailable";
            BOOL first = NO, second = NO, cost = NO, searchField = NO, airport = NO;
            NSMutableArray *lines = [NSMutableArray array];
            for (VNRecognizedTextObservation *box in request.results) {
                VNRecognizedText *candidate = [box topCandidates:1].firstObject;
                if (candidate.confidence < 0.7 || CGRectGetMidY(box.boundingBox)>0.94 || CGRectGetMidY(box.boundingBox)<0.025) continue;
                NSString *line = candidate.string.lowercaseString;
                if ([line rangeOfString:@"password|sign in|log in|passcode|verification code" options:NSRegularExpressionSearch].location != NSNotFound) return @"prompt";
                if (candidate.confidence >= 0.85) {
                    [lines addObject:@{@"label":line,@"x":@(CGRectGetMidX(box.boundingBox)),
                                       @"y":@(CGRectGetMidY(box.boundingBox)),@"w":@(box.boundingBox.size.width)}];
                }
                first |= pickup.length && [line containsString:pickup.lowercaseString];
                second |= dropoff.length && [line containsString:dropoff.lowercaseString];
                airport |= [line containsString:@"airport"] || [line containsString:@"sfo"];
                searchField |= [line containsString:@"where to"] || [line containsString:@"destination"] || [line containsString:@"search"];
                cost |= [line rangeOfString:@"[$][0-9]{1,4}[.][0-9]{2}" options:NSRegularExpressionSearch].location != NSNotFound;
            }
            if (![self soleApp:bundle pid:_lastPID]) return @"focus";
            NSString *status = [NSString stringWithFormat:@"vision.%d.%d.%d.%d.%d",first,second,airport,cost,searchField];
            if ([bundle isEqual:@"com.zimride.instant"]) {
                NSString *header = LyftHeaderWithPlaces(lines,pickup,dropoff,self.pickupLabels ?: @[]);
                if ([header isEqual:@"unmatched"] && cost && second && pickup.length && dropoff.length) {
                    // Reread the image locally with language correction only for
                    // names. It cannot supply an amount or authorize an input.
                    VNRecognizeTextRequest *names = [VNRecognizeTextRequest new];
                    names.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
                    names.usesLanguageCorrection = YES;
                    // Use the destination's baseline to isolate small text from
                    // map annotations. Never feed an expected name to Vision.
                    CGRect region = RideHeaderRegion(lines,dropoff);
                    if (!CGRectIsEmpty(region)) names.regionOfInterest = region;
                    if ([handler performRequests:@[names] error:nil]) {
                        NSMutableArray *labels = [NSMutableArray array];
                        for (VNRecognizedTextObservation *box in names.results) {
                            VNRecognizedText *name = [box topCandidates:1].firstObject;
                            if (name.confidence<0.85) continue;
                            [labels addObject:@{@"label":name.string.lowercaseString,@"x":@(CGRectGetMidX(box.boundingBox)),@"y":@(CGRectGetMidY(box.boundingBox))}];
                        }
                        header = LyftHeaderWithPlaces(labels,pickup,dropoff,self.pickupLabels ?: @[]);
                    }
                    if (![self soleApp:bundle pid:_lastPID] || ![self allowed]) return @"focus";
                }
                status = [status stringByAppendingFormat:@".%@",header];
            }
            NSString *price = [bundle isEqual:@"com.zimride.instant"] ? VisualStandardFare(lines) : nil;
            if (!price && cost && [bundle isEqual:@"com.zimride.instant"] && [self allowed]) {
                // Re-read noisy badge lettering, keeping every price and
                // numeric percentage from the uncorrected pass.
                VNRecognizeTextRequest *retry = [VNRecognizeTextRequest new];
                retry.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
                retry.usesLanguageCorrection = YES;
                if ([handler performRequests:@[retry] error:nil]) {
                    NSMutableArray *badges = [NSMutableArray array];
                    for (VNRecognizedTextObservation *box in retry.results) {
                        VNRecognizedText *word = [box topCandidates:1].firstObject;
                        if (word.confidence < .85 || ![word.string containsString:@"%"]) continue;
                        [badges addObject:@{@"label":word.string.lowercaseString,@"x":@(CGRectGetMidX(box.boundingBox)),@"y":@(CGRectGetMidY(box.boundingBox))}];
                    }
                    price = FareWithCorrectedBadge(lines,badges);
                }
                if (![self soleApp:bundle pid:_lastPID] || ![self allowed]) return @"focus";
            }
            return price ? [status stringByAppendingFormat:@"|%@",price] : status;
        } @catch (NSException *exception) { return @"visionUnavailable"; }
    }
}

- (NSString *)dispatchCheckedOption:(CGRect)current observed:(double)observed {
    CGPoint point = CGPointMake(CGRectGetMidX(current),CGRectGetMidY(current));
    return [self dispatchFrom:point to:CGPointZero observed:observed];
}

- (NSString *)dispatchFrom:(CGPoint)point to:(CGPoint)end observed:(double)observed {
    CGFloat endY = end.y;
    @try {
        id<TestingSurface> path = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:point offset:0];
        id<TestingSurface> event = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"Activate verified control" interfaceOrientation:1];
        if (!path || !event) return @"unavailable";
        if (endY > 0) {
            // Build a single continuous drag before dispatch. Start
            // promptly and decelerate before lifting to limit momentum.
            if (![(id)path respondsToSelector:@selector(moveToPoint:atOffset:)]) return @"unavailable";
            for (int i = 1; i <= 12; i++) {
                double t = i / 12.0;
                CGFloat y = point.y + (endY-point.y)*t*(2-t);
                CGFloat x = point.x + (end.x-point.x)*t*(2-t);
                [path moveToPoint:CGPointMake(x,y) atOffset:0.44*t];
            }
            [path liftUpAtOffset:0.52];
        } else {
            [path liftUpAtOffset:0.07];
        }
        [event addPointerEventPath:path];
        double maxAge = endY > 0 || [_lastVerified isEqual:clockBundle] ? 1.5 : 5;
        if (![self soleApp:_lastVerified pid:_lastPID] || ![self allowed] || clockNow()-observed > maxAge) return @"focus";
        dispatch_semaphore_t signal = dispatch_semaphore_create(0);
        __block BOOL accepted = NO;
        [_proxy _XCT_synthesizeEvent:event implicitConfirmationInterval:0 completion:^(NSError *error) {
            accepted = !error;
            dispatch_semaphore_signal(signal);
        }];
        if (!waitFor(signal) || !accepted) return @"uncertain";
        return @"sent";
    } @catch (NSException *e) { return @"unsupported"; }
}

- (BOOL)returnToReader {
    @try {
        if (!_lastVerified || ![self soleApp:_lastVerified pid:_lastPID] || ![self allowed]) return NO;
        dispatch_semaphore_t signal = dispatch_semaphore_create(0);
        __block BOOL success = NO;
        [_proxy _XCT_launchApplicationWithBundleID:NSBundle.mainBundle.bundleIdentifier arguments:@[] environment:@{} completion:^(NSError *error) {
            success = error == nil;
            dispatch_semaphore_signal(signal);
        }];
        if (!waitFor(signal) || !success) return NO;
        _lastPID = 0;
        _lastVerified = nil;
        _previewRoute = nil;
        _selectedPlaces = nil;
        _attempts = nil;
        _indexedPage = nil;
        return YES;
    } @catch (NSException *e) { return NO; }
}

- (NSString *)observe:(NSString *)bundle name:(NSString *)name query:(NSString *)query {
    @try {
        _readOnly = YES;
        id<TestingSurface> front = [self soleApp:bundle pid:([_lastVerified isEqual:bundle] ? _lastPID : 0)];
        if (!front) return @"focus";
        int pid = front.processIdentifier;
        id root = [self tree:front];
        if (!root) return @"unreadable";
        NSString *fact = [bundle isEqual:calculator] ? InspectCalculator(root) : LiveScreenFact(root,bundle,name,query);
        if (![bundle isEqual:@"com.apple.Maps"] && name.length && query.length) {
            fact = RidePreviewFact(root,bundle,name,query);
            if ([bundle isEqual:@"com.waymo.client"] && [fact hasPrefix:@"preview."]) {
                fact = SingleFareItinerary(root,name,query) ?: fact;
            }
        }
        if (![self soleApp:bundle pid:pid] || ![self allowed]) return @"focus";
        _lastVerified = [bundle copy];
        _lastPID = pid;
        return fact;
    } @catch (NSException *exception) { return @"unreadable"; }
}

// No element text is persisted. Accept only the specific number or expression
// strings relevant to the fixed calculation. A duplicate is an error.
- (NSString *)scan:(CGRect *)target {
    if (![self allowed]) return @"!Stopped";
    id front = nil;
    id<TestingSurface> ax = _ax;
    NSArray *running = boundedRead(^id{ return ax.activeApplications; });
    if (!running) return @"!Foreground query timed out";
    for (id<TestingSurface> app in running) {
        int pid = app.processIdentifier;
        if (pid <= 0) return @"!Unknown foreground process";
        NSString *bundle = [self bundle:pid];
        if ([bundle isEqualToString:@"com.apple.springboard"]) continue;
        if (![bundle isEqualToString:calculator] || front || (_pid && _pid != pid)) return @"!Unexpected foreground app";
        _pid = pid;
        front = app;
    }
    if (!front) return @"!Calculator is not in front";
    id root = [self tree:front];
    if (!root) return [@"!" stringByAppendingString:(_readProblem ?: @"Read unavailable")];
    if (_readOnly) return InspectCalculator(root);
    return ReadCalculator(root, _index, target);
}

- (NSString *)selectBasic {
#if DEBUG
    if (_index != 0 || _previous || ![self allowed]) return @"Mode change refused";
    _index = IOSUseOpenMode;
    for (NSString *step in @[@"Change Mode", @"Convert"]) {
        NSString *label = [self readDisplay];
        if (![label isEqual:step]) return label;
        NSString *error = [self pressNext];
        if (error.length) return error;
        [NSThread sleepForTimeInterval:0.38];
    }
    _index = 0;
    return @"";
#else
    return @"Mode change unavailable";
#endif
}

// Both the first scan and the final check must show the completed
// expression and answer above an enabled AC. Leave anything else as-is.
- (NSString *)prepareStart {
    if (_clearAttempted || _index != 0 || _previous || ![self allowed]) return @"Reset refused";
    _clearAttempted = YES;
    NSString *initial = [self readDisplay];
    if ([initial isEqual:@"0"]) return @"";
    // Only a nonzero display or a possible expression/answer pair can
    // justify a new read for the previous completed result.
    if (![initial isEqual:@"!Calculator must start at 0."] &&
        ![initial isEqual:@"!More than one display value"])
        return [initial hasPrefix:@"!"] ? [initial substringFromIndex:1] : @"Starting display refused";
    if (self.cancelled) return @"Stopped";
    _index = IOSUseReplay;
    NSString *key = [self readDisplay];
    if (![key isEqual:@"AC"]) return @"Start at 0 in Basic mode or leave the previous 12 + 7 result on screen.";
    NSString *result = [self pressNext];
    if (!result.length) _index = 0;
    return result;
}

- (NSString *)inspectCalculator {
    _readOnly = YES;
    NSString *first = [self readDisplay];
    if ([first hasPrefix:@"!"] || self.cancelled) return first;
    [NSThread sleepForTimeInterval:0.35];
    NSString *second = [self readDisplay];
    return [first isEqual:second] ? second : @"Diagnostic categories changed between reads";
}

- (NSString *)readDisplay {
    @try {
        _button = CGRectZero;
        _previous = [self scan:&_button];
        return _previous;
    } @catch (NSException *e) { return @"!Unsupported screen format"; }
}

- (NSString *)pressNext {
#if !IOS_USE_ENABLE_INPUT
    return @"Input paused for layout review";
#else
    @try {
        if (_readOnly || _index >= 5 || CGRectIsEmpty(_button) || ![self allowed]) return @"Input refused";
        CGRect current = CGRectZero;
        NSString *check = [self scan:&current];
        if (![check isEqualToString:_previous] || !CGRectEqualToRect(current, _button)) return @"Screen changed";
        CGPoint center = CGPointMake(CGRectGetMidX(current), CGRectGetMidY(current));
        id<TestingSurface> ax = _ax;
        // XCAXClient hit testing at a point is macOS-only. The two snapshots
        // above bind the same key bounds to the same Calculator process.
        // Recheck sole foreground ownership immediately before dispatch.
        NSArray *apps = boundedRead(^id{ return ax.activeApplications; });
        if (!_pid || apps.count != 1 || [(id<TestingSurface>)apps.firstObject processIdentifier] != _pid)
            return @"Calculator does not have exclusive focus";
        id<TestingSurface> finger = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:center offset:0];
        [finger liftUpAtOffset:0.065];
        id<TestingSurface> event = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"Calculator check" interfaceOrientation:1];
        if (!event || !finger) return @"Input interface unavailable";
        [event addPointerEventPath:finger];
        if (![self allowed]) return @"Stopped";
        _button = CGRectZero;
        dispatch_semaphore_t signal = dispatch_semaphore_create(0);
        __block BOOL accepted = NO;
        [_proxy _XCT_synthesizeEvent:event implicitConfirmationInterval:0 completion:^(NSError *failure) {
            accepted = !failure;
            dispatch_semaphore_signal(signal);
        }];
        if (!waitFor(signal) || !accepted) return @"Unconfirmed input. No retry.";
        _index++;
        [NSThread sleepForTimeInterval:0.33];
        return @"";
    } @catch (NSException *e) { return @"Input unavailable"; }
#endif
}

- (BOOL)finish {
    if (_closed) return _cleanupConfirmed;
    _closed = YES;
    _indexedPage = nil;
    self.cancelled = YES;
    BOOL enabled = _authorized;
    _authorized = NO;
    id<TestingSurface> handle = _session;
    _session = _proxy = _ax = nil;
    _cleanupConfirmed = !handle;
    NSString *result = enabled ? @"disable unavailable" : @"not enabled";
    @try {
        if (enabled && [(id)handle respondsToSelector:@selector(disableAutomationModeWithError:)]) {
            NSError *error = nil;
            _cleanupConfirmed = [handle disableAutomationModeWithError:&error] && error == nil;
            result = _cleanupConfirmed ? @"disabled" : @"disable failed";
        }
    } @catch (NSException *e) { result = @"disable exception"; }
    // Some versions only end automation when the client disconnects.
    // Wait for this session's own invalidation callback, never for a timer alone.
    if (handle && !_cleanupConfirmed) {
        @try {
            dispatch_semaphore_t ended = dispatch_semaphore_create(0);
            BOOL observes = [(id)handle respondsToSelector:@selector(registerInvalidationHandler:)];
            if (observes) {
                [handle registerInvalidationHandler:^{ dispatch_semaphore_signal(ended); }];
            }
            id connection = [(id)handle respondsToSelector:@selector(connection)] ? handle.connection : nil;
            if ([(id)handle respondsToSelector:@selector(invalidate)]) {
                [handle invalidate];
                result = @"invalidation requested";
            } else if ([connection respondsToSelector:@selector(cancel)]) {
                [connection cancel];
                result = @"disconnect requested";
            } else if ([connection respondsToSelector:@selector(invalidate)]) {
                [connection invalidate];
                result = @"disconnect requested";
            }
            if (observes && waitFor(ended)) {
                _cleanupConfirmed = YES;
                result = enabled ? @"session invalidated" : @"unused session invalidated";
            }
        } @catch (NSException *e) { result = @"disconnect exception"; }
    }
    _cleanupStatus = [result copy];
    return _cleanupConfirmed;
}
@end
#endif
