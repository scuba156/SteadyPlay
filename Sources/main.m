#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import "AWDLControl.h"
#import "AWDLPermissions.h"
#import "ActivityHistory.h"
#import "GameModeControl.h"
#import "GameModeHelper.h"
#import "SettingsWindow.h"
#import "StreamMonitor.h"
#import "TrafficMonitor.h"
#import "UpdateController.h"
#import "UpdateInstaller.h"
#include <stdio.h>
#include <stdlib.h>

typedef NS_ENUM(NSInteger, ControlMode) {
    ModeAutomatic,
    ModeAllow,
    ModeKeepDown
};

static NSString *const modeKey = @"Mode";
static NSString *const steamKey = @"WatchSteam";
static NSString *const nightjarKey = @"WatchNightjar";
static NSString *const moonlightKey = @"WatchMoonlight";
static NSString *const watchRulesKey = @"AppWatchRules";
static NSString *const gameModeRulesKey = @"GameModeRules";
static NSString *const runningWatchKey = @"WhileRunning";
static NSString *const streamingWatchKey = @"WhileStreaming";
static NSString *const selectedProcessesKey = @"SelectedStreamProcesses";
static NSString *const settingsAppsKey = @"SettingsApps";
static NSString *const appID = @"local.steadyplay";

static NSString *restore_awdl_before_permission_removal(AWDLControl *control)
{
    [control updateSuppressing:NO forceUp:NO immediate:YES permissionReady:awdl_permission_ready()];
    return control.restorePending ? control.lastError : nil;
}

static NSDictionary<NSString *, NSString *> *built_in_apps(void)
{
    return @{
        @"com.valvesoftware.steam": @"Steam",
        @"io.github.ramazankara.nightjar.macos": @"Nightjar",
        moonlightBundleID: @"Moonlight"
    };
}

static NSString *built_in_preference(NSString *identifier)
{
    if ([identifier isEqualToString:@"com.valvesoftware.steam"]) {
        return steamKey;
    }
    if ([identifier isEqualToString:@"io.github.ramazankara.nightjar.macos"]) {
        return nightjarKey;
    }
    return [identifier isEqualToString:moonlightBundleID] ? moonlightKey : nil;
}

static NSDictionary<NSString *, NSString *> *running_watched_apps(NSArray<NSRunningApplication *> *apps,
                                                                  NSDictionary<NSString *, NSString *> *watched)
{
    if (!watched.count) {
        return @{};
    }
    NSMutableDictionary<NSString *, NSString *> *running = [NSMutableDictionary dictionary];
    for (NSRunningApplication *app in apps) {
        NSString *identifier = app.bundleIdentifier;
        if (identifier && !app.terminated && watched[identifier]) {
            running[identifier] = watched[identifier];
        }
    }
    return running;
}

static StreamLogStatus stream_status(NSRunningApplication *app, StreamMonitor *monitor, BOOL steamValid)
{
    switch (stream_client_for_app(app)) {
        case StreamClientSteam:
            return !steamValid ? StreamLogUnavailable
                : monitor.steamStreaming ? StreamLogStreaming : StreamLogIdle;
        case StreamClientNightjar:
            return monitor.nightjarStatus;
        case StreamClientMoonlight:
            return monitor.moonlightStatus;
        case StreamClientOther:
            return StreamLogUnavailable;
    }
}

@interface MenuApp : NSObject <NSApplicationDelegate, SettingsActions>
@end

@implementation MenuApp {
    NSStatusItem *_statusItem;
    NSMenuItem *_stateItem;
    NSMenuItem *_activityItem;
    NSMenuItem *_runningAppsItem;
    NSMenuItem *_trafficItem;
    NSMenuItem *_gameModeItem;
    NSMenuItem *_errorItem;
    NSArray<NSMenuItem *> *_modeItems;
    SettingsWindow *_settings;
    UpdateController *_updates;
    StreamMonitor *_monitor;
    TrafficMonitor *_trafficMonitor;
    AWDLControl *_control;
    GameModeControl *_gameModeControl;
    ActivityHistory *_history;
    NSUserDefaults *_defaults;
    dispatch_queue_t _worker;
    dispatch_queue_t _gameModeWorker;
    NSTimer *_timer;

    AWDLState _displayedState;
    NSTimeInterval _lastActivityAt; // Worker queue only.
    BOOL _busy;
    BOOL _quitting;
    BOOL _forceUp;
    BOOL _settingsChanged;
    BOOL _permissionSetupInProgress;
    BOOL _permissionChecked;
    BOOL _permissionReady;
    BOOL _permissionRulePresent;
    BOOL _gameModeSupported;
    BOOL _gameModeSetupInProgress;
    BOOL _gameModeSetupChecked;
    BOOL _gameModeBusy;
    NSString *_error;
    NSString *_gameModeError;
    NSArray<NSString *> *_wantedGameModeApps;
    NSDictionary<NSString *, NSNumber *> *_trafficSamples;
}

- (NSMenuItem *)addItem:(NSString *)title action:(SEL)action toMenu:(NSMenu *)menu
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    item.enabled = action != NULL;
    [menu addItem:item];
    return item;
}

- (void)configureMainMenu
{
    NSMenu *mainMenu = [NSMenu new];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"SteadyPlay"];
    [mainMenu addItemWithTitle:appMenu.title action:NULL keyEquivalent:@""].submenu = appMenu;
    [self addItem:@"Settings…" action:@selector(openSettings:) toMenu:appMenu].keyEquivalent = @",";
    [appMenu addItem:NSMenuItem.separatorItem];
    [self addItem:@"Quit SteadyPlay" action:@selector(quit:) toMenu:appMenu].keyEquivalent = @"q";

    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [mainMenu addItemWithTitle:editMenu.title action:NULL keyEquivalent:@""].submenu = editMenu;
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];

    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [mainMenu addItemWithTitle:windowMenu.title action:NULL keyEquivalent:@""].submenu = windowMenu;
    [windowMenu addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
    NSApp.mainMenu = mainMenu;
    NSApp.windowsMenu = windowMenu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    (void)notification;
    if ([NSRunningApplication runningApplicationsWithBundleIdentifier:appID].count > 1) {
        [NSApp terminate:nil];
        return;
    }

    [self configureMainMenu];
    _defaults = NSUserDefaults.standardUserDefaults;
    [_defaults registerDefaults:@{
        modeKey: @(ModeAutomatic), steamKey: @YES, nightjarKey: @YES, moonlightKey: @YES,
        watchRulesKey: @{
            runningWatchKey: @{},
            streamingWatchKey: @{@"com.teamviewer.TeamViewer": @"TeamViewer", @"tv.parsec.www": @"Parsec"}
        },
        gameModeRulesKey: @{runningWatchKey: @{}, streamingWatchKey: @{}}
    }];
    _worker = dispatch_queue_create("local.steadyplay.monitor", DISPATCH_QUEUE_SERIAL);
    _monitor = [StreamMonitor new];
    _trafficMonitor = [[TrafficMonitor alloc] initWithQueue:_worker];
    _control = [AWDLControl new];
    _history = [[ActivityHistory alloc] initWithDefaults:_defaults];
    _gameModeControl = [GameModeControl new];
    _gameModeWorker = dispatch_queue_create("local.steadyplay.game-mode", DISPATCH_QUEUE_SERIAL);
    _gameModeSupported = game_mode_supported();
    _updates = [[UpdateController alloc] initWithDefaults:_defaults];

    _statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _statusItem.button.imagePosition = NSImageOnly;
    _statusItem.button.imageScaling = NSImageScaleProportionallyDown;
    [self updateStatusButton:AWDLUnavailable label:@"SteadyPlay · Checking nearby Apple connections…"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"SteadyPlay"];
    menu.autoenablesItems = NO;
    _statusItem.menu = menu;

    _stateItem = [self addItem:@"Checking nearby Apple connections…" action:NULL toMenu:menu];
    _activityItem = [self addItem:@"Checking streams…" action:NULL toMenu:menu];
    _runningAppsItem = [self addItem:@"" action:NULL toMenu:menu];
    _runningAppsItem.hidden = YES;
    _trafficItem = [self addItem:@"" action:NULL toMenu:menu];
    _trafficItem.hidden = YES;
    _gameModeItem = [self addItem:@"" action:NULL toMenu:menu];
    _gameModeItem.hidden = YES;
    _errorItem = [self addItem:@"Show Stream Smoothing Error…" action:@selector(showError:) toMenu:menu];
    _errorItem.hidden = YES;
    [menu addItem:NSMenuItem.separatorItem];

    _modeItems = @[
        [self addItem:@"Automatic" action:@selector(selectMode:) toMenu:menu],
        [self addItem:@"Pause Stream Smoothing" action:@selector(selectMode:) toMenu:menu],
        [self addItem:@"Keep Nearby Apple Connections Paused" action:@selector(selectMode:) toMenu:menu]
    ];
    [_modeItems enumerateObjectsUsingBlock:^(NSMenuItem *item, NSUInteger index, BOOL *stop) {
        (void)stop;
        item.tag = (NSInteger)index;
    }];

    [menu addItem:NSMenuItem.separatorItem];
    [self addItem:@"Settings…" action:@selector(openSettings:) toMenu:menu].keyEquivalent = @",";
    [self addItem:@"Quit SteadyPlay" action:@selector(quit:) toMenu:menu].keyEquivalent = @"q";

    [self updateMenuSettings];
    _timer = [NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [self checkPermissionAtLaunch];
    [self tick:nil];
}

- (void)checkPermissionAtLaunch
{
    dispatch_async(_worker, ^{
        BOOL ready = awdl_permission_ready();
        BOOL rulePresent = awdl_permission_rule_present();
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_permissionChecked = YES;
            self->_permissionReady = ready;
            self->_permissionRulePresent = rulePresent;
            [self->_settings refreshGeneral];
            if (self->_quitting) {
                return;
            }
            if (ready) {
                [self checkGameModeSetupAtLaunch:YES];
            } else {
                [self promptForAWDLPermissionThen:^{
                    [self checkGameModeSetupAtLaunch:YES];
                }];
            }
        });
    });
}

- (void)offerPermissionSetup:(id)sender
{
    (void)sender;
    if (self.canSetUpAWDL) {
        [self promptForAWDLPermissionThen:nil];
    }
}

- (void)promptForAWDLPermissionThen:(void (^)(void))completion
{
    if (_quitting || _permissionSetupInProgress) {
        return;
    }
    _permissionSetupInProgress = YES;
    [_settings refreshGeneral];
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Set up Stream Smoothing?";
    alert.informativeText =
        @"SteadyPlay can reduce stream stutter by temporarily pausing the nearby Apple connections used by features like AirDrop. "
        @"Regular Wi-Fi stays enabled, and AirDrop may be temporarily unavailable.\n\n"
        @"Choose apps in Settings → Apps. SteadyPlay can pause nearby connections while those apps are open or streaming. "
        @"It restores the connections it paused when the activity ends or you quit.\n\n"
        @"Set Up Stream Smoothing asks for administrator approval so your account can run the two commands that turn "
        @"the awdl0 interface off and back on without a password each time. Choose Later to skip setup and return to it in Settings → General.";
    [alert addButtonWithTitle:@"Set Up Stream Smoothing"];
    [alert addButtonWithTitle:@"Later"];
    if ([alert runModal] != NSAlertFirstButtonReturn) {
        _permissionSetupInProgress = NO;
        [_settings refreshGeneral];
        if (completion) {
            completion();
        }
        return;
    }

    [self changeAWDLPermission:YES completion:completion];
}

- (void)offerPermissionReset:(id)sender
{
    (void)sender;
    if (!self.canResetAWDLPermissions) {
        return;
    }
    _permissionSetupInProgress = YES;
    [_settings refreshGeneral];
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Reset Stream Smoothing permissions?";
    alert.informativeText = @"SteadyPlay will restore nearby Apple connections if it paused them, then ask for administrator approval "
        @"to remove the permission rule it added for your account. Permissions from other rules on this Mac still apply.";
    [alert addButtonWithTitle:@"Cancel"];
    [alert addButtonWithTitle:@"Reset Permissions"];
    if ([alert runModal] == NSAlertSecondButtonReturn) {
        [self changeAWDLPermission:NO completion:nil];
    } else {
        _permissionSetupInProgress = NO;
        [_settings refreshGeneral];
    }
}

- (void)changeAWDLPermission:(BOOL)enable completion:(void (^)(void))completion
{
    // Finish any queued AWDL changes and restore the interface before revoking access.
    dispatch_async(_worker, ^{
        NSString *restoreError = enable ? nil : restore_awdl_before_permission_removal(self->_control);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *error = restoreError ?: awdl_configure_permission(enable);
            BOOL ready = awdl_permission_ready();
            BOOL rulePresent = awdl_permission_rule_present();
            if (enable && !error && !ready) {
                error = @"macOS could not confirm permission to turn awdl0 off and back on.";
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_permissionSetupInProgress = NO;
                if (self->_quitting) {
                    return;
                }
                self->_permissionChecked = YES;
                self->_permissionReady = ready;
                self->_permissionRulePresent = rulePresent;
                [self applySettings];
                if (error.length) {
                    dispatch_async(self->_worker, ^{
                        [self->_history recordMessage:[@"AWDL permission error · " stringByAppendingString:error]];
                    });
                    [self alert:enable ? @"Could not set up Stream Smoothing" : @"Could not reset Stream Smoothing permissions"
                         detail:error];
                }
                if (completion) {
                    completion();
                }
            });
        });
    });
}

- (void)offerGameModeSetup:(id)sender
{
    (void)sender;
    if (self.canSetUpGameMode) {
        [self checkGameModeSetupAtLaunch:NO];
    }
}

- (void)chooseGameModeHelper:(id)sender
{
    (void)sender;
    if (!self.canSetUpGameMode) {
        return;
    }
    _gameModeSetupInProgress = YES;
    [_settings refreshGeneral];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"Choose a Game Mode Helper";
    panel.message = @"Select an original Apple-signed gamepolicyctl file.";
    panel.prompt = @"Choose File";
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    [panel beginSheetModalForWindow:_settings.window completionHandler:^(NSModalResponse response) {
        NSURL *file = response == NSModalResponseOK ? panel.URL : nil;
        if (!file || self->_quitting) {
            [self finishGameModeSetupAtLaunch:NO];
            return;
        }
        dispatch_async(self->_gameModeWorker, ^{
            GameModeHelperOffer *offer = imported_game_mode_helper_offer(file);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self->_quitting) {
                    return;
                }
                if (offer) {
                    [self presentGameModeHelperOffer:offer atLaunch:NO];
                } else {
                    [self alert:@"Could not verify the Game Mode helper"
                         detail:@"Select a regular gamepolicyctl file with its original Apple signature."];
                    [self finishGameModeSetupAtLaunch:NO];
                }
            });
        });
    }];
}

- (void)checkGameModeSetupAtLaunch:(BOOL)launch
{
    if (_quitting) {
        return;
    }
    if (!_gameModeSupported) {
        if (launch) {
            [_updates start];
        }
        return;
    }
    _gameModeSetupInProgress = YES;
    [_settings refreshGeneral];
    dispatch_async(_gameModeWorker, ^{
        [self->_gameModeControl refreshCachedHelper];
        BOOL available = self->_gameModeControl.available;
        GameModeHelperOffer *offer = game_mode_helper_offer(NSBundle.mainBundle.bundleURL, available);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_quitting) {
                return;
            }
            [self->_settings refreshGameModeAvailability];
            if (!offer) {
                if (!available) {
                    [self alert:@"Game Mode Setup Needed"
                         detail:@"SteadyPlay uses Apple’s gamepolicyctl tool to enable Game Mode for the apps and streams "
                                @"you choose. Game Mode can reduce Bluetooth controller latency.\n\n"
                                @"In Settings → General, choose Set Up Game Mode to use a compatible Xcode installation "
                                @"or Import Game Mode Helper to select an Apple-signed gamepolicyctl file."];
                } else if (!launch) {
                    [self alert:@"Game Mode Is Ready" detail:@"SteadyPlay can use the verified local Game Mode helper."];
                }
                [self finishGameModeSetupAtLaunch:launch];
                return;
            }
            [self presentGameModeHelperOffer:offer atLaunch:launch];
        });
    });
}

- (void)presentGameModeHelperOffer:(GameModeHelperOffer *)offer atLaunch:(BOOL)launch
{
    request_game_mode_helper_copy(offer, NO, _gameModeWorker, ^(NSURL *helper, BOOL approved) {
        if (helper) {
            [self->_gameModeControl refreshCachedHelper];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_quitting && approved && !helper) {
                [self alert:@"Game Mode Setup Failed"
                     detail:@"SteadyPlay could not verify or save the local helper. You can retry in Settings → General."];
            }
            [self finishGameModeSetupAtLaunch:launch];
        });
    });
}

- (void)finishGameModeSetupAtLaunch:(BOOL)launch
{
    _gameModeSetupInProgress = NO;
    _gameModeSetupChecked = YES;
    if (_quitting) {
        return;
    }
    [_settings refreshGeneral];
    [_settings refreshGameModeAvailability];
    [self tick:nil];
    if (launch) {
        [_updates start];
    }
}

- (NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *)watchRules
{
    return [_defaults dictionaryForKey:watchRulesKey];
}

- (NSDictionary<NSString *, NSString *> *)availableRunningApps
{
    NSMutableDictionary<NSString *, NSString *> *available = [NSMutableDictionary dictionary];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        NSString *identifier = app.bundleIdentifier;
        if (identifier.length == 0 || [identifier isEqualToString:appID] ||
            app.terminated || app.activationPolicy == NSApplicationActivationPolicyProhibited ||
            ![app.bundleURL.pathExtension.lowercaseString isEqualToString:@"app"]) {
            continue;
        }
        NSString *name = app.localizedName;
        available[identifier] = name.length ? name : app.bundleURL.URLByDeletingPathExtension.lastPathComponent;
    }
    return available;
}

- (void)openSettings:(id)sender
{
    (void)sender;
    // Switch activation policy after the menu action finishes.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_quitting) {
            return;
        }
        if (!self->_settings) {
            self->_settings = [[SettingsWindow alloc] initWithActions:self updates:self->_updates];
        }
        [self->_settings open];
    });
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    (void)notification;
    [_settings refreshGeneral];
}

- (NSArray<SettingsApp *> *)settingsApps
{
    NSDictionary *awdl = self.watchRules;
    NSDictionary *gameMode = [_defaults dictionaryForKey:gameModeRulesKey];
    NSMutableDictionary<NSString *, NSString *> *names = [built_in_apps() mutableCopy];
    for (NSDictionary *rules in @[awdl, gameMode]) {
        [names addEntriesFromDictionary:rules[runningWatchKey]];
        [names addEntriesFromDictionary:rules[streamingWatchKey]];
    }
    NSDictionary *savedNames = [_defaults dictionaryForKey:settingsAppsKey];
    if (savedNames) {
        [names addEntriesFromDictionary:savedNames];
    }

    NSMutableArray<SettingsApp *> *apps = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *identifier in names) {
        SettingsApp *app = [SettingsApp new];
        app.identifier = identifier;
        app.name = names[identifier];
        NSString *preference = built_in_preference(identifier);
        app.hasBuiltInDetection = preference != nil;
        BOOL builtIn = preference && [_defaults boolForKey:preference];
        if (awdl[runningWatchKey][identifier]) {
            app.awdlRule = builtIn ? AppRuleBuiltInAndOpen : AppRuleWhileOpen;
        } else if (awdl[streamingWatchKey][identifier]) {
            app.awdlRule = builtIn ? AppRuleBuiltInAndTraffic
                : preference ? AppRuleTraffic : AppRuleWhileStreaming;
        } else {
            app.awdlRule = builtIn ? AppRuleWhileStreaming : AppRuleOff;
        }
        app.gameModeRule = gameMode[runningWatchKey][identifier] ? AppRuleWhileOpen
            : gameMode[streamingWatchKey][identifier] ? AppRuleWhileStreaming : AppRuleOff;
        [apps addObject:app];
    }
    [apps sortUsingComparator:^NSComparisonResult(SettingsApp *first, SettingsApp *second) {
        NSComparisonResult order = [first.name localizedStandardCompare:second.name];
        return order == NSOrderedSame ? [first.identifier compare:second.identifier] : order;
    }];
    return apps;
}

- (void)addSettingsApp:(NSString *)identifier name:(NSString *)name
{
    NSMutableDictionary *apps = [[_defaults dictionaryForKey:settingsAppsKey] mutableCopy]
        ?: [NSMutableDictionary dictionary];
    apps[identifier] = name;
    [_defaults setObject:apps forKey:settingsAppsKey];
}

- (void)writeRule:(AppRule)rule forApp:(SettingsApp *)app preferencesKey:(NSString *)key
{
    NSDictionary *rules = [_defaults dictionaryForKey:key];
    NSMutableDictionary *running = [rules[runningWatchKey] mutableCopy];
    NSMutableDictionary *streaming = [rules[streamingWatchKey] mutableCopy];
    [running removeObjectForKey:app.identifier];
    [streaming removeObjectForKey:app.identifier];
    if (rule == AppRuleWhileOpen || rule == AppRuleBuiltInAndOpen) {
        running[app.identifier] = app.name;
    } else if (rule == AppRuleWhileStreaming || rule == AppRuleTraffic || rule == AppRuleBuiltInAndTraffic) {
        streaming[app.identifier] = app.name;
    }
    [_defaults setObject:@{runningWatchKey: running, streamingWatchKey: streaming} forKey:key];
}

- (void)removeSettingsApp:(SettingsApp *)app
{
    [self writeRule:AppRuleOff forApp:app preferencesKey:watchRulesKey];
    [self writeRule:AppRuleOff forApp:app preferencesKey:gameModeRulesKey];
    NSMutableDictionary *saved = [[_defaults dictionaryForKey:settingsAppsKey] mutableCopy];
    [saved removeObjectForKey:app.identifier];
    if (saved) {
        [_defaults setObject:saved forKey:settingsAppsKey];
    }
    [self setSelectedProcesses:@[] forApp:app.identifier];
}

- (void)setRule:(AppRule)rule forApp:(SettingsApp *)app gameMode:(BOOL)gameMode
{
    if (rule == (gameMode ? app.gameModeRule : app.awdlRule)) {
        return;
    }
    [self addSettingsApp:app.identifier name:app.name];
    if (gameMode) {
        [self writeRule:rule forApp:app preferencesKey:gameModeRulesKey];
        [self tick:nil];
        return;
    }
    NSString *preference = built_in_preference(app.identifier);
    if (preference) {
        BOOL builtIn = rule == AppRuleWhileStreaming ||
            rule == AppRuleBuiltInAndOpen || rule == AppRuleBuiltInAndTraffic;
        [_defaults setBool:builtIn forKey:preference];
        if (rule == AppRuleWhileStreaming) {
            rule = AppRuleOff;
        }
    }
    [self writeRule:rule forApp:app preferencesKey:watchRulesKey];
    [self applySettings];
}

- (BOOL)gameModeAvailable
{
    return _gameModeControl.available;
}

- (NSArray<NSString *> *)selectedProcessesForApp:(NSString *)identifier
{
    return [_defaults dictionaryForKey:selectedProcessesKey][identifier] ?: @[];
}

- (void)setSelectedProcesses:(NSArray<NSString *> *)paths forApp:(NSString *)identifier
{
    NSMutableDictionary *settings = [[_defaults dictionaryForKey:selectedProcessesKey] mutableCopy]
        ?: [NSMutableDictionary dictionary];
    settings[identifier] = paths.count ? paths : nil;
    [_defaults setObject:settings forKey:selectedProcessesKey];
    [self applySettings];
}

- (NSNumber *)trafficSampleForApp:(NSString *)identifier
{
    return _trafficSamples[identifier];
}

- (NSArray<NSDictionary<NSString *, id> *> *)activityEntries
{
    return _history.entries;
}

- (NSInteger)awdlMode
{
    return [_defaults integerForKey:modeKey];
}

- (NSInteger)loginStatus
{
    return SMAppService.mainAppService.status;
}

- (NSString *)awdlPermissionStatus
{
    if (_permissionSetupInProgress) {
        return @"Updating Stream Smoothing permissions…";
    }
    if (!_permissionChecked) {
        return @"Checking Stream Smoothing permissions…";
    }
    if (!_permissionReady) {
        return @"Stream Smoothing needs administrator approval.";
    }
    return _permissionRulePresent ? @"Stream Smoothing is ready." : @"Stream Smoothing uses an existing permission on this Mac.";
}

- (BOOL)canSetUpAWDL
{
    return _permissionChecked && !_permissionReady && !_permissionSetupInProgress && !_gameModeSetupInProgress;
}

- (BOOL)canResetAWDLPermissions
{
    return !_quitting && _permissionChecked && _permissionRulePresent &&
           !_permissionSetupInProgress && !_gameModeSetupInProgress;
}

- (NSString *)gameModeSetupStatus
{
    if (!_gameModeSupported) {
        return @"Game Mode requires Apple silicon and macOS 14 or later.";
    }
    if (_gameModeSetupInProgress || !_gameModeSetupChecked) {
        return @"Checking Game Mode setup…";
    }
    return self.gameModeAvailable ? @"Game Mode is ready." : @"Game Mode needs setup.";
}

- (BOOL)canSetUpGameMode
{
    return !_quitting && _permissionChecked && !_permissionSetupInProgress && !_gameModeSetupInProgress &&
           _gameModeSupported;
}

- (void)updateMenuSettings
{
    NSInteger mode = self.awdlMode;
    for (NSMenuItem *item in _modeItems) {
        item.state = item.tag == mode ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [_settings refreshGeneral];
}

- (void)selectMode:(NSMenuItem *)item
{
    [self setAWDLMode:item.tag];
}

- (void)setAWDLMode:(NSInteger)mode
{
    [_defaults setInteger:mode forKey:modeKey];
    _forceUp = mode == ModeAllow;
    [self applySettings];
}

- (void)applySettings
{
    _settingsChanged = YES;
    [self updateMenuSettings];
    [self tick:nil];
}

- (void)toggleLogin:(id)sender
{
    (void)sender;
    SMAppService *service = SMAppService.mainAppService;
    if (service.status == SMAppServiceStatusRequiresApproval) {
        [SMAppService openSystemSettingsLoginItems];
        return;
    }
    NSError *error = nil;
    BOOL changed = service.status == SMAppServiceStatusEnabled
        ? [service unregisterAndReturnError:&error]
        : [service registerAndReturnError:&error];
    if (!changed && service.status != SMAppServiceStatusRequiresApproval) {
        [self alert:@"Open at Login could not be changed" detail:error.localizedDescription];
    }
    [self updateMenuSettings];
}

- (void)updateGameModeForApps:(NSArray<NSString *> *)apps
{
    _wantedGameModeApps = apps;
    if (_gameModeBusy || _quitting) {
        return;
    }
    _gameModeBusy = YES;
    dispatch_async(_gameModeWorker, ^{
        NSString *activity = [self->_gameModeControl updateForApps:apps immediate:NO];
        NSString *status = self->_gameModeControl.statusText;
        NSString *error = self->_gameModeControl.lastError;
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_gameModeBusy = NO;
            if (self->_quitting) {
                return;
            }
            BOOL newError = error.length && ![error isEqualToString:self->_gameModeError];
            self->_gameModeError = error;
            self->_gameModeItem.title = error ? @"Game Mode · Show error…" : status ?: @"";
            self->_gameModeItem.action = error ? @selector(showGameModeError:) : NULL;
            self->_gameModeItem.enabled = error != nil;
            self->_gameModeItem.hidden = error == nil && status == nil;
            if (activity || newError) {
                dispatch_async(self->_worker, ^{
                    if (activity) {
                        [self->_history recordMessage:activity];
                    }
                    if (newError) {
                        [self->_history recordMessage:[@"Game Mode control error · " stringByAppendingString:error]];
                    }
                });
            }
            if (![apps isEqualToArray:self->_wantedGameModeApps]) {
                [self updateGameModeForApps:self->_wantedGameModeApps];
            }
        });
    });
}

- (void)showGameModeError:(id)sender
{
    (void)sender;
    [self alert:@"SteadyPlay could not control Game Mode" detail:_gameModeError];
}

- (void)tick:(NSTimer *)timer
{
    (void)timer;
    if (_busy || _quitting) {
        return;
    }

    _busy = YES;
    BOOL reset = _settingsChanged;
    _settingsChanged = NO;
    BOOL forceUp = _forceUp;
    BOOL permissionChanging = _permissionSetupInProgress;
    BOOL permissionReady = _permissionReady;
    ControlMode mode = [_defaults integerForKey:modeKey];
    BOOL watchSteam = [_defaults boolForKey:steamKey];
    BOOL watchNightjar = [_defaults boolForKey:nightjarKey];
    BOOL watchMoonlight = [_defaults boolForKey:moonlightKey];
    NSArray<NSRunningApplication *> *apps = NSWorkspace.sharedWorkspace.runningApplications;
    NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *rules = self.watchRules;
    NSDictionary<NSString *, NSArray<NSString *> *> *selected =
        [_defaults dictionaryForKey:selectedProcessesKey] ?: @{};
    NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *gameMode =
        _gameModeControl.available ? [_defaults dictionaryForKey:gameModeRulesKey] : @{};
    NSDictionary<NSString *, NSString *> *runningApps = running_watched_apps(apps, rules[runningWatchKey]);
    NSArray<NSString *> *running = [runningApps.allValues sortedArrayUsingSelector:@selector(localizedStandardCompare:)];

    dispatch_async(_worker, ^{
        NSDictionary<NSString *, NSString *> *gameStreaming = gameMode[streamingWatchKey];
        BOOL steamValid = [self->_monitor refreshWithRunningApplications:apps
            watchMoonlight:watchMoonlight || gameStreaming[moonlightBundleID] != nil];
        BOOL steam = watchSteam && steamValid && self->_monitor.steamStreaming;
        StreamLogStatus nightjarStatus = self->_monitor.nightjarStatus;
        StreamLogStatus moonlightStatus = self->_monitor.moonlightStatus;
        BOOL nightjar = watchNightjar && nightjarStatus == StreamLogStreaming;
        BOOL moonlight = watchMoonlight && moonlightStatus == StreamLogStreaming;
        NSMutableDictionary *awdlTrafficRules = [rules[streamingWatchKey] mutableCopy];
        if (watchMoonlight && moonlightStatus == StreamLogUnavailable && !runningApps[moonlightBundleID]) {
            awdlTrafficRules[moonlightBundleID] = @"Moonlight";
        }
        NSMutableDictionary<NSString *, NSString *> *gameModeApps =
            [running_watched_apps(apps, gameMode[runningWatchKey]) mutableCopy];
        NSMutableDictionary<NSString *, NSString *> *gameTraffic = [NSMutableDictionary dictionary];
        if (gameStreaming.count) {
            for (NSRunningApplication *app in apps) {
                NSString *identifier = app.bundleIdentifier;
                if (!identifier || app.terminated || !gameStreaming[identifier]) {
                    continue;
                }
                StreamLogStatus status = stream_status(app, self->_monitor, steamValid);
                if (status == StreamLogStreaming) {
                    gameModeApps[identifier] = gameStreaming[identifier];
                } else if (status == StreamLogUnavailable) {
                    gameTraffic[identifier] = gameStreaming[identifier];
                }
            }
        }
        NSMutableDictionary *trafficRules = [gameTraffic mutableCopy];
        [trafficRules addEntriesFromDictionary:awdlTrafficRules];
        NSDictionary<NSString *, NSString *> *detectedTraffic =
            [self->_trafficMonitor refreshWithRunningApplications:apps
                                                       watchedApps:trafficRules
                                                  selectedProcesses:selected];
        NSMutableDictionary<NSString *, NSString *> *trafficApps = [NSMutableDictionary dictionary];
        for (NSString *identifier in detectedTraffic) {
            if (awdlTrafficRules[identifier]) {
                trafficApps[identifier] = awdlTrafficRules[identifier];
            }
            if (gameTraffic[identifier]) {
                gameModeApps[identifier] = gameTraffic[identifier];
            }
        }
        NSArray<NSString *> *gameModeNames = [gameModeApps.allValues sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
        NSDictionary<NSString *, NSNumber *> *trafficSamples = self->_trafficMonitor.lastReceivedBytes;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (reset) {
            self->_lastActivityAt = 0;
        }
        if (steam || nightjar || moonlight || running.count || trafficApps.count) {
            self->_lastActivityAt = now;
        }
        BOOL activityGrace = self->_lastActivityAt > 0 && now - self->_lastActivityAt <= 3;
        BOOL suppress = mode == ModeKeepDown || (mode == ModeAutomatic && activityGrace);
        AWDLAction action = permissionChanging ? AWDLNoChange
            : [self->_control updateSuppressing:suppress forceUp:forceUp immediate:reset permissionReady:permissionReady];
        AWDLState state = self->_control.state;
        NSString *error = permissionChanging ? nil : self->_control.lastError;

        NSMutableArray<NSString *> *sources = [NSMutableArray arrayWithCapacity:3];
        NSMutableDictionary<NSString *, NSString *> *activeSources = [runningApps mutableCopy];
        for (NSString *identifier in trafficApps) {
            activeSources[identifier] = [trafficApps[identifier] stringByAppendingString:@" (stream traffic)"];
        }
        if (steam) {
            [sources addObject:@"Steam Remote Play"];
            activeSources[@"Steam Remote Play stream"] = sources.lastObject;
        }
        if (nightjar) {
            [sources addObject:@"Nightjar"];
            activeSources[@"Nightjar stream"] = sources.lastObject;
        }
        if (moonlight) {
            [sources addObject:@"Moonlight"];
            activeSources[@"Moonlight stream"] = sources.lastObject;
        }
        NSString *reason = nil;
        if (action == AWDLTakeDown) {
            if (mode == ModeKeepDown) {
                reason = @"Keep Nearby Apple Connections Paused";
            } else if (activeSources.count) {
                NSArray<NSString *> *names = [activeSources.allValues sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
                reason = [names componentsJoinedByString:@" + "];
            } else {
                reason = @"Waiting for watched activity to settle";
            }
        } else if (action == AWDLBringUp) {
            if (forceUp) {
                reason = @"Stream Smoothing paused";
            } else if (reset) {
                reason = @"Watch settings changed";
            } else if (self->_lastActivityAt > 0) {
                reason = @"Watched activity ended";
            } else {
                reason = @"Returned to the previous connection state";
            }
        }
        [self->_history recordSources:activeSources state:state action:action reason:reason error:error];

        NSString *appActivity = running.count
            ? [@"Watched apps running · " stringByAppendingString:[running componentsJoinedByString:@" + "]] : nil;
        NSString *trafficActivity = nil;
        if (trafficApps.count) {
            NSArray<NSString *> *names = [trafficApps.allValues sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
            trafficActivity = [@"Stream traffic · " stringByAppendingString:[names componentsJoinedByString:@" + "]];
        } else if (trafficRules.count && self->_trafficMonitor.unavailable) {
            trafficActivity = @"Stream traffic data unavailable";
        }
        NSString *activity = appActivity || trafficActivity ? nil : @"No stream detected";
        if (sources.count) {
            activity = [@"Streaming · " stringByAppendingString:[sources componentsJoinedByString:@" + "]];
        } else if (watchNightjar && nightjarStatus == StreamLogUnavailable) {
            activity = @"Nightjar log unavailable";
        } else if (watchMoonlight && moonlightStatus == StreamLogUnavailable && !trafficApps[moonlightBundleID] &&
                   !runningApps[moonlightBundleID]) {
            activity = @"Moonlight log unavailable · Watching traffic";
        } else if (watchSteam && !steamValid) {
            activity = @"Steam process status unavailable";
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            self->_trafficSamples = trafficSamples;
            if (self->_quitting) {
                return;
            }
            if (!self->_settingsChanged && state == AWDLUp && !error) {
                self->_forceUp = NO;
            }
            [self renderState:state activity:activity appActivity:appActivity trafficActivity:trafficActivity error:error];
            [self updateGameModeForApps:gameModeNames];
            [self->_settings refreshActivity];
            if (self->_settingsChanged) {
                [self tick:nil];
            }
        });
    });
}

- (void)updateStatusButton:(AWDLState)state label:(NSString *)label
{
    NSStatusBarButton *button = _statusItem.button;
    if (!button.image || _displayedState != state) {
        NSString *name = state == AWDLUp ? @"ControllerUp" : state == AWDLDown ? @"ControllerDown" : nil;
        NSURL *resourceURL = name ? [NSBundle.mainBundle URLForResource:name withExtension:@"pdf"] : nil;
        NSImage *image = resourceURL ? [[NSImage alloc] initWithContentsOfURL:resourceURL] : nil;
        if (image) {
            image.size = NSMakeSize(18, 18);
        } else {
            NSString *fallback = state == AWDLUp ? @"arrow.up.circle"
                : state == AWDLDown ? @"arrow.down.circle" : @"questionmark.circle";
            NSImage *symbol = [NSImage imageWithSystemSymbolName:fallback accessibilityDescription:nil];
            NSImageSymbolConfiguration *configuration =
                [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
            image = [symbol imageWithSymbolConfiguration:configuration] ?: symbol;
        }
        image.template = YES;
        button.image = image ?: [NSImage imageNamed:NSImageNameActionTemplate];
        _displayedState = state;
    }
    button.toolTip = label;
    [button setAccessibilityLabel:label];
}

- (void)renderState:(AWDLState)state
           activity:(NSString *)activity
        appActivity:(NSString *)appActivity
    trafficActivity:(NSString *)trafficActivity
              error:(NSString *)error
{
    NSString *label = state == AWDLUp ? @"Nearby Apple connections on"
        : state == AWDLDown ? @"Nearby Apple connections paused" : @"Nearby connection status unavailable";
    _stateItem.title = label;
    [self updateStatusButton:state label:[@"SteadyPlay · " stringByAppendingString:label]];
    _activityItem.title = activity ?: @"";
    _activityItem.hidden = activity == nil;
    _runningAppsItem.title = appActivity ?: @"";
    _runningAppsItem.hidden = appActivity == nil;
    _trafficItem.title = trafficActivity ?: @"";
    _trafficItem.hidden = trafficActivity == nil;
    if (_permissionReady && [error containsString:@"sudo:"]) {
        _permissionReady = NO;
        [_settings refreshGeneral];
    }
    _error = error;
    _errorItem.hidden = error == nil;
}

- (void)alert:(NSString *)message detail:(NSString *)detail
{
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [NSAlert new];
    alert.messageText = message;
    alert.informativeText = detail ?: @"";
    [alert runModal];
}

- (void)showError:(id)sender
{
    (void)sender;
    [self alert:@"SteadyPlay could not change nearby Apple connections"
         detail:[NSString stringWithFormat:@"%@\n\nIf sudo requests a password, open Settings → General and choose Set Up Stream Smoothing.", _error]];
}

- (void)quit:(id)sender
{
    (void)sender;
    [NSApp terminate:nil];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
    if (!_worker) {
        return NSTerminateNow;
    }
    if (_quitting) {
        return NSTerminateLater;
    }
    _quitting = YES;
    BOOL permissionReady = _permissionReady;

    __block NSString *awdlFailure;
    __block NSString *gameModeFailure;
    __block NSString *gameModeActivity;
    dispatch_group_t restoration = dispatch_group_create();
    dispatch_group_async(restoration, _worker, ^{
        [self->_trafficMonitor stop];
        AWDLAction action = [self->_control updateSuppressing:NO forceUp:NO immediate:YES
                                              permissionReady:permissionReady];
        [self->_history recordSources:nil state:self->_control.state
                               action:action reason:@"SteadyPlay quit" error:self->_control.lastError];
        awdlFailure = self->_control.restorePending ? self->_control.lastError : nil;
    });
    dispatch_group_async(restoration, _gameModeWorker, ^{
        gameModeActivity = [self->_gameModeControl updateForApps:@[] immediate:YES];
        gameModeFailure = self->_gameModeControl.restorePending ? self->_gameModeControl.lastError : nil;
    });
    dispatch_group_notify(restoration, _worker, ^{
        if (gameModeActivity) {
            [self->_history recordMessage:gameModeActivity];
        }
        // AppKit waits in modal run-loop mode after NSTerminateLater. An update can
        // call terminate from the main dispatch queue, so another block there would wait for it to return.
        CFRunLoopRef mainRunLoop = CFRunLoopGetMain();
        CFRunLoopPerformBlock(mainRunLoop, (__bridge CFStringRef)NSModalPanelRunLoopMode, ^{
            if (awdlFailure || gameModeFailure) {
                [NSApp activateIgnoringOtherApps:YES];
                NSAlert *alert = [NSAlert new];
                alert.messageText = awdlFailure && gameModeFailure ? @"Nearby Apple connections and Game Mode could not be restored"
                    : awdlFailure ? @"Nearby Apple connections could not be restored" : @"Game Mode could not be restored";
                alert.informativeText = awdlFailure && gameModeFailure
                    ? [@[awdlFailure, gameModeFailure] componentsJoinedByString:@"\n\n"] : awdlFailure ?: gameModeFailure;
                [alert addButtonWithTitle:@"Keep Running"];
                [alert addButtonWithTitle:@"Quit Anyway"];
                if ([alert runModal] == NSAlertFirstButtonReturn) {
                    self->_quitting = NO;
                    [self->_updates cancelPendingInstallation];
                    [sender replyToApplicationShouldTerminate:NO];
                    [self tick:nil];
                    return;
                }
            }
            NSError *updateError = nil;
            if (![self->_updates launchPendingInstallation:&updateError]) {
                self->_quitting = NO;
                [self alert:@"Could not start the update installer" detail:updateError.localizedDescription];
                [sender replyToApplicationShouldTerminate:NO];
                [self tick:nil];
                return;
            }
            [self->_timer invalidate];
            [sender replyToApplicationShouldTerminate:YES];
        });
        CFRunLoopWakeUp(mainRunLoop);
    });
    return NSTerminateLater;
}

@end

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        if (argc == 6 && strcmp(argv[1], "--apply-update") == 0) {
            return install_staged_update([NSString stringWithUTF8String:argv[2]], (pid_t)strtol(argv[3], NULL, 10),
                                         (dev_t)strtoll(argv[4], NULL, 10), (ino_t)strtoull(argv[5], NULL, 10));
        }
        if (argc == 2 && strcmp(argv[1], "--remove-awdl-access") == 0) {
            AWDLControl *control = [AWDLControl new];
            NSString *error = restore_awdl_before_permission_removal(control) ?: awdl_configure_permission(NO);
            if (error.length) {
                fprintf(stderr, "%s\n", error.UTF8String);
            }
            return error ? 1 : 0;
        }
        if (argc == 2 && strcmp(argv[1], "--remove-login-item") == 0) {
            SMAppService *service = SMAppService.mainAppService;
            SMAppServiceStatus status = service.status;
            if (status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval) {
                NSError *error = nil;
                if (![service unregisterAndReturnError:&error]) {
                    fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
                    return 1;
                }
            }
            return 0;
        }

        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) MenuApp *delegate = [MenuApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
