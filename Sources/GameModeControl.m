#import "GameModeControl.h"
#import "GameModePolicy.h"
#include <sys/sysctl.h>

static NSString *policy_argument(GameModePolicy policy)
{
    return policy == GameModePolicyOff ? @"off" : @"auto";
}

@implementation GameModeControl {
    NSURL *_tool;
    NSURL *_directory;
    NSURL *_marker;
    GameModePolicy _saved;
    GameModePolicy _observed;
    NSTimeInterval _nextCheck;
    BOOL _requested;
    BOOL _suspended;
    BOOL _invalidMarker;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        NSURL *bundle = NSBundle.mainBundle.bundleURL;
        _tool = [bundle URLByAppendingPathComponent:@"Contents/Helpers/gamepolicyctl"];
        _directory = [NSURL fileURLWithPath:[NSHomeDirectory()
            stringByAppendingPathComponent:@"Library/Application Support/SteadyPlay"] isDirectory:YES];
        _marker = [_directory URLByAppendingPathComponent:@"restore-game-mode"];

        int arm = 0;
        size_t length = sizeof(arm);
        NSOperatingSystemVersion minimum = {14, 0, 0};
        if ([NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:minimum]) {
            _available = sysctlbyname("hw.optional.arm64", &arm, &length, NULL, 0) == 0 && arm &&
                [NSFileManager.defaultManager isExecutableFileAtPath:_tool.path];
        }
        if ([NSFileManager.defaultManager fileExistsAtPath:_marker.path]) {
            NSString *saved = [NSString stringWithContentsOfURL:_marker encoding:NSUTF8StringEncoding error:NULL];
            if ([saved isEqualToString:@"auto"]) {
                _saved = GameModePolicyAutomatic;
            } else if ([saved isEqualToString:@"off"]) {
                _saved = GameModePolicyOff;
            } else {
                _invalidMarker = YES;
            }
        }
    }
    return self;
}

- (BOOL)restorePending
{
    return _saved != GameModePolicyUnknown;
}

- (NSString *)runHelper:(NSArray<NSString *> *)arguments
{
    NSTask *task = [NSTask new];
    task.executableURL = _tool;
    task.arguments = arguments;
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    task.standardError = output;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    task.terminationHandler = ^(NSTask *process) {
        (void)process;
        dispatch_semaphore_signal(finished);
    };
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        _lastError = error.localizedDescription;
        return nil;
    }
    if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) != 0) {
        if (task.running) {
            [task terminate];
        }
        _lastError = @"The Game Mode helper did not respond.";
        return nil;
    }
    NSData *data = [output.fileHandleForReading readDataToEndOfFile];
    NSString *message = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (task.terminationStatus != 0) {
        _lastError = message.length ? message : [NSString stringWithFormat:
            @"The Game Mode helper exited with status %d.", task.terminationStatus];
        return nil;
    }
    return message ?: @"";
}

- (GameModePolicy)readPolicy
{
    NSString *status = [self runHelper:@[@"game-mode", @"status"]];
    GameModePolicy policy = game_mode_parse_status(status.UTF8String);
    if (status && policy == GameModePolicyUnknown) {
        _lastError = @"The Game Mode helper returned an unrecognised policy.";
    }
    return policy;
}

- (BOOL)savePolicy:(GameModePolicy)policy
{
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:_directory
                               withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![policy_argument(policy) writeToURL:_marker atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        _lastError = error.localizedDescription;
        return NO;
    }
    _saved = policy;
    return YES;
}

- (BOOL)forgetPolicy
{
    NSError *error = nil;
    if (![NSFileManager.defaultManager removeItemAtURL:_marker error:&error] &&
        !([error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileNoSuchFileError)) {
        _lastError = error.localizedDescription;
        return NO;
    }
    _saved = GameModePolicyUnknown;
    return YES;
}

- (BOOL)setPolicy:(GameModePolicy)policy
{
    NSString *argument = policy == GameModePolicyOn ? @"on" : policy_argument(policy);
    if (![self runHelper:@[@"game-mode", @"set", argument]]) {
        return NO;
    }
    _observed = [self readPolicy];
    if (_observed != policy) {
        _lastError = _lastError ?: @"macOS did not confirm the requested Game Mode policy.";
        return NO;
    }
    return YES;
}

- (NSString *)updateForApps:(NSArray<NSString *> *)apps immediate:(BOOL)immediate
{
    BOOL requested = apps.count > 0;
    BOOL continuedSession = requested && _requested;
    immediate |= requested != _requested;
    _requested = requested;
    if (!requested) {
        _suspended = NO;
        _statusText = nil;
    }
    if (_invalidMarker) {
        _lastError = @"Could not read SteadyPlay’s saved Game Mode policy.";
        return nil;
    }
    if (!requested && !self.restorePending) {
        _observed = GameModePolicyUnknown;
        _lastError = nil;
        return nil;
    }
    if (!_available) {
        _lastError = @"The Game Mode helper requires Apple silicon and macOS 14 or later.";
        return nil;
    }

    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSString *activity = nil;
    if (immediate || now >= _nextCheck) {
        _nextCheck = now + 3;
        _lastError = nil;
        GameModePolicy before = _observed;
        GameModePolicy current = [self readPolicy];
        if (current == GameModePolicyUnknown) {
            return nil;
        }
        _observed = current;
        if (continuedSession && before == GameModePolicyOn && current != GameModePolicyOn) {
            _suspended = YES;
        }
        switch (game_mode_action(requested, _suspended, _saved, current)) {
            case GameModeForceOn:
                if ([self savePolicy:current] && [self setPolicy:GameModePolicyOn]) {
                    activity = [@"Game Mode enabled · " stringByAppendingString:[apps componentsJoinedByString:@" + "]];
                }
                break;
            case GameModeRestore: {
                GameModePolicy previous = _saved;
                if ([self setPolicy:previous] && [self forgetPolicy]) {
                    activity = previous == GameModePolicyOff ? @"Game Mode restored · Forced off"
                        : @"Game Mode restored · Automatic";
                }
                break;
            }
            case GameModeReleaseOverride:
                if ([self forgetPolicy] && _suspended) {
                    activity = @"Game Mode setting changed outside SteadyPlay";
                }
                break;
            case GameModeNoChange:
                break;
        }
    }
    if (requested && !_lastError) {
        if (_suspended) {
            _statusText = @"Game Mode · Paused for this session";
        } else if (_observed == GameModePolicyOn) {
            _statusText = [@"Game Mode · On · " stringByAppendingString:[apps componentsJoinedByString:@" + "]];
        } else {
            _statusText = @"Game Mode · Checking";
        }
    }
    return activity;
}

@end
