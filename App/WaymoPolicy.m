#import "WaymoPolicy.h"
#import <CoreGraphics/CoreGraphics.h>

@protocol WaymoElement <NSObject>
- (NSUInteger)elementType;
- (CGRect)frame;
- (id)label;
@end

static NSString *normalizedText(id raw) {
    if ([raw isKindOfClass:NSAttributedString.class]) raw = [raw string];
    if (![raw isKindOfClass:NSString.class] || [raw length] > 480) return @"";
    return [[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
}

static BOOL matches(NSString *text, NSString *pattern) {
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

BOOL WaymoPickupAuthorized(NSString *bundle, NSSet *selections) {
    return [bundle isEqual:@"com.waymo.client"] && selections.count == 2 &&
           [selections containsObject:@"pickupQuery"] && [selections containsObject:@"dropoffQuery"];
}

// A narrow capability for a location-only sheet. Waymo leaves the disabled
// booking CTA in the tree behind this button. Any other overlap still vetoes it.
id WaymoPickupChoice(NSArray *rows, NSArray *sources, NSString *pickup, id *covered) {
    *covered = nil;
    if (rows.count != sources.count || !normalizedText(pickup).length) return nil;
    id choice = nil, request = nil;
    CGRect heading = CGRectZero, place = CGRectZero;
    for (NSUInteger i=0; i<rows.count; i++) {
        NSDictionary *row = rows[i];
        id<WaymoElement> node = sources[i];
        NSString *s = normalizedText(row[@"text"]);
        if ([s isEqual:@"request ride"]) {
            if (![row[@"known"] boolValue] || [row[@"enabled"] boolValue]) return nil;
            if (node.elementType == 9) {
                if (request) return nil;
                request = node;
            } else if (node.elementType != 48) return nil;
        } else if ([s isEqual:@"confirm pickup"]) {
            if (node.elementType == 9) {
                if (choice || ![row[@"enabled"] boolValue] || ![node respondsToSelector:@selector(label)] ||
                    ![normalizedText(node.label) isEqual:s]) return nil;
                choice = node;
            } else if (node.elementType != 48) return nil;
        } else if (node.elementType == 48 && [s isEqual:normalizedText(pickup)]) {
            if (!CGRectIsEmpty(place)) return nil;
            place = node.frame;
        } else if (node.elementType == 48 && matches(s,@"^choose (a |your )?pick[ -]?up( spot| location| point)?$")) {
            if (!CGRectIsEmpty(heading)) return nil;
            heading = node.frame;
        } else if (matches(s,@"[$€£]|\\b(confirm|request|book|reserve|pay now|buy|purchase|order|start ride|cancel|checkout|submit|choose dropoff|payment failed)\\b")) return nil;
    }
    if (!choice || !request || CGRectIsEmpty(heading) || CGRectIsEmpty(place)) return nil;
    CGRect button = [(id<WaymoElement>)choice frame], under = [(id<WaymoElement>)request frame];
    if (CGRectGetMinY(place) < CGRectGetMaxY(heading)-2 || CGRectGetMinY(place)-CGRectGetMaxY(heading) > 36 ||
        fabs(CGRectGetMidX(place)-CGRectGetMidX(heading)) > 36 || CGRectGetMaxY(place) >= CGRectGetMinY(button) ||
        button.size.width < 100 || button.size.height < 32 || button.size.height > 90 ||
        !CGRectContainsRect(under,CGRectInset(button,3,3)) ||
        fabs(CGRectGetMidX(button)-CGRectGetMidX(under)) > 8 ||
        fabs(CGRectGetMidY(button)-CGRectGetMidY(under)) > 8) return nil;
    *covered = request;
    return choice;
}

// Vision is a veto, never the source of a target or coordinates.
BOOL VisibleLocationChoice(NSArray *lines, NSDictionary *page, NSDictionary *action, NSString *pickup) {
    if (![action[@"locationOnly"] boolValue] || ![action[@"navigation"] isEqual:@"tap"] ||
        ![normalizedText(action[@"text"]) isEqual:@"confirm pickup"]) return NO;
    CGRect frame = CGRectMake([action[@"x"] doubleValue],[action[@"y"] doubleValue],
                              [action[@"w"] doubleValue],[action[@"h"] doubleValue]);
    CGFloat width = [page[@"width"] doubleValue], height = [page[@"height"] doubleValue];
    CGPoint title = CGPointZero, place = CGPointZero;
    BOOL confirmed = NO;
    for (NSDictionary *line in lines) {
        NSString *s = normalizedText(line[@"label"]);
        CGPoint p = CGPointMake([line[@"x"] doubleValue]*width,(1-[line[@"y"] doubleValue])*height);
        if (matches(s,@"[$€£]|\\b(request|book|reserve|order|pay|buy|submit|start ride|cancel|sign in|verify|password|checkout)\\b")) return NO;
        if ([line[@"confidence"] doubleValue] < 0.85) {
            if (CGRectContainsPoint(frame,p)) return NO;
            continue;
        }
        if ([s isEqual:@"confirm pickup"]) {
            if (confirmed || !CGRectContainsPoint(CGRectInset(frame,8,5),p) ||
                fabs(p.x-CGRectGetMidX(frame)) > 16 || fabs(p.y-CGRectGetMidY(frame)) > 10) return NO;
            confirmed = YES;
        } else if (CGRectContainsPoint(frame,p) || [s containsString:@"confirm"]) return NO;
        else if (matches(s,@"^choose (a |your )?pick[ -]?up( spot| location| point)?$")) title = p;
        else if ([s isEqual:normalizedText(pickup)] && p.y > place.y) place = p;
    }
    return confirmed && title.y > 0 && place.y > title.y && place.y-title.y < 70 &&
           fabs(title.x-place.x) < 40 && place.y < CGRectGetMinY(frame);
}
