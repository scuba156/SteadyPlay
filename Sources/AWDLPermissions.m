#import "AWDLPermissions.h"
#import "StreamPolicy.h"
#include <errno.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *run_command(NSString *path, NSArray<NSString *> *arguments, int *status)
{
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = arguments;
    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    environment[@"LC_ALL"] = @"C";
    task.environment = environment;
    NSPipe *output = [NSPipe pipe];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = output;
    task.standardError = output;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        *status = -1;
        return error.localizedDescription;
    }
    NSData *data = [output.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    *status = task.terminationStatus;
    return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

BOOL awdl_permission_ready(void)
{
    int status;
    NSString *listing = run_command(@"/usr/bin/sudo", @[@"-n", @"-k", @"-ll"], &status);
    return status == 0 && awdl_sudo_listing_ready(listing.UTF8String);
}

BOOL awdl_permission_rule_present(void)
{
    NSString *path = [@"/private/etc/sudoers.d/steadyplay-" stringByAppendingString:@(getuid()).stringValue];
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) == 0) {
        return S_ISREG(info.st_mode) && info.st_uid == 0;
    }
    // A private sudoers directory requires the administrator check in the removal script.
    return errno == EACCES;
}

NSString *awdl_configure_permission(BOOL enable)
{
    NSURL *resource = [NSBundle.mainBundle URLForResource:@"AWDLPermissions" withExtension:@"sh"];
    if (!resource) {
        return @"The Stream Smoothing permission script is missing from the app.";
    }
    NSError *error = nil;
    NSString *helper = [NSString stringWithContentsOfURL:resource encoding:NSUTF8StringEncoding error:&error];
    if (!helper) {
        return error.localizedDescription;
    }

    // Pass the script text rather than a path for the privileged shell to reopen.
    NSString *authorization = @"on run argv\n"
        "set commandText to \"/usr/bin/env -i /bin/bash -c \" & quoted form of (item 3 of argv) & \" -- \" & "
        "quoted form of (item 1 of argv) & \" \" & quoted form of (item 2 of argv)\n"
        "try\n"
        "do shell script (commandText & \" 2>&1\") with administrator privileges without altering line endings\n"
        "return \"ok\"\n"
        "on error messageText number errorNumber\n"
        "if errorNumber is -128 then return \"cancelled\"\n"
        "return \"error\" & linefeed & messageText\n"
        "end try\nend run";
    int status;
    NSString *output = run_command(@"/usr/bin/osascript",
        @[@"-e", authorization, @"--", enable ? @"add" : @"remove", @(getuid()).stringValue, helper], &status);
    if (status == 0 && [output isEqualToString:@"ok"]) {
        return nil;
    }
    if (status == 0 && [output isEqualToString:@"cancelled"]) {
        return @"";
    }
    if ([output hasPrefix:@"error\n"]) {
        output = [output substringFromIndex:6];
    }
    return output.length ? output : @"macOS could not change the Stream Smoothing permission.";
}
