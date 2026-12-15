/*
 * test-panel-peaks.m — `sl2panel stream` shows a NaN at an input wherever it is in a buffer (make paneltest).
 *
 * It builds the panel's own source with CoreAudio's calls replaced: starting the stream hands stream_io one
 * made-up input buffer, and stream() then prints its line as it does for a box. No box, no CoreAudio.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <math.h>

#define FRAMES 64
#define CHANNELS 4
static float t_in[FRAMES * CHANNELS];
static AudioDeviceIOProc t_proc;
static OSStatus t_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *d) {
    (void)o; (void)a; (void)qs; (void)q;
    if (*sz < sizeof(Float64)) return -1;
    *(Float64 *)d = 48000; *sz = sizeof(Float64);
    return noErr;
}
static OSStatus t_listen(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) {
    (void)o; (void)a; (void)p; (void)c; return noErr;
}
static OSStatus t_create(AudioObjectID o, AudioDeviceIOProc p, void *c, AudioDeviceIOProcID *id) {
    (void)o; (void)c; t_proc = p; *id = p; return noErr;
}
static OSStatus t_start(AudioObjectID o, AudioDeviceIOProcID id) {
    AudioTimeStamp ts = { 0 };
    AudioBufferList in = { 1, { { CHANNELS, sizeof t_in, t_in } } }, none = { 0 };
    (void)id;
    return t_proc(o, &ts, &in, &ts, &none, &ts, NULL);
}
static OSStatus t_end(AudioObjectID o, AudioDeviceIOProcID id) { (void)o; (void)id; return noErr; }
#define AudioObjectGetPropertyData t_get
#define AudioObjectAddPropertyListener t_listen
#define AudioObjectRemovePropertyListener t_listen
#define AudioDeviceCreateIOProcID t_create
#define AudioDeviceDestroyIOProcID t_end
#define AudioDeviceStart t_start
#define AudioDeviceStop t_end
#define main panel_main
#include "sl2panel.m"
#undef main

/* The line stream() prints for t_in, in line. */
static void printed(char *line, size_t size) {
    fflush(stdout);
    int out = dup(1), p[2];
    if (out < 0 || pipe(p) != 0) exit(2);
    dup2(p[1], 1); close(p[1]);
    stream(1, 0.02, -1);
    fflush(stdout);
    dup2(out, 1); close(out);
    char all[2048];
    ssize_t n = read(p[0], all, sizeof all - 1);
    close(p[0]);
    all[n > 0 ? n : 0] = 0;
    char *s = strstr(all, "inputs (dBFS):");
    snprintf(line, size, "%s", s ? s : "(no line)");
    line[strcspn(line, "\n")] = 0;
}

int main(void) {
    char line[256];
    int bad = 0;
    for (int i = 0; i < FRAMES * CHANNELS; i++) t_in[i] = 0.1f;
    printed(line, sizeof line);
    if (strcmp(line, "inputs (dBFS):  LEFT DECK -20.0  RIGHT DECK -20.0") != 0) { printf("FAIL  no NaN: %s\n", line); bad++; }
    /* One NaN, of either sign, at every frame of every channel in turn: its pair's reading, and only that one. */
    for (int i = 0; i < FRAMES * CHANNELS; i++) {
        bool left = i % CHANNELS < 2;
        t_in[i] = i & 4 ? -NAN : NAN;
        printed(line, sizeof line);
        if (strcmp(line, left ? "inputs (dBFS):  LEFT DECK NaN  RIGHT DECK -20.0"
                              : "inputs (dBFS):  LEFT DECK -20.0  RIGHT DECK NaN") != 0) {
            if (!bad++) printf("FAIL  a NaN at frame %d of channel %d: %s\n", i / CHANNELS, i % CHANNELS + 1, line);
        }
        t_in[i] = 0.1f;
    }
    if (bad) { printf("test-panel-peaks: FAIL (%d of %d cases)\n", bad, FRAMES * CHANNELS + 1); return 1; }
    printf("test-panel-peaks: PASS (a NaN at each of %d places shows as its pair's NaN)\n", FRAMES * CHANNELS);
    return 0;
}
