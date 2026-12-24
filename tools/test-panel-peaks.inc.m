/*
 * test-panel-peaks.inc.m — a box's status tool's `stream` shows a NaN at an input wherever it is in a buffer (make
 * paneltest), the same in the SL drivers (tools/shared.txt). Each driver's tools/test-panel-peaks.m defines
 * PANEL_SOURCE (its panel's source, e.g. "sl2panel.m") and pair_names (each input pair's name as the panel prints it,
 * in order), then includes this.
 *
 * A panel that picks its input layout at run time, from the device's model, defines instead:
 *   PANEL_LAYOUTS, then, after the #include, layout(i, &names): makes the stand-in report model i and gives its pair
 *   names; returns its pair count, or 0 past the last model. The test runs every model.
 *   PANEL_GET_HOOK(o, a, qs, q, sz, d) (optional): answers a property the stand-in doesn't, such as the one the panel
 *   reads its model from; returns -1 for one it leaves to the stand-in (48 kHz for any Float64). The wrapper imports
 *   <CoreAudio/CoreAudio.h> before it, for the types.
 *   STREAM_ONCE() (optional): the panel's call that prints one line; stream(1, 0.02, -1) if not defined.
 *
 * It builds the panel's own source with CoreAudio's calls replaced: starting the stream hands stream_io one
 * made-up input buffer, and stream() then prints its line as it does for a box. No box, no CoreAudio.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <math.h>

#define FRAMES 64
#define CH_MAX 32   /* input channels, at most (more than any box has) */
static int g_channels;   /* the input channels of the model under test */
static float t_in[FRAMES * CH_MAX];
static AudioDeviceIOProc t_proc;
static OSStatus t_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *d) {
#ifdef PANEL_GET_HOOK
    OSStatus r = PANEL_GET_HOOK(o, a, qs, q, sz, d);
    if (r >= 0) return r;
#endif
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
    AudioBufferList in = { 1, { { (UInt32)g_channels, (UInt32)(FRAMES * g_channels * sizeof(float)), t_in } } }, none = { 0 };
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
#include PANEL_SOURCE
#undef main
#ifndef STREAM_ONCE
#define STREAM_ONCE() stream(1, 0.02, -1)
#endif

#ifdef PANEL_LAYOUTS
static int layout(int i, const char *const **names);
#else
/* The one layout: pair_names. */
static int layout(int i, const char *const **names) {
    *names = pair_names;
    return i == 0 ? (int)(sizeof pair_names / sizeof *pair_names) : 0;
}
#endif

/* The line expected for `pairs` pairs called `names`, with pair `nan` (-1 for none) shown as NaN. */
static const char *expected(const char *const *names, int pairs, int nan) {
    static char line[512];
    int o = snprintf(line, sizeof line, "inputs (dBFS):");
    for (int p = 0; p < pairs; p++) o += snprintf(line + o, sizeof line - (size_t)o, "  %s %s", names[p], p == nan ? "NaN" : "-20.0");
    return line;
}

/* The line stream() prints for t_in, in line. */
static void printed(char *line, size_t size) {
    fflush(stdout);
    int out = dup(1), p[2];
    if (out < 0 || pipe(p) != 0) exit(2);
    dup2(p[1], 1); close(p[1]);
    STREAM_ONCE();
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
    char line[512];
    int bad = 0, cases = 0, places = 0, pairs;
    const char *const *names;
    /* Each model's layout in turn (one, for a panel with a fixed layout). */
    for (int m = 0; (pairs = layout(m, &names)) > 0; m++) {
        g_channels = 2 * pairs;
        if (g_channels > CH_MAX) { printf("FAIL  model %d has %d input channels, more than %d\n", m, g_channels, CH_MAX); return 1; }
        for (int i = 0; i < FRAMES * g_channels; i++) t_in[i] = 0.1f;
        printed(line, sizeof line);
        cases++;
        if (strcmp(line, expected(names, pairs, -1)) != 0) { if (!bad++) printf("FAIL  model %d, no NaN: %s\n", m, line); }
        /* One NaN, of either sign, at every frame of every channel in turn: its pair's reading, and only that one. */
        for (int i = 0; i < FRAMES * g_channels; i++) {
            t_in[i] = i & 4 ? -NAN : NAN;
            printed(line, sizeof line);
            cases++;
            if (strcmp(line, expected(names, pairs, i % g_channels / 2)) != 0) {
                if (!bad++) printf("FAIL  model %d, a NaN at frame %d of channel %d: %s\n", m, i / g_channels, i % g_channels + 1, line);
            }
            t_in[i] = 0.1f;
        }
        places += FRAMES * g_channels;
    }
    if (!cases) { printf("test-panel-peaks: FAIL (no layout to test)\n"); return 1; }
    if (bad) { printf("test-panel-peaks: FAIL (%d of %d cases)\n", bad, cases); return 1; }
    printf("test-panel-peaks: PASS (a NaN at each of %d places shows as its pair's NaN)\n", places);
    return 0;
}
