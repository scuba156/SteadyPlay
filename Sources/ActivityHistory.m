#import "ActivityHistory.h"

static NSString *const entriesKey = @"RecentActivity";
static const NSUInteger entryLimit = 25;

static NSArray<NSString *> *removed_sources(NSDictionary<NSString *, NSString *> *old,
                                            NSDictionary<NSString *, NSString *> *current)
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *identifier in old) {
        if (!current[identifier]) {
            [names addObject:old[identifier]];
        }
    }
    return [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

@implementation ActivityHistory {
    NSUserDefaults *_defaults;
    // Only the monitoring queue updates these observations.
    NSDictionary<NSString *, NSString *> *_sources;
    AWDLState _state;
    NSString *_error;
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults
{
    self = [super init];
    if (self) {
        _defaults = defaults;
        _sources = @{};
        _state = AWDLUnavailable;
    }
    return self;
}

- (NSArray<NSDictionary<NSString *, id> *> *)entries
{
    return [_defaults arrayForKey:entriesKey] ?: @[];
}

- (void)recordMessages:(NSArray<NSString *> *)messages
{
    if (messages.count) {
        NSDate *date = [NSDate date];
        NSMutableArray *entries = [self.entries mutableCopy];
        for (NSString *message in messages) {
            [entries insertObject:@{@"date": date, @"message": message} atIndex:0];
        }
        if (entries.count > entryLimit) {
            [entries removeObjectsInRange:NSMakeRange(entryLimit, entries.count - entryLimit)];
        }
        [_defaults setObject:entries forKey:entriesKey];
    }
}

- (void)recordMessage:(NSString *)message
{
    [self recordMessages:@[message]];
}

- (void)recordSources:(NSDictionary<NSString *, NSString *> *)sources
                state:(AWDLState)state
               action:(AWDLAction)action
               reason:(NSString *)reason
                error:(NSString *)error
{
    NSMutableArray<NSString *> *messages = [NSMutableArray array];
    if (sources) {
        NSArray<NSString *> *stopped = removed_sources(_sources, sources);
        NSArray<NSString *> *started = removed_sources(sources, _sources);
        if (stopped.count) {
            [messages addObject:[@"No longer detected · " stringByAppendingString:[stopped componentsJoinedByString:@" + "]]];
        }
        if (started.count) {
            [messages addObject:[@"Detected · " stringByAppendingString:[started componentsJoinedByString:@" + "]]];
        }
        _sources = [sources copy];
    }

    if (action != AWDLNoChange) {
        NSString *status = action == AWDLBringUp ? @"Nearby Apple connections restored"
            : _state == AWDLDown ? @"Nearby Apple connections paused again" : @"Nearby Apple connections paused";
        [messages addObject:[NSString stringWithFormat:@"%@ · %@", status, reason ?: @"SteadyPlay"]];
    } else if (_state != AWDLUnavailable && state != AWDLUnavailable && _state != state) {
        [messages addObject:state == AWDLUp ? @"Nearby Apple connections on · Observed"
                                             : @"Nearby Apple connections paused · Observed"];
    }
    if (error && ![error isEqualToString:_error]) {
        [messages addObject:[@"AWDL control error · " stringByAppendingString:error]];
    }
    _state = state;
    _error = [error copy];

    [self recordMessages:messages];
}

@end
