/*
 * test-model-uids.c — the SL 2's UIDs against its last release's (tools/test-model-uids.inc.c says what it checks).
 */
#include "SL2Models.h"
#define DRIVER_ID SL2_DRIVER_ID
/* As the SL 2's driver 1.5.0 gives them (plugin/SL2Device.m, kAudioDevicePropertyDeviceUID and ModelUID). */
static const char *const kReleased[][2] = {
    { "com.rane.sl2.hal.device", "com.rane.sl2.hal.model" },
};
#include "test-model-uids.inc.c"
