#import <Foundation/Foundation.h>

BOOL awdl_permission_ready(void);

// nil reports success and an empty string reports a cancelled authorization.
NSString *awdl_configure_permission(BOOL enable);
