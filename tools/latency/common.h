// common.h — shared by the latency tools: finding the device, what its samples look like, and run.h. The same in the
// SL 2, SL 3 and SL 4 drivers; the Sixty-series driver has its own, as its mixers' samples differ.
#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <string.h>
#include "run.h"

// The first CoreAudio device whose name contains `sub` (tools/device.sh's DEV), or kAudioObjectUnknown.
static AudioObjectID find(const char *sub) {
    // List the devices (up to 64).
    AudioObjectPropertyAddress a = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 sz = 0; AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, NULL, &sz);
    AudioObjectID ids[64]; if (sz > sizeof ids) sz = sizeof ids;
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &sz, ids);
    // Return the first whose name contains `sub`.
    for (UInt32 i = 0; i < sz / sizeof(AudioObjectID); i++) {
        CFStringRef nm = NULL; UInt32 s = sizeof(CFStringRef);
        AudioObjectPropertyAddress na = { kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        if (AudioObjectGetPropertyData(ids[i], &na, 0, NULL, &s, &nm) || !nm) continue;
        char buf[256]; CFStringGetCString(nm, buf, sizeof buf, kCFStringEncodingUTF8); CFRelease(nm);
        if (strstr(buf, sub)) return ids[i];
    }
    return kAudioObjectUnknown;
}

// A captured sample that is silence: the box's samples arrive as it sent them, so exactly 0 (chrec's dropouts).
static inline bool is_silence(float v) { return v == 0.0f; }
