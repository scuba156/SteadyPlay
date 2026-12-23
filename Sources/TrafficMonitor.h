#import <Foundation/Foundation.h>

@class NSRunningApplication;

NSArray<NSString *> *running_app_process_paths(NSString *identifier);

@interface TrafficMonitor : NSObject
@property(nonatomic, readonly) BOOL unavailable;
@property(nonatomic, readonly) NSDictionary<NSString *, NSNumber *> *lastReceivedBytes;
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (NSDictionary<NSString *, NSString *> *)refreshWithRunningApplications:(NSArray<NSRunningApplication *> *)apps
                                                            watchedApps:(NSDictionary<NSString *, NSString *> *)watched
                                                       selectedProcesses:(NSDictionary<NSString *, NSArray<NSString *> *> *)selected;
- (void)stop;
@end
