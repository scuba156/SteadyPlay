#import "UpdateInstaller.h"
#import "GameModeHelper.h"
#import "UpdateVersion.h"
#import <AppKit/AppKit.h>
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

@interface PreparedUpdate : NSObject
@property(nonatomic, copy) NSURL *directory;
@property(nonatomic) dev_t device;
@property(nonatomic) ino_t inode;
@end

@implementation PreparedUpdate
@end

static NSString *const candidateName = @"SteadyPlay.app";
static NSString *const stagingPrefix = @".SteadyPlay-update.";

static NSError *update_error(NSString *message)
{
    return [NSError errorWithDomain:@"local.steadyplay.update" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL run_tool(NSString *tool, NSArray<NSString *> *arguments)
{
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:tool];
    task.arguments = arguments;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:NULL]) {
        return NO;
    }
    [task waitUntilExit];
    return task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0;
}

static BOOL image_matches_release(NSURL *image, unsigned long long expectedSize, NSString *expectedDigest)
{
    NSInputStream *stream = [NSInputStream inputStreamWithURL:image];
    [stream open];
    CC_SHA256_CTX hash;
    CC_SHA256_Init(&hash);
    unsigned char buffer[64 * 1024];
    unsigned long long size = 0;
    NSInteger count;
    while ((count = [stream read:buffer maxLength:sizeof buffer]) > 0) {
        size += (unsigned long long)count;
        if (size > expectedSize) {
            break;
        }
        CC_SHA256_Update(&hash, buffer, (CC_LONG)count);
    }
    [stream close];
    if (count != 0 || size != expectedSize) {
        return NO;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &hash);
    NSMutableString *hex = [NSMutableString stringWithString:@"sha256:"];
    for (size_t i = 0; i < sizeof digest; ++i) {
        [hex appendFormat:@"%02x", (unsigned)digest[i]];
    }
    return [hex isEqualToString:expectedDigest];
}

NSString *installed_release_version(NSBundle *bundle)
{
    NSString *shortVersion = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (![shortVersion isKindOfClass:NSString.class]) {
        return nil;
    }
    NSString *tag = [bundle objectForInfoDictionaryKey:@"SteadyPlayReleaseTag"];
    if (![tag isKindOfClass:NSString.class]) {
        return shortVersion;
    }
    int order;
    NSString *core = [tag componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"-+"]].firstObject;
    if (!update_version_compare(core.UTF8String, shortVersion.UTF8String, &order) || order != 0 ||
        !update_version_compare(tag.UTF8String, tag.UTF8String, &order)) {
        return nil;
    }
    return tag;
}

static BOOL directory_at_url(NSURL *url, struct stat *info)
{
    return lstat(url.fileSystemRepresentation, info) == 0 && S_ISDIR(info->st_mode);
}

static BOOL valid_bundle(NSURL *candidate)
{
    struct stat info;
    if (!directory_at_url(candidate, &info)) {
        return NO;
    }
    NSBundle *bundle = [NSBundle bundleWithURL:candidate];
    if (![bundle.bundleIdentifier isEqualToString:@"local.steadyplay"] ||
        ![[bundle objectForInfoDictionaryKey:@"CFBundleExecutable"] isEqual:@"SteadyPlay"] ||
        ![[bundle objectForInfoDictionaryKey:@"CFBundlePackageType"] isEqual:@"APPL"]) {
        return NO;
    }
    NSArray<NSNumber *> *architectures = bundle.executableArchitectures;
    if (![architectures containsObject:@(NSBundleExecutableArchitectureARM64)] ||
        ![architectures containsObject:@(NSBundleExecutableArchitectureX86_64)]) {
        return NO;
    }
    NSString *minimum = [bundle objectForInfoDictionaryKey:@"LSMinimumSystemVersion"];
    NSOperatingSystemVersion system = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *current = [NSString stringWithFormat:@"%ld.%ld.%ld",
                         system.majorVersion, system.minorVersion, system.patchVersion];
    int order;
    if (![minimum isKindOfClass:NSString.class] ||
        !update_version_compare(current.UTF8String, minimum.UTF8String, &order) || order < 0) {
        return NO;
    }
    for (NSString *path in [NSFileManager.defaultManager enumeratorAtPath:candidate.path]) {
        if ([path.lastPathComponent isEqualToString:@"gamepolicyctl"]) {
            return NO;
        }
    }
    return run_tool(@"/usr/bin/codesign", @[@"--verify", @"--deep", @"--strict", candidate.path]);
}

PreparedUpdate *prepare_update(NSURL *image, unsigned long long size, NSString *digest,
                              NSString *tag, NSError **error)
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *installed = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath;
    NSURL *parent = installed.URLByDeletingLastPathComponent;
    struct stat original;
    if (![installed.pathExtension.lowercaseString isEqualToString:@"app"] ||
        !directory_at_url(installed, &original) ||
        ![files isWritableFileAtPath:parent.path]) {
        *error = update_error(@"Open SteadyPlay from a writable Applications folder to install updates.");
        return nil;
    }
    NSString *templateName = [stagingPrefix stringByAppendingString:@"XXXXXXXX"];
    NSString *template = [parent.path stringByAppendingPathComponent:templateName];
    char *directoryPath = strdup(template.fileSystemRepresentation);
    NSURL *directory = directoryPath && mkdtemp(directoryPath)
        ? [NSURL fileURLWithFileSystemRepresentation:directoryPath isDirectory:YES relativeToURL:nil] : nil;
    free(directoryPath);
    if (!directory) {
        *error = update_error(@"SteadyPlay could not create a staging folder beside the installed app.");
        return nil;
    }
    NSURL *stagedImage = [directory URLByAppendingPathComponent:@"Update.dmg"];
    if (![files copyItemAtURL:image toURL:stagedImage error:error]) {
        [files removeItemAtURL:directory error:NULL];
        return nil;
    }
    if (!image_matches_release(stagedImage, size, digest)) {
        [files removeItemAtURL:directory error:NULL];
        *error = update_error(@"The downloaded DMG did not match GitHub’s release digest.");
        return nil;
    }
    NSURL *mount = [directory URLByAppendingPathComponent:@"Disk" isDirectory:YES];
    NSURL *candidate = [directory URLByAppendingPathComponent:candidateName isDirectory:YES];
    if (![files createDirectoryAtURL:mount withIntermediateDirectories:NO attributes:nil error:error]) {
        [files removeItemAtURL:directory error:NULL];
        return nil;
    }
    BOOL mounted = run_tool(@"/usr/bin/hdiutil", @[@"attach", @"-readonly", @"-nobrowse",
                             @"-noautoopen", @"-mountpoint", mount.path, stagedImage.path]);
    NSURL *source = [mount URLByAppendingPathComponent:candidateName isDirectory:YES];
    struct stat sourceInfo;
    BOOL copied = mounted && directory_at_url(source, &sourceInfo) &&
                  run_tool(@"/usr/bin/ditto", @[source.path, candidate.path]);
    BOOL detached = !mounted || run_tool(@"/usr/bin/hdiutil", @[@"detach", mount.path]);
    if (!copied || !detached) {
        if (detached) {
            [files removeItemAtURL:directory error:NULL];
        }
        *error = update_error(@"SteadyPlay could not mount, copy, or eject the update DMG.");
        return nil;
    }
    [files removeItemAtURL:stagedImage error:NULL];

    NSString *version = installed_release_version([NSBundle bundleWithURL:candidate]);
    int versionOrder;
    if (!valid_bundle(candidate) ||
        !update_version_compare(version.UTF8String, tag.UTF8String, &versionOrder) || versionOrder != 0) {
        [files removeItemAtURL:directory error:NULL];
        *error = update_error(@"The update app failed identity, signature, version, or compatibility verification.");
        return nil;
    }
    PreparedUpdate *update = [PreparedUpdate new];
    update.directory = directory;
    update.device = original.st_dev;
    update.inode = original.st_ino;
    return update;
}

void discard_update(PreparedUpdate *update)
{
    [NSFileManager.defaultManager removeItemAtURL:update.directory error:NULL];
}

BOOL start_update_installer(PreparedUpdate *update, NSError **error)
{
    NSTask *task = [NSTask new];
    task.executableURL = NSBundle.mainBundle.executableURL;
    task.arguments = @[@"--apply-update", update.directory.path,
                       [NSString stringWithFormat:@"%d", getpid()],
                       [NSString stringWithFormat:@"%lld", (long long)update.device],
                       [NSString stringWithFormat:@"%llu", (unsigned long long)update.inode]];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    return [task launchAndReturnError:error];
}

static int installer_error(NSString *message)
{
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"SteadyPlay update failed";
    alert.informativeText = message;
    [alert runModal];
    return 1;
}

int install_staged_update(NSString *stagingPath, pid_t parent, dev_t device, ino_t inode)
{
    if (parent <= 1 || !stagingPath.isAbsolutePath) {
        return 1;
    }
    NSURL *installed = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath;
    NSURL *staging = [NSURL fileURLWithPath:stagingPath isDirectory:YES];
    NSURL *candidate = [staging URLByAppendingPathComponent:candidateName isDirectory:YES];
    struct stat stagingInfo;
    if (![staging.URLByDeletingLastPathComponent.path isEqualToString:installed.URLByDeletingLastPathComponent.path] ||
        ![staging.lastPathComponent hasPrefix:stagingPrefix] ||
        staging.lastPathComponent.length != stagingPrefix.length + 8 ||
        !directory_at_url(staging, &stagingInfo) || stagingInfo.st_uid != getuid() ||
        (stagingInfo.st_mode & (S_IWGRP | S_IWOTH)) || stagingInfo.st_dev != device ||
        !valid_bundle(candidate)) {
        return installer_error(@"The staged update could not be verified.");
    }

    for (unsigned attempt = 0; attempt < 120; ++attempt) {
        if (kill(parent, 0) != 0 && errno == ESRCH) {
            break;
        }
        if (attempt == 119) {
            [NSFileManager.defaultManager removeItemAtURL:staging error:NULL];
            return installer_error(@"SteadyPlay was still running, so the update was cancelled.");
        }
        [NSThread sleepForTimeInterval:0.25];
    }
    struct stat original;
    if (!directory_at_url(installed, &original) || original.st_dev != device || original.st_ino != inode) {
        [NSFileManager.defaultManager removeItemAtURL:staging error:NULL];
        return installer_error(@"The installed app changed while preparing the update.");
    }
    if (!preserve_game_mode_helper(installed)) {
        [NSFileManager.defaultManager removeItemAtURL:staging error:NULL];
        run_tool(@"/usr/bin/open", @[@"-n", @"-g", installed.path]);
        return installer_error(@"SteadyPlay could not preserve the existing Game Mode helper, so the update was cancelled.");
    }
    if (renameatx_np(AT_FDCWD, candidate.fileSystemRepresentation, AT_FDCWD,
                     installed.fileSystemRepresentation, RENAME_SWAP) != 0) {
        [NSFileManager.defaultManager removeItemAtURL:staging error:NULL];
        return installer_error(@"The installed app could not be replaced. Reopen your existing copy of SteadyPlay.");
    }

    if (!run_tool(@"/usr/bin/open", @[@"-n", @"-g", installed.path])) {
        if (renameatx_np(AT_FDCWD, candidate.fileSystemRepresentation, AT_FDCWD,
                         installed.fileSystemRepresentation, RENAME_SWAP) != 0) {
            return installer_error([@"The updated app could not open. The previous copy is at "
                                    stringByAppendingString:candidate.path]);
        }
        [NSFileManager.defaultManager removeItemAtURL:staging error:NULL];
        run_tool(@"/usr/bin/open", @[@"-n", @"-g", installed.path]);
        return installer_error(@"The updated app could not open. The previous copy was restored.");
    }
    [NSFileManager.defaultManager removeItemAtURL:staging error:NULL];
    return 0;
}
