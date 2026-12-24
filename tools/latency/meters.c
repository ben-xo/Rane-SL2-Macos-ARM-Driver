// meters <device> [seconds] [every]
// Reads the driver's level meters ('sl2m', 'sl3m', 'sl4m' or 'sixm', whichever the device has) ten times a
// second for the given time (default 1 s) and prints the highest peak of each input and output channel,
// in dB (or "-inf" for silence): one line at the end, or with [every] (seconds) one line per interval, each
// with its time, as the run goes. Ctrl-C ends the run early and prints what was read since the last line.
// The meters move only while an app is streaming through the box. The meter data is the inputs' peaks,
// then the outputs', as Float32: as many as the device has channels each way (a Sixty-series mixer has more
// inputs than outputs).
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include "common.h"

#define CH_MAX 32   // channels per direction, at most (more than any box has: 4, 6, 10 or 12)

// One line of peaks in dB: the nin inputs, then the outputs (n in all), after the time if one is given.
static void print_peaks(const float *peak, int nin, int n, const char *when) {
    if (when) printf("%s  ", when);
    printf("in");
    for (int c = 0; c < n; c++) {
        if (c == nin) printf(", out");
        if (peak[c] > 0) printf(" %.1f", 20 * log10f(peak[c]));
        else             printf(" -inf");
    }
    printf(" dB\n");
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: meters <device> [seconds] [every]\n"); return 2; }
    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "no device matching \"%s\"\n", argv[1]); return 1; }
    stop_if_device_changes(d, "meters");   // a replug or a rate change stops it (run.h)
    report_as_you_go();                    // line-buffered, and Ctrl-C ends the run early (run.h)
    double secs = argc > 2 ? atof(argv[2]) : 1.0;
    int every = argc > 3 ? (int)lround(atof(argv[3]) * 10) : 0;   // reads per printed line; 0 = one line at the end

    // The meters property: the one of the drivers' codes that the device has.
    const AudioObjectPropertySelector codes[] = { 'sl2m', 'sl3m', 'sl4m', 'sixm' };
    AudioObjectPropertyAddress a = { 0, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    for (size_t i = 0; i < sizeof codes / sizeof codes[0] && !a.mSelector; i++) {
        AudioObjectPropertyAddress t = { codes[i], kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        if (AudioObjectHasProperty(d, &t)) a.mSelector = codes[i];
    }
    if (!a.mSelector) { fprintf(stderr, "the driver has no level meters ('sl2m', 'sl3m', 'sl4m' or 'sixm')\n"); return 1; }
    // The channels each way.
    int nin = (int)device_channels(d, kAudioObjectPropertyScopeInput);
    int n = nin + (int)device_channels(d, kAudioObjectPropertyScopeOutput);
    if (nin < 1 || n - nin < 1 || nin > CH_MAX || n - nin > CH_MAX) { fprintf(stderr, "the device has %d inputs and %d outputs\n", nin, n - nin); return 1; }

    // Read the meters every 100 ms, keeping each channel's highest peak since the last line printed.
    float peak[2 * CH_MAX] = { 0 };
    int reads = 0;
    for (int i = 0; i <= (int)(secs * 10) && !g_cut_short; i++) {
        CFDataRef cf = NULL;
        UInt32 sz = sizeof(CFDataRef);   // the property's value is the CFDataRef itself
        if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &cf) || !cf) {
            fprintf(stderr, "could not read the level meters\n");
            return 1;
        }
        // The data is the inputs then the outputs, one Float32 each: anything else is an error, not -inf.
        CFIndex len = CFDataGetLength(cf);
        if (len != n * (CFIndex)sizeof(float)) {
            fprintf(stderr, "the level meters' data is %ld bytes, not %d inputs and %d outputs of Float32\n", (long)len, nin, n - nin);
            CFRelease(cf);
            return 1;
        }
        const float *v = (const float *)CFDataGetBytePtr(cf);
        for (int c = 0; c < n; c++) if (v[c] > peak[c]) peak[c] = v[c];
        CFRelease(cf);
        reads++;
        // With [every]: this interval's line, with the time, then start the next interval.
        if (every > 0 && reads % every == 0) {
            char ts[16]; time_t now = time(NULL); strftime(ts, sizeof ts, "%H:%M:%S", localtime(&now));
            print_peaks(peak, nin, n, ts);
            for (int c = 0; c < n; c++) peak[c] = 0;
        }
        usleep(100000);
    }

    // Without [every], or if Ctrl-C ended the run: the peaks read since the last line.
    if (g_cut_short) printf("(cut short: the line below covers the reads until then)\n");
    if (every == 0 || g_cut_short) print_peaks(peak, nin, n, NULL);
    return 0;
}
