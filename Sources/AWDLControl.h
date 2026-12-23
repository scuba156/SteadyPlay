#import <Foundation/Foundation.h>
#import "StreamPolicy.h"

@interface AWDLControl : NSObject
@property(nonatomic, readonly) AWDLState state;
@property(nonatomic, readonly) BOOL restorePending;
@property(nonatomic, readonly, copy) NSString *lastError;
- (AWDLAction)updateSuppressing:(BOOL)suppress forceUp:(BOOL)forceUp immediate:(BOOL)immediate
               permissionReady:(BOOL)permissionReady;
@end
