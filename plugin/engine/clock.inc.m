/* plugin/engine/clock.inc.m: the timeline clock (clk_*), the same in every Rane driver (tools/shared.txt). The driver's
   plugin/<BOX>Device.m includes it after the globals it uses (g_sr, g_tb, and the line: g_clk_*, g_zts_host,
   g_zts_sample). It isn't built on its own: it is part of the driver's one translation unit, so its functions stay
   static and are inlined as the compiler sees fit.
   The driver's engine doc describes the clock, and its bug catalogue has this code's history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

static double nominal_tpf(void) {
    return ((1e9 / g_sr) * (double)g_tb.denom) / (double)g_tb.numer;
}

/* Read the timeline consistently. Bounded, because the HAL's IO thread reads it: if the writer is
   preempted mid-update, after 64 tries use the last copy any reader got rather than spin. (That
   copy is a plain static, not thread-local: thread-local storage in a loaded bundle can allocate
   on first use, which the real-time IO thread must not do. A torn fallback is harmless: it is
   only used in that rare case, and the line it describes moves by a fraction of a frame.) */
static _Atomic uint64_t g_clk_last_h;
static _Atomic double   g_clk_last_s, g_clk_last_tpf;
static void clk_get(uint64_t *host, double *sample, double *tpf) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_clk_seq, memory_order_acquire);
        uint64_t h = g_clk_host; double s = g_clk_sample, t = g_clk_tpf;
        atomic_thread_fence(memory_order_acquire);
        uint32_t s2 = atomic_load_explicit(&g_clk_seq, memory_order_relaxed);
        if (!(s1 & 1) && s1 == s2) {
            *host = h; *sample = s; *tpf = t;
            atomic_store_explicit(&g_clk_last_h, h, memory_order_relaxed);
            atomic_store_explicit(&g_clk_last_s, s, memory_order_relaxed);
            atomic_store_explicit(&g_clk_last_tpf, t, memory_order_relaxed);
            return;
        }
    }
    *host = atomic_load_explicit(&g_clk_last_h, memory_order_relaxed);
    *sample = atomic_load_explicit(&g_clk_last_s, memory_order_relaxed);
    double t = atomic_load_explicit(&g_clk_last_tpf, memory_order_relaxed);
    *tpf = t > 0 ? t : nominal_tpf();
}

/* The latest period boundary at time t on the line (host, sample, tpf), and its host time; *zs, *zh are left as they
   are if it isn't later than the one they hold. */
static void zts_advance(uint64_t t, uint64_t host, double sample, double tpf, double *zs, uint64_t *zh) {
    double p = floor((sample + ((double)t - (double)host) / tpf) / ZTS_PERIOD_FRAMES) * ZTS_PERIOD_FRAMES;
    if (p <= *zs) return;
    *zs = p;
    *zh = (uint64_t)((double)host + (p - sample) * tpf);
}
/* Change the line; restart: a new timeline, whose first boundary is its sample 0. */
static void clk_set(uint64_t host, double sample, double tpf, bool restart) {
    atomic_fetch_add_explicit(&g_clk_seq, 1, memory_order_acq_rel);   /* odd: update in progress */
    atomic_thread_fence(memory_order_release);
    if (restart) { g_zts_sample = 0; g_zts_host = host; }
    else zts_advance(mach_absolute_time(), g_clk_host, g_clk_sample, g_clk_tpf, &g_zts_sample, &g_zts_host);
    g_clk_host = host; g_clk_sample = sample; g_clk_tpf = tpf;
    atomic_fetch_add_explicit(&g_clk_seq, 1, memory_order_release);   /* even: consistent again */
}

/* The latest period boundary and its host time, for GetZeroTimeStamp. Bounded like clk_get: after 64 tries, the last
   answer, which is still a right one. */
static _Atomic double g_zts_last_s;
static _Atomic uint64_t g_zts_last_h;
static void clk_zero(double *sample, uint64_t *host) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_clk_seq, memory_order_acquire);
        uint64_t h = g_clk_host, zh = g_zts_host; double s = g_clk_sample, t = g_clk_tpf, zs = g_zts_sample;
        /* The time is read inside the checked section: a clk_set that takes its own time after this one changes
           g_clk_seq first, so this try is retried, and a boundary never gets the old line's host time and then the
           new one's. */
        uint64_t now = mach_absolute_time();
        atomic_thread_fence(memory_order_acquire);
        if ((s1 & 1) || atomic_load_explicit(&g_clk_seq, memory_order_relaxed) != s1) continue;
        zts_advance(now, h, s, t, &zs, &zh);
        atomic_store_explicit(&g_zts_last_s, zs, memory_order_relaxed);
        atomic_store_explicit(&g_zts_last_h, zh, memory_order_relaxed);
        *sample = zs; *host = zh;
        return;
    }
    *sample = atomic_load_explicit(&g_zts_last_s, memory_order_relaxed);
    *host = atomic_load_explicit(&g_zts_last_h, memory_order_relaxed);
}

/* Start a new timeline: sample 0 is now, at the nominal rate. */
static void clk_reset(void) {
    uint64_t now = mach_absolute_time();
    clk_set(now, 0, nominal_tpf(), true);
    atomic_store_explicit(&g_zts_last_s, 0, memory_order_relaxed);   /* no answer from the timeline before */
    atomic_store_explicit(&g_zts_last_h, now, memory_order_relaxed);
}

/* Timeline position (in samples) at host time t. */
static double clk_sample_at(uint64_t t) {
    uint64_t h; double s, tpf;
    clk_get(&h, &s, &tpf);
    return s + ((double)t - (double)h) / tpf;
}
