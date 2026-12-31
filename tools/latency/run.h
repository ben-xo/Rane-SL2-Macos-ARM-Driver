// run.h — how the latency tools run: what stops one, what it prints as it goes, and the device's channel
// count. The same in all four Rane drivers (tools/shared.txt); what is particular to the device is in common.h,
// which includes this.
#pragma once
#include <CoreAudio/CoreAudio.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

// The device's nominal sample rate, or 0 if it can't be read.
static inline Float64 device_rate(AudioObjectID d) {
    AudioObjectPropertyAddress a = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    Float64 r = 0; UInt32 sz = sizeof r;
    return AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &r) == noErr ? r : 0;
}

// The channels of the device's first stream in one direction (kAudioObjectPropertyScopeInput or ...Output): the
// buffer the tools' IO procs read or write. 0 if the device has none, or can't say.
static inline UInt32 device_channels(AudioObjectID d, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = { kAudioDevicePropertyStreamConfiguration, scope, kAudioObjectPropertyElementMain };
    UInt32 sz = 0;
    if (AudioObjectGetPropertyDataSize(d, &a, 0, NULL, &sz) || sz < sizeof(AudioBufferList)) return 0;
    AudioBufferList *bl = malloc(sz);
    UInt32 n = 0;
    if (bl && !AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, bl) && bl->mNumberBuffers) n = bl->mBuffers[0].mNumberChannels;
    free(bl);
    return n;
}

// A channel given on the command line, in one direction: its number, from 1, or its name as the device gives it
// (kAudioObjectPropertyElementName, such as "Deck 1 Out L" on the Sixty-series driver's device). 0 if it is neither.
static inline UInt32 channel_arg(AudioObjectID d, AudioObjectPropertyScope scope, const char *arg) {
    UInt32 n = device_channels(d, scope);
    // A number: the channel, if the device has it.
    char *end = NULL;
    long v = strtol(arg, &end, 10);
    if (end != arg && *end == 0) return v >= 1 && v <= (long)n ? (UInt32)v : 0;
    // A name: the channel that has it.
    for (UInt32 c = 1; c <= n; c++) {
        AudioObjectPropertyAddress a = { kAudioObjectPropertyElementName, scope, c };
        CFStringRef nm = NULL; UInt32 s = sizeof nm;
        if (AudioObjectGetPropertyData(d, &a, 0, NULL, &s, &nm) || !nm) continue;
        char buf[128] = "";
        CFStringGetCString(nm, buf, sizeof buf, kCFStringEncodingUTF8);
        CFRelease(nm);
        if (!strcmp(buf, arg)) return c;
    }
    return 0;
}

// The tools take the device, its channels and its rate once, at the start, and don't follow a change
// (docs/TEST-DESIGN.md, goal 11). stop_if_device_changes() makes one say so and stop, exit status 3, if the device
// goes away (the box unplugged, the driver reloaded) or its rate changes during the run, rather than report what it
// measured after that. Run the tool again on the device as it is then. A tool that only holds a stream open (chrec
// with "-" for the WAV) measures nothing by the rate, so it calls stop_if_device_goes(), which stops it only if the
// device goes away.
static Float64 g_rate_at_start;   // what the rate listener compares with: the HAL may notify with the rate unchanged
static inline OSStatus device_change_listener(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *tool) {
    for (UInt32 i = 0; i < n; i++) {
        UInt32 alive = 1, sz = sizeof alive;
        if (a[i].mSelector == kAudioDevicePropertyDeviceIsAlive &&
            (AudioObjectGetPropertyData(o, &a[i], 0, NULL, &sz, &alive) != noErr || !alive)) {
            fprintf(stderr, "%s: the device went away (unplugged, or the driver reloaded): this tool doesn't follow a "
                            "replug, so it stops here; run it again\n", (const char *)tool);
            _exit(3);
        }
        if (a[i].mSelector == kAudioDevicePropertyNominalSampleRate && device_rate(o) != g_rate_at_start) {
            fprintf(stderr, "%s: the device's sample rate changed: this tool reads it once, at the start, so it stops "
                            "here; run it again\n", (const char *)tool);
            _exit(3);
        }
    }
    return noErr;
}
static inline void stop_if_device_goes(AudioObjectID d, const char *tool) {
    // The HAL's own thread delivers the notifications: the tools run no run loop.
    CFRunLoopRef none = NULL;
    AudioObjectPropertyAddress rl = { kAudioHardwarePropertyRunLoop, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectSetPropertyData(kAudioObjectSystemObject, &rl, 0, NULL, sizeof none, &none);
    AudioObjectPropertyAddress alive = { kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(d, &alive, device_change_listener, (void *)tool);
}
static inline void stop_if_device_changes(AudioObjectID d, const char *tool) {
    stop_if_device_goes(d, tool);
    g_rate_at_start = device_rate(d);
    AudioObjectPropertyAddress rate = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(d, &rate, device_change_listener, (void *)tool);
}

// Starts a tool's stream: 0, or CoreAudio's error, which it says. The tool then ends, exit status 1: there is nothing to
// measure. A start can be held for minutes before it fails (180 s, then 0x10004003, a Mach receive that timed out).
static inline OSStatus start_stream(AudioObjectID d, AudioDeviceIOProcID id, const char *tool) {
    OSStatus err = AudioDeviceStart(d, id);
    if (err) fprintf(stderr, "%s: the stream didn't start (error %d, 0x%08x)\n", tool, (int)err, (unsigned)err);
    return err;
}

// Results as the run goes (docs/TEST-DESIGN.md, goal 8). run_for() stands in for a tool's wait while it streams: it
// makes stdout line-buffered (so a pipe gets each line as it's printed), says how far it has got on stderr
// every 10 s when that's a terminal, and ends the wait early on Ctrl-C or SIGTERM, so the tool still reports
// what it measured until then, marked as cut short. A second Ctrl-C quits at once. Returns the seconds
// waited.
static volatile sig_atomic_t g_cut_short;
static inline void cut_short_handler(int sig) {
    if (g_cut_short) _exit(128 + sig);
    g_cut_short = 1;
}
static inline void report_as_you_go(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    signal(SIGINT, cut_short_handler);
    signal(SIGTERM, cut_short_handler);
}
static inline double run_for(double secs, const char *tool) {
    report_as_you_go();
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    double t = 0;
    int tens = 0;   // the progress lines due so far
    while (t < secs && !g_cut_short) {
        double left = secs - t;
        usleep((useconds_t)((left < 0.1 ? left : 0.1) * 1e6) + 1);
        t = (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e9;
        if ((int)(t / 10) > tens && t < secs) {
            tens = (int)(t / 10);
            if (isatty(STDERR_FILENO)) fprintf(stderr, "%s: %.0f of %.0f s\n", tool, t, secs);
        }
    }
    if (g_cut_short) printf("(cut short after %.1f of %.1f s: the results below cover only that)\n", t, secs);
    return t;
}
