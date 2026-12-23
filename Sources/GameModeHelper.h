#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

BOOL game_mode_supported(void);
NSURL *game_mode_support_directory(void);
NSURL * _Nullable prepare_game_mode_helper(NSURL *runningBundle);
BOOL preserve_game_mode_helper(NSURL *replacedBundle);

NS_ASSUME_NONNULL_END
