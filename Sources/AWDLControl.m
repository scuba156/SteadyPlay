#import "AWDLControl.h"
#include <ifaddrs.h>
#include <net/if.h>

static AWDLState current_state(void)
{
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) != 0) {
        return AWDLUnavailable;
    }
    AWDLState state = AWDLUnavailable;
    for (const struct ifaddrs *entry = interfaces; entry; entry = entry->ifa_next) {
        if (strcmp(entry->ifa_name, "awdl0") == 0) {
            state = (entry->ifa_flags & IFF_UP) ? AWDLUp : AWDLDown;
            break;
        }
    }
    freeifaddrs(interfaces);
    return state;
}

static NSString *run_action(AWDLAction action)
{
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/sudo"];
    task.arguments = @[@"-n", @"-k", @"/sbin/ifconfig", @"awdl0",
                       action == AWDLBringUp ? @"up" : @"down"];
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = output;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        return error.localizedDescription;
    }
    NSData *message = [output.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus == 0) {
        return nil;
    }
    NSString *detail = [[[NSString alloc] initWithData:message encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return detail.length ? detail
        : [NSString stringWithFormat:@"ifconfig exited with status %d.", task.terminationStatus];
}

@implementation AWDLControl {
    NSURL *_directory;
    NSURL *_marker;
    AWDLAction _failedAction;
    NSTimeInterval _retryAt;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/SteadyPlay"];
        _directory = [NSURL fileURLWithPath:path isDirectory:YES];
        _marker = [_directory URLByAppendingPathComponent:@"restore-awdl"];
        _state = AWDLUnavailable;
        _restorePending = [NSFileManager.defaultManager fileExistsAtPath:_marker.path];
    }
    return self;
}

- (BOOL)saveRestoreMarker:(NSError **)error
{
    BOOL created = [NSFileManager.defaultManager createDirectoryAtURL:_directory
        withIntermediateDirectories:YES attributes:nil error:error];
    return created && [[@"up\n" dataUsingEncoding:NSUTF8StringEncoding]
        writeToURL:_marker options:NSDataWritingAtomic error:error];
}

- (void)clearRestoreMarker
{
    if (!_restorePending) {
        return;
    }
    NSError *error = nil;
    BOOL removed = [NSFileManager.defaultManager removeItemAtURL:_marker error:&error];
    if (removed || ([error.domain isEqualToString:NSCocoaErrorDomain] &&
                    error.code == NSFileNoSuchFileError)) {
        _restorePending = NO;
    } else {
        _lastError = error.localizedDescription;
    }
}

- (AWDLAction)updateSuppressing:(BOOL)suppress forceUp:(BOOL)forceUp immediate:(BOOL)immediate
               permissionReady:(BOOL)permissionReady
{
    _state = current_state();
    if (!permissionReady) {
        _lastError = _restorePending && _state != AWDLUp
            ? @"Set up Stream Smoothing to restore nearby Apple connections." : nil;
        return AWDLNoChange;
    }
    AWDLAction action = awdl_action(_state, suppress, _restorePending, forceUp);
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (action == AWDLNoChange) {
        _lastError = nil;
        _failedAction = AWDLNoChange;
        if (_state == AWDLUp && (!suppress || forceUp)) {
            [self clearRestoreMarker];
        }
        if (_state == AWDLUnavailable && (_restorePending || forceUp)) {
            _lastError = @"Stream Smoothing is unavailable. Try again when Wi-Fi is available.";
        }
        return AWDLNoChange;
    }
    if (!immediate && _failedAction == action && now < _retryAt) {
        return AWDLNoChange;
    }

    _lastError = nil;
    BOOL newMarker = action == AWDLTakeDown && !_restorePending;
    if (newMarker) {
        NSError *error = nil;
        if ([self saveRestoreMarker:&error]) {
            _restorePending = YES;
        } else {
            _lastError = error.localizedDescription;
        }
    }
    AWDLAction completed = AWDLNoChange;
    if (!_lastError) {
        _lastError = run_action(action);
        _state = current_state();
        if (!_lastError) {
            if (_state == (action == AWDLTakeDown ? AWDLDown : AWDLUp)) {
                completed = action;
            } else {
                _lastError = @"macOS changed nearby Apple connections before the requested state could be confirmed.";
            }
        }
        if (_state == AWDLUp && (action == AWDLBringUp || newMarker)) {
            [self clearRestoreMarker];
        }
    }
    _failedAction = _lastError ? action : AWDLNoChange;
    _retryAt = now + 5;
    return completed;
}

@end
