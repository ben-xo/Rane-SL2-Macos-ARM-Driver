// setrate <device-name-substring> [rate | try <rate>]  — show or set a CoreAudio device's sample rate
//
// The same in the four Rane drivers. A device lists the rates the computer may set
// (kAudioDevicePropertyAvailableNominalSampleRates). The SL 2 and SL 3 list both of theirs, and the computer
// sets the rate; the SL 4 lists only the one its box is at, as the box chooses it (its SAMPLE RATE switch); a
// Sixty-series mixer lists 48 kHz alone, its only rate.
//   setrate "SL 2"              prints "<name>: 44100 Hz (available: 44100 48000)"
//   setrate "SL 2" 48000        a rate the device lists: asks for it, exit 0 if asked (the switch itself
//                               happens a moment later, through the HAL); 1 if the HAL refused
//                               a rate it doesn't list: says so, exit 1 (exit 0 if already at it)
//   setrate "SL 4" try 96000    asks for it anyway, to check that it's refused: exit 0 if the rate stayed
//                               as it was (or the device is already at that rate)
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "common.h"

static int usage(void) {
    fprintf(stderr, "usage: setrate <name-substring> [rate | try <rate>]\n");
    return 2;
}

int main(int argc, char **argv) {
    // The arguments: the device, then a rate, or "try" and a rate.
    if (argc < 2 || argc > 4) return usage();
    bool try = argc == 4 && !strcmp(argv[2], "try");
    if (argc == 4 && !try) return usage();
    const char *want_s = argc >= 3 ? argv[argc - 1] : NULL;
    char *end = NULL;
    Float64 want = want_s ? strtod(want_s, &end) : 0;
    if (want_s && (end == want_s || *end || want <= 0)) { fprintf(stderr, "not a sample rate: '%s'\n", want_s); return 2; }

    // The device and its name.
    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "no device matching '%s'\n", argv[1]); return 1; }
    char name[256] = "?";
    CFStringRef nm = NULL; UInt32 s = sizeof nm;
    AudioObjectPropertyAddress na = { kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (!AudioObjectGetPropertyData(d, &na, 0, NULL, &s, &nm) && nm) { CFStringGetCString(nm, name, sizeof name, kCFStringEncodingUTF8); CFRelease(nm); }

    // The device's rate now, and the rates it lists.
    AudioObjectPropertyAddress ra = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    Float64 r = 0; s = sizeof r;
    if (AudioObjectGetPropertyData(d, &ra, 0, NULL, &s, &r)) { fprintf(stderr, "%s: cannot read the sample rate\n", name); return 1; }
    AudioObjectPropertyAddress aa = { kAudioDevicePropertyAvailableNominalSampleRates, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioValueRange av[16]; UInt32 sz = sizeof av, nav = 0;
    if (!AudioObjectGetPropertyData(d, &aa, 0, NULL, &sz, av)) nav = sz / sizeof av[0];
    bool listed = false;
    for (UInt32 i = 0; i < nav; i++) if (want >= av[i].mMinimum && want <= av[i].mMaximum) listed = true;

    // No rate given: print it and the rates the device lists.
    if (!want_s) {
        printf("%s: %.0f Hz (available:", name, r);
        for (UInt32 i = 0; i < nav; i++) printf(" %.0f", av[i].mMinimum);
        printf(")\n");
        return 0;
    }

    // Already at the rate asked for.
    if (want == r) { printf("%s: %.0f Hz already\n", name, r); return 0; }

    // try: ask anyway; it must be refused. The HAL may refuse the request itself (a rate the device doesn't
    // list), so what counts is the rate after.
    if (try) {
        Float64 before = r;
        OSStatus e = AudioObjectSetPropertyData(d, &ra, 0, NULL, sizeof want, &want);
        usleep(500000);
        s = sizeof r; AudioObjectGetPropertyData(d, &ra, 0, NULL, &s, &r);
        if (r == before) { printf("%s: switching to %.0f Hz refused (error %d), still %.0f Hz\n", name, want, (int)e, r); return 0; }
        printf("%s: switched to %.0f Hz (error %d), now %.0f Hz: it should have been refused\n", name, want, (int)e, r);
        return 1;
    }

    // A rate the device lists: ask for it. The HAL switches through the driver's configuration change, a moment later.
    if (listed) {
        OSStatus e = AudioObjectSetPropertyData(d, &ra, 0, NULL, sizeof want, &want);
        if (e) { printf("%s: switching to %.0f Hz refused (error %d), still %.0f Hz\n", name, want, (int)e, r); return 1; }
        printf("%s: %.0f Hz asked for (was %.0f Hz)\n", name, want, r);
        return 0;
    }

    // A rate it doesn't list: refuse, and say where the rate is chosen.
    printf("%s: %.0f Hz, not %.0f Hz, which the device doesn't list (available:", name, r, want);
    for (UInt32 i = 0; i < nav; i++) printf(" %.0f", av[i].mMinimum);
    printf("). Where the box chooses its rate, set it on the box, and the driver follows it.\n");
    return 1;
}
