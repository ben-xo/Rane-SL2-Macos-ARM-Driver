/* plugin/engine/playback-start.inc.m: starting the deep-scheduled playback and steering it by the capture (dp_start,
   dp_track_capture, dp_entry_get), the same in every Rane driver (tools/shared.txt). The driver's
   plugin/<BOX>Device.m includes it after the globals it uses (g_dev, g_dp_F0, g_dp_active, g_dp_err,
   g_dp_far_logged, g_dp_in_cum, g_dp_sched, g_dp_slots, g_dp_started). It isn't built on its own: it is part of the
   driver's one translation unit, so its functions stay static and are inlined as the compiler sees fit. The driver's
   engine doc describes this code, and its bug catalogue has its history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

/* Start playback (from the capture handler, once capture has run a few ms): fill the schedule. */
static void dp_start(uint32_t gen) {
    if (!stream_live(gen)) return;
    /* A fresh USB frame clock reference. */
    dp_ref_refresh();
#if ENGINE_DEBUG   /* check frameNumberWithTime: and the microframe reference agree */
    IOUSBHostTime t = 0;
    uint64_t fn = [g_dev frameNumberWithTime:&t];
    DBG_LOG("DBG frameNumber %llu vs microframe estimate %.2f", fn, dp_frame_at(t));
#endif
    /* Anchor the schedule a few frames ahead of the bus, let WriteMix in, and queue every slot. */
    dp_anchor((uint64_t)dp_frame_at(mach_absolute_time()) + DP_START_LEAD);
    atomic_store_explicit(&g_dp_active, true, memory_order_release);
    g_dp_far_logged = false;
    for (int i = 0; i < g_dp_slots; i++) dp_submit(i, gen);
    g_dp_started = true;
    LOG("Deep-schedule playback started at frame %llu, %d x 1 ms queued, output latency %.1f + safety %.1f ms",
        atomic_load(&g_dp_F0), g_dp_slots, DP_OUT_LATENCY_MS, DP_OUT_SAFETY_MS);
}

/* A capture completion for USB frame fc placed `frames` frames, and before them `filled` frames of silence for the
   `missed` USB frames just before fc that carried no capture request. The box clocked all of them. Steer the predicted
   OUT sizes so that the frames sent through each USB frame track the frames the box captured through it. */
static void dp_track_capture(uint64_t fc, int frames, uint64_t missed, uint64_t filled) {
    /* Count what the box captured since the schedule's anchor: of the filled frames, only those from F0 on. A stall
       long enough to leave a gap also restarts the schedule (dp_submit), in the middle of that gap. */
    uint64_t F0 = atomic_load(&g_dp_F0);
    if (!g_dp_started || fc < F0) return;
    if (missed > fc - F0) filled = filled * (fc - F0) / missed;
    g_dp_in_cum += (uint64_t)frames + filled;
    /* Compare it with what was sent through the same frame; dp_packet_frames steers by the gap. */
    DPEntry *e = &g_dp_sched[fc & (DP_SCHED_N - 1)];
    if (atomic_load_explicit(&e->frame, memory_order_acquire) != fc) return;   /* not sent */
    g_dp_err = (double)e->sent_cum - (double)g_dp_in_cum;
#if ENGINE_DEBUG   /* the deep schedule's health, every ~2 s */
    if (fabs(g_dp_err) > dbg_dp_err_max) dbg_dp_err_max = fabs(g_dp_err);
    if (++dbg_dp_n % 2000 == 0)
        DBG_LOG("DBG dp: sent-captured %.1f frames (max %.1f) | written %u, late %u, unscheduled %u | "
            "enqueue refused %u, retried later %u, resyncs %u | WriteMix thread switches %u, concurrent %u, "
            "rewritten samples %u | capture packet errors %u",
            g_dp_err, dbg_dp_err_max, atomic_load(&dbg_dp_written), atomic_load(&dbg_dp_late),
            atomic_load(&dbg_dp_unscheduled), dbg_dp_enq_fail, dbg_dp_retry_later, dbg_dp_resync,
            atomic_load(&dbg_wm_thread_switches), atomic_load(&dbg_wm_concurrent), atomic_load(&dbg_wm_rewritten),
            dbg_cap_pkt_err);
    if (dbg_dp_n % 2000 == 0) dbg_er_log("so far");
#endif
}

/* Read schedule entry for frame f consistently (seqlock reader). False if f is not published. */
static bool dp_entry_get(uint64_t f, uint64_t *first, uint16_t off[PLAY_PKTS + 1], uint8_t **buf) {
    DPEntry *c = &g_dp_sched[f & (DP_SCHED_N - 1)];
    if (atomic_load_explicit(&c->frame, memory_order_acquire) != f) return false;
    *first = c->first;
    memcpy(off, c->off, sizeof c->off);
    *buf = c->buf;
    atomic_thread_fence(memory_order_acquire);
    return atomic_load_explicit(&c->frame, memory_order_relaxed) == f;
}
