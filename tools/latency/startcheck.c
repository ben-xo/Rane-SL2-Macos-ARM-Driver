// startcheck <device-name-substring> <ch> [runs]
// Stale audio at stream start: plays a 440 Hz tone on output <ch> for half a second, stops, then starts
// a new stream that plays silence and records input <ch> for 0.3 s, and counts the recorded frames that
// carry signal. With a loopback cable from that output to that input, any signal in the second stream
// is the first stream's audio that the box sent again when capture restarted. Repeats [runs] times
// (default 10). Exit status 0 = no signal in any run.
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "common.h"

#define REC_MAX 96000
static int g_ch;                 // 0-based channel
static double g_sr = 48000, g_phase;
static float g_rec[REC_MAX];
static size_t g_n;
static int g_tone;               // 1: play the tone, 0: play silence and record

static OSStatus proc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                     AudioBufferList *out, const AudioTimeStamp *ot, void *ctx) {
    // Output: the tone on the chosen channel, or silence.
    for (UInt32 b = 0; out && b < out->mNumberBuffers; b++) {
        AudioBuffer *ab = &out->mBuffers[b];
        UInt32 nch = ab->mNumberChannels, frames = ab->mDataByteSize / (nch * sizeof(float));
        float *p = ab->mData;
        memset(p, 0, ab->mDataByteSize);
        if (b == 0 && g_tone && (UInt32)g_ch < nch)
            for (UInt32 f = 0; f < frames; f++) {
                p[f * nch + g_ch] = 0.4f * (float)sin(g_phase);
                g_phase = fmod(g_phase + 2 * M_PI * 440.0 / g_sr, 2 * M_PI);
            }
    }
    // Input: the chosen channel, while recording.
    if (!g_tone && in && in->mNumberBuffers) {
        const AudioBuffer *ab = &in->mBuffers[0];
        UInt32 nch = ab->mNumberChannels, frames = ab->mDataByteSize / (nch * sizeof(float));
        if ((UInt32)g_ch < nch)
            for (UInt32 f = 0; f < frames && g_n < REC_MAX; f++) g_rec[g_n++] = ((const float *)ab->mData)[f * nch + g_ch];
    }
    return 0;
}

// One stream from cold: start IO, run for `seconds`, stop.
static int stream(AudioObjectID d, double seconds) {
    AudioDeviceIOProcID id = NULL;
    if (AudioDeviceCreateIOProcID(d, proc, NULL, &id)) return -1;
    AudioDeviceStart(d, id);
    usleep((useconds_t)(seconds * 1e6));
    AudioDeviceStop(d, id);
    AudioDeviceDestroyIOProcID(d, id);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: startcheck <device> <ch> [runs]\n"); return 2; }
    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "device not found\n"); return 1; }
    g_ch = atoi(argv[2]) - 1;
    int runs = argc > 3 ? atoi(argv[3]) : 10, bad = 0;
    AudioObjectPropertyAddress ra = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 s = sizeof g_sr; AudioObjectGetPropertyData(d, &ra, 0, NULL, &s, &g_sr);
    printf("%d runs at %.0f Hz, channel %d: a tone, then a silent stream recorded\n", runs, g_sr, g_ch + 1);
    for (int r = 1; r <= runs; r++) {
        // A stream that ends with the tone playing, then a new one that records.
        g_tone = 1; if (stream(d, 0.5)) { fprintf(stderr, "IO failed\n"); return 1; }
        g_tone = 0; g_n = 0; if (stream(d, 0.3)) { fprintf(stderr, "IO failed\n"); return 1; }
        // Frames of the second stream that carry signal.
        int cnt = 0, first = -1; float pk = 0;
        for (size_t i = 0; i < g_n; i++)
            if (fabsf(g_rec[i]) > 0.001f) { if (first < 0) first = (int)i; cnt++; if (fabsf(g_rec[i]) > pk) pk = fabsf(g_rec[i]); }
        if (cnt) bad++;
        printf("  run %d: %zu frames recorded, %d with signal", r, g_n, cnt);
        if (cnt) printf(" (from frame %d, peak %.3f)", first, pk);
        printf("\n");
    }
    printf("RESULT: %d of %d silent streams started with audio from the stream before\n", bad, runs);
    return bad ? 1 : 0;
}
