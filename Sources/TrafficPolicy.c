#include "TrafficPolicy.h"
#include <limits.h>
#include <string.h>

static const char *field_end(const char *line)
{
    const char *end = line + strlen(line);
    while (end > line && (end[-1] == ',' || end[-1] == ' ' ||
                          end[-1] == '\t' || end[-1] == '\r' || end[-1] == '\n')) {
        end--;
    }
    return end;
}

static const char *field_start(const char *line, const char *end)
{
    const char *start = end;
    while (start > line && start[-1] != ',') {
        start--;
    }
    while (start < end && (*start == ' ' || *start == '\t')) {
        start++;
    }
    return start;
}

static bool decimal_field(const char *start, const char *end, uint64_t *value)
{
    if (start >= end) {
        return false;
    }
    uint64_t result = 0;
    for (const char *p = start; p < end; p++) {
        if (*p < '0' || *p > '9') {
            return false;
        }
        unsigned digit = (unsigned)(*p - '0');
        if (result > (UINT64_MAX - digit) / 10) {
            return false;
        }
        result = result * 10 + digit;
    }
    *value = result;
    return true;
}

bool traffic_sample_header(const char *line)
{
    const char *end = field_end(line);
    const char *start = field_start(line, end);
    const char column[] = "bytes_in";
    return (size_t)(end - start) == sizeof(column) - 1 && memcmp(start, column, sizeof(column) - 1) == 0;
}

bool traffic_sample_row(const char *line, int *pid, uint64_t *received)
{
    const char *end = field_end(line);
    const char *bytes = field_start(line, end);
    if (!decimal_field(bytes, end, received)) {
        return false;
    }
    const char *nameEnd = bytes;
    while (nameEnd > line && nameEnd[-1] != ',') {
        nameEnd--;
    }
    if (nameEnd == line) {
        return false;
    }
    nameEnd--;
    while (nameEnd > line && (nameEnd[-1] == ' ' || nameEnd[-1] == '\t')) {
        nameEnd--;
    }
    if (nameEnd > line && nameEnd[-1] == '"') {
        nameEnd--;
    }
    const char *nameStart = field_start(line, nameEnd);
    const char *pidStart = nameEnd;
    while (pidStart > nameStart && pidStart[-1] != '.') {
        pidStart--;
    }
    uint64_t process;
    if (pidStart == nameStart || !decimal_field(pidStart, nameEnd, &process) || process == 0 || process > INT_MAX) {
        return false;
    }
    *pid = (int)process;
    return true;
}

bool traffic_stream_active(TrafficSignal signal, double now)
{
    return now < signal.activeUntil;
}

void traffic_update(TrafficSignal *signal, uint64_t received, double now, bool lowBandwidth)
{
    const uint64_t startBytes = lowBandwidth ? 8 * 1024 : 160 * 1024;
    const uint64_t sustainBytes = lowBandwidth ? 2 * 1024 : 64 * 1024;
    const double confirmationWindow = lowBandwidth ? 8 : 4;
    const double holdSeconds = lowBandwidth ? 20 : 5;

    if (traffic_stream_active(*signal, now)) {
        if (received >= sustainBytes) {
            signal->activeUntil = now + holdSeconds;
        }
        return;
    }
    if (received < startBytes) {
        // Remote desktop sends screen changes in bursts, with gaps on static screens.
        if (!lowBandwidth) {
            signal->previousStrongSample = 0;
        }
        return;
    }
    if (signal->previousStrongSample > 0 && now - signal->previousStrongSample <= confirmationWindow) {
        signal->activeUntil = now + holdSeconds;
        signal->previousStrongSample = 0;
    } else {
        signal->previousStrongSample = now;
    }
}
