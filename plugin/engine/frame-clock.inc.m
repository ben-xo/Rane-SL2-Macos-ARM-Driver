/* plugin/engine/frame-clock.inc.m: the USB frame clock (dp_ref_*, usb_frame_time), the same in every Rane driver
   (tools/shared.txt). The driver's plugin/<BOX>Device.m includes it after the globals it uses (g_dev, g_q, g_tb). It
   isn't built on its own: it is part of the driver's one translation unit, so its functions stay static and are
   inlined as the compiler sees fit. The driver's engine doc describes the deep-scheduled playback this clock serves,
   and its bug catalogue has this code's history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

/* The USB frame clock: microframe g_dp_ref_uframe is associated with host time g_dp_ref_time.
   Written by dp_ref_refresh (g_q, or usb_open_all before streaming), read on any thread through
   dp_ref_get (seqlock).

   Where that pair comes from depends on the macOS:
   - macOS 26 and later: currentMicroframeWithTime:, which gives both.
   - macOS 12 to 15 don't have that call. frameNumberWithTime: gives the 1 ms frame's number, and the time of the
     call, not of the frame's start: anywhere in the frame, so up to 1 ms out. So the driver asks until the number
     changes (fn_edge): the new frame started between the last two calls. That is as exact as a call is short, and
     everything that uses the clock works the same on both. */
static _Atomic uint32_t g_dp_ref_seq;
static uint64_t g_dp_ref_uframe, g_dp_ref_time, g_dp_last_refresh;

static double ticks_per_ms(void) {
    return 1e6 * (double)g_tb.denom / (double)g_tb.numer;
}

#if ENGINE_DEBUG
/* How long the transfers still queued when a stream's buffers were released take to complete: the host time
   of that release while any were (0 = none waiting). Set by usb_release_audio, cleared by the completion that
   brings dbg_xf_queued to 0 (it logs the time) or by the next stream's start (it logs what is left). */
static _Atomic uint64_t dbg_drain_t0;
/* A transfer completed (its handler, on g_q): one fewer queued, and the time since the release if it was the
   last one. */
static void dbg_xf_done(void) {
    if (atomic_fetch_sub(&dbg_xf_queued, 1) != 1) return;
    uint64_t t0 = atomic_exchange(&dbg_drain_t0, 0);
    if (t0) LOG("DBG stop: the last queued transfer completed %.1f ms after the release",
                (double)(mach_absolute_time() - t0) / ticks_per_ms());
}
#endif

/* Publish a pair under the seqlock (odd while it is being written). */
static void dp_ref_publish(uint64_t uf, uint64_t t) {
    uint32_t s = atomic_load_explicit(&g_dp_ref_seq, memory_order_relaxed);
    atomic_store_explicit(&g_dp_ref_seq, s + 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    g_dp_ref_uframe = uf; g_dp_ref_time = t;
    atomic_store_explicit(&g_dp_ref_seq, s + 2, memory_order_release);
    g_dp_last_refresh = mach_absolute_time();
}

/* Whether this macOS has currentMicroframeWithTime:. Asked of the open device, once a connection (usb_open_hid). */
static bool g_has_microframes;

#if ENGINE_DEBUG
/* A frame start used as the reference: how tight it is, and, where the newer call exists (the older one forced by 0xF6),
   how far it is from what that says. */
static void dbg_fn_note(uint64_t uf, uint64_t t, uint64_t w) {
    double tpm = ticks_per_ms();
    dbg_fn_edges++;
    if ((double)w / tpm > dbg_fn_width_max) dbg_fn_width_max = (double)w / tpm;
    if (![g_dev respondsToSelector:@selector(currentMicroframeWithTime:error:)]) return;
    IOUSBHostTime nt = 0;
    uint64_t nuf = [g_dev currentMicroframeWithTime:&nt error:nil];
    if (!nuf || !nt) return;
    double d = fabs(((double)nt - (double)t) / tpm - ((double)nuf - (double)uf) / 8.0);
    if (d > dbg_fn_diff_max) dbg_fn_diff_max = d;
}
#endif

/* Frame starts found from the older call (macOS 12 to 15). Between two, the Mac's clock and the USB controller's drift
   apart by about 0.1 us a ms at most (100 ppm), so one every FN_EVERY_MS is plenty. */
#define FN_EVERY_MS   50.0
#define FN_OVERDUE_MS 500.0     /* none found for this long: wait for the next, up to 1 ms */
#define FN_AHEAD_MS   0.15      /* look for one only this shortly before it is due: the queue is held meanwhile. Most
                                   completions run 0.05-0.1 ms before a frame starts [measured on macOS 27] */
#define FN_WIDTH_MS   0.12      /* two calls further apart than this were interrupted: not used */
#define FN_RETRY_MS   2.0       /* an overdue one not found, or interrupted: not looked for again before this */
#define FN_FIRST      3         /* a stream's first reference: the tightest of this many found uninterrupted ... */
#define FN_FIRST_MS   500.0     /* ... or, where the driver is held up, of those found in this long */
#define FN_STILL_MS   50.0      /* a number that stays the same for this long: there is no USB clock */
static uint64_t g_fn_edge_at;   /* when the last one was found, 0 = none on this stream (g_q, or usb_open_all) */
static uint64_t g_fn_tried_at;  /* when an overdue one was last looked for and not used (g_q) */

/* Ask for the frame number until it changes, for at most limit_ms: true with the new frame's first microframe, the
   time it started (halfway between the two calls it changed between) and how far apart those were. */
static bool fn_edge(double limit_ms, uint64_t *uf, uint64_t *start, uint64_t *width) {
    IOUSBHostTime t0 = 0, t1 = 0;
    uint64_t n0 = [g_dev frameNumberWithTime:&t0], end = t0 + (uint64_t)(limit_ms * ticks_per_ms());
    if (!n0 || !t0) return false;
    for (;;) {
        uint64_t n1 = [g_dev frameNumberWithTime:&t1];
        if (!n1 || t1 < t0) return false;
        if (n1 == n0 + 1) {
            *uf = 8 * n1; *width = t1 - t0; *start = t0 + *width / 2;
            return true;
        }
        if (t1 > end) return false;
        n0 = n1; t0 = t1;   /* the same frame, or more than one later (interrupted): go on from here */
    }
}

static double dp_frame_at(uint64_t t);

/* The frame clock from the older call. A stream's first reference is the tightest of FN_FIRST frame starts, within about
   4 ms. Without one the stream can't start, so where the thread is held up as it looks (a busy Mac: the number has changed, by
   one or by many, since the look before), the driver looks on, for FN_FIRST_MS at most, and then takes the tightest it has. A
   number that stays the same for FN_STILL_MS is no clock. This runs as the stream is opened, before any of its transfers, with
   g_mutex held and not on g_q. After that, one every FN_EVERY_MS, when a frame is about to start anyway. One that isn't found,
   or that was interrupted, leaves the reference as it is. */
static void dp_ref_from_frames(void) {
    uint64_t now = mach_absolute_time(), uf = 0, t = 0, w = 0;
    double tpm = ticks_per_ms();
    if (!g_fn_edge_at) {
        uint64_t best = UINT64_MAX, buf = 0, bt = 0, n0 = 0, same_since = now;
        bool still = false;
        /* (FN_FIRST looks even if the time is up: the thread may have been held up through all of it.) */
        for (int looks = 0, good = 0; good < FN_FIRST; looks++) {
            /* Has the number changed since the last look? The time is read before the number here, and after it when the number
               is kept: a hold-up between the two then never makes a number that changes look still. */
            uint64_t at = mach_absolute_time(), n = [g_dev frameNumberWithTime:NULL];
            if (!looks || n != n0) { n0 = n; same_since = mach_absolute_time(); }
            else if ((double)(at - same_since) >= FN_STILL_MS * tpm) { still = true; break; }
            if (looks >= FN_FIRST && (double)(at - now) >= FN_FIRST_MS * tpm) break;
            if (!fn_edge(1.3, &uf, &t, &w)) continue;
            if (w < best) { best = w; buf = uf; bt = t; }
            if ((double)w <= FN_WIDTH_MS * tpm) good++;
        }
        if (best == UINT64_MAX) {
            if (still) LOG("Not streaming: macOS gives no USB frame number that changes, so there is no USB clock to play by");
            else LOG("Not streaming: the driver was held up each time it looked for a change of macOS's USB frame number, so it has "
                     "no USB clock to play by");
            return;
        }
        DBG_LOG("DBG frame clock from frame numbers: first frame start found within %.3f ms", (double)best / tpm);
        DBG_DO(dbg_fn_note(buf, bt, best));
        dp_ref_publish(buf, bt);
        g_fn_edge_at = bt;
        return;
    }
    double since = (double)(now - g_fn_edge_at) / tpm;
    if (since < FN_EVERY_MS) return;
    double f = dp_frame_at(now), ahead = 1.0 - (f - floor(f));   /* ms to the next frame's start */
    bool overdue = since > FN_OVERDUE_MS;
    if (ahead > FN_AHEAD_MS && !overdue) return;
    /* An overdue look waits up to a frame on g_q, which also runs the audio completions: after one that failed, not again
       at every completion, but after FN_RETRY_MS. */
    if (overdue && (double)(now - g_fn_tried_at) < FN_RETRY_MS * tpm) return;
    if (!fn_edge(overdue ? 1.3 : ahead + 0.1, &uf, &t, &w)) { DBG_DO(dbg_fn_missed++); if (overdue) g_fn_tried_at = now; return; }
    if ((double)w > FN_WIDTH_MS * tpm) { DBG_DO(dbg_fn_wide++); if (overdue) g_fn_tried_at = now; return; }
    DBG_DO(dbg_fn_note(uf, t, w));
    dp_ref_publish(uf, t);
    g_fn_edge_at = t;
}

static void dp_ref_refresh(void) {
    if (!g_has_microframes) { dp_ref_from_frames(); return; }
    /* Ask the controller for the current microframe and its host time. */
    IOUSBHostTime t = 0;
    NSError *e = nil;
    uint64_t uf = [g_dev currentMicroframeWithTime:&t error:&e];
    if (!uf || !t) return;
    dp_ref_publish(uf, t);
}

/* The microframe reference, consistently. Bounded so the IO thread never spins on a preempted
   writer: after 64 tries it uses the last copy any reader got (a plain static: see clk_get). */
static _Atomic uint64_t g_dp_ref_last_uf, g_dp_ref_last_ut;
static void dp_ref_get(uint64_t *uf, uint64_t *ut) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_dp_ref_seq, memory_order_acquire);
        uint64_t a = g_dp_ref_uframe, b = g_dp_ref_time;
        atomic_thread_fence(memory_order_acquire);
        uint32_t s2 = atomic_load_explicit(&g_dp_ref_seq, memory_order_relaxed);
        if (!(s1 & 1) && s1 == s2) {
            *uf = a; *ut = b;
            atomic_store_explicit(&g_dp_ref_last_uf, a, memory_order_relaxed);
            atomic_store_explicit(&g_dp_ref_last_ut, b, memory_order_relaxed);
            return;
        }
    }
    *uf = atomic_load_explicit(&g_dp_ref_last_uf, memory_order_relaxed);
    *ut = atomic_load_explicit(&g_dp_ref_last_ut, memory_order_relaxed);
}

/* USB frame (1 ms, fractional) at host time t. Safe on any thread. */
static double dp_frame_at(uint64_t t) {
    uint64_t uf, ut;
    dp_ref_get(&uf, &ut);
    return ((double)uf + ((double)t - (double)ut) / (ticks_per_ms() / 8.0)) / 8.0;
}

/* Host time at which (fractional) USB frame usb_frame starts on the bus; the inverse of
   dp_frame_at. A packet k of a frame starts k / 8 frames in (a microframe is 1/8 ms). */
static uint64_t usb_frame_time(double usb_frame) {
    uint64_t uf, ut;
    dp_ref_get(&uf, &ut);
    return (uint64_t)((double)ut + (8.0 * usb_frame - (double)uf) * (ticks_per_ms() / 8.0));
}
