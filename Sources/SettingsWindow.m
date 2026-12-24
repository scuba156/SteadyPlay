#import "SettingsWindow.h"
#import "TrafficMonitor.h"
#import "UpdateController.h"
#import "UpdateInstaller.h"
#import <ServiceManagement/ServiceManagement.h>

@implementation SettingsApp
@end

static NSTextField *note(NSString *text)
{
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.textColor = NSColor.secondaryLabelColor;
    return label;
}

// Let the table size the cell while the control keeps its intrinsic height.
static NSTableCellView *centered_cell(NSControl *control)
{
    NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    control.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:control];
    [NSLayoutConstraint activateConstraints:@[
        [control.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:3],
        [control.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-3],
        [control.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]
    ]];
    return cell;
}

static NSStackView *section(NSView *view, NSArray<NSView *> *content)
{
    NSStackView *stack = [NSStackView stackViewWithViews:content];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:18],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:view.bottomAnchor constant:-18]
    ]];
    return stack;
}

static void add_choice(NSPopUpButton *popup, NSString *title, NSInteger tag)
{
    [popup addItemWithTitle:title];
    popup.lastItem.tag = tag;
}

static NSString *rule_title(AppRule rule)
{
    switch (rule) {
        case AppRuleOff: return @"Off";
        case AppRuleWhileOpen: return @"While Open";
        case AppRuleWhileStreaming: return @"While Streaming";
        case AppRuleTraffic: return @"While Streaming (Network Detection)";
        case AppRuleBuiltInAndOpen: return @"While Open + App Detection";
        case AppRuleBuiltInAndTraffic: return @"App Detection + Network Detection";
    }
}

@interface AppRulePopUpButton : NSPopUpButton
@property(nonatomic, weak) NSTableView *table;
@end

@implementation AppRulePopUpButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return self.enabled;
}

- (void)mouseDown:(NSEvent *)event
{
    // Select before AppKit starts tracking the menu, without rebuilding its row.
    NSTableView *table = self.table;
    NSInteger row = [table rowForView:self];
    if (self.enabled && !self.window.isKeyWindow) {
        [self.window makeKeyAndOrderFront:nil];
    }
    if (self.enabled && table && row >= 0 && table.selectedRow != row) {
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    }
    [super mouseDown:event];
}
@end

@interface SettingsWindow () <NSTableViewDataSource, NSTableViewDelegate, NSTabViewDelegate, NSWindowDelegate>
@end

@implementation SettingsWindow {
    __weak id<SettingsActions> _actions;
    __weak UpdateController *_updates;
    NSTabView *_tabs;
    NSTabViewItem *_generalTab;
    NSTabViewItem *_activityTab;
    NSTableView *_table;
    NSArray<SettingsApp *> *_apps;
    NSButton *_processesButton;
    NSButton *_removeButton;
    NSPopUpButton *_awdlMode;
    NSButton *_login;
    NSTextField *_permission;
    NSTextField *_gameModeAvailability;
    NSButton *_setUp;
    NSButton *_resetAWDL;
    NSTextField *_gameModeSetupStatus;
    NSButton *_setUpGameMode;
    NSButton *_importGameModeHelper;
    NSButton *_automaticUpdates;
    NSButton *_prereleases;
    NSButton *_checkNow;
    NSTextField *_updateStatus;
    NSTextView *_history;
    NSArray<NSDictionary<NSString *, id> *> *_entries;
    NSDateFormatter *_dateFormat;
}

- (instancetype)initWithActions:(id<SettingsActions>)actions updates:(UpdateController *)updates
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 756, 506)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    self = [super initWithWindow:window];
    if (self) {
        _actions = actions;
        _updates = updates;
        window.title = @"SteadyPlay Settings";
        window.delegate = self;
        window.minSize = NSMakeSize(748, 454);
        window.releasedWhenClosed = NO;
        window.tabbingMode = NSWindowTabbingModeDisallowed;
        [window center];

        _tabs = [[NSTabView alloc] initWithFrame:NSInsetRect(window.contentView.bounds, 14, 10)];
        _tabs.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _tabs.delegate = self;
        [window.contentView addSubview:_tabs];
        [self addAppsTab];
        [self addGeneralTab];
        [self addUpdatesTab];
        [self addActivityTab];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(updateStatusChanged:)
                                                    name:UpdateStatusDidChange object:updates];
    }
    return self;
}

- (NSTabViewItem *)addTab:(NSString *)title
{
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:title];
    item.label = title;
    item.view = [[NSView alloc] initWithFrame:NSZeroRect];
    [_tabs addTabViewItem:item];
    return item;
}

- (void)addAppsTab
{
    NSView *view = [self addTab:@"Apps"].view;
    _table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    _table.style = NSTableViewStyleInset;
    _table.delegate = self;
    _table.dataSource = self;
    _table.rowHeight = 32;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    [_table setAccessibilityLabel:@"App rules"];
    NSArray<NSString *> *titles = @[@"App", @"Stream Smoothing", @"Game Mode"];
    NSArray<NSNumber *> *widths = @[@180, @284, @158];
    for (NSUInteger index = 0; index < titles.count; index++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:titles[index]];
        column.title = titles[index];
        column.minWidth = index == 0 ? 140 : widths[index].doubleValue;
        column.width = widths[index].doubleValue;
        column.resizingMask = index == 0 ? NSTableColumnAutoresizingMask : 0;
        [_table addTableColumn:column];
    }

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    scroll.documentView = _table;
    NSButton *add = [NSButton buttonWithTitle:@"Add App…" target:self action:@selector(showAddMenu:)];
    _removeButton = [NSButton buttonWithTitle:@"Remove from List" target:self action:@selector(removeSelectedApp:)];
    _processesButton = [NSButton buttonWithTitle:@"Monitored Processes…" target:self action:@selector(showProcesses:)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[add, _removeButton, _processesButton]];
    buttons.spacing = 8;
    NSTextField *help = note(@"While Open activates the feature whenever the app is running. While Streaming activates it only when SteadyPlay detects a stream. macOS Default lets macOS manage Game Mode.");
    _gameModeAvailability = note([self gameModeAvailabilityText]);
    NSStackView *layout = section(view, @[scroll, buttons, help, _gameModeAvailability]);
    [NSLayoutConstraint activateConstraints:@[
        [scroll.widthAnchor constraintEqualToAnchor:layout.widthAnchor],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:180],
        [help.widthAnchor constraintEqualToAnchor:layout.widthAnchor],
        [_gameModeAvailability.widthAnchor constraintEqualToAnchor:layout.widthAnchor],
        [layout.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-18]
    ]];
}

- (NSString *)gameModeAvailabilityText
{
    switch ([_actions gameModeSetupState]) {
        case GameModeUnsupported: return @"Game Mode is unavailable. It requires Apple silicon and macOS 14 or later.";
        case GameModeChecking: return @"Checking Game Mode setup…";
        case GameModeSetupRequired: return @"To control Game Mode, choose Set Up Game Mode in General.";
        case GameModeReady: return @"Steam, Nightjar and Moonlight have built-in detection. Other apps use network detection.";
    }
}

- (void)refreshGameModeAvailability
{
    _gameModeAvailability.stringValue = [self gameModeAvailabilityText];
    [self reloadAppsSelecting:self.selectedApp.identifier];
}

- (void)addGeneralTab
{
    _generalTab = [self addTab:@"General"];
    NSView *view = _generalTab.view;
    _login = [NSButton checkboxWithTitle:@"Launch SteadyPlay at Login" target:_actions action:@selector(toggleLogin:)];

    _awdlMode = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _awdlMode.target = self;
    _awdlMode.action = @selector(changeAWDLMode:);
    [_awdlMode setAccessibilityLabel:@"Stream Smoothing"];
    for (NSNumber *choice in smoothing_modes()) {
        add_choice(_awdlMode, smoothing_title(choice.integerValue), choice.integerValue);
    }
    NSStackView *mode = [NSStackView stackViewWithViews:@[[NSTextField labelWithString:@"Stream Smoothing"], _awdlMode]];
    mode.alignment = NSLayoutAttributeCenterY;
    mode.spacing = 14;
    _permission = note(@"Checking Stream Smoothing permissions…");
    _setUp = [NSButton buttonWithTitle:@"Set Up Stream Smoothing…" target:_actions action:@selector(offerPermissionSetup:)];
    _resetAWDL = [NSButton buttonWithTitle:@"Remove Stream Smoothing Permissions…" target:_actions action:@selector(offerPermissionReset:)];
    NSStackView *permission = [NSStackView stackViewWithViews:@[_setUp, _resetAWDL]];
    permission.alignment = NSLayoutAttributeCenterY;
    permission.spacing = 14;
    _gameModeSetupStatus = note(@"Checking Game Mode setup…");
    _setUpGameMode = [NSButton buttonWithTitle:@"Set Up Game Mode…"
                                       target:_actions action:@selector(offerGameModeSetup:)];
    _importGameModeHelper = [NSButton buttonWithTitle:@"Import from File…"
                                              target:_actions action:@selector(chooseGameModeHelper:)];
    _importGameModeHelper.toolTip = @"Choose an Apple-signed gamepolicyctl file to control Game Mode.";
    NSStackView *gameMode = [NSStackView stackViewWithViews:@[_setUpGameMode, _importGameModeHelper]];
    gameMode.alignment = NSLayoutAttributeCenterY;
    gameMode.spacing = 14;
    section(view, @[
        _login, mode, note(@"Stream Smoothing pauses nearby Apple connections to reduce stutter. AirDrop may be unavailable while it’s active. Automatic follows your app rules."),
        _permission, permission, _gameModeSetupStatus, gameMode
    ]);
}

- (void)addActivityTab
{
    _activityTab = [self addTab:@"Activity"];
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.borderType = NSBezelBorder;
    _history = (NSTextView *)scroll.documentView;
    _history.editable = NO;
    _history.textContainerInset = NSMakeSize(10, 10);
    [_history setAccessibilityLabel:@"Recent activity"];
    _dateFormat = [NSDateFormatter new];
    _dateFormat.dateStyle = NSDateFormatterShortStyle;
    _dateFormat.timeStyle = NSDateFormatterMediumStyle;
    NSView *view = _activityTab.view;
    NSStackView *layout = section(view, @[note(@"The 25 most recent events are saved on this Mac."), scroll]);
    [NSLayoutConstraint activateConstraints:@[
        [scroll.widthAnchor constraintEqualToAnchor:layout.widthAnchor],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:200],
        [layout.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-18]
    ]];
}

- (void)addUpdatesTab
{
    NSView *view = [self addTab:@"Updates"].view;
    NSString *version = installed_release_version(NSBundle.mainBundle);
    NSTextField *installedVersion = note([NSString stringWithFormat:@"Installed version: %@", version ?: @"Unknown"]);
    _automaticUpdates = [NSButton checkboxWithTitle:@"Check for updates automatically"
                                             target:self action:@selector(changeAutomaticUpdates:)];
    _prereleases = [NSButton checkboxWithTitle:@"Include Beta and Pre-release Versions"
                                        target:self action:@selector(changePrereleases:)];
    _checkNow = [NSButton buttonWithTitle:@"Check for Updates" target:_updates action:@selector(checkNow:)];
    _updateStatus = note(@"");
    _updateStatus.lineBreakMode = NSLineBreakByTruncatingTail;
    NSStackView *stack = section(view, @[
        installedVersion, _automaticUpdates, note(@"Checks GitHub at launch and daily. You approve each update."), _prereleases,
        _checkNow, _updateStatus
    ]);
    [_updateStatus.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    [self refreshUpdates];
}

- (void)refreshUpdates
{
    _automaticUpdates.state = _updates.automaticallyChecks ? NSControlStateValueOn : NSControlStateValueOff;
    _prereleases.state = _updates.includesPrereleases ? NSControlStateValueOn : NSControlStateValueOff;
    _prereleases.enabled = !_updates.busy;
    _checkNow.enabled = !_updates.busy;
    _updateStatus.stringValue = _updates.status;
    _updateStatus.toolTip = _updates.status;
}

- (void)updateStatusChanged:(NSNotification *)notification
{
    (void)notification;
    [self refreshUpdates];
}

- (void)changeAutomaticUpdates:(NSButton *)sender
{
    _updates.automaticallyChecks = sender.state == NSControlStateValueOn;
    [self refreshUpdates];
}

- (void)changePrereleases:(NSButton *)sender
{
    _updates.includesPrereleases = sender.state == NSControlStateValueOn;
    [self refreshUpdates];
}

- (void)open
{
    [self reloadAppsSelecting:self.selectedApp.identifier];
    [self refreshGeneral];
    [self refreshUpdates];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    if ([NSApp respondsToSelector:@selector(activate)]) {
        [NSApp performSelector:@selector(activate)];
    } else {
        [NSApp activateIgnoringOtherApps:YES];
    }
    [self refreshActivity];
}

- (void)windowWillClose:(NSNotification *)notification
{
    (void)notification;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
}

- (void)refreshGeneral
{
    NSInteger status = [_actions loginStatus];
    _login.state = status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _login.title = status == SMAppServiceStatusRequiresApproval ? @"Allow SteadyPlay to Launch at Login…" : @"Launch SteadyPlay at Login";
    [_awdlMode selectItemWithTag:[_actions awdlMode]];
    _permission.stringValue = [_actions awdlPermissionStatus];
    _setUp.enabled = [_actions canSetUpAWDL];
    _resetAWDL.enabled = [_actions canResetAWDLPermissions];
    GameModeSetupState setup = [_actions gameModeSetupState];
    _gameModeSetupStatus.stringValue = setup == GameModeReady ? @"Game Mode control is ready."
        : setup == GameModeSetupRequired ? @"Game Mode · Setup Required" : [self gameModeAvailabilityText];
    _setUpGameMode.title = setup == GameModeReady ? @"Check Game Mode Setup…" : @"Set Up Game Mode…";
    _setUpGameMode.enabled = [_actions canSetUpGameMode];
    _importGameModeHelper.enabled = _setUpGameMode.enabled;
}

- (void)refreshActivity
{
    if (!self.window.isVisible || _tabs.selectedTabViewItem != _activityTab) {
        return;
    }
    NSArray<NSDictionary<NSString *, id> *> *entries = [_actions activityEntries];
    if ([entries isEqualToArray:_entries]) {
        return;
    }
    _entries = entries;
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    NSDictionary *dateStyle = @{
        NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular]
    };
    NSDictionary *messageStyle = @{
        NSForegroundColorAttributeName: NSColor.labelColor,
        NSFontAttributeName: [NSFont systemFontOfSize:13]
    };
    for (NSDictionary *entry in entries) {
        NSString *date = [_dateFormat stringFromDate:entry[@"date"]];
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:date attributes:dateStyle]];
        NSString *line = [NSString stringWithFormat:@"\n%@\n\n", entry[@"message"]];
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:line attributes:messageStyle]];
    }
    if (!text.length) {
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"No activity yet" attributes:dateStyle]];
    }
    [_history.textStorage setAttributedString:text];
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)item
{
    (void)tabView;
    if (item == _activityTab) {
        [self refreshActivity];
    } else if (item == _generalTab) {
        [self refreshGeneral];
    }
}

- (void)changeAWDLMode:(NSPopUpButton *)sender
{
    [_actions setAWDLMode:sender.selectedTag];
}

- (SettingsApp *)selectedApp
{
    NSInteger row = _table.selectedRow;
    return row >= 0 && row < (NSInteger)_apps.count ? _apps[(NSUInteger)row] : nil;
}

- (void)reloadAppsSelecting:(NSString *)identifier
{
    _apps = [_actions settingsApps];
    [_table reloadData];
    NSInteger row = -1;
    for (NSUInteger index = 0; index < _apps.count; index++) {
        if ([_apps[index].identifier isEqualToString:identifier]) {
            row = (NSInteger)index;
            break;
        }
    }
    [_table deselectAll:nil];
    if (row >= 0) {
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
        [_table scrollRowToVisible:row];
    }
    [self updateAppButtons];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
    (void)table;
    return (NSInteger)_apps.count;
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    SettingsApp *app = _apps[(NSUInteger)row];
    if (column == table.tableColumns[0]) {
        NSTextField *label = [NSTextField labelWithString:app.name];
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.toolTip = app.identifier;
        NSTableCellView *cell = centered_cell(label);
        cell.textField = label;
        return cell;
    }
    BOOL gameMode = column == table.tableColumns[2];
    AppRule rule = gameMode ? app.gameModeRule : app.awdlRule;
    AppRulePopUpButton *popup = [[AppRulePopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    popup.table = table;
    popup.autoenablesItems = NO;
    popup.target = self;
    popup.action = gameMode ? @selector(changeGameModeRule:) : @selector(changeAWDLRule:);
    [popup setAccessibilityLabel:[NSString stringWithFormat:@"%@, %@", column.title, app.name]];
    GameModeSetupState setup = [_actions gameModeSetupState];
    if (gameMode && setup != GameModeReady) {
        NSString *title = setup == GameModeUnsupported ? @"Unavailable"
            : setup == GameModeChecking ? @"Checking…" : @"Setup Required";
        add_choice(popup, title, AppRuleOff);
        popup.toolTip = [self gameModeAvailabilityText];
        popup.enabled = NO;
        return centered_cell(popup);
    }
    for (AppRule choice = AppRuleOff; choice <= AppRuleWhileStreaming; choice++) {
        NSString *title = gameMode && choice == AppRuleOff ? @"macOS Default" : rule_title(choice);
        add_choice(popup, title, choice);
    }
    if (!gameMode && app.hasBuiltInDetection) {
        add_choice(popup, rule_title(AppRuleTraffic), AppRuleTraffic);
        if (rule == AppRuleBuiltInAndOpen || rule == AppRuleBuiltInAndTraffic) {
            add_choice(popup, rule_title(rule), rule);
        }
    }
    [popup selectItemWithTag:rule];
    if (gameMode && rule == AppRuleOff) {
        popup.toolTip = @"SteadyPlay leaves Game Mode up to macOS for this app.";
    } else {
        popup.toolTip = app.hasBuiltInDetection && rule != AppRuleTraffic && rule != AppRuleBuiltInAndTraffic
            ? @"While Streaming uses the app’s built-in detector when available."
            : @"Network detection estimates when you’re streaming from incoming traffic for the monitored processes.";
    }
    return centered_cell(popup);
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    (void)notification;
    [self updateAppButtons];
}

- (void)updateAppButtons
{
    SettingsApp *app = self.selectedApp;
    _processesButton.enabled = app != nil;
    _removeButton.enabled = app != nil && !app.hasBuiltInDetection;
}

- (void)changeRule:(NSPopUpButton *)sender gameMode:(BOOL)gameMode
{
    NSInteger row = [_table rowForView:sender];
    if (row >= 0 && row < (NSInteger)_apps.count) {
        SettingsApp *app = _apps[(NSUInteger)row];
        [_actions setRule:sender.selectedTag forApp:app gameMode:gameMode];
        [self reloadAppsSelecting:app.identifier];
    }
}

- (void)changeAWDLRule:(NSPopUpButton *)sender
{
    [self changeRule:sender gameMode:NO];
}

- (void)changeGameModeRule:(NSPopUpButton *)sender
{
    [self changeRule:sender gameMode:YES];
}

- (void)showAddMenu:(NSButton *)sender
{
    NSMenu *menu = [NSMenu new];
    NSMenuItem *choose = [menu addItemWithTitle:@"Browse Applications…" action:@selector(chooseApp:) keyEquivalent:@""];
    choose.target = self;
    [menu addItem:NSMenuItem.separatorItem];
    NSDictionary<NSString *, NSString *> *apps = [_actions availableRunningApps];
    NSMenuItem *heading = [menu addItemWithTitle:apps.count ? @"Running Apps" : @"No running apps"
                                       action:NULL keyEquivalent:@""];
    heading.enabled = NO;
    NSCountedSet *names = [[NSCountedSet alloc] initWithArray:apps.allValues];
    for (NSString *identifier in [apps keysSortedByValueUsingSelector:@selector(localizedStandardCompare:)]) {
        NSString *name = apps[identifier];
        NSString *title = [names countForObject:name] > 1
            ? [NSString stringWithFormat:@"%@ (%@)", name, identifier] : name;
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(addRunningApp:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = @[identifier, name];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 3) inView:sender];
}

- (void)addRunningApp:(NSMenuItem *)sender
{
    NSArray<NSString *> *choice = sender.representedObject;
    [_actions addSettingsApp:choice[0] name:choice[1]];
    [self reloadAppsSelecting:choice[0]];
}

- (void)chooseApp:(id)sender
{
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.prompt = @"Add App";
    panel.directoryURL = [NSURL fileURLWithPath:@"/Applications" isDirectory:YES];
    panel.canChooseDirectories = NO;
    panel.treatsFilePackagesAsDirectories = NO;
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK) {
            return;
        }
        NSURL *url = panel.URL;
        NSBundle *bundle = [NSBundle bundleWithURL:url];
        NSString *identifier = bundle.bundleIdentifier;
        if (![url.pathExtension.lowercaseString isEqualToString:@"app"] || !identifier.length ||
            [identifier isEqualToString:NSBundle.mainBundle.bundleIdentifier]) {
            NSAlert *alert = [NSAlert new];
            alert.messageText = @"Choose another application";
            alert.informativeText = @"Select a macOS .app bundle other than SteadyPlay.";
            [alert beginSheetModalForWindow:self.window completionHandler:nil];
            return;
        }
        NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
        if (!name.length) {
            name = url.URLByDeletingPathExtension.lastPathComponent;
        }
        [self->_actions addSettingsApp:identifier name:name];
        [self reloadAppsSelecting:identifier];
    }];
}

- (void)removeSelectedApp:(id)sender
{
    (void)sender;
    SettingsApp *app = self.selectedApp;
    if (app && !app.hasBuiltInDetection) {
        [_actions removeSettingsApp:app];
        [self reloadAppsSelecting:nil];
    }
}

- (void)showProcesses:(id)sender
{
    (void)sender;
    SettingsApp *app = self.selectedApp;
    if (!app) {
        return;
    }
    NSArray<NSString *> *selected = [_actions selectedProcessesForApp:app.identifier];
    NSArray<NSString *> *running = running_app_process_paths(app.identifier);
    NSMutableSet<NSString *> *paths = [NSMutableSet setWithArray:running];
    [paths addObjectsFromArray:selected];
    NSArray<NSString *> *sorted = [paths.allObjects sortedArrayUsingComparator:^(NSString *first, NSString *second) {
        NSComparisonResult result = [first.lastPathComponent localizedStandardCompare:second.lastPathComponent];
        return result == NSOrderedSame ? [first compare:second] : result;
    }];

    NSAlert *alert = [NSAlert new];
    if (!running.count) {
        alert.messageText = [NSString stringWithFormat:@"No running processes detected for %@", app.name];
        alert.informativeText = @"Open the app, start a stream if needed, then reopen Monitored Processes.";
        if (selected.count) {
            alert.informativeText = [alert.informativeText stringByAppendingString:
                @"\n\nOnly saved selections are shown below. Clear all selections to monitor all processes when the app runs."];
        }
    } else {
        alert.messageText = [NSString stringWithFormat:@"Monitored Processes for %@", app.name];
        alert.informativeText = @"Choose which processes SteadyPlay uses for network detection. Leave all boxes unchecked to monitor every process it finds for this app.";
    }
    NSNumber *sample = running.count ? [_actions trafficSampleForApp:app.identifier] : nil;
    if (sample) {
        alert.informativeText = [alert.informativeText stringByAppendingFormat:
            @"\n\nLatest traffic sample: %.1f KiB received.", sample.doubleValue / 1024.0];
    }
    [alert addButtonWithTitle:sorted.count ? @"Done" : @"OK"];
    NSMutableArray<NSButton *> *choices = [NSMutableArray arrayWithCapacity:sorted.count];
    if (sorted.count) {
        [alert addButtonWithTitle:@"Cancel"];
        CGFloat height = sorted.count * 26 + 8;
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 420, MIN(height, 320))];
        scroll.hasVerticalScroller = height > 320;
        scroll.borderType = NSBezelBorder;
        NSView *list = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(scroll.contentView.bounds), height)];
        list.autoresizingMask = NSViewWidthSizable;
        scroll.documentView = list;
        NSCountedSet *names = [[NSCountedSet alloc] initWithArray:[sorted valueForKey:@"lastPathComponent"]];
        for (NSString *path in sorted) {
            NSString *name = path.lastPathComponent;
            NSString *title = [names countForObject:name] > 1 ? path : name;
            if (![running containsObject:path]) {
                title = [title stringByAppendingString:@" (not running)"];
            }
            NSButton *choice = [NSButton checkboxWithTitle:title target:nil action:NULL];
            choice.toolTip = path;
            choice.state = [selected containsObject:path] ? NSControlStateValueOn : NSControlStateValueOff;
            choice.frame = NSMakeRect(9, height - (choices.count + 1) * 26 - 4, NSWidth(list.bounds) - 18, 24);
            choice.autoresizingMask = NSViewWidthSizable;
            [list addSubview:choice];
            [choices addObject:choice];
        }
        [list scrollPoint:NSMakePoint(0, height - NSHeight(scroll.contentView.bounds))];
        alert.accessoryView = scroll;
    }
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn && choices.count) {
            NSMutableArray<NSString *> *pathsToWatch = [NSMutableArray array];
            [choices enumerateObjectsUsingBlock:^(NSButton *choice, NSUInteger index, BOOL *stop) {
                (void)stop;
                if (choice.state == NSControlStateValueOn) {
                    [pathsToWatch addObject:sorted[index]];
                }
            }];
            if (![[NSSet setWithArray:pathsToWatch] isEqualToSet:[NSSet setWithArray:selected]]) {
                [self->_actions setSelectedProcesses:pathsToWatch forApp:app.identifier];
            }
        }
    }];
}
@end
