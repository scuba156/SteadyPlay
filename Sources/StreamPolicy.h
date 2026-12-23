#ifndef STREAM_POLICY_H
#define STREAM_POLICY_H

#include <stdbool.h>

typedef enum {
    AWDLUnavailable,
    AWDLUp,
    AWDLDown
} AWDLState;

typedef enum {
    AWDLNoChange,
    AWDLBringUp,
    AWDLTakeDown
} AWDLAction;

typedef enum {
    StreamLogNoEvent,
    StreamLogStarted,
    StreamLogEnded
} StreamLogEvent;

AWDLAction awdl_action(AWDLState state, bool suppress, bool restorePending, bool forceUp);
StreamLogEvent nightjar_event(const char *line, const char *processStartedAt);
StreamLogEvent moonlight_event(const char *line);
bool awdl_sudo_listing_ready(const char *listing);

#endif
