// test-mix.c: plugin/SL2Mix.h on the host, no box needed (make mixtest). Prints PASS or FAIL for each
// case, then the summary; exit status 0 = every case passed.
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

    // The conversion: full scale, clipping, and NaN to 0.
    check(mix_to_s32(0.0f) == 0, "mix_to_s32(0) = 0");
    check(mix_to_s32(1.0f) == 2147483392 && mix_to_s32(5.0f) == 2147483392 && mix_to_s32(INFINITY) == 2147483392, "mix_to_s32 clips 1, 5 and +Inf to full scale");
    check(mix_to_s32(-1.0f) == -2147483392 && mix_to_s32(-INFINITY) == -2147483392, "mix_to_s32 clips -1 and -Inf to full scale");
    check(mix_to_s32(NAN) == 0 && mix_to_s32(-NAN) == 0, "mix_to_s32(NaN) = 0");

    if (fails) { printf("test-mix: FAIL (%d)\n", fails); return 1; }
    printf("test-mix: PASS\n");
    return 0;
}
