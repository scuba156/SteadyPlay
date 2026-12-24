#import <Foundation/Foundation.h>

@class NSRunningApplication;

extern NSString *const steamBundleID;
extern NSString *const nightjarBundleID;
extern NSString *const moonlightBundleID;
typedef NS_ENUM(NSInteger, StreamClient) {
    StreamClientOther,
    StreamClientSteam,
    StreamClientNightjar,
    StreamClientMoonlight
};
StreamClient stream_client_for_app(NSRunningApplication *app);
BOOL enumerate_process_paths(BOOL includeSystem, BOOL (^visit)(pid_t pid, const char *path));

typedef NS_ENUM(NSInteger, StreamLogStatus) {
    StreamLogClosed,
    StreamLogUnavailable,
    StreamLogIdle,
    StreamLogStreaming
};

@interface StreamMonitor : NSObject
@property(nonatomic, readonly) BOOL steamStreaming;
@property(nonatomic, readonly) StreamLogStatus nightjarStatus;
@property(nonatomic, readonly) StreamLogStatus moonlightStatus;
- (BOOL)refreshWithRunningApplications:(NSArray<NSRunningApplication *> *)apps watchMoonlight:(BOOL)watchMoonlight;
@end
