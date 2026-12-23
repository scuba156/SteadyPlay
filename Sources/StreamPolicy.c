#include "StreamPolicy.h"
#include <ctype.h>
#include <string.h>

AWDLAction awdl_action(AWDLState state, bool suppress, bool restorePending, bool forceUp)
{
    if (state == AWDLUp && suppress && !forceUp) {
        return AWDLTakeDown;
    }
    if (state == AWDLDown && (forceUp || (restorePending && !suppress))) {
        return AWDLBringUp;
    }
    return AWDLNoChange;
}

static const char *after_digits(const char *cursor)
{
    const char *start = cursor;
    while (*cursor >= '0' && *cursor <= '9') {
        cursor++;
    }
    return start == cursor ? NULL : cursor;
}

StreamLogEvent nightjar_event(const char *line, const char *processStartedAt)
{
    // Nightjar prefixes each log line with a fixed-width UTC timestamp and a space.
    const size_t stampLength = 24;
    if (strlen(line) <= stampLength || line[23] != 'Z' || line[24] != ' ' ||
        strncmp(line, processStartedAt, stampLength) < 0) {
        return StreamLogNoEvent;
    }

    const char *message = line + stampLength + 1;
    const char start[] = "nightjar: streaming ";
    const char end[] = "nightjar: stream ended (";
    if (strncmp(message, end, sizeof(end) - 1) == 0) {
        return StreamLogEnded;
    }
    if (strncmp(message, start, sizeof(start) - 1) != 0) {
        return StreamLogNoEvent;
    }

    const char *width = after_digits(message + sizeof(start) - 1);
    const char *height = width && *width == 'x' ? after_digits(width + 1) : NULL;
    const char *fps = height && *height == '@' ? after_digits(height + 1) : NULL;
    return fps && *fps == ' ' && strstr(fps, " kbps, pacing ") ? StreamLogStarted : StreamLogNoEvent;
}

StreamLogEvent moonlight_event(const char *line)
{
    const char sdl[] = " - SDL ";
    const size_t timestampLength = 8;
    if (strlen(line) < timestampLength || strncmp(line + timestampLength, sdl, sizeof(sdl) - 1) != 0) {
        return StreamLogNoEvent;
    }
    const char *category = strchr(line + timestampLength + sizeof(sdl) - 1, ' ');
    const char application[] = " (0): ";
    if (!category || strncmp(category, application, sizeof(application) - 1) != 0) {
        return StreamLogNoEvent;
    }

    const char *message = category + sizeof(application) - 1;
    const char video[] = "Received first video packet after ";
    const char stopped[] = "Stopping video stream...";
    const char terminated[] = "Connection terminated: ";
    if (strncmp(message, video, sizeof(video) - 1) == 0) {
        const char *duration = after_digits(message + sizeof(video) - 1);
        if (duration && strncmp(duration, " ms", 3) == 0) {
            return StreamLogStarted;
        }
    }
    if (strncmp(message, stopped, sizeof(stopped) - 1) == 0 ||
        strncmp(message, terminated, sizeof(terminated) - 1) == 0) {
        return StreamLogEnded;
    }
    return StreamLogNoEvent;
}

static bool same_field(const char *begin, const char *end, const char *expected)
{
    size_t length = (size_t)(end - begin);
    return length == strlen(expected) && memcmp(begin, expected, length) == 0;
}

static bool includes_field(const char *begin, const char *end, const char *expected)
{
    while (begin < end) {
        while (begin < end && (*begin == ',' || isspace((unsigned char)*begin))) {
            begin++;
        }
        const char *field = begin;
        while (begin < end && *begin != ',' && !isspace((unsigned char)*begin)) {
            begin++;
        }
        if (same_field(field, begin, expected)) {
            return true;
        }
    }
    return false;
}

bool awdl_sudo_listing_ready(const char *listing)
{
    bool root = true;
    bool passwordless = false;
    bool commands = false;
    bool up = false;
    bool down = false;
    for (const char *cursor = listing; cursor && *cursor;) {
        const char *end = strchr(cursor, '\n');
        end = end ? end : cursor + strlen(cursor);
        const char *begin = cursor;
        cursor = *end ? end + 1 : end;
        while (begin < end && isspace((unsigned char)*begin)) {
            begin++;
        }
        while (end > begin && isspace((unsigned char)end[-1])) {
            end--;
        }
        if (strncmp(begin, "Sudoers entry:", sizeof("Sudoers entry:") - 1) == 0) {
            root = true;
            passwordless = false;
            commands = false;
        } else if (strncmp(begin, "RunAsUsers:", 11) == 0) {
            const char *value = begin + 11;
            root = (includes_field(value, end, "root") || includes_field(value, end, "ALL") ||
                    includes_field(value, end, "#0")) &&
                   !includes_field(value, end, "!root") && !includes_field(value, end, "!#0") &&
                   !includes_field(value, end, "!ALL");
        } else if (strncmp(begin, "Options:", 8) == 0) {
            passwordless = includes_field(begin + 8, end, "!authenticate");
        } else if (same_field(begin, end, "Commands:")) {
            commands = true;
        } else if (commands && root && begin < end) {
            bool negated = *begin == '!';
            const char *command = begin + negated;
            bool all = same_field(command, end, "ALL") || same_field(command, end, "/sbin/ifconfig");
            if (all || same_field(command, end, "/sbin/ifconfig awdl0 up")) {
                up = passwordless && !negated;
            }
            if (all || same_field(command, end, "/sbin/ifconfig awdl0 down")) {
                down = passwordless && !negated;
            }
        }
    }
    return up && down;
}
