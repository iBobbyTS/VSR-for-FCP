#pragma once
#include <stdint.h>
#include <math.h>
#include <notify.h>
#include <time.h>
#include <unistd.h>
#include <stdio.h>

// A volatile Darwin notify state, shared between the workflow and the FxPlug.
// Only carries the latest event (no image data). Times are rounded to ms.
static inline int VSRChannel(int reply) {
    char name[100];
    snprintf(name, sizeof(name), "local.vsr.playhead.%u.%s", getuid(), reply ? "match" : "event");
    int token = -1;
    return notify_register_check(name, &token) == NOTIFY_STATUS_OK ? token : -1;
}
static inline uint64_t VSRNow(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000000; }
static inline uint64_t VSREvent(double seconds, uint64_t now) {
    if (!isfinite(seconds) || fabs(seconds) > 2000000 || now == 0) return 0;
    return (now << 32) | (uint32_t)llround(seconds * 1000);
}
static inline uint64_t VSRRead(int token) {
    uint64_t state = 0;
    return token >= 0 && notify_get_state(token, &state) == NOTIFY_STATUS_OK ? state : 0;
}
static inline int VSRWrite(int token, uint64_t value) {
    return token >= 0 && notify_set_state(token, value) == NOTIFY_STATUS_OK;
}
static inline int VSRMatches(uint64_t event, double seconds, uint64_t now) {
    if (!event || !isfinite(seconds) || fabs(seconds) > 2000000) return 0;
    uint32_t age = (uint32_t)now - (uint32_t)(event >> 32);
    return age <= 200 && fabs(seconds * 1000 - (int32_t)event) <= 1.0;
}
