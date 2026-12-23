#import "GameModeHelper.h"
#import "UpdateVersion.h"
#import <AppKit/AppKit.h>
#import <Security/Security.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>

static NSString *const helperName = @"gamepolicyctl";
static NSString *const legacyPath = @"Contents/Helpers/gamepolicyctl";
static NSString *const xcodePath = @"Contents/Developer/usr/bin/gamepolicyctl";
static NSString *const xcodeID = @"com.apple.dt.Xcode";
static NSString *const versionKey = @"version";
static NSString *const buildKey = @"build";
static NSString *const importedKey = @"imported";

@interface GameModeHelperOffer : NSObject
@property(nonatomic, copy) NSURL *source;
@property(nonatomic, copy) NSDictionary *metadata;
@property(nonatomic, copy) NSString *sourceDescription;
@property(nonatomic) BOOL replacesCachedHelper;
@end

@implementation GameModeHelperOffer
@end

BOOL game_mode_supported(void)
{
    NSOperatingSystemVersion minimum = {14, 0, 0};
    int arm = 0;
    size_t length = sizeof(arm);
    return [NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:minimum] &&
           sysctlbyname("hw.optional.arm64", &arm, &length, NULL, 0) == 0 && arm;
}

NSURL *game_mode_support_directory(void)
{
    return [NSURL fileURLWithPath:[NSHomeDirectory()
        stringByAppendingPathComponent:@"Library/Application Support/SteadyPlay"] isDirectory:YES];
}

static NSURL *cache_directory(void)
{
    return [game_mode_support_directory() URLByAppendingPathComponent:@"GameModeHelper" isDirectory:YES];
}

static NSURL *metadata_url(NSURL *directory)
{
    return [directory URLByAppendingPathComponent:@"XcodeVersion.plist"];
}

static BOOL verify_helper(NSURL *url, BOOL requireExecutable)
{
    struct stat info;
    if (!url.isFileURL || lstat(url.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode) ||
        (requireExecutable && ![NSFileManager.defaultManager isExecutableFileAtPath:url.path])) {
        return NO;
    }
    SecStaticCodeRef code = NULL;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &code) != errSecSuccess) {
        return NO;
    }
    SecRequirementRef requirement = NULL;
    OSStatus result = SecRequirementCreateWithString(CFSTR("anchor apple and identifier \"com.apple.gamepolicyctl\""),
                                                     kSecCSDefaultFlags, &requirement);
    if (result == errSecSuccess) {
        result = SecStaticCodeCheckValidity(code, kSecCSStrictValidate | kSecCSCheckAllArchitectures, requirement);
        CFRelease(requirement);
    }
    CFRelease(code);
    return result == errSecSuccess;
}

static BOOL trusted_helper(NSURL *url)
{
    return verify_helper(url, YES);
}

NSURL *cached_game_mode_helper(void)
{
    NSURL *url = [cache_directory() URLByAppendingPathComponent:helperName];
    return trusted_helper(url) ? url : nil;
}

// Swap the executable and its provenance together so an interrupted copy
// never replaces the last usable helper or records a mismatched version.
static BOOL install_helper(NSURL *source, NSDictionary *metadata)
{
    BOOL imported = [metadata[importedKey] isEqual:@YES];
    if (!verify_helper(source, !imported)) {
        return NO;
    }
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *support = game_mode_support_directory();
    if (![files createDirectoryAtURL:support withIntermediateDirectories:YES
                          attributes:@{NSFilePosixPermissions: @0700} error:NULL]) {
        return NO;
    }
    NSString *templatePath = [support.path stringByAppendingPathComponent:@".game-mode-helper.XXXXXXXX"];
    char *path = strdup(templatePath.fileSystemRepresentation);
    NSURL *temporary = path && mkdtemp(path)
        ? [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil] : nil;
    free(path);
    if (!temporary) {
        return NO;
    }
    NSURL *copy = [temporary URLByAppendingPathComponent:helperName];
    BOOL installed = NO;
    if ([files copyItemAtURL:source toURL:copy error:NULL] && verify_helper(copy, !imported) &&
        (!imported || chmod(copy.fileSystemRepresentation, 0700) == 0) &&
        [metadata writeToURL:metadata_url(temporary) error:NULL]) {
        NSURL *destination = cache_directory();
        struct stat existing;
        int status = lstat(destination.fileSystemRepresentation, &existing);
        if (status == 0 && S_ISDIR(existing.st_mode)) {
            installed = renameatx_np(AT_FDCWD, temporary.fileSystemRepresentation, AT_FDCWD,
                                     destination.fileSystemRepresentation, RENAME_SWAP) == 0;
        } else if (status != 0 && errno == ENOENT) {
            installed = renameatx_np(AT_FDCWD, temporary.fileSystemRepresentation, AT_FDCWD,
                                     destination.fileSystemRepresentation, RENAME_EXCL) == 0;
        }
    }
    [files removeItemAtURL:temporary error:NULL];
    return installed;
}

static NSURL *selected_xcode(void)
{
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/xcode-select"];
    task.arguments = @[@"--print-path"];
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:NULL]) {
        return nil;
    }
    NSData *data = [output.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSString *path = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (task.terminationStatus != 0 || !path.isAbsolutePath) {
        return nil;
    }
    NSURL *developer = [NSURL fileURLWithPath:path isDirectory:YES].URLByResolvingSymlinksInPath;
    NSURL *contents = developer.URLByDeletingLastPathComponent;
    return [developer.lastPathComponent isEqualToString:@"Developer"] &&
           [contents.lastPathComponent isEqualToString:@"Contents"] ? contents.URLByDeletingLastPathComponent : nil;
}

static NSString *version_string(id value)
{
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static NSComparisonResult compare_xcode_versions(NSDictionary *first, NSDictionary *second)
{
    NSString *a = version_string(first[versionKey]);
    NSString *b = version_string(second[versionKey]);
    int order;
    NSComparisonResult version = update_version_compare(a.UTF8String, b.UTF8String, &order)
        ? (NSComparisonResult)order : [a compare:b options:NSNumericSearch];
    if (version != NSOrderedSame) {
        return version;
    }
    return [version_string(first[buildKey]) compare:version_string(second[buildKey]) options:NSNumericSearch];
}

static NSArray<NSDictionary *> *installed_xcodes(void)
{
    NSMutableOrderedSet<NSURL *> *locations = [NSMutableOrderedSet orderedSetWithArray:
        [NSWorkspace.sharedWorkspace URLsForApplicationsWithBundleIdentifier:xcodeID]];
    NSURL *selected = selected_xcode();
    if (selected) {
        [locations addObject:selected];
    }
    [locations addObject:[NSURL fileURLWithPath:@"/Applications/Xcode.app" isDirectory:YES]];
    [locations addObject:[NSURL fileURLWithPath:@"/Applications/Xcode-beta.app" isDirectory:YES]];
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    for (NSURL *url in locations) {
        NSBundle *bundle = [NSBundle bundleWithURL:url];
        NSString *version = version_string([bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]);
        if (![bundle.bundleIdentifier isEqualToString:xcodeID] || !version.length) {
            continue;
        }
        NSString *build = version_string([bundle objectForInfoDictionaryKey:@"CFBundleVersion"]);
        [candidates addObject:@{versionKey: version, buildKey: build, @"bundle": url}];
    }
    [candidates sortUsingComparator:^NSComparisonResult(NSDictionary *first, NSDictionary *second) {
        return compare_xcode_versions(second, first);
    }];
    return candidates;
}

static NSURL *legacy_helper(NSURL *bundle)
{
    if (![[NSBundle bundleWithURL:bundle].bundleIdentifier isEqualToString:@"local.steadyplay"]) {
        return nil;
    }
    NSURL *url = [bundle URLByAppendingPathComponent:legacyPath];
    return trusted_helper(url) ? url : nil;
}

static GameModeHelperOffer *helper_offer(NSURL *source, NSDictionary *metadata,
                                        NSString *description, BOOL replacesCachedHelper)
{
    GameModeHelperOffer *offer = [GameModeHelperOffer new];
    offer.source = source;
    offer.metadata = metadata;
    offer.sourceDescription = description;
    offer.replacesCachedHelper = replacesCachedHelper;
    return offer;
}

GameModeHelperOffer *imported_game_mode_helper_offer(NSURL *file)
{
    if (!game_mode_supported() || !verify_helper(file, NO)) {
        return nil;
    }
    NSString *path = file.path.stringByAbbreviatingWithTildeInPath;
    return helper_offer(file, @{importedKey: @YES}, [@"the file you chose at " stringByAppendingString:path],
                        cached_game_mode_helper() != nil);
}

GameModeHelperOffer *legacy_game_mode_helper_offer(NSURL *replacedBundle)
{
    if (!game_mode_supported() || cached_game_mode_helper()) {
        return nil;
    }
    NSURL *legacy = legacy_helper(replacedBundle);
    return legacy ? helper_offer(legacy, @{}, @"the installed copy of SteadyPlay", NO) : nil;
}

GameModeHelperOffer *game_mode_helper_offer(NSURL *runningBundle, BOOL hasCachedHelper)
{
    if (!game_mode_supported()) {
        return nil;
    }
    NSDictionary *previous = hasCachedHelper
        ? [NSDictionary dictionaryWithContentsOfURL:metadata_url(cache_directory()) error:NULL] : nil;
    if ([previous[importedKey] isEqual:@YES]) {
        return nil;
    }
    for (NSDictionary *xcode in installed_xcodes()) {
        if (hasCachedHelper && version_string(previous[versionKey]).length &&
            compare_xcode_versions(xcode, previous) != NSOrderedDescending) {
            break;
        }
        NSURL *source = [xcode[@"bundle"] URLByAppendingPathComponent:xcodePath].URLByResolvingSymlinksInPath;
        NSDictionary *version = @{versionKey: xcode[versionKey], buildKey: xcode[buildKey]};
        if (trusted_helper(source)) {
            NSString *description = [NSString stringWithFormat:@"Xcode %@", version[versionKey]];
            return helper_offer(source, version, description, hasCachedHelper);
        }
    }
    if (hasCachedHelper) {
        return nil;
    }

    // Opening the helper-free build before replacing an older installed copy
    // also gives manual upgrades a way to carry its verified helper forward.
    NSURL *system = [NSURL fileURLWithPath:@"/Applications/SteadyPlay.app" isDirectory:YES];
    NSURL *personal = [NSURL fileURLWithPath:[NSHomeDirectory()
        stringByAppendingPathComponent:@"Applications/SteadyPlay.app"] isDirectory:YES];
    for (NSURL *bundle in @[runningBundle, system, personal]) {
        NSURL *legacy = legacy_helper(bundle);
        if (legacy) {
            return helper_offer(legacy, @{}, @"an installed copy of SteadyPlay", NO);
        }
    }
    return nil;
}

static NSURL *copy_approved_helper(GameModeHelperOffer *offer)
{
    @synchronized (GameModeHelperOffer.class) {
        NSURL *cached = cached_game_mode_helper();
        if (cached && ![offer.metadata[importedKey] isEqual:@YES]) {
            NSDictionary *current = [NSDictionary dictionaryWithContentsOfURL:metadata_url(cache_directory()) error:NULL];
            if ([current[importedKey] isEqual:@YES] || !offer.metadata.count ||
                compare_xcode_versions(offer.metadata, current) != NSOrderedDescending) {
                return cached;
            }
        }
        return install_helper(offer.source, offer.metadata)
            ? [cache_directory() URLByAppendingPathComponent:helperName] : nil;
    }
}

void request_game_mode_helper_copy(GameModeHelperOffer *offer, BOOL beforeUpdate, dispatch_queue_t queue,
                                  void (^completion)(NSURL *, BOOL))
{
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [NSAlert new];
    alert.messageText = beforeUpdate ? @"Keep Game Mode Available After Updating"
        : offer.replacesCachedHelper ? @"Update the Game Mode Helper" : @"Set Up Game Mode";
    NSString *destination = [cache_directory() URLByAppendingPathComponent:helperName].path.stringByAbbreviatingWithTildeInPath;
    NSString *skip = beforeUpdate ? @"Choose Cancel Update to keep your current installation."
        : offer.replacesCachedHelper ? @"Choose Later to keep using the current helper."
        : @"Choose Later to skip Game Mode automation. You can set it up in Settings → General.";
    alert.informativeText = [NSString stringWithFormat:
        @"Game Mode can reduce Bluetooth controller latency. SteadyPlay uses Apple’s gamepolicyctl tool "
        @"to turn Game Mode on while a selected app is open or streaming, based on your rules in Settings → Apps. "
        @"It restores your previous Game Mode setting when the activity ends or when you quit.\n\n"
        @"The Apple-signed tool comes from %@. SteadyPlay will %@ the local copy at\n%@\n\n%@",
        offer.sourceDescription, offer.replacesCachedHelper ? @"replace" : @"save", destination, skip];
    [alert addButtonWithTitle:beforeUpdate ? @"Copy Helper and Continue"
        : offer.replacesCachedHelper ? @"Replace Helper"
        : [offer.metadata[importedKey] isEqual:@YES] ? @"Import Helper" : @"Copy Helper"];
    [alert addButtonWithTitle:beforeUpdate ? @"Cancel Update" : @"Later"];
    BOOL approved = [alert runModal] == NSAlertFirstButtonReturn;
    dispatch_async(queue, ^{
        NSURL *installed = approved ? copy_approved_helper(offer) : nil;
        completion(installed, approved);
    });
}
