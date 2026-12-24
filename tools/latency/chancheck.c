// chancheck <device> <out-L> <out-R> <in-count>
// Which input each of two looped-back outputs comes back on. Plays a 700 Hz tone on <out-L> and an 1100 Hz one on
// <out-R> at the same time (-14 dBFS each, every other output silent), captures every input for 2 s, and prints how
// much of each tone is in each input, in dB against what was played:
//     out 1: -0.1 -82.3 -90.4 -91.0
//     out 2: -83.0 0.0 -90.1 -90.7
// The inputs are in order, <in-count> of them. A tone that comes back on its own input reads about 0 there, and one that
// doesn't come back, or comes back somewhere else, shows as such. hwtest judges it ("loopback channels"). A channel
// swapped, silent or misplaced in the driver shows here and nowhere else: the glitch tests listen to one channel, and
// the meters can't tell one sound from another. The output volume has to be at 0 dB.
// Exit status: 0 = measured, 1 = not (no device, no capture), 3 = the device went away or changed (run.h).
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "common.h"

#define SECS    2.0
#define WINDOW  0.5        /* s analysed, at the end: both tones have whole periods in it */
#define AMP     0.2        /* -14 dBFS a tone */
#define IN_MAX  32
static const double FREQ[2] = { 700, 1100 };   /* no harmonic of one, nor what clipping makes of both, is the other */

static int g_out[2], g_nin;
static double g_sr;
static float *g_in;        /* g_nin samples a frame */
static size_t g_len, g_n, g_played;

static OSStatus proc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                     AudioBufferList *out, const AudioTimeStamp *ot, void *ctx) {
    // Input: every channel kept.
    if (in && in->mNumberBuffers > 0) {
        const AudioBuffer *ab = &in->mBuffers[0];
        UInt32 nch = ab->mNumberChannels, frames = ab->mDataByteSize / (nch * sizeof(float));
        for (UInt32 f = 0; f < frames && g_n < g_len; f++, g_n++)
            for (int c = 0; c < g_nin; c++) g_in[g_n * g_nin + c] = (UInt32)c < nch ? ((const float *)ab->mData)[f * nch + c] : 0;
    }
    // Output: a tone on each of the two channels.
    if (out && out->mNumberBuffers > 0) {
        AudioBuffer *ab = &out->mBuffers[0];
        UInt32 nch = ab->mNumberChannels, frames = ab->mDataByteSize / (nch * sizeof(float));
        float *p = ab->mData;
        memset(p, 0, ab->mDataByteSize);
        for (UInt32 f = 0; f < frames; f++, g_played++)
            for (int t = 0; t < 2; t++)
                if ((UInt32)(g_out[t] - 1) < nch) p[f * nch + (g_out[t] - 1)] = (float)(AMP * sin(2 * M_PI * FREQ[t] * g_played / g_sr));
    }
    return 0;
}

// The amplitude of a tone of `freq` in `n` samples of input `c`, from frame `at`.
static double amplitude(double freq, int c, size_t at, size_t n) {
    double re = 0, im = 0, w = 2 * M_PI * freq / g_sr;
    for (size_t i = 0; i < n; i++) { double v = g_in[(at + i) * g_nin + c]; re += v * cos(w * i); im += v * sin(w * i); }
    return 2 * hypot(re, im) / n;
}

int main(int argc, char **argv) {
    if (argc != 5) { fprintf(stderr, "usage: chancheck <device> <out-L> <out-R> <in-count>\n"); return 2; }
    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "device not found\n"); return 1; }
    stop_if_device_changes(d, "chancheck");   // a replug or a rate change stops it (run.h)
    g_out[0] = atoi(argv[2]); g_out[1] = atoi(argv[3]); g_nin = atoi(argv[4]);
    if (g_out[0] < 1 || g_out[1] < 1 || g_out[0] == g_out[1] || g_nin < 1 || g_nin > IN_MAX) { fprintf(stderr, "chancheck: two outputs and 1 to %d inputs\n", IN_MAX); return 2; }
    AudioObjectPropertyAddress ra = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    Float64 sr = 0; UInt32 s = sizeof sr;
    if (AudioObjectGetPropertyData(d, &ra, 0, NULL, &s, &sr) || sr <= 0) { fprintf(stderr, "no sample rate\n"); return 1; }
    g_sr = sr;

    // Play and capture.
    g_len = (size_t)(SECS * g_sr) + 8192;
    g_in = calloc(g_len * g_nin, sizeof(float));
    AudioDeviceIOProcID id = NULL;
    if (AudioDeviceCreateIOProcID(d, proc, NULL, &id)) { fprintf(stderr, "CreateIOProcID failed\n"); return 1; }
    if (AudioDeviceStart(d, id)) { fprintf(stderr, "the stream didn't start\n"); return 1; }
    run_for(SECS, "chancheck");
    AudioDeviceStop(d, id);
    AudioDeviceDestroyIOProcID(d, id);

    // The end of the capture: by then the stream has settled (a deck on analogue thru has gone to USB audio).
    size_t n = (size_t)(WINDOW * g_sr);
    if (g_n < 2 * n) { fprintf(stderr, "too little captured (%zu frames)\n", g_n); return 1; }
    for (int t = 0; t < 2; t++) {
        printf("out %d:", g_out[t]);
        for (int c = 0; c < g_nin; c++) printf(" %.1f", 20 * log10(fmax(amplitude(FREQ[t], c, g_n - n, n) / AMP, 1e-7)));
        printf("\n");
    }
    return 0;
}
