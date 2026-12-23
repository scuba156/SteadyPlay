#import "UpdateController.h"
#import "GameModeHelper.h"
#import "UpdateInstaller.h"
#import "UpdateVersion.h"

NSNotificationName const UpdateStatusDidChange = @"LocalSteadyPlayUpdateStatusDidChange";

static NSString *const automaticKey = @"AutomaticallyCheckForUpdates";
static NSString *const prereleaseKey = @"IncludePrereleaseUpdates";
static NSString *const releasesURL = @"https://api.github.com/repos/scuba156/SteadyPlay/releases";
static NSTimeInterval const dailyInterval = 24 * 60 * 60;

@interface UpdateRelease : NSObject
@property(nonatomic, copy) NSString *tag;
@property(nonatomic, copy) NSString *digest;
@property(nonatomic) long long assetID;
@property(nonatomic) unsigned long long size;
@end

@implementation UpdateRelease
@end

static BOOL valid_digest(id value)
{
    if (![value isKindOfClass:NSString.class] || [value length] != 71 || ![value hasPrefix:@"sha256:"]) {
        return NO;
    }
    NSString *hex = [value substringFromIndex:7];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
    return [hex rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static UpdateRelease *installer_release(NSDictionary *release, NSString *tag)
{
    NSArray *assets = release[@"assets"];
    if (![assets isKindOfClass:NSArray.class]) {
        return nil;
    }
    UpdateRelease *legacy = nil;
    for (id item in assets) {
        if (![item isKindOfClass:NSDictionary.class]) {
            continue;
        }
        NSDictionary *asset = item;
        NSString *name = asset[@"name"];
        UpdateAssetNameMatch nameMatch = [name isKindOfClass:NSString.class]
            ? update_asset_name_match(name.UTF8String, tag.UTF8String) : UpdateAssetNameNoMatch;
        NSNumber *identifier = asset[@"id"];
        NSNumber *size = asset[@"size"];
        if (nameMatch == UpdateAssetNameNoMatch || ![asset[@"state"] isEqual:@"uploaded"] ||
            !valid_digest(asset[@"digest"]) ||
            ![identifier isKindOfClass:NSNumber.class] || identifier.longLongValue <= 0 ||
            ![size isKindOfClass:NSNumber.class] || size.longLongValue <= 0) {
            continue;
        }
        UpdateRelease *match = [UpdateRelease new];
        match.tag = tag;
        match.assetID = identifier.longLongValue;
        match.size = size.unsignedLongLongValue;
        match.digest = asset[@"digest"];
        if (nameMatch == UpdateAssetNameVersioned) {
            return match;
        }
        legacy = legacy ?: match;
    }
    return legacy;
}

static NSString *eligible_tag(NSDictionary *release, NSString *installed, BOOL includePrereleases)
{
    NSString *tag = release[@"tag_name"];
    if (![release[@"draft"] isEqual:@NO] ||
        ![release[@"published_at"] isKindOfClass:NSString.class] ||
        ![tag isKindOfClass:NSString.class] ||
        (!includePrereleases && (![release[@"prerelease"] isEqual:@NO] ||
                                 update_version_is_prerelease(tag.UTF8String)))) {
        return nil;
    }
    int order;
    return update_version_compare(tag.UTF8String, installed.UTF8String, &order) && order > 0 ? tag : nil;
}

@interface UpdateController () <NSURLSessionTaskDelegate>
@end

@implementation UpdateController {
    NSUserDefaults *_defaults;
    NSURLSession *_session;
    NSTimer *_timer;
    PreparedUpdate *_pendingInstallation;
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults
{
    self = [super init];
    if (self) {
        _defaults = defaults;
        [_defaults registerDefaults:@{automaticKey: @YES, prereleaseKey: @NO}];
        _status = @"Updates are checked at launch and daily.";
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.HTTPCookieStorage = nil;
        configuration.URLCredentialStorage = nil;
        configuration.URLCache = nil;
        configuration.timeoutIntervalForRequest = 30;
        configuration.timeoutIntervalForResource = 300;
        _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:nil];
    }
    return self;
}

- (BOOL)automaticallyChecks
{
    return [_defaults boolForKey:automaticKey];
}

- (void)setAutomaticallyChecks:(BOOL)value
{
    [_defaults setBool:value forKey:automaticKey];
    if (value) {
        [self checkForUpdates:NO];
    } else if (!_busy) {
        [self showStatus:@"Automatic update checks are off." busy:NO];
    }
}

- (BOOL)includesPrereleases
{
    return [_defaults boolForKey:prereleaseKey];
}

- (void)setIncludesPrereleases:(BOOL)value
{
    [_defaults setBool:value forKey:prereleaseKey];
    if (self.automaticallyChecks) {
        [self checkForUpdates:NO];
    }
}

- (void)start
{
    __weak UpdateController *weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:dailyInterval repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        [weakSelf checkForUpdates:NO];
    }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    if (self.automaticallyChecks) {
        [self checkForUpdates:NO];
    } else {
        [self showStatus:@"Automatic update checks are off." busy:NO];
    }
}

- (void)checkNow:(id)sender
{
    (void)sender;
    [self checkForUpdates:YES];
}

- (void)showStatus:(NSString *)status busy:(BOOL)busy
{
    _status = [status copy];
    _busy = busy;
    [NSNotificationCenter.defaultCenter postNotificationName:UpdateStatusDidChange object:self];
}

- (NSURLRequest *)requestForURL:(NSString *)url accept:(NSString *)accept
{
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    [request setValue:accept forHTTPHeaderField:@"Accept"];
    [request setValue:@"SteadyPlay" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"2022-11-28" forHTTPHeaderField:@"X-GitHub-Api-Version"];
    return request;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler
{
    (void)session;
    (void)response;
    NSURL *target = request.URL;
    NSString *host = target.host.lowercaseString;
    BOOL assetDownload = [task.originalRequest.URL.path hasPrefix:@"/repos/scuba156/SteadyPlay/releases/assets/"];
    BOOL assetHost = [host isEqualToString:@"release-assets.githubusercontent.com"] ||
                     [host isEqualToString:@"objects.githubusercontent.com"];
    BOOL safe = assetDownload && assetHost && [target.scheme isEqualToString:@"https"] &&
                !target.user && !target.password && (!target.port || target.port.integerValue == 443);
    completionHandler(safe ? request : nil);
}

- (void)checkForUpdates:(BOOL)manual
{
    if (_busy || (!manual && !self.automaticallyChecks)) {
        return;
    }
    NSString *installed = installed_release_version(NSBundle.mainBundle);
    int order;
    if (!update_version_compare(installed.UTF8String, installed.UTF8String, &order)) {
        [self showStatus:@"The installed app has an invalid release version." busy:NO];
        return;
    }
    [self showStatus:@"Checking GitHub for updates…" busy:YES];
    [self checkPage:1 installed:installed manual:manual best:nil missingInstaller:NO];
}

- (void)checkPage:(NSUInteger)page installed:(NSString *)installed manual:(BOOL)manual
             best:(UpdateRelease *)best missingInstaller:(BOOL)missingInstaller
{
    NSString *url = [NSString stringWithFormat:@"%@?per_page=100&page=%lu", releasesURL, (unsigned long)page];
    NSURLRequest *request = [self requestForURL:url accept:@"application/vnd.github+json"];
    [[_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        id releases = !error && http.statusCode == 200 && data.length
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!manual && !self.automaticallyChecks) {
                [self showStatus:@"Automatic update checks are off." busy:NO];
                return;
            }
            if (![releases isKindOfClass:NSArray.class]) {
                NSString *message = http.statusCode == 404
                    ? @"The GitHub releases are unavailable. Public access is required."
                    : @"Could not check GitHub for updates. Try again later.";
                [self showStatus:message busy:NO];
                return;
            }
            BOOL prereleases = self.includesPrereleases;
            UpdateRelease *newest = best;
            BOOL missing = missingInstaller;
            for (id item in releases) {
                if (![item isKindOfClass:NSDictionary.class]) {
                    continue;
                }
                NSString *tag = eligible_tag(item, installed, prereleases);
                if (!tag) {
                    continue;
                }
                UpdateRelease *candidate = installer_release(item, tag);
                if (!candidate) {
                    missing = YES;
                    continue;
                }
                int order;
                if (!newest || (update_version_compare(tag.UTF8String, newest.tag.UTF8String, &order) && order > 0)) {
                    newest = candidate;
                }
            }
            if ([[http valueForHTTPHeaderField:@"Link"] containsString:@"rel=\"next\""]) {
                [self checkPage:page + 1 installed:installed manual:manual best:newest missingInstaller:missing];
            } else if (newest) {
                [self offerUpdate:newest];
            } else {
                [self showStatus:missing ? @"A newer release has no verifiable SteadyPlay DMG."
                                        : @"SteadyPlay is up to date." busy:NO];
            }
        });
    }] resume];
}

- (void)offerUpdate:(UpdateRelease *)release
{
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"SteadyPlay %@ is available", release.tag];
    alert.informativeText = @"Install this update and reopen SteadyPlay? This releases any changes made by Stream Smoothing and Game Mode while the app restarts.";
    [alert addButtonWithTitle:@"Update and Restart"];
    [alert addButtonWithTitle:@"Later"];
    if ([alert runModal] != NSAlertFirstButtonReturn) {
        [self showStatus:[NSString stringWithFormat:@"%@ is available.", release.tag] busy:NO];
        return;
    }
    [self downloadUpdate:release];
}

- (void)downloadUpdate:(UpdateRelease *)release
{
    [self showStatus:@"Downloading and verifying the update…" busy:YES];
    NSString *url = [NSString stringWithFormat:@"%@/assets/%lld", releasesURL, release.assetID];
    NSURLRequest *request = [self requestForURL:url accept:@"application/octet-stream"];
    [[_session downloadTaskWithRequest:request completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSError *preparationError = nil;
        PreparedUpdate *update = location && !error && http.statusCode == 200
            ? prepare_update(location, release.size, release.digest, release.tag, &preparationError) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (update) {
                [self prepareToRestartWithUpdate:update];
            } else {
                NSString *message = preparationError.localizedDescription ?: @"Could not download the update DMG.";
                [self showStatus:message busy:NO];
                [NSApp activateIgnoringOtherApps:YES];
                NSAlert *alert = [NSAlert new];
                alert.messageText = @"SteadyPlay update failed";
                alert.informativeText = message;
                [alert runModal];
            }
        });
    }] resume];
}

- (void)prepareToRestartWithUpdate:(PreparedUpdate *)update
{
    GameModeHelperOffer *offer = update_helper_to_preserve(update);
    if (!offer) {
        [self restartToInstall:update];
        return;
    }
    [self showStatus:@"Waiting for approval to copy the Game Mode helper…" busy:YES];
    request_game_mode_helper_copy(offer, YES, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0),
        ^(NSURL *helper, BOOL approved) {
            if (!helper) {
                discard_update(update);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (helper) {
                    [self restartToInstall:update];
                    return;
                }
                [self showStatus:@"Update cancelled. You can check again when ready." busy:NO];
                if (approved) {
                    NSAlert *alert = [NSAlert new];
                    alert.messageText = @"Update Cancelled";
                    alert.informativeText = @"SteadyPlay couldn’t verify or save the previous Game Mode helper.";
                    [alert runModal];
                }
            });
        });
}

- (void)restartToInstall:(PreparedUpdate *)update
{
    _pendingInstallation = update;
    [self showStatus:@"Restarting to install the update…" busy:YES];
    [NSApp terminate:nil];
}

- (BOOL)launchPendingInstallation:(NSError **)error
{
    if (!_pendingInstallation) {
        return YES;
    }
    if (!start_update_installer(_pendingInstallation, error)) {
        [self cancelPendingInstallation];
        return NO;
    }
    _pendingInstallation = nil;
    return YES;
}

- (void)cancelPendingInstallation
{
    if (_pendingInstallation) {
        PreparedUpdate *update = _pendingInstallation;
        _pendingInstallation = nil;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            discard_update(update);
        });
        [self showStatus:@"Update cancelled. You can check again when ready." busy:NO];
    }
}

@end
