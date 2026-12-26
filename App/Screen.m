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

NSDictionary<NSString *,id> *VisibleRows(id root) {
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
        if (items.count > 180) return @{@"error":@"complex"};
    }
    return @{@"rows":items,@"width":@(screen.size.width),@"height":@(screen.size.height)};
}

NSString *AirportDetail(id root, CGRect *target) {
    *target = CGRectZero;
    NSString *state = LiveScreenFact(root,@"com.zimride.instant",@"",@"");
    if (![state isEqual:@"ride"] && ![state isEqual:@"destination"]) return @"notMenu";
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) return @"blocked";
    CGRect screen = [(id<Element>)root frame];
    if (!CGPointEqualToPoint(screen.origin,CGPointZero) || screen.size.width >= screen.size.height) return @"layout";
    BOOL airport = NO, details = NO, drop = NO, skipped = NO;
    NSDictionary *kinds = @{@"skip":@"eligible", @"view prices":@"view", @"see prices":@"view",
                             @"general airport drop-off":@"general", @"any terminal":@"general",
                             @"terminal 1":@"example"};
    NSArray *priority = @[@"view",@"eligible",@"general",@"example"];
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    CGRect match = CGRectZero;
    for (NSDictionary *row in page[@"rows"]) {
        NSString *value = normalizedText(row[@"text"]);
        airport |= [value containsString:@"san francisco international airport"] || containsName(value,@"sfo");
        details |= [value containsString:@"airline"] || [value containsString:@"terminal"];
        drop |= [value containsString:@"drop-off"] || [value containsString:@"dropoff"] || [value containsString:@"drop off"];
        if ([value rangeOfString:@"(request (a )?(ride|lyft)|confirm|[$]|payment|subscribe|purchase|book now|reserve|pay now|order ride|sign in|verify|log in|cancel ride|choose lyft)" options:NSRegularExpressionSearch].location != NSNotFound) return @"unsafe";
        if ([value containsString:@"skip"]) skipped = YES;
        NSString *kind = kinds[value];
        if (!kind || ![row[@"role"] isEqual:@"button"] || ![row[@"enabled"] boolValue]) continue;
        if (options[kind]) return @"ambiguous";
        options[kind] = row;
    }
    if (!airport || !details || !drop) return @"unknown";
    NSString *action = nil;
    for (NSString *key in priority) if (options[key]) { action = key; break; }
    if (!action) return skipped ? @"variant" : @"absent";
    NSDictionary *choice = options[action];
    match = CGRectMake([choice[@"x"] doubleValue],[choice[@"y"] doubleValue],[choice[@"w"] doubleValue],[choice[@"h"] doubleValue]);
    if (CGRectIsEmpty(match)) return @"geometry";
    if (!CGRectContainsRect(screen, match) || match.size.width < 24 || match.size.height < 22 ||
        match.size.height > 95 || CGRectGetMinY(match) < 40 || CGRectGetMaxY(match) > screen.size.height-14) return @"geometry";
    for (NSDictionary *row in page[@"rows"]) {
        if (![row[@"role"] isEqual:@"button"] || row == choice) continue;
        CGRect rect = CGRectMake([row[@"x"] doubleValue],[row[@"y"] doubleValue],[row[@"w"] doubleValue],[row[@"h"] doubleValue]);
        if (CGRectIntersectsRect(rect,CGRectInset(match,3,3))) return @"overlap";
    }
    *target = match;
    return action;
}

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

// Coordinates are Vision-normalized. Require exactly one standard label,
// one right-aligned full price and no other amount on that baseline.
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
    NSString *price = nil;
    for (NSDictionary *item in rows) {
        double dy = fabs([item[@"y"] doubleValue] - [standard[@"y"] doubleValue]);
        if (dy > (stacked ? 0.051 : 0.020)) continue;
        NSString *line = item[@"label"];
        if ([line rangeOfString:@"(save|credit|off |discount|promo|coupon|fee|per |original|from |[0-9]%)" options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location != NSNotFound) return nil;
        if (![line containsString:@"$"]) continue;
        if (stacked && ([item[@"y"] doubleValue] >= [standard[@"y"] doubleValue] ||
            dy < 0.014 || dy > 0.045 || fabs([item[@"x"] doubleValue]-[standard[@"x"] doubleValue]) > 0.12)) return nil;
        if (price || [item[@"x"] doubleValue] < 0.67 || (!stacked && dy > 0.013) ||
            [line rangeOfString:@"^[$][0-9]{1,4}[.][0-9]{2}$" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
        price = line;
    }
    return price;
}

NSString *DestinationSearch(id root, CGRect *target) {
    *target = CGRectZero;
    NSString *state = LiveScreenFact(root,@"com.waymo.client",@"",@"");
    if (![state isEqual:@"destination"] && ![state isEqual:@"ride"]) return @"notHome";
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) return @"blocked";
    CGRect screen = [(id<Element>)root frame];
    if (!CGPointEqualToPoint(screen.origin,CGPointZero) || screen.size.width >= screen.size.height) return @"layout";
    NSDictionary *match = nil;
    for (NSDictionary *row in page[@"rows"]) {
        NSString *s = normalizedText(row[@"text"]);
        if ([s rangeOfString:@"(request ride|book ride|confirm|[$]|payment|order ride|start ride|sign in|log in|verify|cancel ride|ride in progress|on the way|allow access)" options:NSRegularExpressionSearch].location != NSNotFound) return @"unsafe";
        if ([row[@"role"] isEqual:@"field"]) return @"field";
        if (![row[@"role"] isEqual:@"button"] || ![row[@"enabled"] boolValue]) continue;
        if ([s rangeOfString:@"^where (to|to[, ’‚‘:“”'…a-z-]{1,28}[?]|are you going|are you headed|do you want to go|would you like to go|should we go|can we take you|to next|are we going|are we headed|next|do you wanna go|would you like to ride|do you want to ride|to today|can we go)[?]?$" options:NSRegularExpressionSearch].location == NSNotFound) continue;
        if (match) return @"ambiguous";
        match = row;
    }
    if (!match) return @"unknown";
    CGRect frame = CGRectMake([match[@"x"] doubleValue],[match[@"y"] doubleValue],[match[@"w"] doubleValue],[match[@"h"] doubleValue]);
    if (!CGRectContainsRect(screen,frame) || frame.size.width < 90 || frame.size.height < 26 || frame.size.height > 120 ||
        CGRectGetMinY(frame) < 44 || CGRectGetMaxY(frame) > screen.size.height-16) return @"geometry";
    for (NSDictionary *row in page[@"rows"]) {
        if (row == match || ![row[@"role"] isEqual:@"button"]) continue;
        CGRect rect = CGRectMake([row[@"x"] doubleValue],[row[@"y"] doubleValue],[row[@"w"] doubleValue],[row[@"h"] doubleValue]);
        if (CGRectContainsPoint(rect,CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame)))) return @"overlap";
    }
    *target = frame;
    return @"destination";
}

// Vision coordinates are relative to the whole image, measured from the bottom.
CGRect InspectSkipFrame(id root, NSArray<NSDictionary *> *lines, NSString **reason) {
    if (![LiveScreenFact(root,@"com.zimride.instant",@"",@"") isEqual:@"ride"]) { *reason = @"stage"; return CGRectZero; }
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) { *reason = @"privacy"; return CGRectZero; }
    CGRect screen = [(id<Element>)root frame];
    if (!CGPointEqualToPoint(screen.origin,CGPointZero) || screen.size.width >= screen.size.height) { *reason = @"layout"; return CGRectZero; }
    BOOL drop = NO, center = NO, airport = NO;
    CGPoint anchor = CGPointZero;
    NSString *blocked = @"(request |reserve|confirm|[$]|payment|pay now|book |subscription|sign in|log in|verify|cancel ride|driver found|ride in progress)";
    for (NSDictionary *line in lines) {
        NSString *label = normalizedText(line[@"label"]);
        if ([label rangeOfString:blocked options:NSRegularExpressionSearch].location != NSNotFound) { *reason = @"blockedLabel"; return CGRectZero; }
        drop |= [label rangeOfString:@"drop.?off" options:NSRegularExpressionSearch].location != NSNotFound;
        center |= [label containsString:@"rental car center"];
        airport |= [label containsString:@"airport"] || containsName(label,@"sfo");
        if (![label isEqual:@"skip"]) continue;
        if (!CGPointEqualToPoint(anchor,CGPointZero)) { *reason = @"duplicate"; return CGRectZero; }
        anchor = CGPointMake(screen.size.width*[line[@"x"] doubleValue],screen.size.height*(1-[line[@"y"] doubleValue]));
    }
    if (!drop || !center || !airport || CGPointEqualToPoint(anchor,CGPointZero)) { *reason = @"missing"; return CGRectZero; }
    CGRect approved = CGRectZero;
    for (NSDictionary *item in page[@"rows"]) {
        NSString *label = normalizedText(item[@"text"]);
        if ([label rangeOfString:blocked options:NSRegularExpressionSearch].location != NSNotFound) { *reason = @"blockedAX"; return CGRectZero; }
        if (![item[@"role"] isEqual:@"button"]) continue;
        CGRect frame = CGRectMake([item[@"x"] doubleValue],[item[@"y"] doubleValue],[item[@"w"] doubleValue],[item[@"h"] doubleValue]);
        if (![label isEqual:@"skip"]) {
            if (CGRectContainsPoint(frame,anchor)) { *reason = @"overlap"; return CGRectZero; }
            continue;
        }
        if (!CGRectIsEmpty(approved) || ![item[@"enabled"] boolValue] || !CGRectContainsRect(screen,frame)) { *reason = @"frame"; return CGRectZero; }
        if (!CGRectContainsPoint(frame,anchor)) { *reason = @"outside"; return CGRectZero; }
        if (frame.size.height < 24 || frame.size.height > 92 || frame.size.width < 25) { *reason = @"size"; return CGRectZero; }
        if (fabs(anchor.x-CGRectGetMidX(frame)) > 15 || fabs(anchor.y-CGRectGetMidY(frame)) > 12 || CGRectGetMinY(frame) < 36) { *reason = @"offset"; return CGRectZero; }
        approved = frame;
    }
    *reason = CGRectIsEmpty(approved) ? @"noControl" : @"matched";
    return approved;
}

CGRect VerifiedSkipFrame(id root, NSArray<NSDictionary *> *lines) {
    NSString *reason;
    return InspectSkipFrame(root,lines,&reason);
}

NSString *PublicRouteFields(id root, CGRect *pickup) {
    if (pickup) *pickup = CGRectZero;
    if (VisibleRows(root)[@"error"]) return @"blocked";
    NSMutableArray *todo = [NSMutableArray arrayWithObject:root];
    NSMutableArray *states = [NSMutableArray array];
    CGRect screen = [(id<Element>)root frame];
    BOOL keyboard = NO;
    NSUInteger n = 0;
    while (todo.count) {
        if (++n > 1500) return @"complex";
        id node = todo.lastObject;
        [todo removeLastObject];
        NSArray *children = field(node,@"children");
        if ([children isKindOfClass:NSArray.class]) [todo addObjectsFromArray:children];
        NSUInteger type = [(id<Element>)node elementType];
        CGRect frame = [(id<Element>)node frame];
        if (CGRectIsEmpty(frame) || !CGRectIntersectsRect(screen,frame)) continue;
        if (type == 19) keyboard = YES;
        if (type != 45 && type != 49 && type != 52) continue;
        NSString *label = normalizedText(field(node,@"label"));
        NSString *value = normalizedText(field(node,@"value"));
        NSString *hint = normalizedText(field(node,@"placeholderValue"));
        NSString *combined = [NSString stringWithFormat:@"%@ %@ %@",label,hint,value];
        BOOL origin = [combined containsString:@"pickup"] || [combined containsString:@"pick up"] || [combined containsString:@"current location"];
        BOOL dest = [combined containsString:@"where to"] || [combined containsString:@"destination"];
        if (origin && pickup) *pickup = frame;
        NSString *content = !value.length ? @"empty" : [value isEqual:hint] ? @"hint" : [value hasPrefix:@"where to"] ? @"where" :
            [value isEqual:@"current location"] ? @"current" : [@[@"ferry building",@"ferry building san francisco"] containsObject:value] ? @"origin" : ([value containsString:@"rental car"] || [value containsString:@"city hall"]) ? @"destination" : @"other";
        NSString *focus = field(node,@"hasKeyboardFocus") ? ([field(node,@"hasKeyboardFocus") boolValue] ? @"focused" : @"inactive") : @"unset";
        [states addObject:[NSString stringWithFormat:@"%@.%@.%@.%@",origin ? @"from" : (dest ? @"to" : @"field"),content,focus,[field(node,@"enabled") boolValue] ? @"enabled" : @"disabled"]];
    }
    return [NSString stringWithFormat:@"%@/%@",keyboard ? @"keyboard" : @"plain",[states componentsJoinedByString:@"/"]];
}

NSString *PublicEditorAction(id root, CGRect *frame) {
    *frame = CGRectZero;
    CGRect pickup = CGRectZero;
    NSString *state = PublicRouteFields(root,&pickup);
    NSArray *parts = [state componentsSeparatedByString:@"/"];
    if (parts.count != 3 || ![parts.firstObject isEqual:@"keyboard"]) return @"blocked";
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) return @"blocked";
    CGRect screen = [(id<Element>)root frame];
    if (CGRectIsEmpty(pickup) || !CGRectContainsRect(screen,pickup) || CGRectGetMinY(pickup)<36 ||
        CGRectGetMaxY(pickup)>screen.size.height*0.48 || pickup.size.width<60 || pickup.size.height<18 ||
        pickup.size.height>100 || screen.size.width >= screen.size.height) return @"layout";
    CGRect clear = CGRectZero;
    BOOL publicOrigin = NO;
    for (NSDictionary *row in page[@"rows"]) {
        NSString *value = normalizedText(row[@"text"]);
        if ([row[@"role"] isEqual:@"field"] && [value hasSuffix:@"ferry building"] && [value containsString:@"pickup"]) publicOrigin = YES;
        if ([value rangeOfString:@"(request ride|book ride|confirm|[$]|payment|order ride|start ride|sign in|log in|verify|cancel ride|ride in progress|on the way|allow access)" options:NSRegularExpressionSearch].location != NSNotFound)
            return @"blocked";
        if (![row[@"role"] isEqual:@"button"]) continue;
        CGRect rect = CGRectMake([row[@"x"] doubleValue],[row[@"y"] doubleValue],[row[@"w"] doubleValue],[row[@"h"] doubleValue]);
        if (CGRectContainsPoint(rect,CGPointMake(CGRectGetMidX(pickup),CGRectGetMidY(pickup)))) return @"overlap";
        if ([@[@"clear",@"clear text",@"clear pickup",@"clear pickup location",@"clear search text",@"clear search",@"clear field"] containsObject:value] && [row[@"enabled"] boolValue]) {
            if (!CGRectIsEmpty(clear)) return @"ambiguous";
            clear = rect;
        }
    }
    if ([parts containsObject:@"from.current.inactive.enabled"] && [parts containsObject:@"to.empty.focused.enabled"]) {
        *frame = pickup;
        return @"focusPickup";
    }
    if ([parts containsObject:@"from.current.focused.enabled"] && [parts containsObject:@"to.empty.inactive.enabled"]) {
        if (CGRectIsEmpty(clear)) return @"noClear";
        if (!CGRectContainsRect(screen,clear) || clear.size.width < 14 || clear.size.width > 66 ||
            clear.size.height < 14 || clear.size.height > 66 ||
            fabs(CGRectGetMidY(clear)-CGRectGetMidY(pickup)) > 12 ||
            fabs(CGRectGetMidX(clear)-CGRectGetMaxX(pickup)) > 55) return @"clearGeometry";
        *frame = clear;
        return @"clearDefault";
    }
    if ([parts containsObject:@"from.empty.focused.enabled"] && [parts containsObject:@"to.empty.inactive.enabled"]) return @"enterPickup";
    if (publicOrigin && [parts containsObject:@"from.origin.inactive.enabled"] && [parts containsObject:@"to.empty.focused.enabled"]) return @"enterDropoff";
    return @"inspect";
}

static CGRect rowFrame(NSDictionary *row) {
    return CGRectMake([row[@"x"] doubleValue],[row[@"y"] doubleValue],[row[@"w"] doubleValue],[row[@"h"] doubleValue]);
}

NSString *PublicSearchResult(id root, BOOL origin, CGRect *target) {
    return PublicResultForStop(root, origin, NO, target);
}

NSString *PublicResultForStop(id root, BOOL origin, BOOL city, CGRect *target) {
    *target = CGRectZero;
    NSString *state = PublicRouteFields(root,NULL);
    NSArray *parts = [state componentsSeparatedByString:@"/"];
    if (parts.count != 3 || ![parts.firstObject isEqual:@"keyboard"] ||
        ![parts containsObject:origin ? @"from.origin.focused.enabled" : @"to.destination.focused.enabled"] ||
        ![parts containsObject:origin ? @"to.empty.inactive.enabled" : @"from.origin.inactive.enabled"]) return @"notQuery";
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) return @"blocked";
    CGRect screen = [(id<Element>)root frame];
    if (screen.size.width >= screen.size.height || !CGPointEqualToPoint(screen.origin,CGPointZero)) return @"layout";
    NSString *term = origin ? @"ferry building san francisco" : city ? @"san francisco city hall" : @"sfo rental car center";
    BOOL query = NO, establishedPickup = NO;
    CGFloat below = 0;
    for (NSDictionary *row in page[@"rows"]) {
        NSString *s = normalizedText(row[@"text"]);
        if ([s rangeOfString:@"(confirm|[$]|request ride|order ride|payment|sign in|verify|book ride|reserve ride|start ride|pay now)" options:NSRegularExpressionSearch].location != NSNotFound) return @"blocked";
        if (![row[@"role"] isEqual:@"field"]) continue;
        if ([s hasSuffix:@"ferry building"] && [s containsString:@"pickup"]) establishedPickup = YES;
        if ([s hasSuffix:term]) query = YES;
        below = MAX(below,CGRectGetMaxY(rowFrame(row)));
    }
    if (!query || below < 60) return @"queryMismatch";
    if (!origin && !establishedPickup) return @"unknownOrigin";
    CGRect found = CGRectZero;
    for (NSDictionary *row in page[@"rows"]) {
        if (![row[@"role"] isEqual:@"button"] || ![row[@"enabled"] boolValue]) continue;
        CGRect area = rowFrame(row);
        if (CGRectGetMinY(area)<below-1 || !CGRectContainsRect(screen,area) || CGRectGetMaxY(area)>screen.size.height*0.69 ||
            area.size.width < 150 || area.size.height<33 || area.size.height>130) continue;
        NSString *s = normalizedText(row[@"text"]);
        BOOL exact = NO;
        for (NSDictionary *child in page[@"rows"]) {
            if (![child[@"role"] isEqual:@"text"] || !CGRectContainsRect(CGRectInset(area,-1,-1),rowFrame(child))) continue;
            NSString *title = normalizedText(child[@"text"]);
            if (origin ? [title isEqual:@"ferry building"] : city ? ([@[@"san francisco city hall",@"city hall"] containsObject:title]) :
                [@[@"sfo rental car center",@"rental car center",@"san francisco international airport rental car center",@"sfo - rental car center"] containsObject:title]) exact = YES;
        }
        if (!exact) continue;
        if (origin && (!containsName(s,@"san francisco") || [s rangeOfString:@"(^|[^0-9])1 (ferry building|embarcadero)" options:NSRegularExpressionSearch].location == NSNotFound)) continue;
        if (!origin && city && (![s containsString:@"san francisco"] || ![s containsString:@"city hall"] ||
             [s rangeOfString:@"(?<![0-9])1 (dr[.]? |doctor )?carlton b[.]? goodlett" options:NSRegularExpressionSearch].location == NSNotFound)) continue;
        if (!origin && !city && (![s containsString:@"rental car center"] ||
            ![s containsString:@"sfo"] || ![s containsString:@"780 n"] || ![s containsString:@"mcdonnell"])) continue;
        if (!CGRectIsEmpty(found)) return @"ambiguous";
        found = area;
    }
    if (CGRectIsEmpty(found)) return @"noResult";
    *target = found;
    return origin ? @"pickedOrigin" : @"pickedDestination";
}

// Waymo's location picker has a separate, disabled ride request control.
// No target is returned once that control is enabled or absent.
NSString *WaymoLocationChoice(id root, CGRect *target) {
    *target = CGRectZero;
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) return @"blocked";
    CGRect screen = [(id<Element>)root frame];
    if (!CGPointEqualToPoint(screen.origin,CGPointZero) || screen.size.width >= screen.size.height) return @"layout";
    NSDictionary *choice = nil;
    CGRect request = CGRectZero;
    BOOL ferry = NO, center = NO, start = NO, end = NO;
    for (NSDictionary *row in page[@"rows"]) {
        NSString *text = normalizedText(row[@"text"]);
        NSString *role = row[@"role"];
        if ([role isEqual:@"text"] && [text hasPrefix:@"payment"] &&
            [text rangeOfString:@"(confirm|add |change|select|set up|update|enter|verify|[$]|failed|issue|error|declined)" options:NSRegularExpressionSearch].location == NSNotFound) continue;
        if ([role isEqual:@"field"] || [text rangeOfString:@"(payment|[$]|reserve|pay now|ride in progress|trip in progress|cancel ride|book ride|order ride|start ride|request car|sign in|verify|log in)" options:NSRegularExpressionSearch].location != NSNotFound) return @"blocked";
        if ([role isEqual:@"text"]) {
            ferry |= [text isEqual:@"ferry building"];
            center |= [@[@"sfo rental car center",@"san francisco international airport rental car center",@"rental car center at sfo"] containsObject:text];
            start |= [text rangeOfString:@"^choose (a |your )?pick.?up( spot| location| point)?$" options:NSRegularExpressionSearch].location != NSNotFound;
            end |= [text rangeOfString:@"^choose (a |your )?drop.?off( spot| location| point)?$" options:NSRegularExpressionSearch].location != NSNotFound;
        }
        if (![role isEqual:@"button"]) continue;
        if ([text containsString:@"request"]) {
            if (![text isEqual:@"request ride"] || !CGRectIsEmpty(request) || ![row[@"known"] boolValue] || [row[@"enabled"] boolValue]) return @"requestActive";
            request = rowFrame(row);
        }
        if ([text hasPrefix:@"confirm"]) {
            if (choice || ![row[@"enabled"] boolValue] || ![@[@"confirm pickup",@"confirm dropoff",@"confirm drop-off"] containsObject:text]) return @"notLocation";
            choice = row;
        }
    }
    if (!choice || CGRectIsEmpty(request)) return @"notPicker";
    BOOL origin = [normalizedText(choice[@"text"]) isEqual:@"confirm pickup"];
    if (origin ? (!ferry || !start || end || center) : (!center || !end || start || ferry)) return @"unverifiedLandmark";
    CGRect frame = rowFrame(choice);
    if (!CGRectContainsRect(screen,frame) || !CGRectContainsRect(screen,request) ||
        CGRectGetWidth(frame)<90 || CGRectGetHeight(frame)<30 || CGRectGetHeight(frame)>90 ||
        CGRectGetMinY(frame)<44 || CGRectGetMaxY(frame)>screen.size.height-16) return @"geometry";
    for (NSDictionary *row in page[@"rows"]) {
        if (row == choice || ![row[@"role"] isEqual:@"button"]) continue;
        if (CGRectIntersectsRect(CGRectInset(frame,2,2),rowFrame(row))) {
            CGRect rect = rowFrame(row);
            if ([normalizedText(row[@"text"]) isEqual:@"request ride"]) {
                if (CGRectEqualToRect(rect,frame)) return @"requestSame";
                if (CGRectContainsPoint(rect,CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame)))) {
                    CGFloat d = MAX(MAX(CGRectGetMinX(rect)-CGRectGetMinX(frame),CGRectGetMaxX(frame)-CGRectGetMaxX(rect)),
                                    MAX(CGRectGetMinY(rect)-CGRectGetMinY(frame),CGRectGetMaxY(frame)-CGRectGetMaxY(rect)));
                    return d >= 44 ? @"requestUnderWide" : (d >= 30 ? @"requestUnderMedium" :
                           (d >= 24 ? @"requestUnder24" : (d >= 18 ? @"requestUnder18" : (d >= 12 ? @"requestUnder12" : @"requestUnderCovered"))));
                }
                return @"requestEdge";
            }
            if (CGRectIntersectsRect(rect,request)) return @"mapBoth";
            return @"otherOverlap";
        }
    }
    *target = frame;
    return origin ? @"locationPickup" : @"locationDropoff";
}

// Inspect the price footer only. Never return a target from an itinerary.
NSString *WaymoItinerary(id root, BOOL city) {
    NSDictionary *page = VisibleRows(root);
    if (page[@"error"]) return nil;
    BOOL request = NO, pickup = NO, dropoff = NO, fromHint = NO, toHint = NO;
    NSMutableSet *prices = [NSMutableSet set];
    NSRegularExpression *usd = [NSRegularExpression regularExpressionWithPattern:@"(?<![a-z0-9])[$][0-9]{1,4}[.][0-9]{2}(?![0-9])" options:0 error:NULL];
    for (NSDictionary *row in page[@"rows"]) {
        NSString *s = normalizedText(row[@"text"]);
        if ([row[@"role"] isEqual:@"field"] || [s rangeOfString:@"(sign in|confirm pickup|confirm drop|choose pickup|choose drop|ride in progress|expired|refresh fare|requesting|on the way|cancel ride|driver assigned|scheduled ride|trip complete|verify|receipt)" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
        if ([row[@"role"] isEqual:@"button"] && [row[@"enabled"] boolValue] && [s hasPrefix:@"request ride"]) request = YES;
        BOOL origin = containsName(s,@"ferry building");
        BOOL hall = containsName(s,@"san francisco city hall") || [s rangeOfString:@"(?<![0-9])1 (dr[.]? |doctor )?carlton b[.]? goodlett( pl| place|$)" options:NSRegularExpressionSearch].location != NSNotFound;
        BOOL airport = containsName(s,@"sfo rental car center") || containsName(s,@"780 n mcdonnell") ||
                           containsName(s,@"780 north mcdonnell") || containsName(s,@"san francisco international airport rental car center");
        if (city ? airport : hall) return nil;
        BOOL destination = city ? hall : airport;
        BOOL isPickup = [s hasPrefix:@"pickup"] || [s hasPrefix:@"pick-up"] || [s hasPrefix:@"from "];
        BOOL isDrop = [s hasPrefix:@"dropoff"] || [s hasPrefix:@"drop-off"] || [s hasPrefix:@"drop off"] || [s hasPrefix:@"to "] || [s hasPrefix:@"destination"];
        if ((isPickup && destination) || (isDrop && origin)) return nil;
        pickup |= origin && isPickup;
        dropoff |= destination && isDrop;
        fromHint |= origin;
        toHint |= destination;
        if (![s containsString:@"$"]) continue;
        if ([s rangeOfString:@"(save|discount|credit|original|off |fee|tax|balance|tip|per |plus |promo|starting|from |range)" options:NSRegularExpressionSearch].location != NSNotFound) return nil;
        NSArray *matches = [usd matchesInString:s options:0 range:NSMakeRange(0,s.length)];
        if (matches.count != 1) return nil;
        NSRange range = [(NSTextCheckingResult *)matches.firstObject range];
        if (CGRectGetMidY(rowFrame(row)) < [(id<Element>)root frame].size.height * 0.48) return nil;
        [prices addObject:[s substringWithRange:range]];
    }
    if (!request || prices.count != 1 || !fromHint || !toHint) return nil;
    BOOL directed = (pickup && dropoff) || [WaymoStopLayout(root,city) isEqual:@"matchedRows"];
    return [(directed ? @"bound:" : @"preview.waymo.twoLandmarks.oneClassPrice|") stringByAppendingString:prices.anyObject];
}

// Reopen the editor from a public estimate or an unfinished spot picker.
// Require a distinct top-left Back control far from the ride request button.
NSString *WaymoPreviewBack(id root, BOOL city, CGRect *target) {
    *target = CGRectZero;
    CGRect ignored;
    NSString *picker = WaymoLocationChoice(root,&ignored);
    if (![@[@"requestUnderCovered",@"requestSame",@"locationPickup"] containsObject:picker] &&
        (![WaymoItinerary(root,!city) hasPrefix:@"bound:"] || WaymoItinerary(root,city))) return @"notOtherRoute";
    NSArray *rows = VisibleRows(root)[@"rows"];
    CGRect back = CGRectZero;
    BOOL distant = NO;
    for (NSDictionary *row in rows) {
        NSString *s = normalizedText(row[@"text"]);
        if ([row[@"role"] isEqual:@"button"] && [s hasPrefix:@"request ride"]) {
            if (distant || CGRectGetMinY(rowFrame(row)) < [(id<Element>)root frame].size.height*0.65) return @"unsafe";
            distant = YES;
        }
        if (![row[@"role"] isEqual:@"button"] || ![s isEqual:@"back"] || ![row[@"enabled"] boolValue]) continue;
        if (!CGRectIsEmpty(back)) return @"ambiguous";
        back = rowFrame(row);
    }
    if (!distant || CGRectGetMaxX(back)>135 || CGRectGetMaxY(back)>160 || CGRectGetMinY(back)<25 || CGRectGetWidth(back)<25 ||
        CGRectGetHeight(back)<25 || !CGRectContainsRect([(id<Element>)root frame],back)) return @"noBack";
    for (NSDictionary *row in rows) {
        if (![row[@"role"] isEqual:@"button"] || [normalizedText(row[@"text"]) isEqual:@"back"]) continue;
        if (CGRectIntersectsRect(back,rowFrame(row))) return @"overlap";
    }
    *target = back;
    return @"back";
}

// On this picker the inaccessible, disabled Request ride may still be in
// the tree. A position from that tree alone never authorizes an event.
NSString *VisibleWaymoPickup(id root, NSArray<NSDictionary *> *lines, CGRect *target) {
    *target = CGRectZero;
    CGRect ignored;
    NSString *state = WaymoLocationChoice(root,&ignored);
    if (![@[@"requestUnderCovered",@"requestSame",@"locationPickup"] containsObject:state]) return state;
    CGRect screen = [(id<Element>)root frame];
    CGRect frame = CGRectZero;
    NSArray *rows = VisibleRows(root)[@"rows"];
    for (NSDictionary *item in rows) {
        if (![item[@"role"] isEqual:@"button"] || ![normalizedText(item[@"text"]) isEqual:@"confirm pickup"]) continue;
        if (![item[@"known"] boolValue] || ![item[@"enabled"] boolValue] || !CGRectIsEmpty(frame)) return @"ambiguous";
        frame = rowFrame(item);
    }
    if (CGRectIsEmpty(frame) || CGRectGetMidY(frame) < 0.60 * screen.size.height) return @"noPickup";
    for (NSDictionary *item in rows) {
        if (![item[@"role"] isEqual:@"button"]) continue;
        NSString *label = normalizedText(item[@"text"]);
        if ([label isEqual:@"confirm pickup"]) continue;
        if ([label isEqual:@"request ride"] && [item[@"known"] boolValue] && ![item[@"enabled"] boolValue]) continue;
        if (CGRectIntersectsRect(frame,rowFrame(item))) return @"overlap";
    }
    BOOL ferry = NO, heading = NO, confirm = NO;
    for (NSDictionary *item in lines) {
        NSString *s = normalizedText(item[@"label"]);
        if ([s rangeOfString:@"(request|[$]|book |reserve|order |pay now|confirm ride|start ride|confirm trip|cancel ride|sign in|verify)" options:NSRegularExpressionSearch].location != NSNotFound) return @"conflict";
        ferry |= [s isEqual:@"ferry building"];
        heading |= [s rangeOfString:@"^choose (a |your )?pick.?up( spot| location| point)?$" options:NSRegularExpressionSearch].location != NSNotFound;
        CGPoint p = CGPointMake([item[@"x"] doubleValue]*screen.size.width,(1-[item[@"y"] doubleValue])*screen.size.height);
        if (![s isEqual:@"confirm pickup"]) {
            if (CGRectContainsPoint(frame,p) || [s hasPrefix:@"confirm"]) return @"conflict";
            continue;
        }
        if (confirm || !CGRectContainsPoint(CGRectInset(frame,8,6),p) ||
            fabs(p.x-CGRectGetMidX(frame)) > 14 || fabs(p.y-CGRectGetMidY(frame)) > 9) return @"misaligned";
        confirm = YES;
    }
    if (!confirm) return @"noLabel";
    if (!ferry) return @"noLandmark";
    if (!heading) return @"noHeading";
    *target = frame;
    return @"visiblePickup";
}

// A stop title and its control must belong to the same accessibility
// subtree. Ignore the duplicate map titles and the separate timing panel.
static NSUInteger stopGroup(id node, CGRect screen, BOOL city, NSUInteger depth, NSUInteger *budget, NSUInteger *groups) {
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
            if ([label isEqual:@"ferry building"]) mask |= 4;
            if (city ? [label isEqual:@"san francisco city hall"] : [@[@"sfo rental car center",@"san francisco international airport rental car center",@"rental car center at sfo"] containsObject:label]) mask |= 8;
        }
    }
    NSArray *children = field(node,@"children");
    if ([children isKindOfClass:NSArray.class]) for (id child in children) {
        mask |= stopGroup(child,screen,city,depth+1,budget,groups);
        if (!*budget) return 0;
    }
    if (mask == 5 || mask == 10 || mask == 6 || mask == 9) *groups |= 1u << mask;
    return mask;
}

NSString *WaymoStopLayout(id root, BOOL city) {
    NSUInteger budget = 1600, groups = 0;
    NSUInteger found = stopGroup(root,[(id<Element>)root frame],city,0,&budget,&groups);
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
        BOOL origin = [s isEqual:@"ferry building"];
        BOOL destination = city ? [s isEqual:@"san francisco city hall"] : [@[@"sfo rental car center",@"san francisco international airport rental car center",@"rental car center at sfo"] containsObject:s];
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

NSString *PublicDestinationFocus(id root, BOOL city, CGRect *target) {
    *target = CGRectZero;
    NSArray *fields = [PublicRouteFields(root,NULL) componentsSeparatedByString:@"/"];
    if (fields.count!=3 || ![fields.firstObject isEqual:@"plain"] ||
        ![fields containsObject:@"from.origin.inactive.enabled"] ||
        ![fields containsObject:@"to.destination.inactive.enabled"]) return @"notEditor";
    CGRect screen = [(id<Element>)root frame], area = CGRectZero;
    NSArray *rows = VisibleRows(root)[@"rows"];
    BOOL pickup = NO;
    for (NSDictionary *row in rows) {
        NSString *s = normalizedText(row[@"text"]);
        if ([s rangeOfString:@"(request|book |confirm|[$]|payment|order ride|start ride|sign in|verify|cancel ride|ride in progress|allow access)" options:NSRegularExpressionSearch].location != NSNotFound) return @"blocked";
        if (![row[@"role"] isEqual:@"field"]) continue;
        if ([s containsString:@"pickup"] && [s hasSuffix:@"ferry building"]) pickup = YES;
        if ([s hasSuffix:city ? @"san francisco city hall" : @"sfo rental car center"]) area = rowFrame(row);
    }
    if (!pickup || CGRectIsEmpty(area)) return @"otherDestination";
    if (screen.size.width>=screen.size.height || CGRectGetMinY(area)<40 || CGRectGetMaxY(area)>screen.size.height*0.48 ||
        area.size.width<80 || area.size.height<18 || area.size.height>95 || !CGRectContainsRect(screen,area)) return @"layout";
    for (NSDictionary *row in rows) {
        if ([row[@"role"] isEqual:@"button"] && CGRectContainsPoint(rowFrame(row),CGPointMake(CGRectGetMidX(area),CGRectGetMidY(area)))) return @"overlap";
    }
    *target = area;
    return @"focusDestination";
}

// A personalized search greeting can be visible before the app exposes
// its button title. Avoid treating a recent stop as a configured trip.
NSString *VisualDestinationSearch(id root, NSArray<NSDictionary *> *lines, CGRect *target) {
    *target = CGRectZero;
    CGRect screen = [(id<Element>)root frame], ignored;
    NSString *ax = DestinationSearch(root,&ignored);
    if (![@[@"unknown",@"destination"] containsObject:ax] || CGRectIsEmpty(screen) ||
        !CGPointEqualToPoint(screen.origin,CGPointZero) || screen.size.width >= screen.size.height) return @"notHome";
    CGPoint label = CGPointZero;
    BOOL home = NO, work = NO, arrival = NO, trip = NO, car = NO;
    for (NSDictionary *line in lines) {
        NSString *s = normalizedText(line[@"label"]);
        double x = [line[@"x"] doubleValue], y = 1-[line[@"y"] doubleValue];
        if ([s rangeOfString:@"(request|[$]|confirm|order ride|book |pay now|payment|ride in progress|sign in|verify|allow access)" options:NSRegularExpressionSearch].location!=NSNotFound) return @"conflict";
        home |= [s isEqual:@"add home"] && y>.30 && y<.60;
        work |= [s isEqual:@"add work"] && y>.30 && y<.60;
        arrival |= [s hasPrefix:@"your car can arrive"] && y<.30;
        trip |= [s isEqual:@"my trip"] && y > .75;
        car |= [s isEqual:@"my car"] && y > .75;
        if ([s rangeOfString:@"^where to(,? [a-z'’ -]{1,30})?[?]$" options:NSRegularExpressionSearch].location==NSNotFound) continue;
        if (!isfinite(x) || !isfinite(y) || x<.21 || x>.64 || y<.24 || y>.45 || !CGPointEqualToPoint(label,CGPointZero)) return @"ambiguous";
        label = CGPointMake(x*screen.size.width,y*screen.size.height);
    }
    if (CGPointEqualToPoint(label,CGPointZero)) return @"noGreeting";
    // The availability headline changes with demand. Require corroboration
    // from two independent controls before using a visual search label.
    BOOL context = (home && work) || ((home || work) && (arrival || (trip && car)));
    if (!context) return @"noHomeContext";
    CGRect spot = CGRectMake(label.x-10,label.y-8,20,16);
    for (NSDictionary *item in VisibleRows(root)[@"rows"]) {
        if (![item[@"role"] isEqual:@"button"] || !CGRectIntersectsRect(spot,rowFrame(item))) continue;
        NSString *s = normalizedText(item[@"text"]);
        if (![item[@"enabled"] boolValue] || !([s hasPrefix:@"where to"] || [s isEqual:@"search destination"] ||
            [s isEqual:@"search"]) || !CGRectContainsRect(rowFrame(item),spot)) return @"conflict";
    }
    *target = spot;
    return @"visibleSearch";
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
