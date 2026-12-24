#import "StreamMonitor.h"
#import "StreamPolicy.h"
#import <AppKit/AppKit.h>
#include <fcntl.h>
#include <libproc.h>
#include <stdio.h>
#include <sys/proc_info.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    pid_t pid;
    uint64_t seconds;
    uint64_t microseconds;
} ProcessIdentity;

NSString *const steamBundleID = @"com.valvesoftware.steam";
NSString *const nightjarBundleID = @"io.github.ramazankara.nightjar.macos";
NSString *const moonlightBundleID = @"com.moonlight-stream.Moonlight";

static BOOL is_steam(NSRunningApplication *app)
{
    return [app.bundleIdentifier isEqualToString:steamBundleID];
}

static BOOL is_nightjar(NSRunningApplication *app)
{
    return [app.bundleIdentifier.lowercaseString isEqualToString:nightjarBundleID] ||
           [app.executableURL.path.lowercaseString hasSuffix:@"/nightjar.app/contents/macos/nightjar"];
}

StreamClient stream_client_for_app(NSRunningApplication *app)
{
    if (is_steam(app)) {
        return StreamClientSteam;
    }
    if (is_nightjar(app)) {
        return StreamClientNightjar;
    }
    return [app.bundleIdentifier isEqualToString:moonlightBundleID] ? StreamClientMoonlight : StreamClientOther;
}

static ProcessIdentity identity_for_pid(pid_t pid)
{
    struct proc_bsdinfo info = {0};
    int size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info));
    if (size != sizeof(info) || info.pbi_uid != getuid()) {
        return (ProcessIdentity){0};
    }
    return (ProcessIdentity){pid, info.pbi_start_tvsec, info.pbi_start_tvusec};
}

BOOL enumerate_process_paths(BOOL includeSystem, BOOL (^visit)(pid_t pid, const char *path))
{
    uint32_t scope = includeSystem ? PROC_ALL_PIDS : PROC_UID_ONLY;
    uint32_t qualifier = includeSystem ? 0 : getuid();
    int bytes = proc_listpids(scope, qualifier, NULL, 0);
    if (bytes <= 0) {
        return NO;
    }
    NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)bytes + 64 * sizeof(pid_t)];
    int filled = proc_listpids(scope, qualifier, buffer.mutableBytes, (int)buffer.length);
    if (filled <= 0 || filled >= (int)buffer.length) {
        return NO;
    }

    const pid_t *pids = buffer.bytes;
    for (size_t i = 0; i < (size_t)filled / sizeof(pid_t); i++) {
        if (pids[i] <= 0) {
            continue;
        }
        char path[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(pids[i], path, sizeof(path)) <= 0) {
            continue;
        }
        if (visit(pids[i], path)) {
            break;
        }
    }
    return YES;
}

static BOOL steam_is_streaming(NSArray<NSRunningApplication *> *apps, BOOL *valid)
{
    NSMutableArray<NSString *> *roots = [NSMutableArray arrayWithObject:
        [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam/"]];
    for (NSRunningApplication *app in apps) {
        if (is_steam(app) && app.bundleURL.path) {
            [roots addObject:[app.bundleURL.path stringByAppendingString:@"/Contents/"]];
        }
    }

    __block BOOL found = NO;
    *valid = enumerate_process_paths(NO, ^BOOL(pid_t pid, const char *path) {
        (void)pid;
        const char *leaf = strrchr(path, '/');
        if (!leaf || strcmp(leaf + 1, "streaming_client") != 0) {
            return NO;
        }
        NSString *executable = [NSString stringWithUTF8String:path];
        for (NSString *root in roots) {
            if ([executable hasPrefix:root] ||
                [executable hasPrefix:[root.stringByResolvingSymlinksInPath stringByAppendingString:@"/"]]) {
                found = YES;
                return YES;
            }
        }
        return NO;
    });
    return found;
}

static BOOL is_moonlight(NSRunningApplication *app)
{
    return [app.bundleIdentifier isEqualToString:moonlightBundleID];
}

static ProcessIdentity app_process(NSArray<NSRunningApplication *> *apps, BOOL (*matches)(NSRunningApplication *))
{
    for (NSRunningApplication *app in apps) {
        if (!app.terminated && app.processIdentifier > 0 && matches(app)) {
            ProcessIdentity identity = identity_for_pid(app.processIdentifier);
            if (identity.pid > 0) {
                return identity;
            }
        }
    }
    return (ProcessIdentity){0};
}

static FILE *open_log(NSString *path, struct stat *info)
{
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        return NULL;
    }
    if (fstat(fd, info) == 0 && S_ISREG(info->st_mode)) {
        FILE *file = fdopen(fd, "r");
        if (file) {
            return file;
        }
    }
    close(fd);
    return NULL;
}

static off_t read_events(FILE *file, off_t offset, off_t size, BOOL *active,
                         StreamLogEvent (^parse)(const char *))
{
    const off_t maxRead = 8 * 1024 * 1024;
    BOOL skipFirst = size - offset > maxRead;
    if (skipFirst) {
        offset = size - maxRead;
    }
    if (fseeko(file, offset, SEEK_SET) != 0) {
        return offset;
    }

    char *line = NULL;
    size_t capacity = 0;
    while (offset < size) {
        ssize_t length = getline(&line, &capacity, file);
        if (length <= 0 || line[length - 1] != '\n' || length > size - offset) {
            // Retry an incomplete line once the client finishes writing it.
            break;
        }
        offset += length;
        if (skipFirst) {
            skipFirst = NO;
            continue;
        }
        StreamLogEvent event = parse(line);
        if (event != StreamLogNoEvent) {
            *active = event == StreamLogStarted;
        }
    }
    free(line);
    return offset;
}

static FILE *open_moonlight_log(pid_t pid)
{
    int bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (bytes <= 0) {
        return NULL;
    }
    NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)bytes + 32 * sizeof(struct proc_fdinfo)];
    int filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.mutableBytes, (int)buffer.length);
    if (filled <= 0 || (NSUInteger)filled >= buffer.length) {
        return NULL;
    }
    const struct proc_fdinfo *descriptors = buffer.bytes;
    for (int i = 0; i < filled / (int)sizeof(*descriptors); i++) {
        if (descriptors[i].proc_fdtype != PROX_FDTYPE_VNODE) {
            continue;
        }
        struct vnode_fdinfowithpath vnode = {0};
        if (proc_pidfdinfo(pid, descriptors[i].proc_fd, PROC_PIDFDVNODEPATHINFO, &vnode, sizeof(vnode)) != sizeof(vnode)) {
            continue;
        }
        const struct vinfo_stat *metadata = &vnode.pvip.vip_vi.vi_stat;
        vnode.pvip.vip_path[sizeof(vnode.pvip.vip_path) - 1] = '\0';
        NSString *path = [NSString stringWithUTF8String:vnode.pvip.vip_path];
        NSString *name = path.lastPathComponent;
        if (metadata->vst_uid != getuid() || !S_ISREG(metadata->vst_mode) ||
            ![name hasPrefix:@"Moonlight-"] || ![name hasSuffix:@".log"]) {
            continue;
        }
        // Match the actual log owned by this process even when other logs are nearby.
        int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
        if (fd >= 0) {
            struct stat info;
            if (fstat(fd, &info) == 0 && S_ISREG(info.st_mode) && info.st_uid == getuid() &&
                info.st_ino == metadata->vst_ino && (uint32_t)info.st_dev == metadata->vst_dev) {
                FILE *file = fdopen(fd, "r");
                if (file) {
                    return file;
                }
            }
            close(fd);
        }
    }
    return NULL;
}

@implementation StreamMonitor {
    ProcessIdentity _nightjar;
    ino_t _logInode;
    dev_t _logDevice;
    off_t _logOffset;
    BOOL _nightjarActive;
    ProcessIdentity _moonlight;
    FILE *_moonlightLog;
    off_t _moonlightOffset;
    BOOL _moonlightActive;
    NSTimeInterval _moonlightRetryAt;
}

- (void)dealloc
{
    if (_moonlightLog) {
        fclose(_moonlightLog);
    }
}

- (void)refreshMoonlight:(NSArray<NSRunningApplication *> *)apps
{
    ProcessIdentity current = app_process(apps, is_moonlight);
    if (current.pid != _moonlight.pid || current.seconds != _moonlight.seconds ||
        current.microseconds != _moonlight.microseconds) {
        if (_moonlightLog) {
            fclose(_moonlightLog);
            _moonlightLog = NULL;
        }
        _moonlight = current;
        _moonlightOffset = 0;
        _moonlightActive = NO;
        _moonlightRetryAt = 0;
    }
    if (!current.pid) {
        _moonlightStatus = StreamLogClosed;
        return;
    }

    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!_moonlightLog && now >= _moonlightRetryAt) {
        _moonlightLog = open_moonlight_log(current.pid);
        _moonlightRetryAt = now + 3;
    }
    struct stat info;
    if (!_moonlightLog || fstat(fileno(_moonlightLog), &info) != 0) {
        if (_moonlightLog) {
            fclose(_moonlightLog);
            _moonlightLog = NULL;
            _moonlightOffset = 0;
            _moonlightActive = NO;
        }
        _moonlightStatus = StreamLogUnavailable;
        return;
    }
    if (_moonlightOffset > info.st_size) {
        _moonlightOffset = 0;
        _moonlightActive = NO;
    }
    _moonlightOffset = read_events(_moonlightLog, _moonlightOffset, info.st_size, &_moonlightActive,
                                   ^StreamLogEvent(const char *line) {
        return moonlight_event(line);
    });
    _moonlightStatus = _moonlightActive ? StreamLogStreaming : StreamLogIdle;
}

- (BOOL)refreshWithRunningApplications:(NSArray<NSRunningApplication *> *)apps watchMoonlight:(BOOL)watchMoonlight
{
    [self refreshMoonlight:watchMoonlight ? apps : @[]];
    BOOL valid = NO;
    BOOL steam = steam_is_streaming(apps, &valid);
    if (valid) {
        _steamStreaming = steam;
    }

    ProcessIdentity current = app_process(apps, is_nightjar);
    BOOL changed = current.pid != _nightjar.pid || current.seconds != _nightjar.seconds ||
                   current.microseconds != _nightjar.microseconds;
    if (changed) {
        _nightjar = current;
        _logInode = 0;
        _logOffset = 0;
        _nightjarActive = NO;
    }
    if (current.pid == 0) {
        _nightjarStatus = StreamLogClosed;
        return valid;
    }

    NSString *directory = [NSHomeDirectory()
        stringByAppendingPathComponent:@"Library/Application Support/Nightjar/logs"];
    struct stat info;
    FILE *log = open_log([directory stringByAppendingPathComponent:@"nightjar.log"], &info);
    if (!log) {
        _nightjarStatus = StreamLogUnavailable;
        return valid;
    }

    time_t seconds = (time_t)current.seconds;
    struct tm utc;
    gmtime_r(&seconds, &utc);
    char date[20];
    strftime(date, sizeof(date), "%Y-%m-%dT%H:%M:%S", &utc);
    char startedAt[32];
    snprintf(startedAt, sizeof(startedAt), "%s.%03uZ", date, (unsigned)(current.microseconds / 1000));
    const char *start = startedAt;
    StreamLogEvent (^parse)(const char *) = ^StreamLogEvent(const char *line) {
        return nightjar_event(line, start);
    };

    if (_logInode != info.st_ino || _logDevice != info.st_dev || _logOffset > info.st_size) {
        struct stat previousInfo;
        FILE *previous = open_log([directory stringByAppendingPathComponent:@"nightjar.prev.log"], &previousInfo);
        if (previous) {
            off_t previousOffset = _logInode == previousInfo.st_ino && _logDevice == previousInfo.st_dev
                ? _logOffset : 0;
            read_events(previous, previousOffset, previousInfo.st_size, &_nightjarActive, parse);
            fclose(previous);
        }
        _logInode = info.st_ino;
        _logDevice = info.st_dev;
        _logOffset = 0;
    }

    _logOffset = read_events(log, _logOffset, info.st_size, &_nightjarActive, parse);
    fclose(log);
    _nightjarStatus = _nightjarActive ? StreamLogStreaming : StreamLogIdle;
    return valid;
}

@end
