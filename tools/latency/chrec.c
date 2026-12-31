// chrec <device> <seconds> <out.wav | ->   (device: as common.h's find() takes it)
// Start IO on a device from cold, capture every input channel, write a float WAV, and report when signal
// first appears and any dropouts (runs of >= 32 consecutive silent frames: is_silence in common.h) after that.
// With "-" for the WAV it only holds a stream open: it counts the frames and keeps none, so it writes no WAV
// and reports no channel, and its memory stays the same however long it runs (hwtest's stream across a rate
// change at the box, which waits for someone to walk there). It then runs on through a rate change.
#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "common.h"

static float *g_buf;                  // g_width channels per frame
static size_t g_cap_frames, g_frames;
static UInt32 g_width;                // the input channels the device says it has
static UInt32 g_nch;                  // the channels its stream delivers

static OSStatus proc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                     AudioBufferList *out, const AudioTimeStamp *ot, void *ctx) {
    if (!in || in->mNumberBuffers == 0) return 0;
    const AudioBuffer *ab = &in->mBuffers[0];
    UInt32 nch = ab->mNumberChannels, frames = ab->mDataByteSize / (nch * sizeof(float));
    if (!g_nch) g_nch = nch;
    // Only counted, with "-" for the WAV.
    if (!g_buf) { g_frames += frames; return 0; }
    // Append each frame.
    for (UInt32 f = 0; f < frames && g_frames < g_cap_frames; f++, g_frames++)
        for (UInt32 c = 0; c < nch && c < g_width; c++)
            g_buf[g_frames * g_width + c] = ((const float *)ab->mData)[f * nch + c];
    return 0;
}

static void w32(FILE *f, uint32_t v) { fwrite(&v, 4, 1, f); }
static void w16(FILE *f, uint16_t v) { fwrite(&v, 2, 1, f); }

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: chrec <device> <seconds> <out.wav | ->\n"); return 2; }
    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "device not found\n"); return 1; }
    // A replug stops it; so does a rate change, unless it only holds the stream open (run.h).
    int keep = strcmp(argv[3], "-") != 0;
    if (keep) stop_if_device_changes(d, "chrec"); else stop_if_device_goes(d, "chrec");
    // Read the sample rate and the input channels, and allocate room for the requested time.
    Float64 sr = device_rate(d);
    if (sr <= 0) { fprintf(stderr, "couldn't read the device's sample rate\n"); return 1; }
    g_width = device_channels(d, kAudioObjectPropertyScopeInput);
    if (!g_width) { fprintf(stderr, "the device has no inputs\n"); return 1; }
    double secs = atof(argv[2]);
    g_cap_frames = (size_t)(secs * sr);
    if (keep && !(g_buf = calloc(g_cap_frames + 1, g_width * sizeof(float)))) { fprintf(stderr, "no memory for %.0f s\n", secs); return 1; }

    // Start IO from cold and capture, with 300 ms extra to cover start-up.
    AudioDeviceIOProcID id = NULL;
    if (AudioDeviceCreateIOProcID(d, proc, NULL, &id)) { fprintf(stderr, "CreateIOProcID failed\n"); return 1; }
    if (start_stream(d, id, "chrec")) return 1;
    run_for(secs + 0.3, "chrec");   // Ctrl-C stops early and writes what was captured (run.h)
    AudioDeviceStop(d, id);
    AudioDeviceDestroyIOProcID(d, id);

    // Per channel: the peak, the first frame with signal, and the dropouts after it.
    size_t n = g_frames; UInt32 nch = g_nch > g_width ? g_width : g_nch;
    printf("captured %zu frames, %u channels at %.0f Hz\n", n, g_nch, sr);
    if (!keep) return 0;
    for (UInt32 c = 0; c < nch; c++) {
        size_t first = n; float peak = 0;
        for (size_t i = 0; i < n; i++) { float v = g_buf[i * g_width + c]; if (v < 0) v = -v; if (v > peak) peak = v; if (first == n && v > 1e-4f) first = i; }
        if (first == n) { printf("  ch%u: silent\n", c + 1); continue; }
        // A dropout is a run of at least 32 silent frames.
        int drops = 0; size_t run = 0, longest = 0;
        for (size_t i = first; i < n; i++) {
            if (is_silence(g_buf[i * g_width + c])) { run++; } else { if (run >= 32) { drops++; if (run > longest) longest = run; } run = 0; }
        }
        printf("  ch%u: peak %.3f, signal from frame %zu (%.1f ms), dropouts after that: %d (longest %zu frames)\n",
               c + 1, peak, first, 1000.0 * first / sr, drops, longest);
    }

    // Write the captured channels as a 32-bit float WAV (format 3).
    FILE *f = fopen(argv[3], "wb");
    if (!f) { perror(argv[3]); return 1; }
    uint32_t data = (uint32_t)(n * nch * 4);
    fwrite("RIFF", 1, 4, f); w32(f, 36 + data); fwrite("WAVEfmt ", 1, 8, f);
    w32(f, 16); w16(f, 3); w16(f, (uint16_t)nch); w32(f, (uint32_t)sr); w32(f, (uint32_t)sr * nch * 4); w16(f, (uint16_t)(nch * 4)); w16(f, 32);
    fwrite("data", 1, 4, f); w32(f, data);
    for (size_t i = 0; i < n; i++) fwrite(&g_buf[i * g_width], 4, nch, f);
    fclose(f);
    printf("wrote %s\n", argv[3]);
    return 0;
}
