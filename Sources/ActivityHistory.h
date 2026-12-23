#import <Foundation/Foundation.h>
#import "StreamPolicy.h"

NS_ASSUME_NONNULL_BEGIN

@interface ActivityHistory : NSObject
@property(nonatomic, readonly) NSArray<NSDictionary<NSString *, id> *> *entries;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
- (void)recordSources:(nullable NSDictionary<NSString *, NSString *> *)sources
                state:(AWDLState)state
               action:(AWDLAction)action
               reason:(nullable NSString *)reason
                error:(nullable NSString *)error;
- (void)recordMessage:(NSString *)message;
@end

NS_ASSUME_NONNULL_END
