/* plugin/engine/samples.h: the box's audio samples, both ways, and what the driver does to the clients' mix before it
   goes to the box, the same in the four drivers (tools/shared.txt). It isn't tied to the driver's other code, so a host
   test (tools/test-mix.c, make mixtest) checks it without a box. The driver's plugin/<BOX>Mix.h defines SAMPLE_FORMAT,
   the box's sample format, and includes it; the driver and its mix test include that header, so the format is set in
   one place. The format is chosen when the driver is built: the IO thread makes no call or branch per sample for it.
   - mix_mute_non_audio: a channel's samples in one IO buffer are silenced if any of them isn't audio.
   - sample_out: one float sample to the box's sample, clipped to full scale.
   - cap_frame_to_float, cap_frame_to_float_live: one captured frame to floats.
   The early read's arrival test, which also depends on the format (a pad byte, a fill template), is the driver's. */
#pragma once
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

/* The sample formats. Every one is little-endian (the Mac's byte order). */
#define SAMPLE_S32 1   /* a 32-bit integer, the audio in its top 24 bits; the box sends the low (pad) byte as 0 */
#define SAMPLE_S24 2   /* a packed 24-bit integer, 3 bytes */
#define SAMPLE_F32 3   /* a 32-bit float, full scale +-1.0 */

#ifndef SAMPLE_FORMAT
#error "the driver's <BOX>Mix.h defines SAMPLE_FORMAT before it includes engine/samples.h"
#endif
#if SAMPLE_FORMAT == SAMPLE_S24
#define SAMPLE_BYTES 3
#elif SAMPLE_FORMAT == SAMPLE_S32 || SAMPLE_FORMAT == SAMPLE_F32
#define SAMPLE_BYTES 4
#else
#error "SAMPLE_FORMAT is not one of SAMPLE_S32, SAMPLE_S24 or SAMPLE_F32"
#endif

/* ---- The clients' mix ---- */

/* The largest sample magnitude taken as audio: +24 dBFS. Overs up to it are a client's real audio, clipped to full
   scale by sample_out. Beyond it, or not a number at all, is data that isn't audio: Serato DJ Pro 2.5.5, left running
   across a sample rate change, has written values around 1e34, which clipping turns into a full-scale buzz. */
#define MIX_MAX_AUDIO 16.0f

/* Silence each channel of an interleaved buffer (frames x nch) in which any sample is not finite or beyond
   MIX_MAX_AUDIO, for this buffer. The whole channel, not just the bad samples: data that isn't audio has values of
   every size, and the ones under the limit would still crackle. Returns the number of samples that weren't audio (0 =
   the buffer is untouched). */
static inline uint32_t mix_mute_non_audio(float *buf, uint32_t frames, int nch) {
    uint32_t bad_total = 0;
    for (int c = 0; c < nch; c++) {
        uint32_t bad = 0;
        for (uint32_t f = 0; f < frames; f++)
            if (!(fabsf(buf[(size_t)f * nch + c]) <= MIX_MAX_AUDIO)) bad++;   /* NaN fails <= too */
        if (bad) {
            for (uint32_t f = 0; f < frames; f++) buf[(size_t)f * nch + c] = 0.0f;
            bad_total += bad;
        }
    }
    return bad_total;
}

/* ---- Playback: a float to the box's sample ---- */

/* One sample clipped to [-1, 1], and a NaN, which the clip lets through, as silence: converting a NaN to an integer
   is undefined in C (0 on Apple Silicon, INT32_MIN, full scale, on Intel), and a float format would pass it on. */
static inline float sample_clip(float v) {
    if (v > 1.0f) return 1.0f;
    if (v < -1.0f) return -1.0f;
    if (isnan(v)) return 0.0f;
    return v;
}

/* One sample, clipped, stored at q as the box takes it. */
static inline void sample_out(float v, uint8_t *q) {
    v = sample_clip(v);
#if SAMPLE_FORMAT == SAMPLE_S32
    /* Truncated: the largest step under 2^31 that a float holds exactly. */
    int32_t raw = (int32_t)(v * 2147483392.0f);
    memcpy(q, &raw, 4);
#elif SAMPLE_FORMAT == SAMPLE_S24
    /* Rounded to 24 bits, low byte first. */
    int32_t raw = (int32_t)lrintf(v * 8388607.0f);
    q[0] = (uint8_t)raw;
    q[1] = (uint8_t)(raw >> 8);
    q[2] = (uint8_t)(raw >> 16);
#else
    /* The float itself. */
    memcpy(q, &v, 4);
#endif
}

/* ---- Capture: the box's sample to a float ---- */

/* A captured sample as a 32-bit word: as it is for 4-byte formats; the packed 24 bits in the top three bytes. */
static inline uint32_t sample_word(const uint8_t *q) {
#if SAMPLE_FORMAT == SAMPLE_S24
    return (uint32_t)q[0] << 8 | (uint32_t)q[1] << 16 | (uint32_t)q[2] << 24;
#else
    uint32_t u;
    memcpy(&u, q, 4);
    return u;
#endif
}
/* The same, from a buffer the controller may still be writing (the early reader): each byte read once. */
static inline uint32_t sample_word_live(const volatile uint8_t *q) {
#if SAMPLE_FORMAT == SAMPLE_S24
    return (uint32_t)q[0] << 8 | (uint32_t)q[1] << 16 | (uint32_t)q[2] << 24;
#else
    return (uint32_t)q[0] | (uint32_t)q[1] << 8 | (uint32_t)q[2] << 16 | (uint32_t)q[3] << 24;
#endif
}

/* Whether a word breaks what the driver assumes of the box's samples: for SAMPLE_S32, a pad byte that isn't 0 (the
   early read relies on it); for SAMPLE_F32, a float that isn't finite, whose exponent bits are all ones (one would
   poison a client's mix); for SAMPLE_S24, nothing. */
static inline bool sample_odd(uint32_t u) {
#if SAMPLE_FORMAT == SAMPLE_S32
    return (u & 0xFF) != 0;
#elif SAMPLE_FORMAT == SAMPLE_F32
    return (u & 0x7F800000u) == 0x7F800000u;
#else
    (void)u;
    return false;
#endif
}

/* A word as a float sample: an integer's top 24 bits, scaled to [-1, 1); a float as it is, one that isn't finite as
   silence. */
static inline float sample_value(uint32_t u) {
#if SAMPLE_FORMAT == SAMPLE_F32
    float v;
    if (sample_odd(u)) return 0.0f;
    memcpy(&v, &u, sizeof v);
    return v;
#else
    return (float)((int32_t)u >> 8) * (1.0f / 8388608.0f);
#endif
}

/* One captured frame of nch channels to floats. Returns how many of its samples broke the driver's assumption
   (sample_odd), for the driver's count. */
static inline int cap_frame_to_float(const uint8_t *q, float *fr, int nch) {
    int odd = 0;
    for (int c = 0; c < nch; c++) {
        uint32_t u = sample_word(q + c * SAMPLE_BYTES);
        odd += sample_odd(u);
        fr[c] = sample_value(u);
    }
    return odd;
}
/* The same, from a buffer the controller may still be writing (the early reader), not counted. */
static inline void cap_frame_to_float_live(const volatile uint8_t *q, float *fr, int nch) {
    for (int c = 0; c < nch; c++) fr[c] = sample_value(sample_word_live(q + c * SAMPLE_BYTES));
}
