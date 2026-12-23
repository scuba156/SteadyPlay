#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class GameModeHelperOffer;

BOOL game_mode_supported(void);
NSURL *game_mode_support_directory(void);
NSURL * _Nullable cached_game_mode_helper(void);
GameModeHelperOffer * _Nullable game_mode_helper_offer(NSURL *runningBundle, BOOL hasCachedHelper);
GameModeHelperOffer * _Nullable legacy_game_mode_helper_offer(NSURL *replacedBundle);
GameModeHelperOffer * _Nullable imported_game_mode_helper_offer(NSURL *file);

// Present on the main thread. The copy and completion run on the supplied queue.
void request_game_mode_helper_copy(GameModeHelperOffer *offer, BOOL beforeUpdate, dispatch_queue_t queue,
                                  void (^completion)(NSURL * _Nullable helper, BOOL approved));

NS_ASSUME_NONNULL_END
