// meters <device> [seconds] [every]
// Reads the SL driver's level meters ('sl2m', 'sl3m' or 'sl4m', whichever the device has) ten times a
// second for the given time (default 1 s) and prints the highest peak of each input and output channel,
// in dB (or "-inf" for silence): one line at the end, or with [every] (seconds) one line per interval, each
// with its time, as the run goes. Ctrl-C ends the run early and prints what was read since the last line.
// The meters move only while an app is streaming through the box. The
// meter data is the inputs' peaks, then the outputs', as Float32: the channel count comes from its
// length.
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include "common.h"

#define CH_MAX 32   // channels per direction, at most (more than any SL box has: 4, 6 or 10)

// One line of peaks in dB: the inputs, then the outputs, nch each, after the time if one is given.
static void print_peaks(const float *peak, int nch, const char *when) {
    if (when) printf("%s  ", when);
    printf("in");
    for (int c = 0; c < 2 * nch; c++) {
        if (c == nch) printf(", out");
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

    // The meters property: the one of the SL drivers' codes that the device has.
    const AudioObjectPropertySelector codes[] = { 'sl2m', 'sl3m', 'sl4m' };
    AudioObjectPropertyAddress a = { 0, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    for (size_t i = 0; i < sizeof codes / sizeof codes[0] && !a.mSelector; i++) {
        AudioObjectPropertyAddress t = { codes[i], kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        if (AudioObjectHasProperty(d, &t)) a.mSelector = codes[i];
    }
    if (!a.mSelector) { fprintf(stderr, "the driver has no level meters ('sl2m', 'sl3m' or 'sl4m')\n"); return 1; }

    // Read the meters every 100 ms, keeping each channel's highest peak since the last line printed.
    float peak[2 * CH_MAX] = { 0 };
    int nch = 0;   // channels per direction, from the first reading
    int reads = 0;
    for (int i = 0; i <= (int)(secs * 10) && !g_cut_short; i++) {
        CFDataRef cf = NULL;
        UInt32 sz = sizeof(CFDataRef);   // the property's value is the CFDataRef itself
        if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &cf) || !cf) {
            fprintf(stderr, "could not read the level meters\n");
            return 1;
        }
        // The data is inputs then outputs, the same count each: anything else is an error, not -inf.
        CFIndex len = CFDataGetLength(cf);
        int n = (int)(len / (CFIndex)sizeof(float) / 2);
        if (len <= 0 || len % (2 * (CFIndex)sizeof(float)) || n > CH_MAX || (nch && n != nch)) {
            fprintf(stderr, "the level meters' data is %ld bytes, not inputs and outputs of Float32\n", (long)len);
            CFRelease(cf);
            return 1;
        }
        nch = n;
        const float *v = (const float *)CFDataGetBytePtr(cf);
        for (int c = 0; c < 2 * nch; c++) if (v[c] > peak[c]) peak[c] = v[c];
        CFRelease(cf);
        reads++;
        // With [every]: this interval's line, with the time, then start the next interval.
        if (every > 0 && reads % every == 0) {
            char ts[16]; time_t now = time(NULL); strftime(ts, sizeof ts, "%H:%M:%S", localtime(&now));
            print_peaks(peak, nch, ts);
            for (int c = 0; c < 2 * nch; c++) peak[c] = 0;
        }
        usleep(100000);
    }

    // Without [every], or if Ctrl-C ended the run: the peaks read since the last line.
    if (g_cut_short) printf("(cut short: the line below covers the reads until then)\n");
    if (every == 0 || g_cut_short) print_peaks(peak, nch, NULL);
    return 0;
}
