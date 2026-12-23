/*
 * sl2panel.m — Rane SL 2 Hardware Control Panel CLI
 *
 * Works seamlessly even while CoreAudio (coreaudiod) / Serato is streaming
 * by routing commands through the SL2Device CoreAudio HAL PlugIn ('sl2h' / 'sl2s').
 *
 * Its commands and exit statuses are HELP, below: the same set in the SL 3's and SL 4's panels, but for what a box
 * has. What was typed is checked before anything looks for a box, so wrong usage is 2 with or without one.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>
#import "SL2Passthrough.h"
#include <sys/time.h>
#include <math.h>
#include <signal.h>
#include <stdatomic.h>
#include <unistd.h>

#ifndef SL2_VERSION
#error "SL2_VERSION is set by the Makefile, from VERSION"
#endif
#define kSL2PropHIDCommand  'sl2h'
#define kSL2PropStatus      'sl2s'
#define kSL2PropInSafety    'sl2i'
#define kSL2PropUnsolQueue  'sl2q'    /* this process's queued reports from the box, 64 bytes each */
#define SL2_CMD_HIDI        0x41      /* [5] length, [6..] MIDI-style messages; a SysEx F0 17 04 F7 asks for a state dump */
#define SL2_REPORT_HIDI     0x40      /* the box's report: [5] length, [6..] messages (notes below) */
#define SL2_EVT_RATE        0x4F      /* the driver's own event: the sample rate changed, [5..7] big-endian */
#define SL2_NOTE_INPUT_OVERRUN 0x00   /* firmware 2.00: the Mac didn't collect the box's input for a moment (expected as a stream starts and stops) */
#define SL2_NOTE_THRU_DECK1 0x5C      /* Left Deck analogue thru (0x5D the Right Deck): On = thru */
#define SL2_NOTE_PC7        0x60      /* board input PC7: on with the power supply in (docs/OPEN-QUESTIONS.md, BOX-01) */
#define SL2_NOTE_LINE_PHONO 0x61      /* the one CD/PHONO switch: On = PHONO */

#include "SL2Status.h"

static const char HELP[] =
    "sl2panel: the Rane SL 2's status and controls. It works while Serato or any other app is using the box.\n"
    "\n"
    "Usage: sl2panel [command]\n"
    "\n"
    "  status                    Show the SL 2's and the driver's state. Also what you get with no command.\n"
    "  rate [44100|48000]        Show the sample rate, or set it. \"sr\" is the same.\n"
    "  usb [left|right]          Play the computer through a deck's output (USB audio). Both decks if none is given.\n"
    "  thru [left|right]         Play a deck's input straight through its output (analogue thru). Both if none is given.\n"
    "  watch [seconds]           Show what the SL 2 reports as it happens: thru, the CD/PHONO switch, the power\n"
    "                            supply, the sample rate. 60 seconds if none are given.\n"
    "  stream [seconds] [left|right]\n"
    "                            Play silence, or a quiet tone on one deck, and show each deck's input level every\n"
    "                            second. 10 seconds if none are given.\n"
    "  safety [ms]               Show the input safety offset, or set it: 0.5 to 20 ms, while nothing is playing.\n"
    "  --version                 Show this tool's version.\n"
    "  --help                    Show this.\n"
    "\n"
    "Exit status: 0 it worked; 1 no SL 2, no driver, or the SL 2 didn't do it; 2 wrong usage; 3 the SL 2 went away,\n"
    "or its sample rate changed during \"stream\".\n";
/* What was typed wasn't a command: what is wrong with it, ending in the word at fault, in a line. */
static int wrong(const char *what, const char *arg) {
    fprintf(stderr, "sl2panel: %s \"%s\". \"sl2panel --help\" lists the commands.\n", what, arg);
    return 2;
}
/* A number, the whole argument, above 0 and at most max; 0 if it isn't one. */
static double number(const char *arg, double max) {
    char *end;
    double v = strtod(arg, &end);
    return end != arg && *end == 0 && v > 0 && v <= max ? v : 0;
}

static AudioObjectID find_hal_device(void) {
    AudioObjectPropertyAddress a = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef uid = CFSTR("com.rane.sl2.hal.device");
    AudioObjectID devID = kAudioObjectUnknown;
    UInt32 sz = sizeof(devID);
    OSStatus st = AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof(uid), &uid, &sz, &devID);
    return (st == noErr) ? devID : kAudioObjectUnknown;
}

/* An SL 2 is in the USB registry (in either mode). The driver only lists its device while a box is
   attached, so this tells "no box" from "driver not loaded". */
static bool sl2_on_usb(void) {
    /* Match USB devices with the SL 2's vendor and product IDs. */
    CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);   /* the entry the driver opens (find_sl2_service) */
    if (!m) return false;
    int v = 0x1cc5, p = 0x0013;
    CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &v);
    CFNumberRef pn = CFNumberCreate(NULL, kCFNumberIntType, &p);
    CFDictionarySetValue(m, CFSTR(kUSBVendorID), vn);
    CFDictionarySetValue(m, CFSTR(kUSBProductID), pn);
    CFRelease(vn); CFRelease(pn);
    /* Any match means a box is attached. */
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, m);
    if (!svc) return false;
    IOObjectRelease(svc);
    return true;
}

/* Send one three-byte MIDI message (status, note, velocity) to the box through the driver.
   True if the driver returned a reply. */
static bool send_hidi(AudioObjectID dev, uint8_t st_byte, uint8_t note, uint8_t vel) {
    /* Build the 0x41 command: [1..4] tag, [5] message length, [6..8] the message. */
    uint8_t req[64] = {0};
    req[0] = 0x41;
    uint32_t seq = 1;
    memcpy(req + 1, &seq, 4);
    req[5] = 0x03;
    req[6] = st_byte;
    req[7] = note;
    req[8] = vel;
    /* Write it to the driver's 'sl2h' property, which sends it to the box. */
    AudioObjectPropertyAddress a = { kSL2PropHIDCommand, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef inData = CFDataCreate(kCFAllocatorDefault, req, 64);
    OSStatus s = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof(CFDataRef), &inData);
    CFRelease(inData);
    /* Read the reply back; its contents are not checked. */
    if (s == noErr) {
        CFDataRef outData = NULL;
        UInt32 sz = sizeof(CFDataRef);
        if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &outData) == noErr && outData) {
            CFRelease(outData);
            return true;
        }
    }
    return false;
}

/* This process's reports queued by the driver since its last read ('sl2q'), or NULL. The first read
   registers this process and returns nothing: its queue starts then. */
static CFDataRef read_reports(AudioObjectID dev) {
    AudioObjectPropertyAddress a = { kSL2PropUnsolQueue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr) return NULL;
    return d;
}
/* Ask the box to report its state (F0 17 04 F7: both decks' thru, input PC7 and the CD/PHONO switch), which changes
   nothing on it. True if it took the request. */
static bool ask_state(AudioObjectID dev) {
    uint8_t req[SL2_REPORT] = { SL2_CMD_HIDI }, reply[SL2_REPORT];
    req[5] = 4; req[6] = 0xF0; req[7] = 0x17; req[8] = 0x04; req[9] = 0xF7;
    return sl2h_command(dev, req, reply);
}
/* Whether the box's power supply is plugged in, asked of the box now: 1, 0, or -1 if it doesn't say within 0.2 s. */
static int ext_power(AudioObjectID dev) {
    int power = -1;
    CFDataRef d = read_reports(dev);   /* registers this process: its queue starts now */
    if (d) CFRelease(d);
    if (!ask_state(dev)) return -1;
    for (int ms = 0; power < 0 && ms < 200; ms += 2) {
        usleep(2000);
        if (!(d = read_reports(dev))) return -1;
        const uint8_t *p = CFDataGetBytePtr(d);
        for (CFIndex i = 0; i + SL2_REPORT <= CFDataGetLength(d); i += SL2_REPORT) {
            const uint8_t *b = p + i;
            if (b[0] != SL2_REPORT_HIDI) continue;
            for (uint8_t k = 0; k + 2 < b[5] && k + 8 < SL2_REPORT; k += 3)
                if (b[7 + k] == SL2_NOTE_PC7) power = (b[6 + k] & 0xF0) == 0x90;
        }
        CFRelease(d);
    }
    return power;
}

static UInt32 u32(AudioObjectID o, AudioObjectPropertySelector what, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = { what, scope, kAudioObjectPropertyElementMain };
    UInt32 v = 0, sz = sizeof v;
    return AudioObjectGetPropertyData(o, &a, 0, NULL, &sz, &v) == noErr ? v : 0;
}
/* The latency the driver reports in one direction, in frames: the device's, its safety offset and the stream's. An app
   adds its own buffer. */
static UInt32 latency(AudioObjectID dev, AudioObjectPropertyScope scope) {
    UInt32 stream = u32(dev, kAudioDevicePropertyStreams, scope);
    return u32(dev, kAudioDevicePropertyLatency, scope) + u32(dev, kAudioDevicePropertySafetyOffset, scope) +
           (stream ? u32(stream, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal) : 0);
}

/* The status, printed; false if the driver doesn't give one. */
static bool print_status(AudioObjectID dev) {
    /* Read the driver's status ('sl2s'). */
    AudioObjectPropertyAddress a = { kSL2PropStatus, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof(d);
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr || !d) {
        printf("Error: Could not read SL 2 status from CoreAudio HAL.\n");
        return false;
    }
    /* Copy what the driver sent; an older driver's packet may be shorter (no boot_mode). */
    SL2StatusPacket s;
    memset(&s, 0, sizeof s);
    CFIndex n = CFDataGetLength(d);
    memcpy(&s, CFDataGetBytePtr(d), (size_t)(n < (CFIndex)sizeof s ? n : (CFIndex)sizeof s));
    CFRelease(d);

    /* Print it; a box in its bootloader has no other status to show. */
    printf("==================================================\n");
    printf("  Rane SL 2 — Hardware & CoreAudio Status\n");
    printf("==================================================\n");
    printf("  USB Connected : %s\n", s.connected ? "YES" : "NO");
    printf("  Driver Build  : %s\n", s.debug_build ? "DEBUG" : "release");
    if (s.boot_mode) {
        /* In its bootloader, or running Rane's bootstrap (the EEPROM writer, which answers 1.02). */
        if (sl2_is_bootstrap(s.version_maj, s.version_min))
            printf("  Firmware      : NOT RUNNING — box is running Rane's firmware loader (1.02)\n");
        else
            printf("  Firmware      : NOT LOADED — box is in USB bootloader mode\n");
        printf("                  the box needs its firmware restored\n");
        printf("==================================================\n");
        return true;
    }
    printf("  Streaming I/O : %s\n", s.streaming ? "ACTIVE" : "IDLE");
    printf("  Sample Rate   : %u Hz\n", s.sample_rate);
    /* The box's own rate (0x30), which can differ from the driver's if the box has lost it. */
    uint8_t rq[SL2_REPORT] = { SL2_CMD_GET_RATE }, rr[SL2_REPORT];
    if (s.connected && sl2h_command(dev, rq, rr)) printf("  Box Rate      : %u Hz\n", (unsigned)(rr[5] << 8 | rr[6]));
    printf("  Firmware Ver  : %u.%02u\n", s.version_maj, s.version_min);
    if (s.usb_link) printf("  USB Link      : %s\n", s.usb_link == 2 ? "high speed" : "FULL SPEED (no audio: use a USB 2.0 port)");
    printf("  Serial Number : %s\n", s.serial[0] ? (const char *)s.serial : "N/A");
    int power = s.connected ? ext_power(dev) : -1;
    printf("  Ext. Power    : %s\n", power < 0 ? "not known" : power ? "yes" : "no");
    printf("  Deck 1 Input  : %s  |  Mode: %s\n", s.phono[0] ? "PHONO" : "LINE ", s.thru[0] ? "ANALOG THRU" : "USB AUDIO");
    printf("  Deck 2 Input  : %s  |  Mode: %s\n", s.phono[1] ? "PHONO" : "LINE ", s.thru[1] ? "ANALOG THRU" : "USB AUDIO");
    printf("  Captured Frms : %llu\n", s.cap_frames);
    printf("  Playback Frms : %llu\n", s.play_frames);
    if (s.sample_rate)
        printf("  Latency       : output %.1f ms, input %.1f ms (as the driver reports it)\n",
               latency(dev, kAudioObjectPropertyScopeOutput) * 1000.0 / s.sample_rate,
               latency(dev, kAudioObjectPropertyScopeInput) * 1000.0 / s.sample_rate);
    if (s.in_safety_us) {
        /* The offset, and whether it is the driver's own for this USB controller or a setting (one kept from an older
           version, say); where the early read isn't possible, whether it allows for that. */
        if (s.in_safety_auto_us && s.in_safety_us != s.in_safety_auto_us)
            printf("  Input Safety  : %g ms (a setting; the driver's own here: %g ms)\n", s.in_safety_us / 1000.0, s.in_safety_auto_us / 1000.0);
        else printf("  Input Safety  : %g ms\n", s.in_safety_us / 1000.0);
        bool short_ = s.in_safety_auto_us && s.in_safety_us < s.in_safety_auto_us;
        char none[96];
        snprintf(none, sizeof none, short_ ? "not possible on this Mac's USB (use an input safety offset of %g ms)"
                                           : "not possible on this Mac's USB (the input safety offset allows for it)", s.in_safety_auto_us / 1000.0);
        printf("  Early Read    : %s\n", s.early_read == 1 ? "working" : s.early_read == 2 ? "NOT WORKING (use an input safety offset of 8 ms)" :
               s.early_read == 3 ? none : "not judged yet");
        printf("  Input Dropouts: %llu\n", s.in_dropouts);
        if (s.in_lost) {
            char at[16];
            time_t t = (time_t)s.in_lost_at;
            strftime(at, sizeof at, "%H:%M:%S", localtime(&t));
            printf("  Input Lost    : %u time%s, last at %s\n", s.in_lost, s.in_lost == 1 ? "" : "s", at);
        } else {
            printf("  Input Lost    : none\n");
        }
        printf("  USB Hubs      : %u%s\n", s.hub_depth, s.hub_depth ? "" : " (connected directly)");
    }
    printf("==================================================\n");
    return true;
}

static const char *warn_on(void)  { return isatty(STDOUT_FILENO) ? "\033[31m" : ""; }
static const char *warn_off(void) { return isatty(STDOUT_FILENO) ? "\033[0m" : ""; }

/* One report from the box, on one line: the time, its bytes, and what it says. Notes the SL 2 isn't
   known to send are marked, so a new one stands out. */
static void print_report(const uint8_t *b) {
    struct timeval tv; gettimeofday(&tv, NULL);
    char ts[16]; strftime(ts, sizeof ts, "%H:%M:%S", localtime(&tv.tv_sec));
    uint8_t len = b[5] > SL2_REPORT - 6 ? SL2_REPORT - 6 : b[5];
    char hex[3 * 24 + 1] = ""; int o = 0;
    for (int i = 0; i < 6 + len && i < 24; i++) o += snprintf(hex + o, sizeof hex - o, "%02X ", b[i]);
    printf("%s.%03d  %-48s ", ts, (int)(tv.tv_usec / 1000), hex);
    switch (b[0]) {
        case SL2_REPORT_HIDI:
            for (uint8_t i = 0; i + 2 < len; i += 3) {
                uint8_t st = b[6 + i], note = b[7 + i], vel = b[8 + i];
                const char *onoff = (st & 0xF0) == 0x90 ? "on" : (st & 0xF0) == 0x80 ? "off" : "?";
                if (note == SL2_NOTE_THRU_DECK1 || note == SL2_NOTE_THRU_DECK1 + 1)
                    printf("note %02X %s (%s %s)  ", note, onoff, note == SL2_NOTE_THRU_DECK1 ? "Left Deck" : "Right Deck",
                           (st & 0xF0) == 0x90 ? "thru" : "USB audio");
                else if (note == SL2_NOTE_PC7)
                    printf("note 60 %s (power supply %s)  ", onoff, (st & 0xF0) == 0x90 ? "in" : "out");
                else if (note == SL2_NOTE_INPUT_OVERRUN)
                    printf("note 00 %s (input overran: the Mac didn't collect the box's input)  ", onoff);
                else if (note == SL2_NOTE_LINE_PHONO)
                    printf("note 61 %s (CD/PHONO switch on %s)  ", onoff, (st & 0xF0) == 0x90 ? "PHONO" : "CD");
                else
                    printf("%sstatus %02X note %02X velocity %02X: NOT A KNOWN SL 2 NOTE%s  ", warn_on(), st, note, vel, warn_off());
            }
            printf("\n");
            break;
        case SL2_EVT_RATE: printf("sample rate changed: %u Hz\n", (unsigned)b[5] << 16 | (unsigned)b[6] << 8 | b[7]); break;
        default:           printf("%sreport type %02X: NOT A KNOWN SL 2 REPORT%s\n", warn_on(), b[0], warn_off()); break;
    }
    fflush(stdout);
}

/* "watch [seconds]": the box's state, asked of it, then every report it sends, as it arrives. 3 if the box goes. */
static int watch(AudioObjectID dev, double secs) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    CFDataRef first = read_reports(dev);   /* registers this process: its queue starts now */
    if (first) CFRelease(first);
    printf("Watching the SL 2's reports for %.0f s (Ctrl-C to stop). First, its state now:\n", secs);
    if (!ask_state(dev)) printf("(the box did not take the request for its state)\n");
    struct timeval t0, t;
    gettimeofday(&t0, NULL);
    int turn = 0;
    for (double elapsed = 0; elapsed < secs; turn++) {
        CFDataRef d = read_reports(dev);
        if (d) {
            const uint8_t *p = CFDataGetBytePtr(d);
            for (CFIndex i = 0; i + SL2_REPORT <= CFDataGetLength(d); i += SL2_REPORT) print_report(p + i);
            CFRelease(d);
        }
        usleep(10000);
        gettimeofday(&t, NULL);
        elapsed = (double)(t.tv_sec - t0.tv_sec) + (t.tv_usec - t0.tv_usec) / 1e6;
        /* The driver takes its device off the list as the box goes, so this one isn't found any more. Looked for every
           0.2 s, and at once if it gives no reports. */
        if ((!d || turn % 20 == 19) && find_hal_device() != dev) { printf("Stopped at %.1f s: the SL 2 went away.\n", elapsed); return 3; }
    }
    return 0;
}

/* ---- "stream": a stream through the driver, for a test (the community test kit, docs/COMMUNITY-TESTING.md).
   Plays silence, or a quiet tone (440 Hz at -30 dBFS) on one output pair, and prints each input pair's peak
   once a second, so a cut-short run still shows what it saw (docs/TEST-DESIGN.md, goal 8). It takes the
   device's rate once, at the start: if the rate changes or the box goes away, it stops and says so, exit
   status 3 (goal 11). */
#define STREAM_TONE_HZ     440.0
#define STREAM_TONE_DBFS   (-30.0)
#define STREAM_MAX_CH      16
#define STREAM_PAIRS       2
static _Atomic uint32_t g_peak_bits[STREAM_MAX_CH];   /* each input channel's peak since the last print, as float bits */
static int g_tone_ch = -1;                            /* the tone's first channel (0-based), -1 for silence */
static double g_tone_phase, g_tone_step;
static float g_tone_amp;
static _Atomic int g_stream_change;                   /* 1 the rate changed, 2 the device went away */
static volatile sig_atomic_t g_stream_stop;

/* The higher of a peak and a sample's size; a NaN, once met, stays. */
static float peak_of(float pk, float v) { return isnan(pk) || v <= pk ? pk : v; }

/* A NaN's bits are above every number's, so it stays here too. */
static void stream_note_peak(int ch, float v) {
    uint32_t nb, cur;
    memcpy(&nb, &v, sizeof nb);
    cur = atomic_load_explicit(&g_peak_bits[ch], memory_order_relaxed);
    while (nb > cur && !atomic_compare_exchange_weak_explicit(&g_peak_bits[ch], &cur, nb,
                                                              memory_order_relaxed, memory_order_relaxed)) {}
}

static OSStatus stream_io(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in,
                          const AudioTimeStamp *in_time, AudioBufferList *out, const AudioTimeStamp *out_time,
                          void *ctx) {
    (void)d; (void)now; (void)in_time; (void)out_time; (void)ctx;
    int ch0 = 0;
    for (UInt32 i = 0; in && i < in->mNumberBuffers; i++) {
        const AudioBuffer *b = &in->mBuffers[i];
        UInt32 nc = b->mNumberChannels;
        if (nc && b->mData) {
            UInt32 frames = b->mDataByteSize / (nc * (UInt32)sizeof(float));
            const float *x = b->mData;
            for (UInt32 c = 0; c < nc && ch0 + (int)c < STREAM_MAX_CH; c++) {
                float pk = 0;
                for (UInt32 f = 0; f < frames; f++) pk = peak_of(pk, fabsf(x[f * nc + c]));
                stream_note_peak(ch0 + (int)c, pk);
            }
        }
        ch0 += (int)nc;
    }
    ch0 = 0;
    double phase = g_tone_phase;
    for (UInt32 i = 0; out && i < out->mNumberBuffers; i++) {
        AudioBuffer *b = &out->mBuffers[i];
        UInt32 nc = b->mNumberChannels;
        if (!nc || !b->mData) { ch0 += (int)nc; continue; }
        UInt32 frames = b->mDataByteSize / (nc * (UInt32)sizeof(float));
        float *y = b->mData;
        memset(y, 0, b->mDataByteSize);
        phase = g_tone_phase;
        for (UInt32 f = 0; f < frames; f++) {
            float v = g_tone_amp * (float)sin(phase);
            phase += g_tone_step;
            if (phase > 2 * M_PI) phase -= 2 * M_PI;
            for (int c = g_tone_ch; g_tone_ch >= 0 && c < g_tone_ch + 2; c++)
                if (c >= ch0 && c < ch0 + (int)nc) y[f * nc + (UInt32)(c - ch0)] = v;
        }
        ch0 += (int)nc;
    }
    g_tone_phase = phase;
    return noErr;
}

static OSStatus stream_listen(AudioObjectID d, UInt32 n, const AudioObjectPropertyAddress *a, void *ctx) {
    (void)d; (void)ctx;
    for (UInt32 i = 0; i < n; i++) {
        if (a[i].mSelector == kAudioDevicePropertyNominalSampleRate) atomic_store(&g_stream_change, 1);
        if (a[i].mSelector == kAudioDevicePropertyDeviceIsAlive) atomic_store(&g_stream_change, 2);
    }
    return noErr;
}

static void stream_on_signal(int sig) { (void)sig; g_stream_stop = 1; }

static double stream_rate(AudioObjectID dev) {
    AudioObjectPropertyAddress a = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain };
    Float64 hz = 0;
    UInt32 sz = sizeof hz;
    return AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &hz) == noErr ? hz : 0;
}

/* The pair's printed name: LEFT DECK (channels 1-2), RIGHT DECK (channels 3-4). */
static const char *pair_name(int pair) {
    static const char *names[] = { "LEFT DECK", "RIGHT DECK" };
    return pair >= 0 && pair < STREAM_PAIRS ? names[pair] : "?";
}
static int pair_index(const char *arg) {
    if (strcasecmp(arg, "left") == 0) return 0;
    if (strcasecmp(arg, "right") == 0) return 1;
    return -1;
}

static int stream(AudioObjectID dev, double secs, int pair) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    double hz = stream_rate(dev);
    if (hz <= 0) { printf("Error: could not read the device's sample rate.\n"); return 1; }
    g_tone_ch = pair >= 0 ? pair * 2 : -1;
    g_tone_amp = (float)pow(10.0, STREAM_TONE_DBFS / 20.0);
    g_tone_step = 2 * M_PI * STREAM_TONE_HZ / hz;
    AudioObjectPropertyAddress ar = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                                      kAudioObjectPropertyElementMain };
    AudioObjectPropertyAddress aa = { kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal,
                                      kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(dev, &ar, stream_listen, NULL);
    AudioObjectAddPropertyListener(dev, &aa, stream_listen, NULL);
    AudioDeviceIOProcID proc = NULL;
    if (AudioDeviceCreateIOProcID(dev, stream_io, NULL, &proc) != noErr || AudioDeviceStart(dev, proc) != noErr) {
        printf("Error: could not start a stream on the SL 2.\n");
        if (proc) AudioDeviceDestroyIOProcID(dev, proc);
        return 1;
    }
    signal(SIGINT, stream_on_signal);
    signal(SIGTERM, stream_on_signal);
    if (pair >= 0)
        printf("Streaming for %g s at %.0f Hz: a quiet tone (%.0f Hz, %.0f dBFS) on the %s output; each input's peak every second.\n",
               secs, hz, STREAM_TONE_HZ, STREAM_TONE_DBFS, pair_name(pair));
    else
        printf("Streaming silence for %g s at %.0f Hz; each input's peak every second.\n", secs, hz);
    int rc = 0;
    struct timeval t0, t;
    gettimeofday(&t0, NULL);
    for (int tick = 1; ; tick++) {
        double elapsed;
        do {
            usleep(20000);
            gettimeofday(&t, NULL);
            elapsed = (double)(t.tv_sec - t0.tv_sec) + (t.tv_usec - t0.tv_usec) / 1e6;
        } while (elapsed < tick && elapsed < secs && !g_stream_stop && !atomic_load(&g_stream_change));
        int change = atomic_load(&g_stream_change);
        if (change == 1) {
            printf("Stopped at %.1f s: the SL 2's sample rate changed (it was %.0f Hz, now %.0f Hz). Run it again.\n",
                   elapsed, hz, stream_rate(dev));
            rc = 3; break;
        }
        if (change == 2) { printf("Stopped at %.1f s: the SL 2 went away.\n", elapsed); rc = 3; break; }
        char line[256];
        int o = snprintf(line, sizeof line, "%4.0f s  inputs (dBFS):", elapsed);
        for (int p = 0; p < STREAM_PAIRS; p++) {
            float pk = 0;
            for (int c = p * 2; c < p * 2 + 2; c++) {
                uint32_t nb = atomic_exchange(&g_peak_bits[c], 0);
                float v;
                memcpy(&v, &nb, sizeof v);
                pk = peak_of(pk, v);
            }
            if (isnan(pk))      o += snprintf(line + o, sizeof line - o, "  %s NaN", pair_name(p));
            else if (pk <= 0)   o += snprintf(line + o, sizeof line - o, "  %s silent", pair_name(p));
            else                o += snprintf(line + o, sizeof line - o, "  %s %.1f", pair_name(p), 20 * log10(pk));
        }
        printf("%s\n", line);
        if (g_stream_stop) { printf("Stopped at %.1f s (interrupted).\n", elapsed); rc = 130; break; }
        if (elapsed >= secs) break;
    }
    AudioDeviceStop(dev, proc);
    AudioDeviceDestroyIOProcID(dev, proc);
    AudioObjectRemovePropertyListener(dev, &ar, stream_listen, NULL);
    AudioObjectRemovePropertyListener(dev, &aa, stream_listen, NULL);
    return rc;
}

/* A deck's number from its name, or -1 for both where none is given; false if the name isn't a deck's. */
static bool deck_arg(int argc, const char *argv[], int *deck) {
    *deck = argc >= 3 ? pair_index(argv[2]) : -1;
    return argc < 3 || *deck >= 0;
}

/* "usb" and "thru" [left|right]: Note Off and Note On of 0x5C and 0x5D turn the Left and Right Decks' thru off and on. */
static int set_thru(AudioObjectID dev, bool thru, int deck) {
    static const char *names[] = { "the Left Deck", "the Right Deck" };
    for (int d = 0; d < 2; d++) {
        if (deck >= 0 && d != deck) continue;
        if (!send_hidi(dev, thru ? 0x90 : 0x80, (uint8_t)(SL2_NOTE_THRU_DECK1 + d), 0)) {
            printf("The SL 2 didn't answer: %s may not have changed.\n", names[d]);
            return 1;
        }
    }
    printf("%s on %s.\n", thru ? "Analogue thru" : "USB audio", deck < 0 ? "both decks" : names[deck]);
    return 0;
}

/* "rate [44100|48000]": the rate, or a new one through CoreAudio, which changes the box's with it. Setting it is done
   once CoreAudio says so, within 3 s. */
static int rate(AudioObjectID dev, double want) {
    if (want) {
        AudioObjectPropertyAddress a = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        OSStatus e = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof want, &want);
        for (int i = 0; !e && stream_rate(dev) != want && i < 60; i++) usleep(50000);
        if (e || stream_rate(dev) != want) {
            printf("The sample rate wasn't changed: it is %.0f Hz.\n", stream_rate(dev));
            return 1;
        }
    }
    printf("Sample rate: %.0f Hz\n", stream_rate(dev));
    return 0;
}

/* "safety [ms]": the input safety offset setting. The driver takes it only with nothing streaming, and sets the
   device up again with it (about half a second). */
static int safety(AudioObjectID dev, double ms) {
    AudioObjectPropertyAddress a = { kSL2PropInSafety, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFNumberRef n = NULL;
    int us = (int)lround(ms * 1000.0);
    if (us) {
        n = CFNumberCreate(NULL, kCFNumberIntType, &us);
        OSStatus e = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof n, &n);
        CFRelease(n);
        if (e) {
            printf("Refused (error %d): the setting must be 0.5 to 20 ms, with nothing streaming.\n", (int)e);
            return 1;
        }
    } else {
        UInt32 sz = sizeof n;
        if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &n) || !n) {
            printf("This driver has no input safety offset setting.\n");
            return 1;
        }
        CFNumberGetValue(n, kCFNumberIntType, &us);
        CFRelease(n);
    }
    printf("Input safety offset setting: %g ms.\n", us / 1000.0);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        /* What was typed, checked whole before anything looks for a box. */
        const char *cmd = argc < 2 ? "status" : argv[1];
        enum { STATUS, RATE, USB, THRU, WATCH, STREAM, SAFETY } what;
        double value = 0;   /* the rate, the seconds or the ms given; 0: none */
        int deck = -1, most = 2;
        if (!strcmp(cmd, "--version") || !strcmp(cmd, "-v")) {
            if (argc > 2) return wrong("it takes no", argv[2]);
            printf("sl2panel %s\n", SL2_VERSION);
            return 0;
        }
        if (!strcmp(cmd, "--help") || !strcmp(cmd, "-h") || !strcmp(cmd, "help")) { fputs(HELP, stdout); return 0; }
        if (!strcmp(cmd, "status")) what = STATUS;
        else if (!strcmp(cmd, "rate") || !strcmp(cmd, "sr")) {
            what = RATE; most = 3;
            if (argc >= 3 && (value = number(argv[2], 48000)) != 44100 && value != 48000) return wrong("the rate is 44100 or 48000, not", argv[2]);
        } else if (!strcmp(cmd, "usb") || !strcmp(cmd, "thru")) {
            what = cmd[0] == 'u' ? USB : THRU; most = 3;
            if (!deck_arg(argc, argv, &deck)) return wrong("the deck is left or right, not", argv[2]);
        } else if (!strcmp(cmd, "watch")) {
            what = WATCH; most = 3;
            value = argc >= 3 ? number(argv[2], 86400) : 60;
            if (!value) return wrong("the seconds are a number, up to 86400, not", argv[2]);
        } else if (!strcmp(cmd, "stream")) {
            what = STREAM; most = 4;
            value = argc >= 3 ? number(argv[2], 3600) : 10;
            if (!value) return wrong("the seconds are a number, up to 3600, not", argv[2]);
            if (argc >= 4 && (deck = pair_index(argv[3])) < 0) return wrong("the deck is left or right, not", argv[3]);
        } else if (!strcmp(cmd, "safety")) {
            what = SAFETY; most = 3;
            if (argc >= 3 && (value = number(argv[2], 20)) < 0.5) return wrong("the offset is 0.5 to 20 ms, not", argv[2]);
        } else return wrong("there is no command", cmd);
        if (argc > most) return wrong("it takes no", argv[most]);

        /* No box on USB: say so before any CoreAudio call, so a run with no box never waits on coreaudiod
           or adds to its load (a slow or flooded coreaudiod can hold a client's first call for minutes). */
        if (!sl2_on_usb()) {
            printf("No SL 2 connected.\n");
            return 1;
        }
        /* Find the driver's device; without it, say why. */
        AudioObjectID dev = find_hal_device();
        if (dev == kAudioObjectUnknown) {
            printf("Error: an SL 2 is connected, but the SL 2 CoreAudio driver is not loaded in coreaudiod.\n");
            return 1;
        }
        switch (what) {
            case STATUS: return print_status(dev) ? 0 : 1;
            case RATE:   return rate(dev, value);
            case USB:    return set_thru(dev, false, deck);
            case THRU:   return set_thru(dev, true, deck);
            case WATCH:  return watch(dev, value);
            case STREAM: return stream(dev, value, deck);
            case SAFETY: return safety(dev, value);
        }
    }
    return 0;
}
