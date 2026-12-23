#import <Foundation/Foundation.h>
#include <sys/types.h>

NS_ASSUME_NONNULL_BEGIN

@class PreparedUpdate;
@class GameModeHelperOffer;

PreparedUpdate * _Nullable prepare_update(NSURL *image, unsigned long long size, NSString *digest,
                                         NSString *tag, NSError **error);
BOOL start_update_installer(PreparedUpdate *update, NSError **error);
void discard_update(PreparedUpdate *update);
GameModeHelperOffer * _Nullable update_helper_to_preserve(PreparedUpdate *update);
int install_staged_update(NSString *stagingPath, pid_t parent, dev_t device, ino_t inode);

// Prerelease bundles identify their channel via SteadyPlayReleaseTag.
NSString * _Nullable installed_release_version(NSBundle *bundle);

NS_ASSUME_NONNULL_END
