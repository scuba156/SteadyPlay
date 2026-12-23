#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class UpdateController;

typedef NS_ENUM(NSInteger, AppRule) {
    AppRuleOff,
    AppRuleWhileOpen,
    AppRuleWhileStreaming,
    AppRuleTraffic,
    AppRuleBuiltInAndOpen,
    AppRuleBuiltInAndTraffic
};

@interface SettingsApp : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *name;
@property(nonatomic) BOOL hasBuiltInDetection;
@property(nonatomic) AppRule awdlRule;
@property(nonatomic) AppRule gameModeRule;
@end

@protocol SettingsActions <NSObject>
- (NSArray<SettingsApp *> *)settingsApps;
- (NSDictionary<NSString *, NSString *> *)availableRunningApps;
- (void)addSettingsApp:(NSString *)identifier name:(NSString *)name;
- (void)removeSettingsApp:(SettingsApp *)app;
- (void)setRule:(AppRule)rule forApp:(SettingsApp *)app gameMode:(BOOL)gameMode;
- (BOOL)gameModeAvailable;
- (NSArray<NSString *> *)selectedProcessesForApp:(NSString *)identifier;
- (void)setSelectedProcesses:(NSArray<NSString *> *)paths forApp:(NSString *)identifier;
- (nullable NSNumber *)trafficSampleForApp:(NSString *)identifier;
- (NSInteger)awdlMode;
- (void)setAWDLMode:(NSInteger)mode;
- (NSInteger)loginStatus;
- (void)toggleLogin:(nullable id)sender;
- (NSString *)awdlPermissionStatus;
- (BOOL)canSetUpAWDL;
- (void)offerPermissionSetup:(nullable id)sender;
- (BOOL)canResetAWDLPermissions;
- (void)offerPermissionReset:(nullable id)sender;
- (NSString *)gameModeSetupStatus;
- (BOOL)canSetUpGameMode;
- (void)offerGameModeSetup:(nullable id)sender;
- (void)chooseGameModeHelper:(nullable id)sender;
- (NSArray<NSDictionary<NSString *, id> *> *)activityEntries;
@end

@interface SettingsWindow : NSWindowController
- (instancetype)initWithActions:(id<SettingsActions>)actions updates:(UpdateController *)updates;
- (void)open;
- (void)refreshGeneral;
- (void)refreshGameModeAvailability;
- (void)refreshActivity;
@end

NS_ASSUME_NONNULL_END
