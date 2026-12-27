#import "ClockPolicy.h"

static NSString *durationUnit(NSString *name) {
    NSString *key = name.lowercaseString;
    if ([@[@"h",@"hr",@"hrs",@"hour",@"hours"] containsObject:key]) return @"Hours";
    if ([@[@"m",@"min",@"mins",@"minute",@"minutes"] containsObject:key]) return @"Minutes";
    if ([@[@"s",@"sec",@"secs",@"second",@"seconds"] containsObject:key]) return @"Seconds";
    return nil;
}

// The English AX names distinguish the idle timer from Stopwatch. Fail closed
// on missing or contradictory evidence, including an unrecognized locale.
NSDictionary<NSNumber *, NSDictionary *> *ClockTimerActions(NSArray<NSDictionary *> *rows, NSInteger seconds) {
    NSDictionary *targets = @{@"Hours":@(seconds/3600),@"Minutes":@(seconds/60%60),@"Seconds":@(seconds%60)};
    NSMutableDictionary *indices = [NSMutableDictionary new];
    NSNumber *start = nil;
    BOOL selected = NO, running = NO, ready = YES;
    for (NSUInteger i=0; i<rows.count; i++) {
        NSDictionary *row = rows[i];
        NSString *text = row[@"text"];
        if ([row[@"role"] isEqual:@"tab"] && [row[@"selected"] boolValue]) {
            if (![text isEqual:@"Timers"] || selected) return @{};
            selected = YES;
        }
        if ([text rangeOfString:@"\\b(pause|resume|remaining)\\b|^[0-9]{1,2}:[0-9]{2}(:[0-9]{2})?$"
                        options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location != NSNotFound) running = YES;
        if ([row[@"role"] isEqual:@"button"] && [text isEqual:@"Start"]) {
            if (start || [row[@"type"] integerValue] != 9 || ![row[@"label"] isEqual:text]) return @{};
            start = @(i);
        }
        if (![row[@"role"] isEqual:@"picker"]) continue;
        NSString *label = durationUnit(row[@"label"]), *unit = durationUnit(row[@"unit"]);
        NSString *component = unit ?: label;
        if (!component || indices[component] || (label && unit && ![label isEqual:unit]) ||
            ([row[@"unit"] length] && !unit) || [row[@"type"] integerValue] != 39 ||
            !row[@"current"] || [row[@"current"] integerValue] >= ([component isEqual:@"Hours"] ? 24 : 60)) return @{};
        indices[component] = @(i);
        if (![targets[component] isEqual:row[@"current"]]) ready = NO;
    }
    if (!selected || indices.count != targets.count) return @{};
    BOOL authorized = seconds > 0 && seconds < 86400 && start && !running;
    NSMutableDictionary *actions = [NSMutableDictionary new];
    for (NSString *component in indices) {
        NSNumber *index = indices[component];
        NSDictionary *row = rows[index.unsignedIntegerValue];
        NSMutableDictionary *info = [@{@"component":component,@"key":component,
            @"text":[NSString stringWithFormat:@"%@ · %@",component,row[@"current"]]} mutableCopy];
        if (authorized) {
            info[@"desired"] = targets[component];
            if (![targets[component] isEqual:row[@"current"]]) info[@"navigation"] = @"adjust";
        }
        actions[index] = info.copy;
    }
    if (authorized && ready && [rows[start.unsignedIntegerValue][@"enabled"] boolValue])
        actions[start] = @{@"navigation":@"startTimer"};
    return actions.copy;
}
