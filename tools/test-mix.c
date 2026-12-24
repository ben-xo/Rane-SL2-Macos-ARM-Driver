// test-mix.c: plugin/engine/samples.h, in the SL 2's sample format (plugin/SL2Mix.h), on the host, no box needed
// (make mixtest): the clients' mix, and the samples both ways. Prints PASS or FAIL for each case, then the summary;
// exit status 0 = every case passed.
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "SL2Mix.h"

#define NCH 4
#define FRAMES 192
static int fails;

static void check(int ok, const char *what) {
    printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) fails++;
}

// A buffer with a quiet sine on every channel, so a channel that was silenced is told apart.
static void fill(float *b) {
    for (int f = 0; f < FRAMES; f++)
        for (int c = 0; c < NCH; c++) b[f * NCH + c] = 0.5f * sinf(0.05f * (float)f + (float)c);
}
static int same(const float *a, const float *b, int c) {
    for (int f = 0; f < FRAMES; f++) if (a[f * NCH + c] != b[f * NCH + c]) return 0;
    return 1;
}
static int silent(const float *b, int c) {
    for (int f = 0; f < FRAMES; f++) if (b[f * NCH + c] != 0.0f) return 0;
    return 1;
}

// A float as the box's sample, then that sample as a number: an integer format's value, a float format's float.
static int32_t out(float x) {
    uint8_t q[4] = {0};
    sample_out(x, q);
#if SAMPLE_FORMAT == SAMPLE_S24
    return (int32_t)((uint32_t)q[0] << 8 | (uint32_t)q[1] << 16 | (uint32_t)q[2] << 24) >> 8;
#else
    int32_t r;
    memcpy(&r, q, 4);
    return r;
#endif
}
#if SAMPLE_FORMAT == SAMPLE_F32
static float outf(float x) {
    float r;
    uint8_t q[4];
    sample_out(x, q);
    memcpy(&r, q, 4);
    return r;
}
#endif
// One captured sample, given as its little-endian value (SAMPLE_BYTES of it), to a float; returns the count.
static int in(uint32_t w, float *v) {
    uint8_t q[4] = { (uint8_t)w, (uint8_t)(w >> 8), (uint8_t)(w >> 16), (uint8_t)(w >> 24) };
    return cap_frame_to_float(q, v, 1);
}

int main(void) {
    float ref[FRAMES * NCH], b[FRAMES * NCH];
    fill(ref);

    // Audio, overs up to +24 dBFS included, is untouched.
    memcpy(b, ref, sizeof b);
    b[5 * NCH + 0] = 1.5f; b[6 * NCH + 1] = -16.0f; b[7 * NCH + 2] = 16.0f;
    float keep[FRAMES * NCH]; memcpy(keep, b, sizeof b);
    uint32_t n = mix_mute_non_audio(b, FRAMES, NCH);
    int all = 1; for (int c = 0; c < NCH; c++) all &= same(b, keep, c);
    check(n == 0 && all, "audio with overs up to 16.0 is untouched");

    // One NaN on channel 3: that channel silenced for the buffer, the others untouched.
    memcpy(b, ref, sizeof b);
    b[10 * NCH + 3] = NAN;
    n = mix_mute_non_audio(b, FRAMES, NCH);
    all = 1; for (int c = 0; c < NCH; c++) if (c != 3) all &= same(b, ref, c);
    check(n == 1 && silent(b, 3) && all, "a NaN silences its channel only (count 1)");

    // Infinity, and just over the limit.
    memcpy(b, ref, sizeof b);
    b[0 * NCH + 0] = INFINITY; b[1 * NCH + 3] = -INFINITY; b[2 * NCH + 2] = 16.0001f;
    n = mix_mute_non_audio(b, FRAMES, NCH);
    check(n == 3 && silent(b, 0) && silent(b, 3) && silent(b, 2) && same(b, ref, 1), "+-Inf and 16.0001 silence their channels (count 3)");

    // What Serato DJ Pro 2.5.5 wrote (on the SL 4): values around 1e34, mixed with small ones, here on
    // outputs 1-2 (the Left deck).
    memcpy(b, ref, sizeof b);
    for (int f = 0; f < FRAMES; f++) for (int c = 0; c < 2; c++) b[f * NCH + c] = (f % 3) ? 3e34f : 0.25f;
    n = mix_mute_non_audio(b, FRAMES, NCH);
    all = 1; for (int c = 0; c < 2; c++) all &= silent(b, c);
    for (int c = 2; c < NCH; c++) all &= same(b, ref, c);
    check(n == 2 * (FRAMES - FRAMES / 3) && all, "1e34 garbage on outputs 1-2: those channels silent, 3-4 untouched");

    // Playback: full scale, clipping, and NaN to 0, as the box's sample.
    check(out(0.0f) == 0 && out(NAN) == 0 && out(-NAN) == 0, "sample_out: 0 and NaN are 0");
#if SAMPLE_FORMAT == SAMPLE_S32
    check(out(1.0f) == 2147483392 && out(5.0f) == 2147483392 && out(INFINITY) == 2147483392, "sample_out clips 1, 5 and +Inf to full scale (2147483392)");
    check(out(-1.0f) == -2147483392 && out(-INFINITY) == -2147483392, "sample_out clips -1 and -Inf to full scale");
#elif SAMPLE_FORMAT == SAMPLE_S24
    check(out(1.0f) == 8388607 && out(5.0f) == 8388607 && out(INFINITY) == 8388607, "sample_out clips 1, 5 and +Inf to full scale (8388607)");
    check(out(-1.0f) == -8388607 && out(-INFINITY) == -8388607, "sample_out clips -1 and -Inf to full scale");
#else
    check(outf(1.0f) == 1.0f && outf(5.0f) == 1.0f && outf(INFINITY) == 1.0f && outf(0.25f) == 0.25f, "sample_out clips 1, 5 and +Inf to 1.0, and keeps 0.25");
    check(outf(-1.0f) == -1.0f && outf(-INFINITY) == -1.0f, "sample_out clips -1 and -Inf to -1.0");
#endif

    // Capture: known samples to floats, and the samples that break the driver's assumption counted.
    float v;
#if SAMPLE_FORMAT == SAMPLE_S32
    check(in(0x7FFFFF00u, &v) == 0 && v == 8388607.0f / 8388608.0f, "a full-scale sample, pad byte 0: 8388607/8388608, not counted");
    check(in(0x80000000u, &v) == 0 && v == -1.0f, "the most negative sample: -1.0");
    check(in(0x00000001u, &v) == 1 && v == 0.0f, "a pad byte that isn't 0 is counted");
#elif SAMPLE_FORMAT == SAMPLE_S24
    check(in(0x7FFFFFu, &v) == 0 && v == 8388607.0f / 8388608.0f, "a full-scale sample: 8388607/8388608");
    check(in(0x800000u, &v) == 0 && v == -1.0f, "the most negative sample: -1.0, its sign extended");
#else
    check(in(0x3F000000u, &v) == 0 && v == 0.5f, "0.5 is 0.5, not counted");
    check(in(0x7FC00000u, &v) == 1 && v == 0.0f && in(0xFF800000u, &v) == 1 && v == 0.0f, "a NaN and -Inf are silence, and counted");
#endif

    // Both ways: what the box would be sent reads back within a step of 24 bits, and the early reader's conversion
    // gives the same values as the other.
    int near = 1, live_same = 1;
    for (int i = -100; i <= 100; i++) {
        float x = (float)i / 100.0f, back, back_live;
        uint8_t q[SAMPLE_BYTES];
        sample_out(x, q);
        cap_frame_to_float(q, &back, 1);
        cap_frame_to_float_live(q, &back_live, 1);
        near = near && fabsf(back - x) <= 2.0f / 8388608.0f;
        live_same = live_same && back == back_live;
    }
    check(near, "-1 to 1 in steps of 0.01, out and back: within two 24-bit steps");
    check(live_same, "  and the early reader's conversion reads the same");

    if (fails) { printf("test-mix: FAIL (%d)\n", fails); return 1; }
    printf("test-mix: PASS\n");
    return 0;
}
