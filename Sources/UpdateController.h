#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const UpdateStatusDidChange;

@interface UpdateController : NSObject
@property(nonatomic) BOOL automaticallyChecks;
@property(nonatomic) BOOL includesPrereleases;
@property(nonatomic, readonly, getter=isBusy) BOOL busy;
@property(nonatomic, readonly, copy) NSString *status;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
- (void)start;
- (void)checkNow:(nullable id)sender;
- (BOOL)launchPendingInstallation:(NSError **)error;
- (void)cancelPendingInstallation;
@end

NS_ASSUME_NONNULL_END
