// sl2dbg — send a debug command to the SL 2 driver (debug build only: make plugin DEBUG=1).
// The driver handles these itself and never sends them to the box; a release build refuses them.
//   sl2dbg stall <ms>         hold the driver's USB queue this long, once, as a stall in USB
//                             completion delivery would
//   sl2dbg errpkts <n>        treat the next n capture packets as errored
//   sl2dbg lose <ms>          the next capture request skips that many USB frames (1-1000): that much input is missed,
//                             filled with silence and counted as after a long stall, with playback untouched; the gap
//                             comes where the capture queue ends, its depth (256 ms) later
//   sl2dbg capdepth <n>       the next streams' capture requests in flight (0: the driver's own; 1-256)
//   sl2dbg caplead <n>        the next streams' first capture request n frames ahead (0: the driver's 32; 8-200)
//   sl2dbg playdepth <n>      the next streams' playback transfers queued (0: the driver's own; 1-256)
//   sl2dbg noearly 1|0        1: the early capture read places nothing, as on a Mac where it can't
//                             work (the next stream judges it not working, and the status and
//                             log say so)
//   sl2dbg hold <n>           send the next n playback packets empty (1/8 ms each, 1-255), so nothing
//                             reaches the box's playback for that long; they go out with the queue's
//                             far end, about 1/8 s later
//   sl2dbg reserve <n>        keep n samples more (or fewer) in the box's playback reserve than the driver
//                             does, from the next stream (-6 to 12; normally 0): how near it is to running dry
//   sl2dbg oldclock 1|0       1: the USB clock from frame numbers, as on macOS 12 to 15; 0: as this
//                             macOS has it. Set it with nothing streaming
//   sl2dbg fault              close the box as after an exception in a USB call (the driver's usb_fault): the next use
//                             (a stream, a command) opens it again
//   sl2dbg relist             set the device up again, as a new input safety offset does (it leaves the HAL's list for
//                             half a second), with nothing streaming
//   sl2dbg cfgsafety 1|0      1: a new input safety offset (sl2panel safety) reaches the HAL by a
//                             configuration change, the device staying listed; 0: by taking the device
//                             out of the list for half a second, as a release build does. On trial: the
//                             log says when the HAL reads the offset
#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../plugin/SL2Models.h"   /* the device's UID and the driver's HID property */

static int usage(void) {
    fprintf(stderr, "usage: sl2dbg stall <ms> | errpkts <n> | lose <ms> | capdepth <n> | caplead <n> | playdepth <n> | noearly 1|0 | hold <n> | reserve <n> | oldclock 1|0 | cfgsafety 1|0 | fault | relist\n");
    return 2;
}

/* The driver's debug commands (SL2_CMD_DBG_* in plugin/SL2Device.m). */
enum {
    SL2_CMD_DBG_STALL   = 0xF3,   /* [5..6] ms, big-endian */
    SL2_CMD_DBG_ERRPKTS = 0xF4,   /* [5] n */
    SL2_CMD_DBG_NOEARLY = 0xF5,   /* [5] 1 = off, 0 = on */
    SL2_CMD_DBG_OWN     = 0xF7,   /* [5] which of the SL 2's own hooks (SL2_DBG_OWN_*), [6..] its arguments */
    SL2_CMD_DBG_RESERVE = 0xF8,   /* [5] n, signed */
    SL2_CMD_DBG_OLDCLOCK = 0xF6,  /* [5] 1 = from frame numbers, 0 = as this macOS has it */
    SL2_CMD_DBG_LOSE    = 0xF9,   /* [5..6] ms, big-endian */
    SL2_CMD_DBG_CAPDEPTH = 0xF0,  /* [5..6] n, big-endian */
    SL2_CMD_DBG_CAPLEAD  = 0xF1,  /* [5] n */
    SL2_CMD_DBG_CFGSAFETY = 0xF2, /* [5] 1|0 */
    SL2_CMD_DBG_PLAYDEPTH = 0xFC, /* [5..6] n, big-endian */
    SL2_CMD_DBG_FAULT     = 0xFA, /* no argument */
    SL2_CMD_DBG_RELIST    = 0xFB, /* no argument */
};
enum { SL2_DBG_OWN_HOLD = 1 };    /* [6] n */

int main(int argc, char **argv) {
    // Every command but fault and relist takes one argument.
    bool fault = argc == 2 && !strcmp(argv[1], "fault"), relist = argc == 2 && !strcmp(argv[1], "relist");
    bool bare = fault || relist;
    if (argc < 3 && !bare) return usage();

    // Build the command: opcode at [0], argument from [5] (bytes [1..4] are the request tag).
    UInt8 cmd[64] = {0};
    long v = bare ? 0 : strtol(argv[2], NULL, 10);
    if (fault)                              { cmd[0] = SL2_CMD_DBG_FAULT; }
    else if (relist)                        { cmd[0] = SL2_CMD_DBG_RELIST; }
    else if (!strcmp(argv[1], "stall"))          { cmd[0] = SL2_CMD_DBG_STALL; cmd[5] = (UInt8)(v >> 8); cmd[6] = (UInt8)v; }
    else if (!strcmp(argv[1], "errpkts"))   { cmd[0] = SL2_CMD_DBG_ERRPKTS; cmd[5] = (UInt8)v; }
    else if (!strcmp(argv[1], "capdepth") || !strcmp(argv[1], "playdepth")) {
        if (v < 0 || v > 256) return usage();
        cmd[0] = argv[1][0] == 'c' ? SL2_CMD_DBG_CAPDEPTH : SL2_CMD_DBG_PLAYDEPTH; cmd[5] = (UInt8)(v >> 8); cmd[6] = (UInt8)v;
    }
    else if (!strcmp(argv[1], "caplead"))   { if (v != 0 && (v < 8 || v > 200)) return usage(); cmd[0] = SL2_CMD_DBG_CAPLEAD; cmd[5] = (UInt8)v; }
    else if (!strcmp(argv[1], "lose"))      { if (v < 1 || v > 1000) return usage(); cmd[0] = SL2_CMD_DBG_LOSE; cmd[5] = (UInt8)(v >> 8); cmd[6] = (UInt8)v; }
    else if (!strcmp(argv[1], "noearly"))   { cmd[0] = SL2_CMD_DBG_NOEARLY; cmd[5] = v ? 1 : 0; }
    else if (!strcmp(argv[1], "hold"))      { if (v < 1 || v > 255) return usage(); cmd[0] = SL2_CMD_DBG_OWN; cmd[5] = SL2_DBG_OWN_HOLD; cmd[6] = (UInt8)v; }
    else if (!strcmp(argv[1], "reserve"))   { if (v < -6 || v > 12) return usage(); cmd[0] = SL2_CMD_DBG_RESERVE; cmd[5] = (UInt8)(int8_t)v; }
    else if (!strcmp(argv[1], "oldclock"))  { cmd[0] = SL2_CMD_DBG_OLDCLOCK; cmd[5] = v ? 1 : 0; }
    else if (!strcmp(argv[1], "cfgsafety")) { cmd[0] = SL2_CMD_DBG_CFGSAFETY; cmd[5] = v ? 1 : 0; }
    else return usage();

    // Find the driver's device by its UID.
    AudioObjectPropertyAddress ta = { kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef uid = CFSTR(SL2_DEVICE_UID);
    AudioObjectID dev = 0; UInt32 sz = sizeof dev;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &ta, sizeof(CFStringRef), &uid, &sz, &dev) || !dev) {
        fprintf(stderr, "SL 2 not found (no box attached, or the driver is not loaded)\n");
        return 1;
    }

    // Send it through the driver's 'sl2h' property; a release build answers with an error.
    CFDataRef d = CFDataCreate(NULL, cmd, sizeof cmd);
    AudioObjectPropertyAddress a = { kSL2PropHIDCommand, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    OSStatus e = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof(CFDataRef), &d);
    CFRelease(d);
    if (e) {
        fprintf(stderr, "refused (error %d): is the driver a debug build (make plugin DEBUG=1)?\n", (int)e);
        return 1;
    }
    printf("%s%s%s: done\n", argv[1], bare ? "" : " ", bare ? "" : argv[2]);
    return 0;
}
