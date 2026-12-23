#import <Foundation/Foundation.h>

BOOL awdl_permission_ready(void);
BOOL awdl_permission_rule_present(void);

// nil reports success and an empty string reports a cancelled authorization.
NSString *awdl_configure_permission(BOOL enable);
