#import "TrafficMonitor.h"
#import "StreamMonitor.h"
#import "TrafficPolicy.h"
#import <AppKit/AppKit.h>
#include <libproc.h>
#include <sys/proc_info.h>
#include <unistd.h>

@interface TrafficObservation : NSObject {
@public
    TrafficSignal signal;
}
@end

@implementation TrafficObservation
@end

@interface TrafficProcess : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *path;
@end

@implementation TrafficProcess
@end

static BOOL uses_low_bandwidth(NSString *identifier)
{
    return [identifier.lowercaseString hasPrefix:@"com.teamviewer.teamviewer"];
}

static BOOL is_local_helper(pid_t pid)
{
    struct proc_bsdinfo info = {0};
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) == sizeof(info) &&
           (info.pbi_uid == getuid() || info.pbi_uid == 0);
}

static void add_process(NSMutableDictionary<NSNumber *, TrafficProcess *> *processes,
                        NSNumber *pid, NSString *identifier, NSString *path)
{
    TrafficProcess *process = [TrafficProcess new];
    process.identifier = identifier;
    process.path = path;
    processes[pid] = process;
}

static NSDictionary<NSString *, NSSet<NSNumber *> *> *running_app_pids(
    NSArray<NSRunningApplication *> *apps, NSSet<NSString *> *identifiers)
{
    NSMutableDictionary<NSString *, NSMutableSet<NSNumber *> *> *running = [NSMutableDictionary dictionary];
    if (identifiers.count) {
        for (NSRunningApplication *app in apps) {
            NSString *identifier = app.bundleIdentifier;
            if (identifier && [identifiers containsObject:identifier] && !app.terminated &&
                app.processIdentifier > 0) {
                NSMutableSet<NSNumber *> *instances = running[identifier];
                if (!instances) {
                    instances = [NSMutableSet set];
                    running[identifier] = instances;
                }
                [instances addObject:@(app.processIdentifier)];
            }
        }
    }
    return running;
}

static NSDictionary<NSNumber *, TrafficProcess *> *app_processes(
    NSArray<NSRunningApplication *> *apps, NSDictionary<NSString *, NSSet<NSNumber *> *> *running)
{
    NSMutableDictionary<NSNumber *, TrafficProcess *> *pids = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *roots = [NSMutableDictionary dictionary];
    for (NSRunningApplication *app in apps) {
        NSString *identifier = app.bundleIdentifier;
        NSNumber *pid = @(app.processIdentifier);
        if (identifier && [running[identifier] containsObject:pid]) {
            NSString *path = app.bundleURL.path;
            NSString *relativePath = @"Main Process";
            if (path.length) {
                roots[[path stringByAppendingString:@"/"]] = identifier;
                NSString *root = [path.stringByResolvingSymlinksInPath stringByAppendingString:@"/"];
                roots[root] = identifier;
                NSString *executable = app.executableURL.path.stringByResolvingSymlinksInPath;
                if ([executable hasPrefix:root]) {
                    relativePath = [executable substringFromIndex:root.length];
                }
            }
            add_process(pids, pid, identifier, relativePath);
        }
    }
    // App bundles can contain launch services that run under root.
    if (roots.count) {
        NSArray<NSString *> *prefixes = [roots.allKeys sortedArrayUsingComparator:^(NSString *first, NSString *second) {
            return first.length > second.length ? NSOrderedAscending :
                first.length < second.length ? NSOrderedDescending : NSOrderedSame;
        }];
        enumerate_process_paths(YES, ^BOOL(pid_t pid, const char *path) {
            if (!pids[@(pid)]) {
                NSString *executable = [NSString stringWithUTF8String:path];
                for (NSString *prefix in prefixes) {
                    if ([executable hasPrefix:prefix]) {
                        if (is_local_helper(pid)) {
                            add_process(pids, @(pid), roots[prefix], [executable substringFromIndex:prefix.length]);
                        }
                        break;
                    }
                }
            }
            return NO;
        });
    }
    return pids;
}

NSArray<NSString *> *running_app_process_paths(NSString *identifier)
{
    NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:identifier];
    NSDictionary<NSString *, NSSet<NSNumber *> *> *running = running_app_pids(apps, [NSSet setWithObject:identifier]);
    NSDictionary<NSNumber *, TrafficProcess *> *processes = app_processes(apps, running);
    NSMutableSet<NSString *> *paths = [NSMutableSet set];
    for (TrafficProcess *process in processes.objectEnumerator) {
        [paths addObject:process.path];
    }
    return paths.allObjects;
}

static BOOL same_selection(NSArray<NSString *> *first, NSArray<NSString *> *second)
{
    return [(first ?: @[]) isEqualToArray:(second ?: @[])];
}

static NSDictionary<NSString *, NSNumber *> *received_bytes(NSData *data, NSDictionary<NSNumber *, NSString *> *pids)
{
    NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!output) {
        output = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    }
    NSMutableDictionary<NSString *, NSNumber *> *bytes = [NSMutableDictionary dictionary];
    __block unsigned samples = 0;
    [output enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        (void)stop;
        const char *text = line.UTF8String;
        if (traffic_sample_header(text)) {
            samples++;
            [bytes removeAllObjects];
        } else if (samples >= 2) {
            int pid;
            uint64_t received;
            if (traffic_sample_row(text, &pid, &received)) {
                NSString *identifier = pids[@(pid)];
                if (identifier) {
                    uint64_t total = [bytes[identifier] unsignedLongLongValue];
                    bytes[identifier] = @(received > UINT64_MAX - total ? UINT64_MAX : total + received);
                }
            }
        }
    }];
    // The first nettop sample is a baseline even when deltas are requested.
    return samples >= 2 ? bytes : nil;
}

// All sampling state is owned by the AWDL monitoring queue.
@implementation TrafficMonitor {
    dispatch_queue_t _queue;
    NSTask *_task;
    NSTimeInterval _retryAt;
    NSDictionary<NSString *, NSSet<NSNumber *> *> *_running;
    NSDictionary<NSString *, NSArray<NSString *> *> *_selected;
    NSMutableDictionary<NSString *, TrafficObservation *> *_observations;
}

- (instancetype)initWithQueue:(dispatch_queue_t)queue
{
    self = [super init];
    if (self) {
        _queue = queue;
        _observations = [NSMutableDictionary dictionary];
        _lastReceivedBytes = @{};
    }
    return self;
}

- (NSDictionary<NSString *, NSString *> *)refreshWithRunningApplications:(NSArray<NSRunningApplication *> *)apps
                                                            watchedApps:(NSDictionary<NSString *, NSString *> *)watched
                                                       selectedProcesses:(NSDictionary<NSString *, NSArray<NSString *> *> *)selected
{
    NSSet<NSString *> *identifiers = [NSSet setWithArray:watched.allKeys ?: @[]];
    NSDictionary<NSString *, NSSet<NSNumber *> *> *running = running_app_pids(apps, identifiers);
    if (!running.count) {
        [self stop];
        return @{};
    }

    for (NSString *identifier in _observations.allKeys) {
        if (![_running[identifier] isEqual:running[identifier]] ||
            !same_selection(_selected[identifier], selected[identifier])) {
            [_observations removeObjectForKey:identifier];
        }
    }
    _running = [running copy];
    _selected = [selected copy];

    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!_task && now >= _retryAt) {
        NSDictionary<NSNumber *, TrafficProcess *> *processes = app_processes(apps, _running);
        NSMutableDictionary<NSNumber *, NSString *> *pids = [NSMutableDictionary dictionary];
        for (NSNumber *pid in processes) {
            TrafficProcess *process = processes[pid];
            NSArray *selection = selected[process.identifier];
            if (!selection.count || [selection containsObject:process.path]) {
                pids[pid] = process.identifier;
            }
        }
        [self startSampleWithProcesses:pids];
    }
    NSMutableDictionary<NSString *, NSString *> *active = [NSMutableDictionary dictionary];
    for (NSString *identifier in _observations) {
        TrafficObservation *observation = _observations[identifier];
        if (traffic_stream_active(observation->signal, now)) {
            active[identifier] = watched[identifier];
        }
    }
    return active;
}

- (void)startSampleWithProcesses:(NSDictionary<NSNumber *, NSString *> *)pids
{
    if (!pids.count) {
        _lastReceivedBytes = @{};
        return;
    }

    NSMutableArray<NSString *> *arguments = [NSMutableArray arrayWithArray:
        @[@"-n", @"-x", @"-d", @"-P", @"-L", @"2", @"-s", @"1", @"-J", @"bytes_in"]];
    for (NSNumber *pid in pids) {
        [arguments addObjectsFromArray:@[@"-p", pid.stringValue]];
    }
    NSPipe *output = [NSPipe pipe];
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/nettop"];
    task.arguments = arguments;
    task.standardOutput = output;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:NULL]) {
        [self sampleUnavailable];
        return;
    }
    _task = task;
    NSDictionary<NSString *, NSSet<NSNumber *> *> *startedFor = _running;
    NSDictionary<NSString *, NSArray<NSString *> *> *startedSelection = _selected;
    NSSet<NSString *> *sampled = [NSSet setWithArray:pids.allValues];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSData *data = [output.fileHandleForReading readDataToEndOfFile];
        [task waitUntilExit];
        NSDictionary<NSString *, NSNumber *> *summary = task.terminationStatus == 0 ? received_bytes(data, pids) : nil;
        dispatch_async(self->_queue, ^{
            if (self->_task != task) {
                return;
            }
            self->_task = nil;
            if (!summary) {
                [self sampleUnavailable];
                return;
            }
            self->_unavailable = NO;
            NSMutableDictionary<NSString *, NSNumber *> *samples = [NSMutableDictionary dictionary];
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            for (NSString *identifier in startedFor) {
                if ([startedFor[identifier] isEqual:self->_running[identifier]] &&
                    same_selection(startedSelection[identifier], self->_selected[identifier])) {
                    TrafficObservation *observation = self->_observations[identifier];
                    if (!observation) {
                        observation = [TrafficObservation new];
                        self->_observations[identifier] = observation;
                    }
                    NSNumber *received = summary[identifier] ?: @0;
                    if ([sampled containsObject:identifier]) {
                        samples[identifier] = received;
                    }
                    traffic_update(&observation->signal, received.unsignedLongLongValue, now,
                                   uses_low_bandwidth(identifier));
                }
            }
            self->_lastReceivedBytes = [samples copy];
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), _queue, ^{
        if (self->_task == task && task.running) {
            [task terminate];
        }
    });
}

- (void)sampleUnavailable
{
    _unavailable = YES;
    _lastReceivedBytes = @{};
    _retryAt = NSProcessInfo.processInfo.systemUptime + 5;
}

- (void)stop
{
    if (_task.running) {
        [_task terminate];
    }
    _task = nil;
    _running = nil;
    _selected = nil;
    [_observations removeAllObjects];
    _lastReceivedBytes = @{};
    _retryAt = 0;
    _unavailable = NO;
}

@end
