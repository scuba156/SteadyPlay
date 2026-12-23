#import <Foundation/Foundation.h>

@interface GameModeControl : NSObject
@property(atomic, readonly) BOOL available;
@property(nonatomic, readonly) BOOL restorePending;
@property(nonatomic, readonly, copy) NSString *statusText;
@property(nonatomic, readonly, copy) NSString *lastError;

// Use the same serial queue for helper setup, updates, and restoration.
- (void)refreshCachedHelper;
- (NSString *)updateForApps:(NSArray<NSString *> *)apps immediate:(BOOL)immediate;
@end
