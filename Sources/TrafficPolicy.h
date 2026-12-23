#ifndef TRAFFIC_POLICY_H
#define TRAFFIC_POLICY_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    double previousStrongSample;
    double activeUntil;
} TrafficSignal;

bool traffic_sample_header(const char *line);
bool traffic_sample_row(const char *line, int *pid, uint64_t *received);
bool traffic_stream_active(TrafficSignal signal, double now);
void traffic_update(TrafficSignal *signal, uint64_t received, double now, bool lowBandwidth);

#endif
