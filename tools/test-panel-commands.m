/*
 * test-panel-commands.m — each of sl2panel's commands: what it prints, its exit status and what it sends the box
 * (make paneltest). It builds the panel's own source with CoreAudio's calls and the box replaced: no box, no CoreAudio.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#include <math.h>
#include "SL2Passthrough.h"

/* The stand-in driver and its box. */
static bool b_usb, b_driver, b_answers, b_power, b_takes_rate, b_streaming, b_leaves, b_overrun;
static uint32_t b_fw_min = 0;   // the box's firmware 2.<this>, or 1.10 when 10
static double b_rate;
static uint8_t b_sent[16][3];       /* each thru message sent: status, note */
static int b_nsent, b_safety, b_reads;
static NSMutableData *b_queue;      /* this process's reports; nil until its first read */
static void b_report(const uint8_t *m, uint8_t n) {
    uint8_t r[64] = { 0x40, 0x1C, 0xC5, 0x00, 0x13, n };
    memcpy(r + 6, m, n);
    [b_queue appendBytes:r length:64];
}
static OSStatus t_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *d) {
    (void)o; (void)qs; (void)q; (void)sz;
    switch (a->mSelector) {
        case kAudioHardwarePropertyTranslateUIDToDevice: *(AudioObjectID *)d = b_driver ? 7 : 0; return 0;
        case kAudioDevicePropertyNominalSampleRate: *(Float64 *)d = b_rate; return 0;
        case kAudioDevicePropertyStreams: *(AudioObjectID *)d = 8; return 0;
        case kAudioDevicePropertyLatency:   /* the stream's (8) has the same code */
            *(UInt32 *)d = o == 8 ? 24 : a->mScope == kAudioObjectPropertyScopeOutput ? 48 : 24; return 0;
        case kAudioDevicePropertySafetyOffset: *(UInt32 *)d = 72; return 0;
        case 'sl2i': *(CFNumberRef *)d = CFNumberCreate(NULL, kCFNumberIntType, &b_safety); return 0;
        case 'sl2q': {
            if (b_leaves && ++b_reads > 5) b_driver = false;      /* the box goes while it is watched */
            CFDataRef r = (__bridge_retained CFDataRef)[(b_queue ?: [NSData data]) copy];
            b_queue = [NSMutableData data];
            *(CFDataRef *)d = r; return 0;
        }
        case 'sl2s': {
            extern NSData *t_status(void);
            *(CFDataRef *)d = (__bridge_retained CFDataRef)t_status(); return 0;
        }
        case 'sl2h': { uint8_t r[64] = { 0x41 }; *(CFDataRef *)d = CFDataCreate(NULL, r, b_answers ? 64 : 0); return b_answers ? 0 : -1; }
    }
    return -1;
}
static OSStatus t_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 sz, const void *d) {
    (void)o; (void)qs; (void)q; (void)sz;
    if (a->mSelector == kAudioDevicePropertyNominalSampleRate) { if (b_takes_rate) b_rate = *(const Float64 *)d; return 0; }
    if (a->mSelector == 'sl2i') {
        if (b_streaming) return -2;
        CFNumberGetValue(*(const CFNumberRef *)d, kCFNumberIntType, &b_safety); return 0;
    }
    if (a->mSelector == 'sl2h') {
        const uint8_t *c = CFDataGetBytePtr(*(const CFDataRef *)d);
        if (c[0] != 0x41 || c[5] != 3) { printf("FAIL  sent the box command 0x%02x\n", c[0]); exit(1); }
        memcpy(b_sent[b_nsent++ & 15], c + 6, 3); return 0;
    }
    return -1;
}
static bool t_command(AudioObjectID dev, uint8_t req[SL2_REPORT], uint8_t reply[SL2_REPORT]) {
    (void)dev;
    memset(reply, 0, SL2_REPORT);
    if (!b_answers) return false;
    if (req[0] == SL2_CMD_GET_RATE) { reply[5] = (uint8_t)((int)b_rate >> 8); reply[6] = (uint8_t)(int)b_rate; return true; }
    /* Nothing but the request for its state: this box's other commands can write to it. */
    if (req[0] != 0x41 || req[5] != 4 || memcmp(req + 6, "\xF0\x17\x04\xF7", 4)) { printf("FAIL  sent the box command 0x%02x\n", req[0]); exit(1); }
    uint8_t m[15] = { 0x91, 0x5C, 0x40, 0x81, 0x5D, 0x40, 0x81, 0x61, 0x40, b_power ? 0x91 : 0x81, 0x60, 0x40, 0x81, 0x00, 0x00 };
    b_report(m, b_overrun ? 15 : 12);   /* with note 0x00, as firmware 2.00 sends it when its input isn't collected */
    return true;
}
static io_service_t t_match(mach_port_t p, CFDictionaryRef m) { (void)p; CFRelease(m); return b_usb ? 1 : 0; }
static kern_return_t t_release(io_object_t o) { (void)o; return 0; }
#define AudioObjectGetPropertyData t_get
#define AudioObjectSetPropertyData t_set
#define IOServiceGetMatchingService t_match
#define IOObjectRelease t_release
#define sl2h_command t_command
#define main panel_main
#include "sl2panel.m"
#undef main

NSData *t_status(void) {
    RaneStatusPacket s = { .connected = 1, .streaming = b_streaming, .sample_rate = (uint32_t)b_rate, .version_maj = b_fw_min == 10 ? 1 : 2, .version_min = b_fw_min, .usb_link = 2,
                          .in_safety_us = (uint32_t)b_safety, .early_read = 1, .hub_depth = 1,
                          .ext_power = b_answers ? (b_power ? 2 : 1) : 0 };   // as the box's note 0x60 left it, if it answers
    return [NSData dataWithBytes:&s length:sizeof s];
}

static int bad, cases;
/* Run a command line; its exit status, and everything it printed to either output holding `want`. */
static void check(const char *line, int rc, const char *want) {
    char words[128]; const char *argv[8] = { "sl2panel" }; int argc = 1;
    snprintf(words, sizeof words, "%s", line);
    for (char *w = strtok(words, " "); w && argc < 8; w = strtok(NULL, " ")) argv[argc++] = w;
    fflush(stdout); fflush(stderr);
    char path[] = "/tmp/test-panel-commands.XXXXXX"; int f = mkstemp(path), out = dup(1), err = dup(2);
    unlink(path); dup2(f, 1); dup2(f, 2);
    int got = panel_main(argc, argv);
    fflush(stdout); fflush(stderr); dup2(out, 1); dup2(err, 2); close(out); close(err);
    static char all[8192]; ssize_t n = pread(f, all, sizeof all - 1, 0); close(f); all[n > 0 ? n : 0] = 0;
    cases++;
    if (got != rc || !strstr(all, want)) { bad++; printf("FAIL  sl2panel %s: exit %d, wanted %d and \"%s\" in:\n%s", line, got, rc, want, all); }
}
static void sent(const char *what, int n, uint8_t st, uint8_t note) {
    cases++;
    if (b_nsent != n || (n && (b_sent[n - 1][0] != st || b_sent[n - 1][1] != note))) { bad++; printf("FAIL  %s: %d sent, the last %02x %02x\n", what, b_nsent, b_sent[0][0], b_sent[0][1]); }
    b_nsent = 0;
}
static void box(void) {
    b_usb = b_driver = b_answers = b_takes_rate = true; b_power = b_streaming = b_leaves = b_overrun = false;
    b_rate = 48000; b_safety = 1500; b_nsent = b_reads = 0; b_queue = nil;
}

int main(void) {
    /* Wrong usage, with no box: 2, and no box is looked for. */
    b_usb = false;
    const char *wrongs[] = { "bogus", "rate 96000", "rate 48000x", "sr up", "usb middle", "thru 1", "watch x", "watch 0", "stream -1", "stream 5 up",
                             "safety 0.2", "safety 21", "status now", "usb left right", "rate 48000 44100", "stream 5 left right", "--version x" };
    for (size_t i = 0; i < sizeof wrongs / sizeof *wrongs; i++) check(wrongs[i], 2, "lists the commands");
    check("--help", 0, "Usage: sl2panel [command]"); check("--version", 0, "sl2panel "); check("-v", 0, "sl2panel ");
    /* No box, then no driver. */
    const char *all[] = { "", "status", "rate", "sr 48000", "usb", "thru left", "watch 1", "stream 1", "safety" };
    for (size_t i = 0; i < sizeof all / sizeof *all; i++) check(all[i], 1, "No SL 2 connected");
    box(); b_driver = false; check("status", 1, "driver is not loaded");
    /* The status, with the supply as the driver's status has it. */
    box(); check("", 0, "  Ext. Power    : no\n"); check("status", 0, "  Box Rate      : 48000 Hz");
    check("status", 0, "  Latency       : output 3.0 ms, input 2.5 ms");
    b_power = true; check("status", 0, "  Ext. Power    : yes\n");
    b_answers = false; check("status", 0, "  Ext. Power    : not known\n");
    box(); check("status", 0, "  Firmware Ver  : 2.00\n");
    b_fw_min = 10; check("status", 0, "  Firmware Ver  : 1.10 (older than 2.00, Rane's last for the SL 2: Update-Firmware.command or the SL 2 Control Panel updates it)\n");
    b_fw_min = 0;
    /* The rate. */
    box(); check("rate", 0, "Sample rate: 48000 Hz"); check("rate 44100", 0, "Sample rate: 44100 Hz"); check("sr 48000", 0, "Sample rate: 48000 Hz");
    b_takes_rate = false; check("rate 44100", 1, "wasn't changed: it is 48000 Hz");
    /* Thru, one deck or both. */
    box(); check("thru", 0, "Analogue thru on both decks"); sent("thru", 2, 0x90, 0x5D);
    check("thru left", 0, "Analogue thru on the Left Deck"); sent("thru left", 1, 0x90, 0x5C);
    check("usb RIGHT", 0, "USB audio on the Right Deck"); sent("usb right", 1, 0x80, 0x5D);
    check("usb", 0, "USB audio on both decks"); sent("usb", 2, 0x80, 0x5D);
    b_answers = false; check("usb left", 1, "didn't answer");
    /* Watch: the state, and a box that goes. */
    box(); b_power = true; check("watch 0.1", 0, "note 60 on (power supply in)");
    box(); b_overrun = true; check("watch 0.1", 0, "note 00 off (input overran: the Mac didn't collect the box's input)");
    box(); b_leaves = true; check("watch 5", 3, "the SL 2 went away");
    /* The input safety offset. */
    box(); check("safety", 0, "1.5 ms"); check("safety 2", 0, "setting: 2 ms"); b_streaming = true; check("safety 3", 1, "Refused");
    if (bad) { printf("test-panel-commands: FAIL (%d of %d)\n", bad, cases); return 1; }
    printf("test-panel-commands: PASS (%d checks)\n", cases);
    return 0;
}
