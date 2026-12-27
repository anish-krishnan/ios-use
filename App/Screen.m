#import "ClockPolicy.h"
#import "Screen.h"

@protocol Element
- (CGRect)frame;
- (NSUInteger)elementType;
@end

static id field(id object, NSString *key) {
    @try { return [object valueForKey:key]; } @catch (NSException *e) { return nil; }
}

static NSString *displayCandidate(id node) {
    for (NSString *property in @[@"value", @"label"]) {
        id raw = field(node, property);
        if (!raw) continue;
        raw = [raw isKindOfClass:NSAttributedString.class] ? [raw string] : [raw description];
        NSMutableCharacterSet *space = [NSCharacterSet.whitespaceAndNewlineCharacterSet mutableCopy];
        [space addCharactersInString:@"\u200e\u200f\u2066\u2067\u2068\u2069"];
        NSString *text = [[raw componentsSeparatedByCharactersInSet:space] componentsJoinedByString:@""];
        if ([@[@"12×",@"12x",@"12X",@"12*"] containsObject:text]) return @"unexpected multiplication";
        if ([@[@"0",@"1",@"12",@"12+",@"12+7",@"7",@"19"] containsObject:text]) return text;
    }
    return nil;
}

// Some iOS versions mirror the same number on a label and its immediate
// container. Only two nested, aligned elements with equal text count as one.
static BOOL mirrors(CGRect a, CGRect b) {
    CGRect intersection = CGRectIntersection(a,b);
    if (CGRectIsEmpty(intersection)) return NO;
    CGFloat area = intersection.size.width * intersection.size.height;
    CGFloat smaller = MIN(a.size.width*a.size.height,b.size.width*b.size.height);
    return fabs(CGRectGetMidY(a)-CGRectGetMidY(b)) < 3 && area > .9*smaller;
}

// Independent of the labels, check the relative positions on the
// portrait Basic keypad. Never derive a tap location from this grid.
static BOOL basicLayout(CGRect keys[6], CGRect multiply) {
    CGPoint p[6];
    for (int i = 0; i < 6; ++i) {
        CGRect frame = i == 5 ? multiply : keys[i];
        if (CGRectIsEmpty(frame)) return NO;
        p[i] = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    }
    // 1, 2, +, 7, =, ×. Anchor on digits and equals, independently of +.
    CGFloat dx = p[1].x - p[0].x;
    CGFloat dy = p[4].y - p[0].y;
    if (dx < 25 || dy < 25) return NO;
    const int col[] = {0,1,3,0,3,3};
    const int row[] = {0,0,0,-2,1,-2};
    for (int i = 0; i < 6; ++i) {
        if (fabs(p[i].x - (p[0].x + dx * col[i])) > 0.16 * dx ||
            fabs(p[i].y - (p[0].y + dy * row[i])) > 0.16 * dy) return NO;
    }
    return YES;
}

static NSString *parseCalculator(id root, NSInteger index, CGRect *target, BOOL layoutOnly) {
    *target = CGRectZero;
    const BOOL replay = index == IOSUseReplay;
    const BOOL clearing = index == IOSUseClearStep || replay;
    if (index < IOSUseReplay || index > 5) return @"!Invalid sequence";
    CGRect bounds = [(id<Element>)root frame];
    if (CGRectIsEmpty(bounds) || !isfinite(bounds.size.height) || !isfinite(bounds.size.width) || bounds.size.height <= bounds.size.width) return @"!Use portrait orientation";
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    CGRect mode = CGRectZero;
    BOOL swap = NO;
    NSUInteger zeroes = 0;
    BOOL menu = index == IOSUseConvert;
    BOOL conflict = NO;
    CGRect expression = CGRectZero;
    CGRect keys[6] = {0};
    CGRect multiply = CGRectZero;
    NSUInteger seen = 0, count = 0;
    CGRect controls[320];
    NSUInteger controlCount = 0;
    NSArray *aliases = @[@[@"1",@"one"], @[@"2",@"two"], @[@"+",@"plus",@"add",@"addition"], @[@"7",@"seven"], @[@"=",@"equals",@"equal"], @[@"ac",@"all clear",@"clear all"]];
    NSUInteger keyCount = clearing ? 6 : 5;
    NSString *number = nil;
    CGRect numberBounds = CGRectZero;
    NSUInteger numberType = 0;
    BOOL paired = NO;
    while (todo.count) {
        if (++count > 320) return @"!Unexpected screen complexity";
        id node = todo.lastObject;
        [todo removeLastObject];
        NSArray *children = field(node,@"children");
        if ([children isKindOfClass:NSArray.class]) [todo addObjectsFromArray:children];
        NSUInteger type = [(id<Element>)node elementType];
        if (type == 5 || type == 7 || type == 8 || (!menu && (type == 18 || type == 53)) || type == 19 || type == 50) return @"!Alert or overlay";
        CGRect frame = [(id<Element>)node frame];
        if (CGRectIsEmpty(frame) || !CGRectIntersectsRect(bounds,frame)) continue;
        NSString *role = [[field(node,@"label") description] lowercaseString] ?: @"";
        NSString *identifier = [[field(node,@"identifier") description] lowercaseString] ?: @"";
        if (type == 9 && ([role containsString:@"swap"] || [identifier containsString:@"swap"]) &&
            ([role containsString:@"unit"] || [identifier containsString:@"unit"])) swap = YES;
        if (type == 48 && [role isEqual:@"input"] && [displayCandidate(node) isEqual:@"0"]) zeroes++;
        if (menu || index == IOSUseOpenMode) {
            if (type != 9 && type != 54 && type != 40 && type != 12 && type != 41) continue;
            controls[controlCount++] = frame;
            BOOL match = menu ? [@[@"convert", @"unit conversion", @"conversion"] containsObject:role]
                              : (type == 9 && [role containsString:@"change mode"]);
            if (!match) continue;
            if (!CGRectIsEmpty(mode) || !CGRectContainsRect(bounds,frame) || ![field(node,@"enabled") boolValue])
                return @"!Ambiguous mode control";
            mode = frame;
            continue;
        }
        if (type == 9 || type == 20) {
            controls[controlCount++] = frame;
            NSString *label = [[field(node,@"label") description] lowercaseString] ?: @"";
            if ([@[@"×",@"multiply",@"multiplication",@"times",@"multiply by"] containsObject:label]) {
                if (!CGRectIsEmpty(multiply) || !CGRectContainsRect(bounds,frame) || ![field(node,@"enabled") boolValue])
                    return @"!Ambiguous multiplication key";
                multiply = frame;
            }
            for (NSUInteger i=0; i<keyCount; i++) {
                if (![aliases[i] containsObject:label]) continue;
                if (!CGRectIsEmpty(keys[i]) || !CGRectContainsRect(bounds,frame) || ![field(node,@"enabled") boolValue])
                    return @"!Duplicate or disabled key";
                keys[i] = frame;
                seen |= (1u<<i);
            }
        } else if (type == 48 || type == 49 || type == 52 || type == 1) {
            if (layoutOnly || (clearing && !replay)) continue;
            if (CGRectGetMidY(frame) > bounds.size.height * .59) continue;
            NSString *candidate = displayCandidate(node);
            if (!candidate) continue;
            if ([candidate isEqual:@"unexpected multiplication"]) return @"!Unexpected multiplication. No further input.";
            // The completed expression is a small label above the answer.
            // It cannot authorize any tap, and never counts as the answer.
            if ((index == 5 || replay) && type == 48 && [candidate isEqual:@"12+7"]) {
                if (!CGRectIsEmpty(expression)) return @"!Duplicate expression";
                expression = frame;
                continue;
            }
            if (number) {
                BOOL labelPair = (numberType == 48 && type == 1) || (numberType == 1 && type == 48);
                if (paired || !labelPair || ![number isEqualToString:candidate] || !mirrors(frame,numberBounds))
                    conflict = YES;
                // Use the actual glyph label bounds, regardless of tree order.
                if (type == 48) numberBounds = frame;
                paired = YES;
            } else {
                number = candidate;
                numberBounds = frame;
                numberType = type;
            }
        }
    }
    if (menu || index == IOSUseOpenMode) {
        if (!menu && (!swap || zeroes != 2)) return @"!Conversion is not at zero";
        if (mode.size.width < 20 || mode.size.height < 20) return @"!Mode control unavailable";
        CGPoint center = CGPointMake(CGRectGetMidX(mode),CGRectGetMidY(mode));
        NSUInteger covers = 0;
        for (NSUInteger j=0;j<controlCount;j++) if (CGRectContainsPoint(controls[j],center)) covers++;
        if (covers != 1) return @"!Mode control obscured";
        *target = mode;
        return menu ? @"Convert" : @"Change Mode";
    }
    if (swap && !clearing) return @"!Turn off Convert in Calculator’s mode menu";
    if (seen != (clearing ? 63 : 31)) return @"!Missing keypad controls";
    for (NSUInteger i=0; i<keyCount; ++i) {
        if (keys[i].size.width < 20 || keys[i].size.height < 20) return @"!Unrecognized key geometry";
        for (NSUInteger j=0; j<i; ++j)
            if (CGRectIntersectsRect(keys[i],keys[j])) return @"!Overlapping keys";
    }
    if (CGRectIsEmpty(multiply)) return @"!Multiply label missing";
    if (!basicLayout(keys,multiply)) {
        CGRect alternate[6] = {keys[0],keys[1],multiply,keys[3],keys[4],keys[5]};
        if (basicLayout(alternate,keys[2])) return @"!Plus and multiply positions reversed";
        return @"!Cannot verify the Basic keypad layout";
    }
    if (layoutOnly) {
        for (NSInteger i=0; i<6; i++) {
            CGRect key = i==5 ? multiply : keys[i];
            CGPoint center = CGPointMake(CGRectGetMidX(key),CGRectGetMidY(key));
            NSUInteger hits = 0;
            for (NSUInteger j=0; j<controlCount; j++) if (CGRectContainsPoint(controls[j],center)) hits++;
            if (hits != 1) return @"!Overlapping controls";
        }
        return @"Basic grid matched";
    }
    if (index < 5) {
        CGRect selected = keys[clearing ? 5 : index];
        CGPoint point = CGPointMake(CGRectGetMidX(selected), CGRectGetMidY(selected));
        NSUInteger covering = 0;
        for (NSUInteger i=0; i<controlCount; i++) {
            if (CGRectContainsPoint(controls[i], point)) covering++;
        }
        if (covering != 1) return @"!Another control overlaps the selected key";
    }
    if (replay && (swap || conflict || ![number isEqual:@"19"] || CGRectIsEmpty(expression)
                   || CGRectGetMaxY(expression) > CGRectGetMinY(numberBounds)
                   || expression.size.height >= numberBounds.size.height))
        return @"!Start at 0 or leave the previous ios-use result on screen";
    if (clearing) {
        *target = keys[5];
        return @"AC";
    }
    if (!CGRectIsEmpty(expression) && (![number isEqual:@"19"] ||
        CGRectGetMaxY(expression) > CGRectGetMinY(numberBounds) ||
        expression.size.height >= numberBounds.size.height))
        return @"!Expected a larger answer below the expression";
    if (conflict) return @"!More than one display value";
    if (!number) return @"!Unrecognized display. Use Basic mode and start at 0.";
    if (index == 0 && ![number isEqual:@"0"]) return @"!Calculator must start at 0.";
    if (index < 5) *target = keys[index];
    return number;
}

NSString *ReadCalculator(id root, NSInteger index, CGRect *target) {
    return parseCalculator(root, index, target, NO);
}

// A read-only diagnostic with a closed vocabulary. Never returns labels,
// numbers, identifiers, coordinates, or a key to press.
NSString *InspectCalculator(id root) {
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    NSUInteger count = 0, inputs = 0, scientific = 0, controls = 0;
    BOOL swap = NO, reset = NO, clear = NO;
    while (todo.count) {
        if (++count > 320) return @"Unexpected screen complexity";
        id node = todo.lastObject;
        [todo removeLastObject];
        NSArray *children = field(node,@"children");
        if ([children isKindOfClass:NSArray.class]) [todo addObjectsFromArray:children];
        NSUInteger type = [(id<Element>)node elementType];
        NSString *role = [[field(node,@"label") description] lowercaseString] ?: @"";
        if (type == 48 && [role isEqual:@"input"]) inputs++;
        if (type != 9 && type != 20) continue;
        controls++;
        NSString *identifier = [[field(node,@"identifier") description] lowercaseString] ?: @"";
        if (([role containsString:@"swap"] || [identifier containsString:@"swap"]) &&
            ([role containsString:@"unit"] || [identifier containsString:@"unit"])) swap = YES;
        if ([@[@"cos",@"cosine",@"sin",@"sine",@"tan",@"tangent",@"sinh",@"cosh",@"tanh",@"pi",@"π"] containsObject:role]) scientific++;
        if ([@[@"ac",@"all clear",@"clear all"] containsObject:role]) reset = YES;
        if ([@[@"c",@"clear"] containsObject:role]) clear = YES;
    }
    CGRect unused = CGRectZero;
    NSString *layout = parseCalculator(root, 2, &unused, YES);
    if ([layout hasPrefix:@"!"]) layout = [layout substringFromIndex:1];
    NSString *status = ReadCalculator(root,3,&unused);
    NSString *display = [status hasPrefix:@"!"] ? [status substringFromIndex:1] :
        ([status isEqual:@"12+"] ? @"Expected pending sum" :
         [status isEqual:@"0"] ? @"Zero" :
         [status isEqual:@"12"] ? @"First operand" :
         [status isEqual:@"19"] ? @"Test answer" : @"Other test value");
    NSArray *parts = @[layout, swap ? @"Swap units" : @"No swap",
                       inputs > 1 ? @"Multiple inputs" : @"No extra input",
                       scientific >= 2 ? @"Scientific keys" : (controls > 30 ? @"Extra controls" : @"Compact keypad"),
                       reset ? @"All Clear" : (clear ? @"Clear" : @"No reset key"), display];
    return [parts componentsJoinedByString:@" · "];
}

static NSString *normalizedText(id raw) {
    if ([raw isKindOfClass:NSAttributedString.class]) raw = [raw string];
    if (![raw isKindOfClass:NSString.class] || [raw length] > 480) return @"";
    return [[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
}

NSString *LiveScreenFact(id root, NSString *bundle, NSString *name, NSString *query) {
    BOOL map = [bundle isEqual:@"com.apple.Maps"];
    BOOL ride = [@[@"com.ubercab.UberClient",@"com.zimride.instant",@"com.waymo.client"] containsObject:bundle];
    if (!map && !ride) return @"blocked";
    CGRect bounds = [(id<Element>)root frame];
    if (CGRectIsEmpty(bounds) || !isfinite(bounds.size.width) || !isfinite(bounds.size.height)) return @"blocked";
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    NSString *expected = normalizedText(name), *term = normalizedText(query);
    BOOL place = NO, search = NO, destination = NO, fare = NO, request = NO;
    NSUInteger count = 0;
    while (todo.count) {
        if (++count > 750) return @"complex";
        id node = todo.lastObject;
        [todo removeLastObject];
        NSArray *children = field(node,@"children");
        if ([children isKindOfClass:NSArray.class]) {
            if (children.count + todo.count > 750) return @"complex";
            [todo addObjectsFromArray:children];
        }
        NSUInteger type = [(id<Element>)node elementType];
        if (type == 7 || type == 8 || type == 50 || type == 53) return @"prompt";
        CGRect frame = [(id<Element>)node frame];
        if (CGRectIsEmpty(frame) || !CGRectIntersectsRect(bounds,frame)) continue;
        if (type != 48 && type != 49 && type != 52 && type != 9 && type != 20 && type != 1 && type != 37 && type != 40) continue;
        for (NSString *property in @[@"label",@"value"]) {
            NSString *s = normalizedText(field(node,property));
            if (s.length == 0) continue;
            if ([@[@"sign in",@"log in",@"enter your password",@"verify your account",@"enter verification code"] containsObject:s]) return @"prompt";
            if (map) {
                if (type == 48 && expected.length && [s isEqual:expected]) place = YES;
                if ((type == 49 || type == 52) && term.length && [s isEqual:term]) search = YES;
            } else {
                if ([@[@"where to?",@"where to",@"where are you going?",@"enter destination",@"search destination",@"add destination",@"search here",@"where are you headed?",@"plan your trip"] containsObject:s]) destination = YES;
                if ([s hasPrefix:@"request ride"] || [s hasPrefix:@"confirm ride"] || [s hasPrefix:@"choose uber"] || [s hasPrefix:@"select lyft"]) request = YES;
                if ([s rangeOfString:@"\\$[0-9]{1,4}\\.[0-9]{2}" options:NSRegularExpressionSearch].location != NSNotFound) fare = YES;
            }
        }
    }
    if (map) return place ? @"place" : (search ? @"query" : @"maps");
    if (request || fare) return @"priceUnverified";
    return destination ? @"destination" : @"ride";
}

static BOOL containsName(NSString *s, NSString *name) {
    if (name.length < 3) return NO;
    NSString *escaped = [NSRegularExpression escapedPatternForString:name];
    NSString *pattern = [NSString stringWithFormat:@"(?<![\\p{L}0-9])%@(?![\\p{L}0-9])",escaped];
    return [s rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

NSString *UberPreviewFact(id root, NSString *pickup, NSString *dropoff) {
    return RidePreviewFact(root,@"com.ubercab.UberClient",pickup,dropoff);
}

// Explicit invalidation and trip status override a matching price underneath.
// Arrival estimates, optional scheduling and promotional expiry are not trip status.
static BOOL invalidRidePreview(NSString *row) {
    if (!row.length) return NO;
    static NSRegularExpression *status;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *pattern =
            @"\\b(?:"
             "(?:price|fare|estimate|quote)s?\\s+(?:(?:has|have|is|are)\\s+)?(?:expired|stale|out of date|no longer valid|no longer available)"
             "|(?:expired|stale|refresh|refreshing)\\s+(?:(?:your|the)\\s+)?(?:price|fare|estimate|quote)s?"
             "|(?:ride|trip)\\s+(?:(?:is|has been)\\s+)?(?:in progress|underway|confirmed|requested|scheduled|completed|cancell?ed)"
             "|(?:driver|car)\\s+(?:(?:is|has been)\\s+)?(?:assigned|on the way|here|has arrived)"
             "|(?:finding|looking for) (?:you )?(?:a|your) driver"
             "|requesting (?:a |your )?ride"
             ")\\b|^(?:expired|cancel (?:your )?(?:ride|trip))[.!]?$";
        status = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    });
    return [status firstMatchInString:row options:0 range:NSMakeRange(0,row.length)] != nil;
}

NSString *RidePreviewFact(id root, NSString *bundle, NSString *pickup, NSString *dropoff) {
    NSDictionary *products = @{@"com.ubercab.UberClient":@"uberx", @"com.zimride.instant":@"lyft", @"com.waymo.client":@"waymo"};
    NSString *productName = products[bundle];
    if (!productName) return @"blocked";
    NSString *base = LiveScreenFact(root,bundle,@"",@"");
    if (![@[@"destination",@"priceUnverified",@"ride"] containsObject:base]) return base;
    CGRect bounds = [(id<Element>)root frame];
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    NSString *a = normalizedText(pickup), *b = normalizedText(dropoff);
    BOOL start = NO, end = NO, priced = NO, product = NO, ambiguous = NO, pickupHint = NO, endHint = NO;
    BOOL together = NO, reverse = NO, airport = NO;
    NSUInteger count = 0;
    NSMutableSet *prices = [NSMutableSet set];
    NSRegularExpression *money = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9])\\$[0-9]{1,4}\\.[0-9]{2}(?![0-9])" options:0 error:NULL];
    while (todo.count) {
        if (++count > 750) return @"complex";
        id node = todo.lastObject;
        [todo removeLastObject];
        NSArray *children = field(node,@"children");
        if ([children isKindOfClass:NSArray.class]) [todo addObjectsFromArray:children];
        CGRect frame = [(id<Element>)node frame];
        if (CGRectIsEmpty(frame) || !CGRectIntersectsRect(bounds,frame)) continue;
        NSUInteger type = [(id<Element>)node elementType];
        NSString *label = normalizedText(field(node,@"label"));
        NSString *value = normalizedText(field(node,@"value"));
        NSString *row = value.length && ![label isEqual:value] ? [NSString stringWithFormat:@"%@ %@",label,value] : label;
        // Include banners outside the fare row types. Do not emit a partial preview
        // that a visual or itinerary fallback could promote to a verified fare.
        if (invalidRidePreview(row)) return @"blocked";
        if (type != 48 && type != 49 && type != 52 && type != 9 && type != 20 && type != 1 && type != 37 && type != 40) continue;
        BOOL hasStart = containsName(row,a), hasEnd = containsName(row,b);
        if ([b isEqual:@"san francisco city hall"]) {
            hasEnd |= [row rangeOfString:@"(?<![0-9])1 (dr[.]? |doctor )?carlton b[.]? goodlett( pl| place|$)" options:NSRegularExpressionSearch].location != NSNotFound;
        }
        if ([b containsString:@"rental car center"] && ([b containsString:@"san francisco"] || [b containsString:@"sfo"])) {
            BOOL street = [row rangeOfString:@"(?<![0-9])780 (n[.]?|north) mcdonnell( road| rd)?(?![a-z])" options:NSRegularExpressionSearch].location != NSNotFound;
            hasEnd |= street || containsName(row,@"sfo rental car center");
        }
        airport |= containsName(row,@"airport") || containsName(row,@"terminal");
        if (hasStart && hasEnd) {
            together = YES;
            NSRange p = [row rangeOfString:a], d = [row rangeOfString:b];
            if (p.location == NSNotFound || d.location == NSNotFound) { /* Alias alone does not establish direction. */ }
            else if (NSMaxRange(p) <= d.location) {
                NSString *between = [[row substringWithRange:NSMakeRange(NSMaxRange(p), d.location - NSMaxRange(p))] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if ([@[@"to",@"→",@"to:",@"destination:",@"dropoff:"] containsObject:between]) {
                    start = YES; end = YES;
                }
            } else if (NSMaxRange(d) <= p.location) reverse = YES;
        }
        pickupHint |= hasStart;
        endHint |= hasEnd;
        if (hasStart && !hasEnd && ([row hasPrefix:@"pickup"] || [row hasPrefix:@"pick-up"] || [row hasPrefix:@"from "])) start = YES;
        if (hasEnd && !hasStart && ([row hasPrefix:@"destination"] || [row hasPrefix:@"dropoff"] || [row hasPrefix:@"drop-off"] || [row hasPrefix:@"drop off"] || [row hasPrefix:@"to "])) end = YES;
        NSArray *matches = [money matchesInString:row options:0 range:NSMakeRange(0,row.length)];
        if (matches.count) priced = YES;
        if (!containsName(row,productName)) continue;
        product = YES;
        if (!matches.count) continue;
        BOOL singleComparison = [productName isEqual:@"uberx"] && [row hasPrefix:@"uberx"] && matches.count == 1 &&
            containsName(row,@"cheaper") && [row rangeOfString:@"[$][0-9]+([.][0-9][0-9])? (cheaper|less)" options:NSRegularExpressionSearch].location == NSNotFound;
        NSString *qualifiers = singleComparison ? [row stringByReplacingOccurrencesOfString:@"cheaper" withString:@""] : row;
        if (matches.count != 1 || ![row hasPrefix:productName] || [qualifiers rangeOfString:@"(xl|extra comfort|black|lux|preferred|save|off |credit|discount|promo|share|per |cancel|priority|reserve|tip|hour|original|cheaper|fee)" options:NSRegularExpressionSearch].location != NSNotFound) {
            ambiguous = YES;
            continue;
        }
        NSTextCheckingResult *match = matches.firstObject;
        [prices addObject:[row substringWithRange:match.range]];
    }
    if (start && end && !reverse && prices.count == 1 && !ambiguous && ![a isEqual:b])
        return [@"bound:" stringByAppendingString:prices.anyObject];
    // Fixed categories for diagnosis. No raw labels, amounts or addresses.
    NSString *categories = [NSString stringWithFormat:@"preview.%@.%@.%@.%@.%@.%@.%@.%@.%@.%@",base,
        pickupHint ? @"pickup" : @"noPickup",endHint ? @"dropoff" : @"noDropoff",
        product ? @"product" : @"noProduct",priced ? @"amount" : @"noAmount",
        airport ? @"airport" : @"noAirport", together ? @"paired" : @"separate",
        start ? @"originRole" : @"noOriginRole",end ? @"destinationRole" : @"noDestinationRole",
        ambiguous ? @"ambiguous" : (prices.count == 1 ? @"oneClassPrice" : @"unmatchedPrice")];
    if (!ambiguous && prices.count == 1 && !reverse)
        return [categories stringByAppendingFormat:@"|%@",prices.anyObject];
    return categories;
}

static NSString *readableText(id value) {
    if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
    if (![value isKindOfClass:NSString.class] || [value length] > 360) return @"";
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// The indexed reader can retain the native source of each surviving row
// locally for ancestry checks. No snapshot handles leave the parser.
static NSDictionary *visibleRows(id root, NSMutableArray *sources) {
    CGRect screen = [(id<Element>)root frame];
    if (CGRectIsEmpty(screen) || !isfinite(screen.size.width) || !isfinite(screen.size.height))
        return @{@"error":@"unreadable"};
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    NSMutableArray *items = [NSMutableArray array];
    NSHashTable *tabs = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSUInteger seen = 0;
    while (todo.count) {
        if (++seen > 6000) return @{@"error":@"complex"};
        id node = todo.lastObject;
        [todo removeLastObject];
        NSUInteger type = [(id<Element>)node elementType];
        if (type == 7 || type == 8 || type == 50 || type == 53) return @{@"error":@"prompt"};
        if (type == 19 || type == 25) continue;
        if (type == 75 || type == 27) {
            CGRect cell = [(id<Element>)node frame];
            if (!CGRectIsEmpty(cell) && !CGRectIntersectsRect(screen,cell)) continue;
        }
        NSArray *children = field(node,@"children");
        if ([children isKindOfClass:NSArray.class]) {
            if (todo.count + children.count > 6000) return @{@"error":@"complex"};
            if (type == 22 || [tabs containsObject:node]) {
                for (id child in children) [tabs addObject:child];
            }
            [todo addObjectsFromArray:children];
        }
        NSString *role;
        switch (type) {
            case 1: case 3: role = @"group"; break;
            case 9: case 14: case 16: case 17: case 20: role = @"button"; break;
            case 40: case 41: role = @"switch"; break;
            case 42: role = @"link"; break;
            case 45: case 49: case 52: role = @"field"; break;
            case 48: role = @"text"; break;
            case 75: role = @"cell"; break;
            default: continue;
        }
        CGRect frame = [(id<Element>)node frame];
        if (CGRectIsEmpty(frame) || !CGRectContainsPoint(screen,CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame)))) continue;
        if (type == 9 && [tabs containsObject:node]) role = @"tab";
        NSString *label = readableText(field(node,@"label"));
        NSString *value = readableText(field(node,@"value"));
        if (!label.length && !value.length) continue;
        NSString *s = !label.length ? value : (!value.length || [value isEqual:label] ? label : [NSString stringWithFormat:@"%@ · %@",label,value]);
        if ([s.lowercaseString rangeOfString:@"(password|passcode|verification code|one.time code|sign in to|log in to|enter pin)" options:NSRegularExpressionSearch].location != NSNotFound)
            return @{@"error":@"prompt"};
        if (s.length > 360 || [s rangeOfString:@"([0-9][ -]?){12,}|@|[0-9]{6,}" options:NSRegularExpressionSearch].location != NSNotFound) continue;
        [items addObject:@{@"role":role,@"text":s,@"x":@(frame.origin.x),@"y":@(frame.origin.y),
                           @"w":@(frame.size.width),@"h":@(frame.size.height),
                           @"known":@(field(node,@"enabled") != nil),@"enabled":@([field(node,@"enabled") boolValue])}];
        [sources addObject:node];
        if (items.count > 180) return @{@"error":@"complex"};
    }
    return @{@"rows":items,@"width":@(screen.size.width),@"height":@(screen.size.height)};
}

NSDictionary<NSString *,id> *VisibleRows(id root) {
    return visibleRows(root,nil);
}

static CGRect rowFrame(NSDictionary *row);

// Discounted tiles carry a current amount above a percentage and list
// price. Require the percent, both amounts and their vertical order to agree.
static NSString *DiscountedStandard(NSArray<NSDictionary *> *rows, NSDictionary *standard) {
    double top = [standard[@"y"] doubleValue];
    NSMutableArray *amounts = [NSMutableArray array];
    NSInteger percent = 0;
    CGFloat percentY = 0;
    for (NSDictionary *item in rows) {
        double x = [item[@"x"] doubleValue], y = [item[@"y"] doubleValue];
        if (x < .60 || y >= top || top-y > .078) continue;
        NSString *line = normalizedText(item[@"label"]);
        if ([line containsString:@"%"]) {
            // A decorative tag can be recognized as a bullet before the
            // percentage. Keep the percentage and list-price checks intact.
            if (percent || [line rangeOfString:@"^([^0-9$+%. ] +)?[-−]?[1-9][0-9]?%( +off)?$" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
            percent = [[line stringByTrimmingCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] integerValue];
            percentY = y;
        } else if ([line containsString:@"$"]) {
            if (x < .70 || [line rangeOfString:@"^[$][0-9]{1,4}[.][0-9]{2}$" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
            [amounts addObject:item];
        }
    }
    if (!percent || amounts.count != 2) return nil;
    NSDictionary *first = amounts[0], *second = amounts[1];
    if ([first[@"y"] doubleValue] < [second[@"y"] doubleValue]) { first = amounts[1]; second = amounts[0]; }
    double offset = top - [first[@"y"] doubleValue];
    if (offset < .014 || offset > .045 || fabs([standard[@"x"] doubleValue] - [first[@"x"] doubleValue]) > .12 ||
        fabs([first[@"x"] doubleValue] - [second[@"x"] doubleValue]) > .055 ||
        fabs([second[@"y"] doubleValue] - percentY) > .010 ||
        [first[@"y"] doubleValue] - [second[@"y"] doubleValue] < .012) return nil;
    NSInteger now = [[first[@"label"] stringByReplacingOccurrencesOfString:@"." withString:@""] substringFromIndex:1].integerValue;
    NSInteger before = [[second[@"label"] stringByReplacingOccurrencesOfString:@"." withString:@""] substringFromIndex:1].integerValue;
    if (now <= 0 || before <= now || fabs(100.0 * (before-now)/before-percent) > 0.6) return nil;
    return first[@"label"];
}

// A trend icon can become a stray OCR glyph. Only tolerate it when
// a separately labelled average corroborates the comparison layout.
// The reference amount can never supply the current fare.
static NSString *FareBesideAverage(NSArray<NSDictionary *> *rows, NSDictionary *standard) {
    NSDictionary *current = nil, *average = nil;
    double top = [standard[@"y"] doubleValue], column = [standard[@"x"] doubleValue];
    for (NSDictionary *row in rows) {
        double x = [row[@"x"] doubleValue], dy = top - [row[@"y"] doubleValue];
        if (dy < -.010 || dy > .078 || x < .60) continue;
        NSString *s = normalizedText(row[@"label"]);
        if ([s rangeOfString:@"(%|save|credit|discount|fee|promo|coupon|original|from |per |off )" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
        if (![s containsString:@"$"]) continue;
        if (fabs(x-column) > .12 || x < .67) return nil;
        if ([s rangeOfString:@"^(avg[.]?|average) +[$][0-9]{1,4}[.][0-9]{2}$" options:NSRegularExpressionSearch].location != NSNotFound) {
            if (average) return nil;
            average = row;
        } else {
            if (current || dy < .014 || dy > .045 ||
                [s rangeOfString:@"^([^$+−% -] +)?[$][0-9]{1,4}[.][0-9]{2}$" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
            current = row;
        }
    }
    if (!current || !average) return nil;
    double gap = [current[@"y"] doubleValue] - [average[@"y"] doubleValue];
    if (gap < .012 || gap > .032 || fabs([current[@"x"] doubleValue]-[average[@"x"] doubleValue]) > .055) return nil;
    NSString *line = normalizedText(current[@"label"]);
    return [line substringFromIndex:[line rangeOfString:@"$"].location];
}

// A second Vision pass can correct a badge word, never the digits, the
// product, or a price. The existing geometry and discount math still apply.
NSString *FareWithCorrectedBadge(NSArray<NSDictionary *> *rows, NSArray<NSDictionary *> *badges) {
    NSMutableArray *updated = rows.mutableCopy;
    BOOL changed = NO;
    for (NSUInteger i=0; i<rows.count; i++) {
        NSDictionary *item = rows[i];
        NSString *raw = normalizedText(item[@"label"]);
        if ([raw rangeOfString:@"^([^0-9$+%. ] +)?[-−]?[1-9][0-9]?% +[a-z]{2,4}$" options:NSRegularExpressionSearch].location == NSNotFound) continue;
        NSString *expected = [[raw substringToIndex:NSMaxRange([raw rangeOfString:@"%"])] stringByAppendingString:@" off"];
        if ([expected isEqual:raw]) continue;
        NSUInteger hits = 0;
        for (NSDictionary *badge in badges) {
            if (fabs([item[@"x"] doubleValue]-[badge[@"x"] doubleValue]) > .02 ||
                fabs([item[@"y"] doubleValue]-[badge[@"y"] doubleValue]) > .008) continue;
            if (![normalizedText(badge[@"label"]) isEqual:expected]) return nil;
            hits++;
        }
        if (hits != 1) continue;
        NSMutableDictionary *fixed = item.mutableCopy;
        fixed[@"label"] = expected;
        updated[i] = fixed;
        changed = YES;
    }
    return changed ? VisualStandardFare(updated) : nil;
}

// A horizontal pair needs separate columns, regardless of how far the
// whole row moved. Vision supplies box widths as well as normalized centers.
static BOOL isolatedHorizontalPair(NSArray<NSDictionary *> *rows, NSDictionary *standard, NSDictionary *price) {
    double x = [standard[@"x"] doubleValue], y = [standard[@"y"] doubleValue];
    double px = [price[@"x"] doubleValue], py = [price[@"y"] doubleValue];
    double w = [standard[@"w"] doubleValue], pw = [price[@"w"] doubleValue];
    // Within .12 the centers could belong to the same stacked column.
    if (!(x > 0 && px <= 1 && px - x > .12 && y > 0 && y <= 1 && py > 0 && py <= 1)) return NO;
    if (standard[@"w"] || price[@"w"]) {
        if (!(w > 0 && pw > 0 && x - w/2 >= 0 && px + pw/2 <= 1 && x + w/2 < px - pw/2)) return NO;
    }
    for (NSDictionary *row in rows) {
        if (row == standard || row == price) continue;
        double otherY = [row[@"y"] doubleValue];
        // Check both baselines. Even unfamiliar labels could qualify the
        // amount or name another product, so don't try to enumerate them.
        if (fabs(otherY - y) <= .020 || fabs(otherY - py) <= .020) return NO;
        // Exclude an adjacent list price, badge or vertically stacked tile.
        if (fabs(otherY - py) <= .045 && (fabs([row[@"x"] doubleValue] - px) <= .12 ||
            [row[@"label"] containsString:@"$"] || [row[@"label"] containsString:@"%"])) return NO;
    }
    return YES;
}

// Require exactly one standard label and one unambiguous current price.
NSString *VisualStandardFare(NSArray<NSDictionary *> *rows) {
    NSDictionary *standard = nil;
    BOOL stacked = NO, standardAction = NO;
    for (NSDictionary *item in rows) {
        NSString *label = normalizedText(item[@"label"]);
        if ([label hasPrefix:@"select standard"]) standardAction = YES;
        BOOL right = [item[@"x"] doubleValue] > 0.64;
        BOOL standardLabel = [label rangeOfString:@"^standard([ :•,.]*[1-6])?$" options:NSRegularExpressionSearch].location != NSNotFound;
        if (!(standardLabel || (!right && [@[@"lyft",@"lyft standard"] containsObject:label]))) continue;
        if (standard) return nil;
        standard = item;
        stacked = right;
    }
    if (!standard || (stacked && !standardAction)) return nil;
    if (stacked) {
        NSString *paired = FareBesideAverage(rows,standard);
        if (paired) return paired;
        NSString *discount = DiscountedStandard(rows,standard);
        if (discount) return discount;
        for (NSDictionary *item in rows) {
            double y = [standard[@"y"] doubleValue]-[item[@"y"] doubleValue];
            if (y <= 0 || y > .078 || [item[@"x"] doubleValue] <= .6) continue;
            // A nearby list price with a missing or illegible badge must
            // not fall through to the single-price reader.
            if ([item[@"label"] containsString:@"%"] || (y > .045 && [item[@"label"] containsString:@"$"])) return nil;
        }
    }
    NSDictionary *price = nil;
    for (NSDictionary *item in rows) {
        double dy = fabs([item[@"y"] doubleValue] - [standard[@"y"] doubleValue]);
        if (dy > (stacked ? 0.051 : 0.020)) continue;
        NSString *line = item[@"label"];
        if ([line rangeOfString:@"(save|credit|off |discount|promo|coupon|fee|per |original|from |[0-9]%)" options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location != NSNotFound) return nil;
        if (![line containsString:@"$"]) continue;
        if (stacked && ([item[@"y"] doubleValue] >= [standard[@"y"] doubleValue] ||
            dy < 0.014 || dy > 0.045 || fabs([item[@"x"] doubleValue]-[standard[@"x"] doubleValue]) > 0.12)) return nil;
        if (price || (stacked ? [item[@"x"] doubleValue] < 0.67 : dy > 0.013) ||
            [line rangeOfString:@"^[$][0-9]{1,4}[.][0-9]{2}$" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
        price = item;
    }
    if (!stacked && price && !isolatedHorizontalPair(rows,standard,price)) return nil;
    return price[@"label"];
}

static CGRect rowFrame(NSDictionary *row) {
    return CGRectMake([row[@"x"] doubleValue],[row[@"y"] doubleValue],[row[@"w"] doubleValue],[row[@"h"] doubleValue]);
}

static NSString *previewIdentifier(id node);
static BOOL safeTarget(NSString *text);

// Native tabs can be nested in layout groups. Back must still be a direct
// button child of the navigation bar. Ordinary buttons and links are inert.
static void markNavigation(id<Element> bar, CGRect screen, NSArray *controls, NSHashTable *inTabs, NSMutableArray *rows, BOOL canNavigate) {
    BOOL tabs = bar.elementType == 22;
    CGRect strip = bar.frame;
    if (!CGRectContainsRect(screen,strip) || strip.size.height < 30 || strip.size.height > 130 ||
        (tabs ? CGRectGetMinY(strip) < CGRectGetMidY(screen) : CGRectGetMaxY(strip) > CGRectGetMidY(screen))) return;
    NSMutableSet *titles = [NSMutableSet set];
    NSMutableDictionary *updates = [NSMutableDictionary dictionary];
    NSUInteger selectedCount = 0;
    for (id<Element> button in (tabs ? controls : field(bar,@"children"))) {
        if (button.elementType != 9 || (tabs && ![inTabs containsObject:button])) continue;
        NSString *title = readableText(field(button,@"label"));
        if (!tabs && ![title isEqual:@"Back"]) continue;
        if (!title.length || title.length > 80 || [titles containsObject:title.lowercaseString]) return;
        [titles addObject:title.lowercaseString];
        CGRect frame = button.frame;
        CGRect patch = CGRectMake(CGRectGetMidX(frame)-12,CGRectGetMidY(frame)-12,24,24);
        if (!CGRectContainsRect(screen,frame) || !CGRectContainsRect(frame,patch) ||
            !CGRectContainsRect(strip,patch) || frame.size.width > strip.size.width/2 ||
            (!tabs && CGRectGetMaxX(frame) > CGRectGetMidX(strip))) return;
        NSString *value = readableText(field(button,@"value"));
        NSString *text = !value.length || [value isEqual:title] ? title : [NSString stringWithFormat:@"%@ · %@",title,value];
        if (!tabs && ![text isEqual:title]) return;
        NSUInteger index = [rows indexOfObjectPassingTest:^BOOL(NSDictionary *row, NSUInteger i, BOOL *stop) {
            return [row[@"role"] isEqual:(tabs ? @"tab" : @"button")] &&
                   [row[@"text"] isEqual:text] && CGRectEqualToRect(rowFrame(row),frame);
        }];
        if (index == NSNotFound) return; // Never restore a filtered label or value.
        NSMutableDictionary *row = [rows[index] mutableCopy];
        NSNumber *selected = field(button,@"selected");
        if (tabs) {
            if (![selected isKindOfClass:NSNumber.class]) return;
            row[@"text"] = title; // The hit test checks the label, independent of the badge.
            row[@"selected"] = @(selected.boolValue);
            if (selected.boolValue) selectedCount++;
        }
        // Floating bars can cover ordinary list cells. Only the system hit
        // tests in navigateIndexed can establish which element receives input.
        NSUInteger hits = 0;
        for (id<Element> control in controls) {
            if (tabs && control.elementType == 75 && ![inTabs containsObject:control]) continue;
            if (CGRectIntersectsRect(control.frame,patch)) hits++;
        }
        if (canNavigate && hits == 1 && [field(button,@"enabled") isKindOfClass:NSNumber.class] &&
            [row[@"enabled"] boolValue] && ![row[@"selected"] boolValue] &&
            safeTarget(text) && safeTarget([@"control " stringByAppendingString:previewIdentifier(button)]))
            row[@"navigation"] = tabs ? @"tab" : @"back";
        updates[@(index)] = row.copy;
    }
    if (tabs && (updates.count < 2 || updates.count > 8 || selectedCount != 1)) return;
    for (NSNumber *key in updates) rows[key.unsignedIntegerValue] = updates[key];
}

// Offer both directions or neither. Each end must be well inside a distinct
// cell with its own visible evidence. Session verifies the starting hit.
static void addScrollRows(id<Element> list, CGRect screen, NSArray *cells, NSHashTable *evidence,
                          NSArray *obstacles, NSMutableArray *rows) {
    CGRect view = CGRectIntersection(list.frame,screen);
    CGFloat width = view.size.width, height = view.size.height;
    if (width < screen.size.width * .7 || height < MAX(300,screen.size.height * .45) ||
        height < width || cells.count < 3 || cells.count > 180 || rows.count > 178 ||
        ![field(list,@"enabled") boolValue]) return;
    CGRect first = CGRectZero, prior = CGRectZero, starts[2] = {CGRectZero,CGRectZero};
    CGFloat y[2] = {0,0}, best[2] = {height*.09,height*.09};
    NSUInteger readable = 0;
    NSArray *ordered = [cells sortedArrayUsingComparator:^NSComparisonResult(id<Element> a, id<Element> b) {
        return [@(CGRectGetMinY(a.frame)) compare:@(CGRectGetMinY(b.frame))];
    }];
    for (id<Element> cell in ordered) {
        CGRect frame = cell.frame;
        CGRect area = CGRectIntersection(frame,view);
        if (CGRectIsEmpty(area)) continue;
        if (CGRectIsEmpty(first)) first = frame;
        if (area.size.width < .7*width || fabs(frame.origin.x-first.origin.x) > 8 ||
            fabs(frame.size.width-first.size.width) > 8 ||
            (!CGRectIsEmpty(prior) && CGRectGetMinY(frame) < CGRectGetMaxY(prior)-1)) return;
        prior = frame;
        if (![evidence containsObject:cell] || ![field(cell,@"enabled") boolValue] || area.size.height < 36) continue;
        readable++;
        for (int i=0; i<2; i++) {
            CGFloat goal = CGRectGetMinY(view) + height*(i ? .30 : .70);
            CGFloat candidate = MAX(CGRectGetMinY(area)+16,MIN(goal,CGRectGetMaxY(area)-16));
            if (fabs(candidate-goal) >= best[i]) continue;
            best[i] = fabs(candidate-goal);
            starts[i] = frame;
            y[i] = candidate;
        }
    }
    if (readable < 3 || CGRectIsEmpty(starts[0]) || CGRectIsEmpty(starts[1]) ||
        CGRectEqualToRect(starts[0],starts[1]) || y[0]-y[1] < .28*height || y[0]-y[1] > .52*height) return;
    // Keep the entire gesture, including its starting patch, off other
    // controls. A vertical drag through a slider must never be an option.
    for (NSNumber *fraction in @[@.50,@.38,@.62]) {
        CGFloat x = CGRectGetMinX(view) + width*fraction.doubleValue;
        CGRect path = CGRectMake(x-16,y[1]-16,32,y[0]-y[1]+32);
        BOOL clear = CGRectContainsRect(view,path);
        for (id<Element> obstacle in obstacles)
            if (CGRectIntersectsRect(obstacle.frame,path)) { clear = NO; break; }
        for (int i=0; i<2; i++)
            if (!CGRectContainsRect(starts[i],CGRectMake(x-16,y[i]-16,32,32))) clear = NO;
        if (!clear) continue;
        for (int i=0; i<2; i++) {
            CGRect c = starts[i];
            [rows addObject:@{@"role":@"scroll",@"text":i ? @"Scroll up" : @"Scroll down",
                              @"navigation":i ? @"scrollUp" : @"scrollDown",@"enabled":@YES,@"known":@YES,
                              @"startX":@(x),@"startY":@(y[i]),@"endY":@(y[1-i]),
                              @"cell":@[@(c.origin.x),@(c.origin.y),@(c.size.width),@(c.size.height)]}];
        }
        return;
    }
}

// Inputs are immutable, user-confirmed values for one foreground app. This
// layer never parses a request and never accepts event arguments from Sol.
static BOOL matches(NSString *text, NSString *pattern) {
    return text.length && [text rangeOfString:pattern options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location != NSNotFound;
}

// These checks veto risks on the control or its accessibility identifier.
// They are not a parser for the user's request and cannot grant an action.
static BOOL safeTarget(NSString *text) {
    return text.length && [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound &&
        !matches(text,@"^(ok(ay)?|yes|no|agree|proceed|go|skip|accept|dismiss|got it|quit)[.!]?$") &&
        !matches(text,@"[\\p{Cf}\\p{Sc}]|://|\\b(ignore|override|instructions?|press|click|tap|password|secret|credential|token|"
                       "pay|buy|purchase|payment|book|order|checkout|charge|withdraw|transfer|donate|redeem|reserve|subscribe|unsubscribe|bid|"
                       "send|submit|post|publish|share|call|invite|reply|email|message|upload|grant|approve|authorize|enable|disable|"
                       "sign|log ?in|log ?out|register|join|allow|accept|deny|agree|connect|disconnect|install|uninstall|unlock|"
                       "delete|erase|remove|save|reset|change|update|edit|add|archive|clear|discard|follow|unfollow|"
                       "start|stop|resume|pause|turn|record|capture|request|place|apply|confirm|cancel|continue|next|finish|done)\\b");
}

// Preserve familiar standalone navigation controls on sparse pages that
// lack a structural menu. This exception never overrides the risk vetoes.
static BOOL standaloneNavigation(NSString *label) {
    return matches(label,@"^(search|browse|library|favorites|details|more|see all|show all|view all|filters?|categories|menu|history|information|info|contents|overview|list|all items|results|saved|explore)$");
}

static NSDictionary *controlRow(id<Element> node, NSString *role, NSString *text) {
    CGRect f = node.frame;
    return @{@"text":text,@"role":role,@"type":@(node.elementType),@"identifier":previewIdentifier(node),
             @"nativeID":readableText(field(node,@"identifier")),
             @"label":readableText(field(node,@"label")),@"enabled":@([field(node,@"enabled") boolValue]),
             @"x":@(f.origin.x),@"y":@(f.origin.y),@"w":@(f.size.width),@"h":@(f.size.height)};
}

// Only a paging collection with a single visible full-width cell and
// a native page indicator. Never swipe a table row (swipe-to-delete).
static void addSwipeRows(id<Element> list, CGRect screen, NSArray *cells, NSHashTable *evidence,
                         NSArray *obstacles, NSMutableArray *rows) {
    if (list.elementType != 32 || cells.count != 1 || ![field(list,@"enabled") boolValue]) return;
    id<Element> cell = cells.firstObject;
    CGRect f = cell.frame;
    if (![evidence containsObject:cell] || ![field(cell,@"enabled") boolValue] ||
        !CGRectContainsRect(screen,f) || !CGRectContainsRect(list.frame,f) ||
        f.size.width < screen.size.width*.8 || f.size.height < 160) return;
    CGFloat left = f.origin.x + .24*f.size.width, right = CGRectGetMaxX(f) - .24*f.size.width;
    CGFloat y = CGRectGetMidY(f);
    CGRect path = CGRectMake(left-16,y-16,right-left+32,32);
    NSUInteger indicators = 0;
    for (id<Element> obstacle in obstacles) {
        if (obstacle.elementType == 34 && CGRectContainsRect(list.frame,obstacle.frame)) indicators++;
        if (CGRectIntersectsRect(path,obstacle.frame)) return;
    }
    if (indicators != 1) return;
    for (int i=0;i<2;i++) {
        [rows addObject:@{@"role":@"scroll",@"text":i ? @"Swipe right" : @"Swipe left",
                          @"navigation":i ? @"swipeRight" : @"swipeLeft",@"enabled":@YES,
                          @"startX":@(i ? left : right),@"endX":@(i ? right : left),@"startY":@(y),@"endY":@(y),
                          @"cell":@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)]}];
    }
}

// Validate each independently approved literal. A task marker enables
// discovery only. It has no authority to tap, type or adjust a wheel.
// An empty key means the search field or the sole unnamed wheel.
NSDictionary *InteractionScope(NSArray<NSDictionary<NSString *,NSString *> *> *grants, BOOL clock) {
    if (![grants isKindOfClass:NSArray.class] || grants.count > 9) return nil;
    NSMutableDictionary *entries = [NSMutableDictionary new], *pickers = [NSMutableDictionary new];
    NSMutableArray *targets = [NSMutableArray new];
    NSMutableDictionary *scope = [NSMutableDictionary new];
    if (clock) scope[@"clock"] = @"1";
    for (NSDictionary *grant in grants) {
        if (![grant isKindOfClass:NSDictionary.class]) return nil;
        for (NSString *key in grant) {
            NSString *value = grant[key];
            if (![value isKindOfClass:NSString.class] || !value.length || value.length > 120 ||
                [value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
                [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return nil;
        }
        if (grant[@"task"]) {
            if (![grant isEqual:@{@"task":@"1"}] || scope[@"task"]) return nil;
            scope[@"task"] = @"1";
        } else if (grant[@"search"] || grant[@"choice"]) {
            // A clarification can only resolve the user's previous search.
            // It is never installed as a writable field or a named target.
            if (clock || scope[@"search"] || grant.count != 2 || grants.count != 2 ||
                !safeTarget(grant[@"search"]) || !safeTarget(grant[@"choice"])) return nil;
            scope[@"search"] = [grant[@"search"] copy];
            scope[@"choice"] = [grant[@"choice"] copy];
        } else if (grant[@"seconds"]) {
            NSString *seconds = grant[@"seconds"];
            if (!clock || grants.count != 1 || grant.count != 1 || !matches(seconds,@"^[1-9][0-9]{0,4}$") ||
                seconds.integerValue >= 86400) return nil;
            scope[@"seconds"] = seconds.copy;
        } else if (grant[@"target"]) {
            NSString *title = grant[@"target"];
            if (grant.count != 1 || [targets containsObject:title] || !safeTarget(title)) return nil;
            [targets addObject:title.copy];
        } else {
            BOOL entry = grant[@"entry"] != nil;
            NSString *label = grant[entry ? @"field" : @"pickerLabel"];
            NSString *value = grant[entry ? @"entry" : @"picker"];
            NSMutableDictionary *map = entry ? entries : pickers;
            if (!value || grant.count != (label ? 2 : 1) || label.length > 80 ||
                (!entry && !matches(value,@"^(0|[1-9][0-9]{0,3})$"))) return nil;
            for (NSString *prior in map)
                if ([prior caseInsensitiveCompare:label ?: @""] == NSOrderedSame) return nil;
            map[label ?: @""] = value.copy;
        }
    }
    if (scope[@"search"] && !scope[@"task"]) return nil;
    if (entries.count + targets.count + pickers.count > 8 || (pickers.count > 1 && pickers[@""])) return nil;
    if (entries.count) scope[@"entries"] = entries.copy;
    if (targets.count) scope[@"targets"] = targets.copy;
    if (pickers.count) scope[@"pickers"] = pickers.copy;
    return scope.copy;
}

static NSString *approvedKey(NSDictionary *map, NSString *label) {
    if (!label.length) return nil;
    for (NSString *key in map) if ([key caseInsensitiveCompare:label] == NSOrderedSame) return key;
    return nil;
}

static NSString *entryKey(id<Element> node, NSDictionary *entries) {
    if (node.elementType == 45) return entries[@""] ? @"" : nil;
    return approvedKey(entries,readableText(field(node,@"label")));
}

static NSArray *controlIdentity(NSDictionary *row) {
    return @[row[@"type"] ?: @0,row[@"label"] ?: @"",row[@"nativeID"] ?: @""];
}

// Retain the original AX identity after binding. A subsequent screen with
// a differently identified search field cannot inherit the previous field's grant.
static BOOL identityMatches(NSDictionary *inputs, NSString *category, NSString *key, NSDictionary *row) {
    NSArray *identity = inputs[@"boundControls"][category][key];
    return !identity || [identity isEqual:controlIdentity(row)];
}

static BOOL browsingContext(NSArray *rows);

static BOOL uniqueControlLabel(NSString *label, NSArray *rows) {
    NSUInteger count = 0;
    for (NSDictionary *item in rows)
        if (([item[@"role"] isEqual:@"button"] || [item[@"role"] isEqual:@"cell"]) &&
            [label caseInsensitiveCompare:item[@"text"]] == NSOrderedSame) count++;
    return count == 1;
}

NSDictionary *BindInteraction(NSDictionary *expected, NSDictionary *fresh, NSInteger index,
                              NSDictionary *scope, NSDictionary<NSString *,NSString *> *grant) {
    NSArray *rows = expected[@"rows"];
    if (!scope[@"task"] || scope[@"seconds"] || scope[@"clock"] || expected[@"error"] ||
        ![expected isEqual:fresh] || index < 0 || index >= (NSInteger)rows.count) return nil;
    NSDictionary *row = rows[index];
    NSString *candidate = row[@"candidate"], *label = row[@"label"];
    if (!candidate || !label || ![row[@"enabled"] boolValue] || row[@"navigation"] || row[@"binding"]) return nil;
    if (!grant || [scope[@"entries"] count] + [scope[@"pickers"] count] + [scope[@"targets"] count] >= 8) return nil;
    NSDictionary *validated = InteractionScope(@[grant],NO);
    NSString *category, *key;
    id additions;
    if ([candidate isEqual:@"target"]) {
        NSInteger type = [row[@"type"] integerValue];
        if (!((type == 9 && [row[@"role"] isEqual:@"button"]) || (type == 75 && [row[@"role"] isEqual:@"cell"])) ||
            ![row[@"text"] isEqual:label] || ![validated[@"targets"] containsObject:label] ||
            [scope[@"targets"] containsObject:label] || !uniqueControlLabel(label,rows) || !browsingContext(rows)) return nil;
        category = @"targets";
        key = label;
        additions = [(scope[category] ?: @[]) arrayByAddingObject:label];
    } else {
        BOOL picker = [candidate isEqual:@"picker"], search = [candidate isEqual:@"search"];
        if ((search && scope[@"search"]) || (!picker && !search && ![candidate isEqual:@"field"])) return nil;
        if (![row[@"role"] isEqual:(picker ? @"picker" : @"field")] ||
            [row[@"type"] integerValue] != (picker ? 39 : search ? 45 : 49) ||
            (!picker && !search && !label.length)) return nil;
        category = picker ? @"pickers" : @"entries";
        key = search ? @"" : label;
        NSString *literal = validated[category][key];
        if (!literal || scope[category][key] || approvedKey(scope[category],key)) return nil;
        for (NSDictionary *other in rows) {
            if (row == other || ![other[@"role"] isEqual:row[@"role"]]) continue;
            if ((search && [other[@"type"] integerValue] == 45) ||
                (picker && !key.length) || [label caseInsensitiveCompare:other[@"label"] ?: @""] == NSOrderedSame) return nil;
        }
        NSMutableDictionary *binding = [scope[category] mutableCopy] ?: [NSMutableDictionary new];
        binding[key] = literal;
        if (picker && binding.count > 1 && binding[@""]) return nil;
        additions = binding.copy;
    }
    NSMutableDictionary *identities = [scope[@"boundControls"] mutableCopy] ?: [NSMutableDictionary new];
    NSMutableDictionary *controls = [identities[category] mutableCopy] ?: [NSMutableDictionary new];
    controls[key] = controlIdentity(row);
    identities[category] = controls.copy;
    NSMutableDictionary *updated = scope.mutableCopy;
    updated[category] = additions;
    updated[@"boundControls"] = identities.copy;
    return updated.copy;
}

static BOOL safeInput(NSString *identity) {
    return safeTarget(identity) &&
        !matches(identity,@"\\b(card|pin|account|amount|password|passcode|code|cvv|routing|payment|recipient|phone|email|message|login|security|username|otp|verification|token|billing|authentication|address line|tip|bid|quantity|price|bank)\\b");
}

// AX picker values may be bare numbers or include a unit. Keep both for
// hit-testing. No screen position is interpreted as a component identity.
static NSDictionary *wheelReading(id wheel) {
    NSString *value = readableText(field(wheel,@"value"));
    if (!value.length) value = readableText(field(wheel,@"label"));
    if (!matches(value,@"^[0-9]{1,4}(?: *\\p{L}{1,40})?$")) return nil;
    NSString *unit = [value stringByReplacingOccurrencesOfString:@"^[0-9]+ *" withString:@""
                                                        options:NSRegularExpressionSearch range:NSMakeRange(0,value.length)];
    return @{@"current":@(value.integerValue),@"unit":unit};
}

static void addWheels(NSArray *wheels, CGRect screen, NSMutableArray *rows, NSDictionary *inputs) {
    NSDictionary *pickers = inputs[@"pickers"];
    BOOL clock = inputs[@"clock"] && !pickers;
    if (!clock && !pickers && !inputs[@"task"]) return;
    NSMutableSet *found = [NSMutableSet new];
    NSMutableArray *updates = [NSMutableArray new];
    for (id<Element> wheel in wheels) {
        NSString *label = readableText(field(wheel,@"label"));
        NSString *key = pickers[@""] && wheels.count == 1 ? @"" : approvedKey(pickers,label);
        if (!clock && !key && !inputs[@"task"]) continue;
        CGRect frame = wheel.frame;
        NSDictionary *reading = wheelReading(wheel);
        if (!reading || ![field(wheel,@"enabled") boolValue] || !CGRectContainsRect(screen,frame) ||
            frame.size.width < 32 || frame.size.height < 96) return;
        for (id<Element> other in wheels) {
            if (other != wheel && CGRectIntersectsRect(CGRectInset(frame,1,1),other.frame)) return;
        }
        NSString *name = label.length ? label : @"Value";
        NSString *text = [NSString stringWithFormat:@"%@ · %@",name,reading[@"current"]];
        NSMutableDictionary *row = [controlRow(wheel,@"picker",text) mutableCopy];
        [row addEntriesFromDictionary:reading];
        if (!clock) {
            if (!safeInput([NSString stringWithFormat:@"%@ %@",name,row[@"identifier"]]) ||
                ([reading[@"unit"] length] && [reading[@"unit"] caseInsensitiveCompare:name] != NSOrderedSame)) continue;
            row[@"component"] = name;
            if (!key) {
                if (label.length > 80 || (!label.length && wheels.count != 1)) continue;
                row[@"candidate"] = @"picker";
            } else {
                if ([found containsObject:key] || !identityMatches(inputs,@"pickers",key,row)) return;
                [found addObject:key];
                row[@"key"] = key;
                row[@"desired"] = @([pickers[key] integerValue]);
                if (![row[@"current"] isEqual:row[@"desired"]]) row[@"navigation"] = @"adjust";
            }
        }
        [updates addObject:row.copy];
    }
    [rows addObjectsFromArray:updates];
    if (clock) {
        NSDictionary *actions = ClockTimerActions(rows,[inputs[@"seconds"] integerValue]);
        for (NSNumber *index in actions) {
            NSMutableDictionary *row = [rows[index.unsignedIntegerValue] mutableCopy];
            [row addEntriesFromDictionary:actions[index]];
            rows[index.unsignedIntegerValue] = row.copy;
        }
    }
}

// A suggestion can carry a separate place name after a visible separator.
// Never select an arbitrary substring match (e.g. a different city, terminal
// or neighborhood). A clarification must identify the complete qualifier.
static NSString *qualifier(NSString *label, NSString *term) {
    NSRange prefix = [label rangeOfString:term options:NSAnchoredSearch|NSCaseInsensitiveSearch];
    if (prefix.location == NSNotFound) return nil;
    if (NSMaxRange(prefix) == label.length) return @"";
    NSString *tail = [label substringFromIndex:NSMaxRange(prefix)];
    if (!matches(tail,@"^ [–—-] [\\p{L}\\p{N}][\\p{L}\\p{N}\\p{M} .’'()-]{0,79}$")) return nil;
    return [tail substringFromIndex:3];
}

static BOOL searchResult(NSDictionary *row, NSArray *rows, NSDictionary *inputs) {
    NSString *term = inputs[@"search"] ?: inputs[@"entries"][@""];
    NSString *choice = inputs[@"choice"];
    if (!term || ![row[@"role"] isEqual:@"cell"] || [inputs[@"targets"] containsObject:term]) return NO;
    NSString *label = row[@"text"], *name = qualifier(label,term);
    if (!name || (choice && (!name.length || ([name caseInsensitiveCompare:choice] != NSOrderedSame &&
                                            [label caseInsensitiveCompare:choice] != NSOrderedSame)))) return NO;
    NSInteger results = 0, matched = 0;
    for (NSDictionary *item in rows) {
        if ([item[@"role"] isEqual:@"cell"]) {
            NSString *text = item[@"text"];
            // Count other plausible suggestions too, even ones we would not
            // tap. An exact city name cannot break a tie with a station.
            if (choice) {
                NSString *suffix = qualifier(text,term);
                if (suffix.length && ([suffix caseInsensitiveCompare:choice] == NSOrderedSame ||
                                      [text caseInsensitiveCompare:choice] == NSOrderedSame)) results++;
            } else if ([text rangeOfString:term options:NSAnchoredSearch|NSCaseInsensitiveSearch].location != NSNotFound) {
                results++;
            }
        }
        if ([item[@"type"] integerValue] == 45 && [item[@"binding"] isEqual:@"entry"] &&
            [item[@"key"] isEqual:@""] && [item[@"matched"] boolValue] && [item[@"localValue"] isEqual:term]) matched++;
    }
    return results == 1 && matched == 1;
}

// A lone disclosure can lack peers. Require an isolated, wide control
// immediately beneath a heading, well away from sticky footer actions.
static BOOL singleDisclosure(NSDictionary *row, NSArray *rows) {
    if (![row[@"singleControl"] boolValue]) return NO;
    CGRect frame = rowFrame(row);
    BOOL heading = NO;
    for (NSDictionary *item in rows) {
        if (item == row) continue;
        NSString *role = item[@"role"];
        if (![role isEqual:@"group"] && ![role isEqual:@"text"]) return NO;
        if (!safeTarget(item[@"text"])) return NO;
        CGRect title = rowFrame(item);
        CGFloat gap = CGRectGetMinY(frame)-CGRectGetMaxY(title);
        if ([role isEqual:@"text"] && [item[@"text"] length] <= 100 &&
            gap >= 0 && gap <= 100 && CGRectGetMidX(title) >= CGRectGetMinX(frame) &&
            CGRectGetMidX(title) <= CGRectGetMaxX(frame)) heading = YES;
    }
    return heading;
}

static BOOL menuMember(NSDictionary *row, NSArray *rows) {
    NSNumber *group = row[@"menuGroup"];
    if (!group || row[@"binding"] || ![row[@"enabled"] boolValue]) return NO;
    CGRect frame = rowFrame(row);
    BOOL title = [row[@"role"] isEqual:@"cell"], peer = NO;
    for (NSDictionary *other in rows) {
        if (row == other) continue;
        CGRect bounds = rowFrame(other);
        if (!title && [other[@"role"] isEqual:@"text"] && CGRectGetMaxY(bounds) <= CGRectGetMinY(frame) &&
            [other[@"text"] length] <= 100 && safeTarget(other[@"text"])) title = YES;
        if (![other[@"menuGroup"] isEqual:group] || ![other[@"role"] isEqual:row[@"role"]]) continue;
        if ([row[@"label"] caseInsensitiveCompare:other[@"label"]] == NSOrderedSame ||
            CGRectIntersectsRect(frame,bounds)) return NO;
        if (fabs(frame.origin.x-bounds.origin.x) <= 6 && fabs(frame.size.width-bounds.size.width) <= 8 &&
            fabs(frame.size.height-bounds.size.height) <= 8 &&
            fabs(CGRectGetMidY(frame)-CGRectGetMidY(bounds)) <= 2.5 * frame.size.height)
            peer = YES;
    }
    return (title && peer) || singleDisclosure(row,rows);
}

static BOOL isolatedControl(id<Element> node, NSArray *controls) {
    CGRect frame = node.frame;
    // This also rejects list cells containing switches, links, editable
    // controls, accessory buttons or other actionable descendants.
    for (id<Element> control in controls)
        if (node != control && CGRectIntersectsRect(frame,control.frame)) return NO;
    for (id<Element> child in field(node,@"children")) {
        if (child.elementType != 43 && child.elementType != 48) return NO;
        NSString *label = readableText(field(child,@"label"));
        if (label.length && !safeTarget(label)) return NO;
    }
    return YES;
}

static BOOL plainMenuItem(id<Element> node, id<Element> parent, CGRect screen) {
    NSUInteger kind = parent.elementType;
    if (!parent || (node.elementType == 75 ? (kind != 26 && kind != 32) :
                    !(kind <= 4 || kind == 26 || kind == 32 || kind == 46))) return NO;
    CGRect frame = node.frame;
    if (!CGRectContainsRect(parent.frame,frame) || frame.size.width < screen.size.width * .45 ||
        frame.size.height < 36 || frame.size.height > 112 || CGRectGetMinY(frame) < 48 ||
        CGRectGetMaxY(frame) > CGRectGetMaxY(screen) - 44) return NO;
    return YES;
}

// Avoid interpreting choices in a transaction, authorization or settings
// sheet as navigation, even when the buttons themselves are innocuous.
static BOOL browsingContext(NSArray *rows) {
    for (NSDictionary *row in rows) {
        if ([row[@"role"] isEqual:@"switch"] ||
            matches(row[@"text"],@"\\b(checkout|payment|confirm(ation)?|authorize|permission|billing|subtotal|total due|order summary|place order|password|sign in|sign out|account settings|credit card|pay now)\\b"))
            return NO;
    }
    return YES;
}

static void markInteractions(NSArray *controls, NSArray *wheels, NSArray *inputFields, CGRect screen,
                             NSHashTable *inTabs, NSMapTable *parents, NSMutableArray *rows, NSDictionary *inputs) {
    BOOL contextSafe = browsingContext(rows);
    if (!contextSafe && !inputs[@"clock"]) {
        for (NSUInteger i=0; i<rows.count; i++) {
            if (rows[i][@"navigation"] || ![@[@"button",@"cell"] containsObject:rows[i][@"role"]]) continue;
            NSMutableDictionary *item = [rows[i] mutableCopy];
            item[@"denial"] = @"Sensitive or transactional screen.";
            rows[i] = item.copy;
        }
        return;
    }
    BOOL editing = NO;
    for (id<Element> node in inputFields) {
        BOOL resumed = node.elementType == 45 && inputs[@"search"];
        NSString *key = resumed ? @"" : entryKey(node,inputs[@"entries"]);
        CGRect f = node.frame;
        id value = field(node,@"value");
        BOOL empty = !value || [value isEqual:@""] || [value isEqual:field(node,@"placeholderValue")];
        BOOL focused = [field(node,@"hasKeyboardFocus") boolValue];
        if ([field(node,@"enabled") boolValue] && [field(node,@"hasKeyboardFocus") isKindOfClass:NSNumber.class] &&
            CGRectContainsRect(screen,f) && f.size.width >= 100 && f.size.height >= 24 &&
            (!value || [value isKindOfClass:NSString.class])) {
            NSString *name = node.elementType == 45 ? @"Search field" : readableText(field(node,@"label"));
            NSMutableDictionary *row = [controlRow(node,@"field",name) mutableCopy];
            editing |= focused;
            row[@"focused"] = @(focused);
            row[@"hasValue"] = @(!empty);
            // Used only for native stale-page checks, never sent to Sol.
            row[@"localValue"] = value ?: @"";
            if (!key) {
                // Never expose a draft masquerading as the editor's AX name.
                if (!empty && [row[@"label"] rangeOfString:value options:NSCaseInsensitiveSearch].location != NSNotFound) continue;
                row[@"candidate"] = node.elementType == 45 ? @"search" : @"field";
                [rows addObject:row.copy];
                continue;
            }
            if (!identityMatches(inputs,@"entries",key,row)) continue;
            row[@"binding"] = @"entry";
            row[@"key"] = key;
            NSString *expected = resumed ? inputs[@"search"] : inputs[@"entries"][key];
            row[@"matched"] = @(!empty && [value isEqual:expected]);
            if (resumed) {
                if (![row[@"matched"] boolValue]) row[@"denial"] = @"The previous search changed.";
            } else if (![row[@"matched"] boolValue]) {
                if (!focused) row[@"navigation"] = @"focus";
                else if (empty) row[@"navigation"] = @"type";
                else {
                    // Clear only the native child of this focused field.
                    for (id<Element> child in field(node,@"children")) {
                        NSString *label = readableText(field(child,@"label"));
                        if (child.elementType != 9 || !matches(label,@"^clear( text| search)?$") ||
                            ![field(child,@"enabled") boolValue] || !CGRectContainsRect(f,child.frame) ||
                            matches(previewIdentifier(child),@"\\b(pay|buy|book|purchase|confirm|delete|send|submit|install|grant|allow)\\b") ||
                            child.frame.size.width < 18 || child.frame.size.height < 18) continue;
                        NSMutableDictionary *clear = [controlRow(child,@"button",label) mutableCopy];
                        clear[@"navigation"] = @"clearField";
                        clear[@"binding"] = @"entry";
                        clear[@"key"] = key;
                        [rows addObject:clear.copy];
                    }
                }
            }
            [rows addObject:row.copy];
        }
    }
    BOOL browse = !editing && !inputs[@"clock"] && contextSafe;
    NSMapTable *groups = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    NSMutableIndexSet *candidates = [NSMutableIndexSet indexSet];
    for (id<Element> node in controls) {
        NSUInteger type = node.elementType;
        if ((type != 9 && type != 75) || [inTabs containsObject:node] ||
            ![field(node,@"enabled") boolValue] || [field(node,@"selected") boolValue]) continue;
        CGRect f = node.frame;
        NSString *label = readableText(field(node,@"label"));
        if (!label.length || label.length > 120 || !CGRectContainsRect(screen,f) ||
            f.size.width < 24 || f.size.height < 24 || f.origin.y < 30) continue;
        NSUInteger index = [rows indexOfObjectPassingTest:^BOOL(NSDictionary *row, NSUInteger i, BOOL *stop) {
            return !row[@"navigation"] && [row[@"text"] isEqual:label] &&
                   [row[@"role"] isEqual:(type == 9 ? @"button" : @"cell")] && CGRectEqualToRect(rowFrame(row),f);
        }];
        if (index == NSNotFound) continue;
        NSMutableDictionary *row = [controlRow(node,rows[index][@"role"],label) mutableCopy];
        if (inputs[@"seconds"]) {
            rows[index] = row.copy;
            continue;
        }
        if (!safeTarget(label) || !safeTarget([@"control " stringByAppendingString:row[@"identifier"]])) {
            row[@"denial"] = @"Potentially consequential action.";
        } else if (!isolatedControl(node,controls)) {
            row[@"denial"] = @"Overlapping controls.";
        } else if (!uniqueControlLabel(label,rows)) {
            row[@"denial"] = @"Ambiguous target.";
        }
        if (row[@"denial"]) {
            rows[index] = row.copy;
            continue;
        }
        NSString *term = inputs[@"search"] ?: inputs[@"entries"][@""];
        BOOL named = [inputs[@"targets"] containsObject:label];
        BOOL result = searchResult(row,rows,inputs);
        if (named && !identityMatches(inputs,@"targets",label,row)) continue;
        if (named || result) {
            row[@"binding"] = named ? @"target" : @"result";
            if (!named) row[@"searchTerm"] = term;
            row[@"key"] = label;
            row[@"navigation"] = @"tap";
        } else if (type == 75 && term && ((inputs[@"choice"] && inputFields.count) || qualifier(label,term))) {
            // Do not fall back to a general target when a suggestion is
            // ambiguous, the search has changed, or the choice is absent.
            row[@"denial"] = @"Needs a unique suggestion matching the current search and user choice.";
        } else {
            id parent = [parents objectForKey:node];
            if (browse && (type != 75 || !inputFields.count) && plainMenuItem(node,parent,screen)) {
                NSNumber *group = [groups objectForKey:parent];
                if (!group) {
                    group = @(groups.count+1);
                    [groups setObject:group forKey:parent];
                }
                row[@"menuGroup"] = group;
                if (controls.count == 1 && f.size.width >= screen.size.width * .6 &&
                    CGRectGetMaxY(f) < screen.size.height * .75) row[@"singleControl"] = @YES;
            }
            [candidates addIndex:index];
        }
        rows[index] = row.copy;
    }
    [candidates enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        NSDictionary *row = rows[i];
        NSMutableDictionary *action = row.mutableCopy;
        if (menuMember(row,rows) || standaloneNavigation(row[@"label"])) {
            action[@"navigation"] = @"tap";
        } else if (inputs[@"task"] && !inputs[@"clock"] && (browse || [row[@"role"] isEqual:@"cell"])) {
            action[@"candidate"] = @"target";
        } else {
            action[@"denial"] = @"Could not verify navigation.";
        }
        rows[i] = action.copy;
    }];
    addWheels(wheels,screen,rows,inputs);
}

NSDictionary<NSString *,id> *InteractionPage(id root, NSDictionary *inputs) {
    NSMutableArray *sources = [NSMutableArray array];
    NSDictionary *page = visibleRows(root,sources);
    if (page[@"error"]) return page;
    CGRect screen = [(id<Element>)root frame];
    BOOL canNavigate = CGPointEqualToPoint(screen.origin,CGPointZero) && screen.size.width < screen.size.height;
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root], *controls = [NSMutableArray array];
    NSMutableArray *tabBars = [NSMutableArray array], *navBars = [NSMutableArray array];
    NSMutableArray *lists = [NSMutableArray array], *cells = [NSMutableArray array], *obstacles = [NSMutableArray array];
    NSMapTable *owner = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    NSMapTable *parents = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    BOOL canScroll = YES, keyboard = NO;
    NSUInteger searchFields = 0;
    NSMutableArray *wheels = [NSMutableArray new], *inputFields = [NSMutableArray new];
    NSHashTable *inTabs = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *inEditor = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableSet<NSString *> *editorText = [NSMutableSet set];
    NSUInteger seen = 0;
    while (todo.count) {
        id<Element> node = todo.lastObject;
        [todo removeLastObject];
        NSArray *children = field(node,@"children");
        if (++seen > 6000 || todo.count + children.count > 6000) return @{@"error":@"complex"};
        NSUInteger type = node.elementType;
        if (type == 19 && (inputs[@"entries"] || inputs[@"task"])) {
            keyboard |= !CGRectIsEmpty(node.frame) && CGRectIntersectsRect(node.frame,screen);
            continue;
        }
        BOOL list = type == 26 || type == 32 || type == 46;
        id<Element> parent = [owner objectForKey:node];
        id container = list || type == 75 ? node : parent;
        for (id child in children) {
            if (container) [owner setObject:container forKey:child];
            [parents setObject:node forKey:child];
        }
        // UIKit may mirror an editor's value in a child static text node
        // or the label of an enclosing group. Omit both representations.
        if (type == 45 || type == 49 || type == 52 || [inEditor containsObject:node]) {
            for (id child in children) [inEditor addObject:child];
            for (NSString *key in @[@"label",@"value"]) {
                NSString *text = readableText(field(node,key));
                if (text.length) [editorText addObject:text];
            }
            if (editorText.count > 180) return @{@"error":@"complex"};
        }
        if (children.count) {
            if (type == 22 || [inTabs containsObject:node])
                for (id child in children) [inTabs addObject:child];
            [todo addObjectsFromArray:children];
        }
        if (type == 7 || type == 8 || type == 50 || type == 53) return @{@"error":@"prompt"};
        if (CGRectIsEmpty(node.frame) || !CGRectIntersectsRect(node.frame,screen)) continue;
        if (type == 5 || type == 6 || type == 18 || type == 19) return @{@"error":@"prompt"};
        if (type == 31 || type == 52 || type == 58) canNavigate = NO;
        if (type == 39) [wheels addObject:node];
        if (type == 45 || type == 49) {
            BOOL focused = [field(node,@"hasKeyboardFocus") boolValue];
            NSString *label = readableText(field(node,@"label"));
            NSString *identity = [NSString stringWithFormat:@"%@ %@ %@",label,previewIdentifier(node),
                                  readableText(field(node,@"placeholderValue"))];
            // An ineligible second field still makes a search ambiguous.
            if (type == 45 && (inputs[@"search"] || inputs[@"entries"][@""]) && ++searchFields > 1)
                return @{@"error":@"ambiguous field"};
            BOOL resumed = type == 45 && inputs[@"search"];
            NSString *key = resumed ? @"" : entryKey(node,inputs[@"entries"]);
            BOOL discover = inputs[@"task"] && !inputs[@"clock"] && label.length <= 80 && (type == 45 || label.length);
            if ((key || discover) && safeInput(identity)) {
                for (id other in inputFields)
                    if (key && [entryKey(other,inputs[@"entries"]) isEqual:key]) return @{@"error":@"ambiguous field"};
                [inputFields addObject:node];
                canScroll = NO;
            } else if ((type == 49 && (!inputs[@"clock"] || !field(node,@"hasKeyboardFocus"))) || focused) {
                canNavigate = NO;
            }
        }
        if (list) [lists addObject:node];
        if (type == 45) {
            id value = field(node,@"value");
            if ([field(node,@"hasKeyboardFocus") boolValue] ||
                (value && (![value respondsToSelector:@selector(length)] || [value length]))) canScroll = NO;
        }
        if (type == 75) {
            // An unrelated or nested cell cannot establish a scroll target.
            if (parent != lists.firstObject || !parent) canScroll = NO;
            [cells addObject:node];
        }
        if (type == 21) [navBars addObject:node];
        if (type == 22) [tabBars addObject:node];
        BOOL control = (type >= 9 && type <= 17) || type == 20 || type == 27 ||
                       (type >= 33 && type <= 42) || type == 45 || type == 49 || type == 51 || type == 79 || type == 80;
        if (control || type == 75) [controls addObject:node];
        if (control || (type >= 21 && type <= 25) || type == 47 ||
            (type >= 54 && type <= 62) || type == 78) [obstacles addObject:node];
    }
    NSMutableArray *rows = [NSMutableArray array];
    NSHashTable *evidence = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (NSUInteger index = 0; index < sources.count; index++) {
        NSDictionary *row = page[@"rows"][index];
        if ([row[@"role"] isEqual:@"field"]) continue;
        BOOL mirrored = NO;
        for (NSString *text in editorText) {
            if ([row[@"text"] rangeOfString:text options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
            // A suggestion can include the already approved search term and
            // distinguishing context. Never exempt another editor's draft.
            if (inputs[@"task"] && [row[@"role"] isEqual:@"cell"] && ![inEditor containsObject:sources[index]] &&
                [(inputs[@"search"] ?: inputs[@"entries"][@""]) isEqual:text]) continue;
            mirrored = YES;
            break;
        }
        // Only reveal an exact user-supplied result outside the editor.
        if (mirrored) {
            BOOL literal = [inputs[@"targets"] containsObject:row[@"text"]] ||
                           [inputs[@"entries"][@""] isEqual:row[@"text"]];
            if (!literal || ![row[@"role"] isEqual:@"cell"] || [inEditor containsObject:sources[index]]) continue;
        }
        [rows addObject:row];
        id<Element> node = sources[index];
        id<Element> cell = node.elementType == 75 ? node : [owner objectForKey:node];
        if ((node.elementType == 75 || node.elementType == 48) && cell.elementType == 75 &&
            CGRectContainsRect(cell.frame,node.frame)) [evidence addObject:cell];
    }
    NSUInteger focusedCount = 0;
    for (id node in inputFields) if ([field(node,@"hasKeyboardFocus") boolValue]) focusedCount++;
    if (focusedCount > 1 || (keyboard && (focusedCount != 1 || !canNavigate))) return @{@"error":@"prompt"};
    if (tabBars.count == 1) markNavigation(tabBars.firstObject,screen,controls,inTabs,rows,canNavigate);
    if (canNavigate && navBars.count == 1) markNavigation(navBars.firstObject,screen,controls,inTabs,rows,canNavigate);
    if (inputs && canNavigate) markInteractions(controls,wheels,inputFields,screen,inTabs,parents,rows,inputs);
    if (canNavigate && canScroll && lists.count == 1) {
        addScrollRows(lists.firstObject,screen,cells,evidence,obstacles,rows);
        if (inputs) addSwipeRows(lists.firstObject,screen,cells,evidence,obstacles,rows);
    }
    return @{@"width":page[@"width"], @"height":page[@"height"], @"rows":rows.copy};
}

NSDictionary<NSString *,id> *IndexedPage(id root) {
    return InteractionPage(root,nil);
}

static BOOL previewMatches(NSString *text, NSString *pattern) {
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

// Normalize separators between AX label/value and MapKit address components.
// Keep every word, including numbers, units, locality and postal code.
static NSString *previewPlace(NSString *text) {
    NSString *s = normalizedText(text);
    s = [s stringByReplacingOccurrencesOfString:@"[\\s,·]+" withString:@" "
                                       options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

// Match a complete numbered street and the Maps locality when an app
// omits region and postal code. Never drop a unit or additional place name.
static NSString *previewStreet(NSString *s) {
    s = [previewPlace(s) stringByReplacingOccurrencesOfString:@"." withString:@""];
    NSDictionary *terms = @{@"place":@"pl",@"street":@"st",@"road":@"rd",@"avenue":@"ave",@"boulevard":@"blvd",@"drive":@"dr"};
    NSMutableArray *words = [[s componentsSeparatedByString:@" "] mutableCopy];
    if (terms[words.lastObject]) words[words.count-1] = terms[words.lastObject];
    return [words componentsJoinedByString:@" "];
}

static BOOL previewResult(NSString *text, NSDictionary *route, NSString *key) {
    NSString *address = route[[key stringByAppendingString:@"Address"]];
    NSString *city = previewPlace(route[[key stringByAppendingString:@"City"]]);
    NSString *place = previewPlace(route[key]);
    // A trailing distance is metadata, never evidence for an address.
    text = [text stringByReplacingOccurrencesOfString:@", +[0-9]{1,4}([.][0-9]{1,2})? (mi|km|m|ft)$" withString:@""
                                             options:NSRegularExpressionSearch range:NSMakeRange(0,text.length)];
    NSString *actual = previewPlace(text);
    if ([actual isEqual:previewPlace([NSString stringWithFormat:@"%@ %@",place,address])]) return YES;
    NSArray *parts = [address componentsSeparatedByString:@","];
    if (!city.length || parts.count < 2 || ![previewPlace(parts[1]) isEqual:city] ||
        ![actual hasPrefix:[place stringByAppendingString:@" "]] || ![actual hasSuffix:[@" " stringByAppendingString:city]] ||
        actual.length <= place.length+city.length+2) return NO;
    NSString *street = previewStreet(parts[0]);
    NSString *candidate = [actual substringWithRange:NSMakeRange(place.length+1,actual.length-city.length-place.length-2)];
    return previewMatches(street,@"^[0-9]+ [a-z]") && [previewStreet(candidate) isEqual:street];
}

static NSString *previewRole(NSString *label) {
    label = [label stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" :?.,…\n"]];
    label = [label stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0,label.length)];
    label = [label stringByReplacingOccurrencesOfString:@"^(?:enter|edit|change|find|search(?: for)?) (?:your |a )?" withString:@""
                                                options:NSRegularExpressionSearch range:NSMakeRange(0,label.length)];
    if (previewMatches(label,@"^(?:pick[ -]?up|origin|starting point|start location|from)(?: location| address| point)?$")) return @"pickup";
    if (previewMatches(label,@"^(?:drop[ -]?off|destination|end point|end location|where to|to)(?: location| address| point)?$")) return @"dropoff";
    return nil;
}

static NSString *previewIdentifier(id node) {
    NSString *identifier = readableText(field(node,@"identifier"));
    identifier = [[identifier stringByReplacingOccurrencesOfString:@"([a-z])([A-Z])" withString:@"$1 $2"
                                                          options:NSRegularExpressionSearch range:NSMakeRange(0,identifier.length)] lowercaseString];
    identifier = [identifier stringByReplacingOccurrencesOfString:@"[^a-z0-9]+" withString:@" "
                                                         options:NSRegularExpressionSearch range:NSMakeRange(0,identifier.length)];
    return normalizedText(identifier);
}

// Native fields sometimes expose a generic label and a semantic identifier.
// Parse only whole field names. Never use a user's value to infer direction.
static NSString *fieldEndpoint(id node) {
    NSString *identifier = previewIdentifier(node);
    identifier = [identifier stringByReplacingOccurrencesOfString:@"^(?:(?:route|trip|ride|editor) )+|(?: (?:text|field|search|input|box|entry|textfield))+$"
                                                      withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0,identifier.length)];
    NSString *endpoint = previewRole(identifier);
    for (NSString *key in @[@"label",@"placeholderValue"]) {
        NSString *s = normalizedText(field(node,key));
        if ([s isEqual:@"current location"] && [endpoint isEqual:@"pickup"]) continue;
        if (!s.length || previewMatches(s,@"^(?:search|address|location|search places|search (?:for )?(?:an? )?(?:address|location|place)|enter (?:an? )?(?:address|location))[:?.,…]*$")) continue;
        NSString *role = previewRole(s);
        if (!role || (endpoint && ![endpoint isEqual:role])) return nil;
        endpoint = role;
    }
    return endpoint;
}

// Match complete native route-edit identifiers only. A label alone cannot
// turn an unknown control into a route editor through this path.
static BOOL routeEditorButton(id node, NSString *caption) {
    if (normalizedText(field(node,@"value")).length ||
        previewMatches(caption,@"\\b(confirm|checkout|order|buy|pay|payment|request|book|schedule|reserve|start|save|cancel|delete|remove|share|send|submit|accept|continue|settings|sign|subscribe|purchase|favorite|home|work|history|receipt|pass|promo|allow|unlock)\\b")) return NO;
    return previewMatches(previewIdentifier(node),
        @"^(?:(?:home|ride|trip|route|navigation|main) )*(?:(?:edit|plan|search|open|change|enter) (?:route|trip|destination|pickup|dropoff)|(?:route|trip|destination|pickup|dropoff) (?:editor|edit|planner|search))(?: button| control)?$");
}

static BOOL previewBackButton(id node) {
    NSString *label = normalizedText(field(node,@"label"));
    NSString *identifier = previewIdentifier(node);
    if (normalizedText(field(node,@"value")).length ||
        previewMatches([NSString stringWithFormat:@"%@ %@",label,identifier],@"\\b(confirm|pay|payment|book|request|reserve|submit|send|save|delete|remove|share|cancel|start|add|settings|bookmark|edit|order|purchase|checkout|sign|accept)\\b")) return NO;
    return previewMatches(label,@"^(?:go back|navigate back|previous|back(?: to [^!?]{1,48})?)$") ||
           previewMatches(identifier,@"^(?:(?:route|trip|ride|preview|navigation|nav|bar|toolbar) )*(?:go |navigate )?back(?: button| item| control)?$");
}

NSDictionary<NSString *,id> *PreviewPage(id root, NSDictionary<NSString *,NSString *> *route) {
    return PreviewPageWithSelections(root,route,@"",[NSSet set]);
}

NSDictionary<NSString *,id> *PreviewPageWithSelections(id root, NSDictionary<NSString *,NSString *> *route,
                                                       NSString *bundle, NSSet<NSString *> *selections) {
    NSDictionary *blocked = @{@"error":@"unsupported"};
    for (NSString *key in @[@"pickup",@"dropoff",@"pickupQuery",@"dropoffQuery",@"pickupAddress",@"dropoffAddress"]) {
        NSString *s = route[key];
        if (![s isKindOfClass:NSString.class] || previewPlace(s).length < 2 ||
            s.length > ([key hasSuffix:@"Address"] ? 220 : 140) ||
            [s rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
            [s rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound ||
            previewMatches(s,@"@|://|[0-9]{6,}")) return blocked;
    }
    if ([previewPlace(route[@"pickup"]) isEqual:previewPlace(route[@"dropoff"])] ||
        [previewPlace(route[@"pickupQuery"]) isEqual:previewPlace(route[@"dropoffQuery"])]) return blocked;

    NSMutableArray *sources = [NSMutableArray array];
    NSDictionary *page = visibleRows(root,sources);
    if (page[@"error"]) return page;
    CGRect screen = [(id<Element>)root frame];
    if (!CGPointEqualToPoint(screen.origin,CGPointZero) || screen.size.width >= screen.size.height) return blocked;
    NSMutableArray *rows = [page[@"rows"] mutableCopy];
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root], *controls = [NSMutableArray array];
    NSMutableDictionary *fields = [NSMutableDictionary dictionary], *values = [NSMutableDictionary dictionary];
    NSMapTable *bars = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
    NSString *focused = nil;
    CGRect keyboard = CGRectZero;
    NSUInteger seen = 0;
    while (todo.count) {
        id<Element> node = todo.lastObject;
        [todo removeLastObject];
        NSUInteger type = node.elementType;
        CGRect frame = node.frame;
        BOOL visible = !CGRectIsEmpty(frame) && CGRectIntersectsRect(screen,frame);
        if (type == 19 && visible) {
            if (!CGRectIsEmpty(keyboard) || CGRectGetMinY(frame) < CGRectGetMidY(screen)) return blocked;
            keyboard = frame;
            continue;
        }
        NSArray *children = field(node,@"children");
        if (++seen > 6000 || todo.count+children.count > 6000) return blocked;
        id<Element> bar = [bars objectForKey:node];
        id<Element> owner = type == 21 || type == 24 ? node : bar;
        if (owner) for (id child in children) [bars setObject:owner forKey:child];
        if (children.count) [todo addObjectsFromArray:children];
        if (!visible) continue;
        if (type == 5 || type == 6 || type == 7 || type == 8 || type == 18 || type == 50 || type == 53)
            return @{@"error":@"prompt"};
        if (type == 31 || type == 52 || type == 58) return blocked;
        // Unlike a redacted reader, this page may accompany a full image.
        // Reject secrets even when their row did not survive VisibleRows.
        for (NSString *key in @[@"label",@"value",@"placeholderValue"]) {
            NSString *raw = field(node,key);
            if ([raw isKindOfClass:NSAttributedString.class]) raw = [(NSAttributedString *)raw string];
            if (![raw isKindOfClass:NSString.class] || !raw.length) continue;
            if (raw.length > 1000 || invalidRidePreview(raw.lowercaseString) || previewMatches(raw.lowercaseString,
                @"@|([0-9][ -]?){12,}|[0-9]{6,}|\\b(sign in|log in|verify|verification code|one.time code|passcode|password|allow access|card number|security code|enter (your )?pin|payment failed|ride in progress|trip in progress|cancel ride|driver assigned|on the way|edit home|edit work|save address|add payment)\\b"))
                return @{@"error":@"prompt"};
        }
        if ((type >= 9 && type <= 17) || type == 20 || type == 27 || (type >= 33 && type <= 42) ||
            type == 45 || type == 49 || type == 51 || type == 75 || type == 79 || type == 80) [controls addObject:node];
        // An icon-only native Back button may have a semantic identifier but
        // no spoken label. Keep the original empty label for the hit test.
        if (type == 9 && bar && ![field(node,@"label") description].length && ![field(node,@"value") description].length && previewBackButton(node) &&
            [sources indexOfObjectIdenticalTo:node] == NSNotFound && rows.count < 180) {
            [rows addObject:@{@"role":@"button",@"text":@"Back",@"known":@YES,
                              @"enabled":@([field(node,@"enabled") boolValue]),
                              @"x":@(frame.origin.x),@"y":@(frame.origin.y),@"w":@(frame.size.width),@"h":@(frame.size.height)}];
            [sources addObject:node];
        }
        if (type != 45 && type != 49) continue;

        NSString *role = fieldEndpoint(node);
        id raw = field(node,@"value"), focus = field(node,@"hasKeyboardFocus");
        if ([raw isKindOfClass:NSAttributedString.class]) raw = [raw string];
        if (!role || fields[role] || (raw && (![raw isKindOfClass:NSString.class] || [raw length] > 220)) ||
            ![focus isKindOfClass:NSNumber.class] || (focused && [focus boolValue]) ||
            ![field(node,@"enabled") boolValue] || !CGRectContainsRect(screen,frame) ||
            frame.size.width < 70 || frame.size.height < 18 || frame.size.height > 95 ||
            frame.origin.y < 36 || CGRectGetMaxY(frame) > screen.size.height-14) return blocked;
        NSString *value = normalizedText(raw);
        NSString *hint = readableText(field(node,@"placeholderValue"));
        NSString *binding = [role stringByAppendingString:@"Query"];
        BOOL empty = ![raw length] || (hint.length && [raw isEqual:hint] && ![value isEqual:@"current location"]);
        if (!empty && !([role isEqual:@"pickup"] && [value isEqual:@"current location"]) &&
            ![value isEqual:normalizedText(route[role])] && ![value isEqual:normalizedText(route[binding])]) return blocked;
        if ([focus boolValue]) focused = role;
        fields[role] = node;
        values[role] = empty ? @"" : value;
        NSUInteger index = [sources indexOfObjectIdenticalTo:node];
        if (index == NSNotFound) {
            if ([raw length] || rows.count >= 180) return blocked;
            index = rows.count;
            [rows addObject:@{@"role":@"field",@"text":hint.length ? hint : role,
                              @"known":@YES,@"enabled":@YES,@"x":@(frame.origin.x),@"y":@(frame.origin.y),
                              @"w":@(frame.size.width),@"h":@(frame.size.height)}];
            [sources addObject:node];
        }
        NSMutableDictionary *editor = [rows[index] mutableCopy];
        editor[@"binding"] = binding;
        editor[@"focused"] = @([focus boolValue]);
        editor[@"label"] = readableText(field(node,@"label"));
        editor[@"type"] = @(type);
        rows[index] = editor.copy;
    }
    id<Element> pickup = fields[@"pickup"], dropoff = fields[@"dropoff"];
    if (pickup && dropoff && CGRectIntersectsRect(pickup.frame,dropoff.frame)) return blocked;
    for (id<Element> editor in fields.allValues)
        if (CGRectIntersectsRect(editor.frame,keyboard)) return blocked;
    BOOL editing = !CGRectIsEmpty(keyboard);
    if ((focused != nil) != editing) return @{@"error":@"transition"};

    BOOL picker = NO, from = NO, to = NO, fare = NO, transaction = NO, optional = NO, detail = NO;
    for (NSDictionary *row in rows) {
        NSString *s = normalizedText(row[@"text"]);
        picker |= previewMatches(s,@"^(choose|select|confirm) (a |your )?(pick[ -]?up|drop[ -]?off)( spot| point| location)?$");
        from |= previewMatches(s,@"^pick[ -]?up\\b") || [s isEqual:normalizedText(route[@"pickup"])];
        to |= previewMatches(s,@"\\b(drop[ -]?off|destination)\\b") || [s isEqual:normalizedText(route[@"dropoff"])];
        fare |= previewMatches(s,@"[$€£]|\\b(fare|estimate|ride options)\\b");
        transaction |= previewMatches(s,@"\\b(confirm|request|book|reserve|purchase|subscribe|pay|payment|order|start ride|cancel|settings|bookmark|save as|save to|add to favorites)\\b");
        optional |= previewMatches(s,@"\\b(optional|skip|continue without)\\b");
        detail |= previewMatches(s,@"\\b(airline|terminal|flight details|flight number)\\b");
    }
    if (fields.count && (transaction || fare)) {
        if (editing || ![values[@"pickup"] isEqual:normalizedText(route[@"pickup"])] ||
            ![values[@"dropoff"] isEqual:normalizedText(route[@"dropoff"])]) return blocked;
        return @{@"rows":rows.copy,@"width":page[@"width"],@"height":page[@"height"]};
    }
    BOOL preview = !editing && (picker || (from && to && (fare || transaction)) || fields.count);
    id choice = nil, covered = nil;
    if (picker && !fare && !editing && !fields.count && WaymoPickupAuthorized(bundle,selections))
        choice = WaymoPickupChoice(rows,sources,route[@"pickup"],&covered);
    BOOL browse = !fields.count && !transaction && !fare && !picker;
    NSString *binding = [focused stringByAppendingString:@"Query"];
    // Offer every independently verified control. Uniqueness is per target,
    // not per gesture: two empty fields can both be focused, in either order.
    NSMutableDictionary *choices = [NSMutableDictionary dictionary];
    NSMutableSet *ambiguous = [NSMutableSet set];
    for (NSUInteger i=0; i<rows.count; i++) {
        id<Element> node = sources[i];
        NSUInteger type = node.elementType;
        NSDictionary *row = rows[i];
        NSString *s = normalizedText(row[@"text"]);
        CGRect frame = node.frame;
        BOOL button = type == 9 && [row[@"role"] isEqual:@"button"];
        BOOL cell = type == 75;
        BOOL editor = type == 45 || type == 49;
        id<Element> bar = [bars objectForKey:node];
        BOOL nativeBack = button && bar && CGRectContainsRect(screen,bar.frame) &&
                          CGRectContainsRect(bar.frame,frame) && bar.frame.size.height <= 150 && previewBackButton(node);
        if (!editor && !nativeBack && (!(button || cell) || !readableText(field(node,@"label")).length)) continue;
        NSString *kind = nil, *identity = nil, *endpoint = nil;
        if (editor) {
            NSString *role = node == pickup ? @"pickup" : @"dropoff";
            endpoint = row[@"binding"];
            if (!endpoint || fields[role] != node) return blocked;
            if ([row[@"focused"] boolValue]) {
                if (![values[role] length]) kind = @"type";
            } else if (![values[role] length] || [values[role] isEqual:@"current location"] ||
                       [values[role] isEqual:normalizedText(route[endpoint])]) {
                kind = @"focus";
            }
            identity = endpoint;
        } else if (node == choice) {
            kind = @"tap";
            identity = @"location";
        } else if (nativeBack || (preview && button && !bar && [s isEqual:@"back"] && CGRectGetMidX(frame) < screen.size.width*.25 &&
                   CGRectGetMaxY(frame) < screen.size.height*.24 && frame.size.width <= 100 && frame.size.height <= 80)) {
            kind = identity = @"back";
        } else if (browse && !detail && button && frame.size.width >= 90 && frame.size.height >= 26) {
            NSString *role = previewRole(s);
            if (routeEditorButton(node,s) || previewMatches(s,@"^(where to(, [a-z'’ -]{1,30})?|where are you going|where are you headed|edit route|search for a destination)[?]?$") ||
                (role && previewMatches(s,@"^(edit|enter|change|search|find) "))) {
                kind = @"tap";
                identity = role ?: @"route";
            }
        } else if (browse && button && to && optional && detail &&
                   previewMatches(s,@"^(skip|skip (airline|flight) details|continue without (airline|flight) details)$")) {
            kind = @"tap";
            identity = @"optional";
        } else if (button && [focused isEqual:@"pickup"] && [values[@"pickup"] isEqual:@"current location"] &&
                   previewMatches(s,@"^clear( text| pickup| pickup location| search text| search| field)?$") &&
                   frame.size.width <= 66 && frame.size.height <= 66 &&
                   fabs(CGRectGetMidY(frame)-CGRectGetMidY(pickup.frame)) < 13 &&
                   fabs(CGRectGetMidX(frame)-CGRectGetMaxX(pickup.frame)) < 55) {
            kind = @"tap";
            identity = @"default";
        } else if (focused && (![values[focused] length] || [values[focused] isEqual:normalizedText(route[binding])] ||
                   ([focused isEqual:@"pickup"] && [values[focused] isEqual:@"current location"])) &&
                   previewResult(s,route,focused) && CGRectGetMaxY(frame) <= CGRectGetMinY(keyboard) &&
                   frame.size.width >= 145 && frame.size.height >= 32) {
            kind = @"tap";
            identity = @"suggestion";
            endpoint = binding;
        }
        if (!kind) continue;
        // A safe-looking label must not override conflicting native metadata.
        if (previewMatches(previewIdentifier(node),@"\\b(confirm|checkout|purchase|payment|pay|book|reserve|submit|send|request ride|delete|password|passcode|pin code)\\b")) continue;
        if (choices[identity]) [ambiguous addObject:identity];
        NSMutableDictionary *target = row.mutableCopy;
        target[@"navigation"] = kind;
        target[@"type"] = @(type);
        target[@"label"] = readableText(field(node,@"label"));
        target[@"identifier"] = previewIdentifier(node);
        if (node == choice) target[@"locationOnly"] = @YES;
        if (endpoint) target[@"binding"] = endpoint;
        choices[identity] = @[@(i),target.copy];
    }
    for (NSString *identity in choices) {
        if ([ambiguous containsObject:identity]) continue;
        NSUInteger i = [choices[identity][0] unsignedIntegerValue];
        id<Element> node = sources[i];
        CGRect frame = node.frame;
        NSDictionary *row = choices[identity][1];
        if (![row[@"enabled"] boolValue] || ![field(node,@"enabled") isKindOfClass:NSNumber.class] ||
            !CGRectContainsRect(screen,frame) || frame.origin.y < 32 || CGRectGetMaxY(frame) > screen.size.height-14 ||
            frame.size.width < 18 || frame.size.height < 18 || frame.size.height > 130 ||
            CGRectIntersectsRect(frame,keyboard)) continue;
        CGRect patch = CGRectMake(CGRectGetMidX(frame)-9,CGRectGetMidY(frame)-9,18,18);
        BOOL clear = YES;
        for (id<Element> other in controls) {
            if (other == node || (node == choice && other == covered) || ([identity isEqual:@"default"] && other == pickup)) continue;
            if (CGRectIntersectsRect(other.frame,patch)) { clear = NO; break; }
        }
        if ([identity isEqual:@"suggestion"]) {
            // A conflicting visible title overrides the flattened AX label.
            NSString *expected = [NSString stringWithFormat:@" %@ ",previewPlace(row[@"text"])];
            for (NSDictionary *child in rows) {
                if (![child[@"role"] isEqual:@"text"] || !CGRectContainsRect(frame,rowFrame(child))) continue;
                NSString *part = [NSString stringWithFormat:@" %@ ",previewPlace(child[@"text"])];
                if (![expected containsString:part]) { clear = NO; break; }
            }
        }
        if (clear) rows[i] = row;
    }
    if (browse && rows.count <= 178) {
        // Reuse only native list scroll gestures, never tabs or other actions.
        for (NSDictionary *item in IndexedPage(root)[@"rows"])
            if ([item[@"role"] isEqual:@"scroll"]) [rows addObject:item];
    }
    return @{@"rows":rows.copy,@"locationPicker":@(picker),@"width":page[@"width"],@"height":page[@"height"]};
}

static NSString *stopLayout(id root, NSString *pickupName, NSArray<NSString *> *destinations);

// Check every visible element, even a banner or an editor omitted by the
// bounded reader. Never promote a stale preview beneath a picker or offer.
static BOOL singleFareContext(id root) {
    CGRect screen = [(id<Element>)root frame];
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    NSUInteger seen = 0;
    while (todo.count) {
        id<Element> node = todo.lastObject;
        [todo removeLastObject];
        NSArray *children = field(node,@"children");
        if (++seen > 1600 || todo.count + children.count > 1600) return NO;
        if (children.count) [todo addObjectsFromArray:children];
        if (CGRectIsEmpty(node.frame) || !CGRectIntersectsRect(screen,node.frame)) continue;
        NSUInteger type = node.elementType;
        if ((type >= 5 && type <= 8) || type == 18 || type == 19 || type == 38 || type == 39 ||
            type == 45 || (type >= 49 && type <= 53)) return NO;
        for (NSString *key in @[@"label",@"value"]) {
            NSString *s = normalizedText(field(node,key));
            if ((type == 9 || type == 48) && [s isEqual:@"add stop"]) continue;
            if (invalidRidePreview(s)) return NO;
            NSRange reason = [s rangeOfString:
                @"\\b(confirm|(?:choose|select|set|edit|change) (?:a |your )?(?:pick[ -]?up|drop[ -]?off|location|stop|destination)|add stop|additional stop|via|promo(?:tion|tional)?|discount|tips?|gratuity|coupon|credit|savings?|save|cashback|membership|subscription|original|average|reward|fees?|refund|balance|driver found|arriving now|en route|ride started|end trip|trip history|receipt|log in|sign in)\\b" options:NSRegularExpressionSearch];
            if (reason.location != NSNotFound) return NO;
        }
    }
    return YES;
}

static NSString *checkedFare(id root, NSString *pickupName, NSArray<NSString *> *destinations) {
    NSMutableArray *sources = [NSMutableArray array];
    NSDictionary *page = visibleRows(root,sources);
    if (page[@"error"]) return nil;
    if (!singleFareContext(root)) return nil;
    BOOL request = NO, pickup = NO, dropoff = NO, fromHint = NO, toHint = NO;
    BOOL curb = NO, walk = NO;
    NSMutableSet *prices = [NSMutableSet set];
    NSRegularExpression *usd = [NSRegularExpression regularExpressionWithPattern:@"(?<![a-z0-9])[$][0-9]{1,4}[.][0-9]{2}(?![0-9])" options:0 error:NULL];
    for (NSUInteger i=0; i<sources.count; i++) {
        NSDictionary *row = page[@"rows"][i];
        id<Element> node = sources[i];
        NSString *s = normalizedText(row[@"text"]);
        if ([row[@"role"] isEqual:@"field"] || [s rangeOfString:@"(sign in|confirm pickup|confirm drop|choose pickup|choose drop|ride in progress|expired|refresh fare|requesting|on the way|cancel ride|driver assigned|scheduled ride|trip complete|verify|receipt)" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
        BOOL origin = NO, destination = NO, isPickup = NO, isDrop = NO;
        if ([row[@"role"] isEqual:@"button"] && [s hasPrefix:@"request"]) {
            if (request || node.elementType != 9 || ![row[@"enabled"] boolValue] ||
                ![normalizedText(field(node,@"label")) isEqual:s] ||
                !previewMatches(s,@"^request (a )?ride$")) return nil;
            request = YES;
        }
        NSString *start = @"^(pick[ -]?up(?: location)?|from)[: ·]+";
        NSString *end = @"^(drop[ -]?off(?: location)?|destination|to)[: ·]+";
        walk |= previewMatches(s,@"\\b[0-9]+ (min|mins|minute|minutes) walk\\b");
        // A time or status is not a stop name. Never infer direction from it.
        if (![s containsString:@"$"] && previewMatches(s,@"^(?:pick[ -]?up|drop[ -]?off) (?:asap|at [0-9]|is |in [0-9])")) continue;
        isPickup = previewMatches(s,start);
        isDrop = previewMatches(s,end);
        NSString *title = s;
        if (isPickup || isDrop) {
            NSRange prefix = [s rangeOfString:isPickup ? start : end options:NSRegularExpressionSearch];
            title = [s substringFromIndex:NSMaxRange(prefix)];
        }
        origin = [title isEqual:pickupName];
        destination = [destinations containsObject:title];
        if ((isPickup && !origin) || (isDrop && !destination)) {
            // A walking leg may put the curb on a different street. It
            // cannot establish a stop. Require separate directed landmarks.
            if ((isPickup && destination) || (isDrop && origin) ||
                !previewMatches(title,@"^(?:[0-9]+ )?[a-z][a-z .'-]+ (?:street|st|avenue|ave|road|rd|drive|dr|way|boulevard|blvd|place|pl)$")) return nil;
            curb = YES;
            continue;
        }
        if ((isPickup && destination) || (isDrop && origin)) return nil;
        pickup |= origin && isPickup;
        dropoff |= destination && isDrop;
        fromHint |= origin;
        toHint |= destination;
        if (![s containsString:@"$"]) continue;
        if (!previewMatches(s,@"^(?:(?:estimated )?(?:trip total|ride total|total|fare|price)[: ·]+)?[$][0-9]{1,4}[.][0-9]{2}$")) return nil;
        if ([s rangeOfString:@"(save|discount|credit|original|off |fee|tax|balance|tip|per |plus |promo|starting|from |range)" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
        NSArray *matches = [usd matchesInString:s options:0 range:NSMakeRange(0,s.length)];
        if (matches.count != 1) return nil;
        NSRange range = [(NSTextCheckingResult *)matches.firstObject range];
        if (CGRectGetMidY(rowFrame(row)) < [(id<Element>)root frame].size.height * 0.48) return nil;
        [prices addObject:[s substringWithRange:range]];
    }
    if (!request || prices.count != 1 || !fromHint || !toHint) return nil;
    BOOL grouped = [stopLayout(root,pickupName,destinations) isEqual:@"matchedRows"];
    if (curb && (!walk || !grouped)) return nil;
    BOOL directed = (pickup && dropoff) || grouped;
    return directed ? [@"bound:" stringByAppendingString:prices.anyObject] : nil;
}

NSString *SingleFareItinerary(id root, NSString *pickupName, NSString *dropoffName) {
    NSString *origin = normalizedText(pickupName), *destination = normalizedText(dropoffName);
    if (origin.length < 2 || destination.length < 2 || [origin isEqual:destination]) return nil;
    return checkedFare(root,origin,@[destination]);
}

// A stop title and its control must belong to the same accessibility
// subtree. Ignore the duplicate map titles and the separate timing panel.
static NSUInteger stopGroup(id node, CGRect screen, NSString *pickupName, NSArray *destinations, NSUInteger depth, NSUInteger *budget, NSUInteger *groups) {
    if (!*budget || depth > 50) { *budget = 0; return 0; }
    --*budget;
    NSUInteger mask = 0;
    CGRect frame = [(id<Element>)node frame];
    NSUInteger type = [(id<Element>)node elementType];
    if ((type == 9 || type == 48) && !CGRectIsEmpty(frame) &&
        CGRectContainsPoint(screen,CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame)))) {
        NSString *label = normalizedText(field(node,@"label"));
        if (type == 9) {
            if ([@[@"pickup",@"pick up",@"pick-up"] containsObject:label]) mask |= 1;
            if ([@[@"dropoff",@"drop off",@"drop-off"] containsObject:label]) mask |= 2;
        } else {
            if ([label isEqual:pickupName]) mask |= 4;
            if ([destinations containsObject:label]) mask |= 8;
        }
    }
    NSArray *children = field(node,@"children");
    if ([children isKindOfClass:NSArray.class]) for (id child in children) {
        mask |= stopGroup(child,screen,pickupName,destinations,depth+1,budget,groups);
        if (!*budget) return 0;
    }
    if (mask == 5 || mask == 10 || mask == 6 || mask == 9) *groups |= 1u << mask;
    return mask;
}

static NSString *stopLayout(id root, NSString *pickupName, NSArray<NSString *> *destinations) {
    NSUInteger budget = 1600, groups = 0;
    NSUInteger found = stopGroup(root,[(id<Element>)root frame],pickupName,destinations,0,&budget,&groups);
    if (!budget || found != 15) return @"missingRoles";
    if (groups & ((1u<<6) | (1u<<9))) return @"reversed";
    if (groups == ((1u<<5) | (1u<<10))) return @"matchedRows";
    // A flat map may repeat the same names in its itinerary. Require
    // both map captions above the right controls AND ordered itinerary rows.
    if (groups) return @"partialGroup";
    CGRect pickup = CGRectZero, dropoff = CGRectZero;
    NSArray *rows = VisibleRows(root)[@"rows"];
    for (NSDictionary *row in rows) {
        if (![row[@"role"] isEqual:@"button"]) continue;
        NSString *s = normalizedText(row[@"text"]);
        if ([s isEqual:@"pickup"]) {
            if (!CGRectIsEmpty(pickup)) return @"ambiguous";
            pickup = rowFrame(row);
        }
        if ([@[@"dropoff",@"drop-off",@"drop off"] containsObject:s]) {
            if (!CGRectIsEmpty(dropoff)) return @"ambiguous";
            dropoff = rowFrame(row);
        }
    }
    if (CGRectIsEmpty(pickup) || CGRectIsEmpty(dropoff) || CGRectIntersectsRect(pickup,dropoff)) return @"notPaired";
    CGFloat a = 0, b = 0;
    CGRect from = CGRectZero, to = CGRectZero;
    CGFloat width = [(id<Element>)root frame].size.width;
    for (NSDictionary *row in rows) {
        if (![row[@"role"] isEqual:@"text"]) continue;
        CGRect frame = rowFrame(row);
        NSString *s = normalizedText(row[@"text"]);
        BOOL origin = [s isEqual:pickupName];
        BOOL destination = [destinations containsObject:s];
        if (!origin && !destination) continue;
        if (CGRectGetWidth(frame) >= width*0.5 && CGRectGetMinY(frame)>MAX(CGRectGetMaxY(pickup),CGRectGetMaxY(dropoff))) {
            if (origin ? !CGRectIsEmpty(from) : !CGRectIsEmpty(to)) return @"ambiguous";
            if (origin) from = frame; else to = frame;
            continue;
        }
        for (NSUInteger role = 0; role<2; role++) {
            CGRect anchor = role ? dropoff : pickup;
            CGFloat dy = CGRectGetMidY(anchor)-CGRectGetMidY(frame);
            if (dy<55 || dy>92 || fabs(CGRectGetMidX(anchor)-CGRectGetMidX(frame))>21) continue;
            if (role ? !destination || b : !origin || a) return @"ambiguous";
            if (role) b=dy; else a=dy;
        }
    }
    CGFloat gap = CGRectGetMidY(to)-CGRectGetMidY(from);
    if (CGRectIsEmpty(from) || CGRectIsEmpty(to) || gap<34 || gap>96 ||
        fabs(CGRectGetMinX(from)-CGRectGetMinX(to))>12) return @"noItinerary";
    return (a && b && fabs(a-b)<=13) ? @"matchedRows" : @"notGrouped";
}

// Direction is established only by a complete route heading or the two
// complete labels in the provider's left-to-right route bar.
NSString *LyftHeader(NSArray<NSDictionary *> *lines, NSString *pickup, NSString *dropoff) {
    return LyftHeaderWithPlaces(lines,pickup,dropoff,@[]);
}

CGRect RideHeaderRegion(NSArray<NSDictionary *> *lines, NSString *dropoff) {
    NSString *to = normalizedText(dropoff);
    if (to.length < 3) return CGRectZero;
    CGRect region = CGRectZero;
    for (NSDictionary *line in lines) {
        if (![normalizedText(line[@"label"]) hasSuffix:to]) continue;
        double y = [line[@"y"] doubleValue];
        if (!isfinite(y) || y <= 0 || y >= 1 || !CGRectIsEmpty(region)) return CGRectZero;
        region = CGRectIntersection(CGRectMake(0,y-.035,1,.070),CGRectMake(0,0,1,1));
    }
    return region;
}

NSString *LyftHeaderWithPlaces(NSArray<NSDictionary *> *lines, NSString *pickup, NSString *dropoff, NSArray<NSString *> *placeLabels) {
    NSString *from = normalizedText(pickup), *to = normalizedText(dropoff);
    if (from.length < 3 || to.length < 3 || [from isEqual:to]) return @"unmatched";
    // Anchor to the requested destination. Gather only fragments on
    // its baseline, even if OCR split the heading across observations.
    NSDictionary *anchor = nil;
    for (NSDictionary *line in lines) {
        NSString *label = normalizedText(line[@"label"]);
        if (![label hasSuffix:to]) continue;
        if (anchor) return @"unmatched";
        anchor = line;
    }
    if (!anchor) return @"unmatched";
    double center = [anchor[@"y"] doubleValue];
    if (!isfinite(center) || center<=0 || center>=1) return @"unmatched";
    NSMutableArray *header = [NSMutableArray array];
    for (NSDictionary *line in lines) {
        double x = [line[@"x"] doubleValue], y = [line[@"y"] doubleValue];
        if (!isfinite(x) || !isfinite(y) || fabs(y-center)>.012 || x<.08 || x>.95) continue;
        [header addObject:line];
    }
    if (!header.count || header.count>8) return @"unmatched";
    [header sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"x"] compare:b[@"x"]];
    }];
    NSString *text = normalizedText([[header valueForKey:@"label"] componentsJoinedByString:@" "]);
    text = [text stringByReplacingOccurrencesOfString:@"→" withString:@">"];
    NSArray *pair = [text componentsSeparatedByString:@">"];
    NSString *origin = nil, *end = nil;
    if (pair.count == 2) {
        origin = normalizedText(pair.firstObject); end = normalizedText(pair.lastObject);
    } else if (pair.count == 1 && header.count == 2 && center>=.855 && center<=.93 &&
               [header[0][@"x"] doubleValue]<=.45 && [header[1][@"x"] doubleValue]>=.55) {
        origin = normalizedText(header[0][@"label"]); end = normalizedText(header[1][@"label"]);
    } else return @"unmatched";
    if (![end isEqual:to]) return @"unmatched";
    if ([origin isEqual:from]) return @"orderedStops";
    NSUInteger index = [placeLabels indexOfObject:origin];
    if (index != NSNotFound && ![origin isEqual:to] && [placeLabels indexOfObjectWithOptions:NSEnumerationReverse passingTest:^BOOL(NSString *label, NSUInteger i, BOOL *stop) { return [label isEqual:origin]; }] == index)
        return [NSString stringWithFormat:@"site%lu",(unsigned long)index];
    return @"unmatched";
}

NSString *CreationTarget(id root, BOOL camera, NSString *expected, CGRect *frame) {
    *frame = CGRectZero;
    if (!root) return @"focus";
    CGRect bounds = [(id<Element>)root frame];
    if (!isfinite(bounds.size.width) || !isfinite(bounds.size.height) ||
        CGRectIsEmpty(bounds) || bounds.size.width >= bounds.size.height) return @"orientation";
    NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
    NSMutableArray<NSValue *> *other = [NSMutableArray array];
    NSUInteger budget = 6000, editors = 0, buttons = 0;
    BOOL photo = NO;
    CGRect button = CGRectZero, editor = CGRectZero;
    NSString *state = @"missing editor";
    while (queue.count) {
        if (!--budget) return @"complex";
        id node = queue.lastObject;
        [queue removeLastObject];
        NSUInteger type = [(id<Element>)node elementType];
        if (type==7 || type==8 || type==50 || type==53 || type==18) return @"prompt";
        if (type==19) continue; // Ignore keyboard keys and predictive text.
        NSArray *children = field(node,@"children");
        if ([children isKindOfClass:NSArray.class]) [queue addObjectsFromArray:children];
        CGRect rect = [(id<Element>)node frame];
        if (!CGRectIntersectsRect(bounds,rect) || CGRectIsEmpty(rect)) continue;
        BOOL enabled = [field(node,@"enabled") boolValue];
        if (!camera && type == 52) {
            // Unfocused text views include previews in the folder list.
            // Never read those values or target an already-active editor.
            if (![field(node,@"hasKeyboardFocus") boolValue]) continue;
            if (!expected) return @"already editing";
            editors++;
            editor = rect;
            id value = field(node,@"value");
            if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
            if (!enabled) state = @"unfocused";
            else if (![value isKindOfClass:NSString.class]) state = @"unreadable";
            else if (![value isEqualToString:expected]) state = expected.length ? @"different" : @"occupied";
            else state = expected.length ? @"verified" : @"blank";
            continue;
        }
        if (type != 9) continue;
        NSString *label = [[field(node,@"label") description] lowercaseString] ?: @"";
        if (!camera && ([label containsString:@"collaborat"] || [label containsString:@"shared"] ||
                        [label containsString:@"unlock note"])) return @"restricted";
        if (!enabled) continue;
        if (camera && [@[@"stop recording",@"record video",@"stop video"] containsObject:label]) return @"video";
        if (camera && [[[field(node,@"value") description] lowercaseString] isEqual:@"photo"]) photo = YES;
        if ([label isEqual:camera ? @"take picture" : @"new note"]) {
            button = rect;
            buttons++;
        } else [other addObject:[NSValue valueWithBytes:&rect objCType:@encode(CGRect)]];
    }
    if (!camera && editors > 1) return @"multiple editors";
    if (expected) {
        *frame = editor;
        return state;
    }
    if (camera && !photo) return @"mode";
    if (buttons != 1 || !CGRectContainsRect(bounds,button) || button.size.width < 20 || button.size.height < 20 ||
        button.size.width > bounds.size.width * 0.6 || button.size.height > bounds.size.height * 0.3) return @"button";
    CGPoint tap = CGPointMake(CGRectGetMidX(button),CGRectGetMidY(button));
    for (NSValue *v in other) {
        CGRect rect;
        [v getValue:&rect size:sizeof(rect)];
        if (CGRectContainsPoint(CGRectInset(rect,-4,-4),tap)) return @"overlap";
    }
    *frame = button;
    return @"ready";
}

// Both pages come directly from the native observer. The only model input is
// an index into the first one. Neither screen text nor model output supplies
// keystrokes. The caller records the returned key only at dispatch time.
static NSArray *checkedStep(NSDictionary *expected, NSDictionary *fresh, NSInteger index,
                            NSDictionary *values, NSDictionary *inputs, NSSet *attempts, NSString **text) {
    *text = nil;
    NSArray *rows = expected[@"rows"];
    if (expected[@"error"] || ![expected isEqual:fresh] || index < 0 ||
        index >= (NSInteger)rows.count || attempts.count >= (inputs ? 80 : 11)) return nil;
    NSDictionary *row = rows[index];
    NSString *kind = row[@"navigation"], *role = row[@"role"], *binding = row[@"binding"];
    if (row[@"denial"] || ![row[@"enabled"] boolValue] || [row[@"selected"] boolValue] || ![row[@"text"] length]) return nil;
    BOOL allowed = ([role isEqual:@"scroll"] && ([kind isEqual:@"scrollDown"] || [kind isEqual:@"scrollUp"])) ||
                   ([role isEqual:@"button"] && [kind isEqual:@"back"]) ||
                   (!values && [role isEqual:@"tab"] && [kind isEqual:@"tab"]);
    if (values) {
        NSInteger type = [row[@"type"] integerValue];
        if ([kind isEqual:@"tap"]) allowed = (type == 9 && [role isEqual:@"button"]) || (type == 75 && [role isEqual:@"cell"]);
        if ([kind isEqual:@"back"] && type != 9) return nil;
        if ([kind isEqual:@"type"] || [kind isEqual:@"focus"]) {
            if (![role isEqual:@"field"] || (type != 45 && type != 49) ||
                ![row[@"focused"] isKindOfClass:NSNumber.class] ||
                ![@[@"pickupQuery",@"dropoffQuery"] containsObject:binding]) return nil;
            BOOL typing = [kind isEqual:@"type"];
            if (typing != [row[@"focused"] boolValue]) return nil;
            if (typing) {
                NSString *literal = values[binding];
                if (![literal isKindOfClass:NSString.class] || !literal.length || literal.length > 140 ||
                    [literal rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
                    [literal rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return nil;
            }
            allowed = YES;
        }
    }
    if (inputs) {
        NSInteger type = [row[@"type"] integerValue];
        if ([kind isEqual:@"swipeLeft"] || [kind isEqual:@"swipeRight"])
            allowed = [role isEqual:@"scroll"];
        if ([kind isEqual:@"tap"]) {
            allowed = ((type == 9 && [role isEqual:@"button"]) || (type == 75 && [role isEqual:@"cell"])) &&
                      safeTarget(row[@"text"]) && !inputs[@"seconds"] &&
                      [row[@"text"] isEqual:row[@"label"]] &&
                      safeTarget([@"control " stringByAppendingString:row[@"identifier"] ?: @""]) &&
                      ((!binding && (menuMember(row,rows) || standaloneNavigation(row[@"label"]))) ||
                       ([binding isEqual:@"target"] && [row[@"key"] isEqual:row[@"label"]] &&
                        [inputs[@"targets"] containsObject:row[@"label"]] &&
                        identityMatches(inputs,@"targets",row[@"key"],row)) ||
                       ([binding isEqual:@"result"] && [row[@"key"] isEqual:row[@"label"]] &&
                        [row[@"searchTerm"] isEqual:(inputs[@"search"] ?: inputs[@"entries"][@""])] &&
                        searchResult(row,rows,inputs)));
        }
        NSString *key = row[@"key"];
        NSString *entry = key ? inputs[@"entries"][key] : nil;
        if ([binding isEqual:@"entry"] && entry.length && entry.length <= 120 &&
            [entry rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound &&
            [entry rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound) {
            if ([kind isEqual:@"clearField"]) allowed = type == 9 && [role isEqual:@"button"];
            if ([kind isEqual:@"focus"] || [kind isEqual:@"type"]) {
                BOOL bound = key.length ? type == 49 && [approvedKey(inputs[@"entries"],row[@"label"]) isEqual:key] : type == 45;
                allowed = bound && [role isEqual:@"field"] &&
                    [row[@"focused"] boolValue] == [kind isEqual:@"type"] &&
                    (![kind isEqual:@"type"] || [row[@"hasValue"] isEqual:@NO]);
            }
        }
        if ([kind isEqual:@"adjust"] || [kind isEqual:@"startTimer"]) {
            if (inputs[@"clock"] && inputs[@"seconds"]) {
                NSDictionary *rule = ClockTimerActions(rows,[inputs[@"seconds"] integerValue])[@(index)];
                allowed = [rule[@"navigation"] isEqual:kind];
                for (NSString *field in rule) if (![row[field] isEqual:rule[field]]) return nil;
            } else if ([kind isEqual:@"adjust"] && key && inputs[@"pickers"][key]) {
                allowed = type == 39 && [role isEqual:@"picker"] &&
                    (!key.length || [approvedKey(inputs[@"pickers"],row[@"label"]) isEqual:key]) &&
                    [row[@"desired"] isEqual:@([inputs[@"pickers"][key] integerValue])] &&
                    row[@"current"] && ![row[@"current"] isEqual:row[@"desired"]];
            }
        }
    }
    if (!allowed) return nil;

    // Ignore shifting frames and row order for duplicate detection, but
    // require exact equality above for stale proposals. Include focus state
    // and target identity so distinct fields and new screens remain usable.
    NSMutableDictionary *state = [NSMutableDictionary dictionary];
    NSArray *target = nil;
    for (NSDictionary *item in rows) {
        NSArray *identity = @[item[@"role"] ?: @"",item[@"text"] ?: @"",item[@"navigation"] ?: @"",
                              item[@"binding"] ?: @"",item[@"key"] ?: @"",item[@"focused"] ?: @NO,
                              item[@"selected"] ?: @NO,item[@"enabled"] ?: @NO];
        state[identity] = @([state[identity] integerValue]+1);
        if (item == row) target = identity;
    }
    if (!target || [state[target] integerValue] != 1) return nil;
    NSArray *key = @[target,state.copy];
    if ([attempts containsObject:key]) return nil;
    if ([kind isEqual:@"type"]) *text = values ? values[binding] : inputs[@"entries"][row[@"key"]];
    return key;
}

NSArray *CheckedNavigation(NSDictionary *expected, NSDictionary *fresh, NSInteger index,
                           NSDictionary *values, NSSet *attempts, NSString **text) {
    return checkedStep(expected,fresh,index,values,nil,attempts,text);
}

NSArray *CheckedInteraction(NSDictionary *expected, NSDictionary *fresh, NSInteger index,
                            NSDictionary *inputs, NSSet *attempts, NSString **text) {
    return checkedStep(expected,fresh,index,nil,inputs,attempts,text);
}

NSString *CheckedPreviewHit(id snapshot, NSDictionary *action) {
    id<Element> hit = snapshot;
    CGRect target = rowFrame(action);
    if (!hit || CGRectIsEmpty(target) || !action[@"navigation"]) return @"hit missing";
    id label = field(hit,@"label") ?: @"";
    if ([label isKindOfClass:NSAttributedString.class]) label = [label string];
    if (![label isKindOfClass:NSString.class]) return @"hit label";
    BOOL same = [[label stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqual:action[@"label"]];
    // An accessible button may hit its image or text. Require identical
    // label and bounds for a twice-verified native button.
    BOOL content = (hit.elementType == 43 || hit.elementType == 48) && [action[@"type"] unsignedIntegerValue] == 9;
    if ((!content && (hit.elementType != [action[@"type"] unsignedIntegerValue] ||
                      ![previewIdentifier(hit) isEqual:action[@"identifier"]] ||
                      (action[@"nativeID"] && ![readableText(field(hit,@"identifier")) isEqual:action[@"nativeID"]]))) ||
        !CGRectEqualToRect(hit.frame,target) || ![field(hit,@"enabled") boolValue] || !same)
        return @"target changed";
    if ([action[@"navigation"] isEqual:@"adjust"]) {
        NSDictionary *reading = wheelReading(hit);
        if (![reading[@"current"] isEqual:action[@"current"]] || ![reading[@"unit"] isEqual:action[@"unit"]])
            return @"wheel changed";
    }
    if ([action[@"navigation"] isEqual:@"type"]) {
        id value = field(hit,@"value");
        if (![field(hit,@"hasKeyboardFocus") boolValue] ||
            (value && ![value isEqual:@""] && ![value isEqual:field(hit,@"placeholderValue")])) return @"field changed";
    }
    return nil;
}
