// sinetest <device> <out-ch> <in-ch> <seconds> [buffer-frames] [samples-file]   (the device as common.h's find()
// takes it; a channel by number or by its name on the device)
// Glitch detector through a loopback (tools/latency/README.md). Plays a continuous 997 Hz sine on <out-ch>, captures
// <in-ch>, and checks every captured sample against the sine recurrence
//     x[n+1] - 2 cos(w) x[n] + x[n-1] = 0
// which holds for any amplitude and phase (and survives the linear DAC/ADC filtering). A dropout,
// repeat, skip or click breaks it. Reports glitches (residual far above the noise floor) after the
// first second, and the HAL's own IO overloads. Silence breaks nothing, so a tone that didn't come back is a failure of its
// own: nothing was tested. Each glitch and level drop is given with the Mac's time, to set
// beside the driver's log and other tests; where there are any, a "FOUND:" line sums them up, and [samples-file]
// gets the captured samples around each of the first 10.
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "common.h"

#define FREQ 997.0
#define AMP  0.4
#define TONE_HEARD (AMP / 100)     // a captured level at or under this, 40 dB below the tone played, isn't the tone

static int g_out_ch, g_in_ch;
static double g_sr, g_phase;
static float *g_in;
static size_t g_len, g_n;
static double g_last_in_end = -1;   /* the sample time just after the last input cycle */
static int g_in_gaps;              /* input cycles whose sample time did not follow the previous one */
static _Atomic int g_overloads;
static struct timespec g_t0;       /* the Mac's clock as the first input arrived: sample 0, within one IO buffer */

static OSStatus overload_listener(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *c) {
    g_overloads++;
    return 0;
}

static OSStatus proc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                     AudioBufferList *out, const AudioTimeStamp *ot, void *ctx) {
    // Input: count gaps in the input timestamps, then append the chosen channel to the capture.
    if (in && in->mNumberBuffers > 0) {
        const AudioBuffer *ab = &in->mBuffers[0];
        UInt32 nch = ab->mNumberChannels, frames = ab->mDataByteSize / (nch * sizeof(float));
        if (g_n == 0) clock_gettime(CLOCK_REALTIME, &g_t0);
        if (g_last_in_end >= 0 && it->mSampleTime != g_last_in_end) g_in_gaps++;
        g_last_in_end = it->mSampleTime + frames;
        for (UInt32 f = 0; f < frames && g_n < g_len; f++)
            g_in[g_n++] = ((UInt32)(g_in_ch - 1) < nch) ? ((const float *)ab->mData)[f * nch + (g_in_ch - 1)] : 0;
    }
    // Output: a continuous sine on the chosen channel, its phase carried from cycle to cycle.
    if (out && out->mNumberBuffers > 0) {
        AudioBuffer *ab = &out->mBuffers[0];
        UInt32 nch = ab->mNumberChannels, frames = ab->mDataByteSize / (nch * sizeof(float));
        float *p = ab->mData;
        memset(p, 0, ab->mDataByteSize);
        double w = 2 * M_PI * FREQ / g_sr;
        for (UInt32 f = 0; f < frames; f++) {
            if ((UInt32)(g_out_ch - 1) < nch) p[f * nch + (g_out_ch - 1)] = (float)(AMP * sin(g_phase));
            g_phase += w;
        }
        g_phase = fmod(g_phase, 2 * M_PI);
    }
    return 0;
}

static int cmpf(const void *a, const void *b) { float x = *(const float *)a, y = *(const float *)b; return (x > y) - (x < y); }

// Where sample n is, for a person and for the driver's log: "12.345 s (09:31:19.6)".
static const char *when(size_t n, char *buf, size_t size) {
    double t = (double)n / g_sr, c = (double)g_t0.tv_sec + g_t0.tv_nsec / 1e9 + t;
    time_t whole = (time_t)c;
    struct tm tm; localtime_r(&whole, &tm);
    snprintf(buf, size, "%.3f s (%02d:%02d:%02d.%d)", t, tm.tm_hour, tm.tm_min, tm.tm_sec, (int)((c - (double)whole) * 10));
    return buf;
}

#define SAMPLES_AROUND 96          /* samples written either side of a glitch: 2 ms at 48 kHz */
static const char *g_samples_path;
// The captured samples around sample n, appended to the samples file, under a line saying what it is.
static void save_samples(const char *what, size_t n) {
    static FILE *f;
    if (!g_samples_path) return;
    if (!f && !(f = fopen(g_samples_path, "w"))) { fprintf(stderr, "could not write %s\n", g_samples_path); g_samples_path = NULL; return; }
    char t[64];
    fprintf(f, "%s at %s: sample, value\n", what, when(n, t, sizeof t));
    for (size_t i = n > SAMPLES_AROUND ? n - SAMPLES_AROUND : 0; i <= n + SAMPLES_AROUND && i < g_n; i++)
        fprintf(f, "%zu %.7f\n", i, g_in[i]);
    fflush(f);
}

// What was found, in one line's words: "1 glitch, at 12.345 s (09:31:19.6)", with the first three times.
static void say_found(const char *one, const char *many, int count, const size_t *at) {
    char t[64];
    printf("%d %s, at %s", count, count == 1 ? one : many, when(at[0], t, sizeof t));
    for (int i = 1; i < count && i < 3; i++) printf(", %s", when(at[i], t, sizeof t));
    if (count > 3) printf(" and %d more", count - 3);
}

int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: sinetest <device> <out-ch> <in-ch> <seconds> [buffer-frames] [samples-file]\n"); return 2; }
    if (argc > 6) g_samples_path = argv[6];
    // Find the device and read the arguments.
    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "device not found\n"); return 1; }
    stop_if_device_changes(d, "sinetest");   // a replug or a rate change stops it (run.h)
    g_out_ch = channel_arg(d, kAudioObjectPropertyScopeOutput, argv[2]);
    g_in_ch = channel_arg(d, kAudioObjectPropertyScopeInput, argv[3]);
    if (!g_out_ch || !g_in_ch) { fprintf(stderr, "\"%s\" is not one of the device's outputs, or \"%s\" one of its inputs (a number from 1, or its name)\n", argv[2], argv[3]); return 2; }
    double secs = atof(argv[4]);
    // Read the sample rate, apply the IO buffer size if given, and read back the size in use.
    AudioObjectPropertyAddress ra = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 s = sizeof g_sr;
    if (AudioObjectGetPropertyData(d, &ra, 0, NULL, &s, &g_sr) || g_sr <= 0) { fprintf(stderr, "no sample rate\n"); return 1; }
    AudioObjectPropertyAddress ba = { kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (argc > 5) { UInt32 bf = (UInt32)atoi(argv[5]); AudioObjectSetPropertyData(d, &ba, 0, NULL, sizeof bf, &bf); }
    UInt32 bufsz = 0; s = sizeof bufsz; AudioObjectGetPropertyData(d, &ba, 0, NULL, &s, &bufsz);
    // Count the HAL's IO overloads while the test runs.
    AudioObjectPropertyAddress oa = { kAudioDeviceProcessorOverload, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(d, &oa, overload_listener, NULL);

    // Capture for the requested time: start IO, wait, stop.
    g_len = (size_t)(secs * g_sr) + 8192;
    g_in = calloc(g_len, sizeof(float));
    AudioDeviceIOProcID id = NULL;
    if (AudioDeviceCreateIOProcID(d, proc, NULL, &id)) { fprintf(stderr, "CreateIOProcID failed\n"); return 1; }
    if (start_stream(d, id, "sinetest")) return 1;
    run_for(secs, "sinetest");   // Ctrl-C stops early and reports what was captured (run.h)
    AudioDeviceStop(d, id);
    AudioDeviceDestroyIOProcID(d, id);
    AudioObjectRemovePropertyListener(d, &oa, overload_listener, NULL);

    size_t start = (size_t)g_sr;          /* skip the first second (stream start-up) */
    if (g_n < start + 1000) { printf("too little captured (%zu frames)\n", g_n); return 1; }
    // Residual of the sine recurrence at every analysed sample, and the signal peak.
    double c2 = 2 * cos(2 * M_PI * FREQ / g_sr);
    size_t m = g_n - 1 - start;
    float *r = malloc(m * sizeof(float)), *sorted = malloc(m * sizeof(float));
    if (!r || !sorted) { fprintf(stderr, "sinetest: out of memory\n"); free(r); free(sorted); return 1; }
    float peak = 0;
    for (size_t i = 0; i < m; i++) {
        size_t n = start + i;
        r[i] = fabsf((float)(g_in[n + 1] - c2 * g_in[n] + g_in[n - 1]));
        if (fabsf(g_in[n]) > peak) peak = fabsf(g_in[n]);
    }
    // Glitch threshold: 30x the median residual (the noise floor) or 2% of the signal peak.
    memcpy(sorted, r, m * sizeof(float));
    qsort(sorted, m, sizeof(float), cmpf);
    float median = sorted[m / 2], p999 = sorted[(size_t)(m * 0.999)];
    float thresh = fmaxf(median * 30.0f, peak * 0.02f);
    free(sorted);
    // Count glitches: residuals above the threshold, merging hits less than 64 samples apart.
    int glitches = 0; size_t last = 0; float worst = 0;
    char t[64]; size_t glitch_at[10], drop_at[10];
    for (size_t i = 0; i < m; i++) {
        if (r[i] > worst) worst = r[i];
        if (r[i] > thresh) {
            size_t n = start + i;
            if (glitches == 0 || n - last > 64) {
                if (glitches < 10) {
                    printf("  glitch at %s, residual %.4f\n", when(n, t, sizeof t), r[i]);
                    glitch_at[glitches] = n;
                    save_samples("glitch", n);
                }
                glitches++;
            }
            last = n;
        }
    }
    /* level check: silence or a level drop satisfies the recurrence too, so also flag any 10 ms
       window whose peak falls below half the typical window peak */
    size_t win = (size_t)(g_sr / 100), nw = m / win;
    free(r);
    float *wp = malloc(nw * sizeof(float)), *ws = malloc(nw * sizeof(float));
    if (!wp || !ws) { fprintf(stderr, "sinetest: out of memory\n"); free(wp); free(ws); return 1; }
    for (size_t j = 0; j < nw; j++) {
        float p = 0;
        for (size_t i = 0; i < win; i++) { float v = fabsf(g_in[start + j * win + i]); if (v > p) p = v; }
        wp[j] = ws[j] = p;
    }
    qsort(ws, nw, sizeof(float), cmpf);
    float typical = ws[nw / 2];
    free(ws);
    if (typical <= TONE_HEARD) {
        free(wp);
        printf("RESULT: FAILED: the tone on output %d didn't come back on input %d (typical level %.4f), so nothing was tested\n", g_out_ch, g_in_ch, typical);
        return 1;
    }
    int drops = 0; size_t drop_frames = 0;
    for (size_t j = 0; j < nw; j++) {
        if (wp[j] < typical * 0.5f) {
            if (drops == 0 || wp[j - 1] >= typical * 0.5f) {
                if (drops < 10) {
                    size_t n = start + j * win;
                    printf("  level drop at %s, window peak %.3f vs typical %.3f\n", when(n, t, sizeof t), wp[j], typical);
                    drop_at[drops] = n;
                    save_samples("level drop", n);
                }
                drops++;
            }
            drop_frames += win;
        }
    }
    free(wp);

    // Report; the exit status is 3 if any glitch or level drop was found.
    printf("rate %.0f Hz, IO buffer %u, %.1f s analysed, signal peak %.3f, typical level %.3f, residual median %.5f p99.9 %.5f max %.4f\n",
           g_sr, bufsz, (double)m / g_sr, peak, typical, median, p999, worst);
    if (glitches || drops) {
        printf("FOUND: ");
        if (glitches) say_found("glitch", "glitches", glitches, glitch_at);
        if (glitches && drops) printf("; ");
        if (drops) say_found("level drop", "level drops", drops, drop_at);
        printf("\n");
    }
    printf("RESULT: %d glitches, %d level drops (%.2f s total), %d HAL overloads, %d input timestamp gaps\n",
           glitches, drops, (double)drop_frames / g_sr, (int)g_overloads, g_in_gaps);
    return (glitches || drops) ? 3 : 0;
}
