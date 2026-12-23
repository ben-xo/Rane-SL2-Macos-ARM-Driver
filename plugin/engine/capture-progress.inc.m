/* plugin/engine/capture-progress.inc.m: the capture completions' progress, published for the early reader
   (cap_prog_publish, cap_prog_get, pfc_get), the same in every Rane driver (tools/shared.txt). The driver's
   plugin/<BOX>Device.m includes it after the globals it uses (g_cap_prog_fc, g_cap_prog_pos, g_cap_prog_seq). It
   isn't built on its own: it is part of the driver's one translation unit, so its functions stay static and are
   inlined as the compiler sees fit. The driver's engine doc describes this code, and its bug catalogue has its
   history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

/* The completions' progress (g_q). */
static void cap_prog_publish(uint64_t fc, uint64_t pos) {
    uint32_t s = atomic_load_explicit(&g_cap_prog_seq, memory_order_relaxed);
    atomic_store_explicit(&g_cap_prog_seq, s + 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    g_cap_prog_fc = fc; g_cap_prog_pos = pos;
    atomic_store_explicit(&g_cap_prog_seq, s + 2, memory_order_release);
}
/* ... read consistently (any thread). Bounded, as dp_ref_get: after 64 tries (a writer preempted
   mid-publish) it uses the last copy any reader got, which is only a little behind. The early
   reader carries on from there; the next completion's progress puts it right. */
static _Atomic uint64_t g_cap_prog_last_fc, g_cap_prog_last_pos;
static void cap_prog_get(uint64_t *fc, uint64_t *pos) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_cap_prog_seq, memory_order_acquire);
        uint64_t a = g_cap_prog_fc, b = g_cap_prog_pos;
        atomic_thread_fence(memory_order_acquire);
        uint32_t s2 = atomic_load_explicit(&g_cap_prog_seq, memory_order_relaxed);
        if (!(s1 & 1) && s1 == s2) {
            *fc = a; *pos = b;
            atomic_store_explicit(&g_cap_prog_last_fc, a, memory_order_relaxed);
            atomic_store_explicit(&g_cap_prog_last_pos, b, memory_order_relaxed);
            return;
        }
    }
    *fc = atomic_load_explicit(&g_cap_prog_last_fc, memory_order_relaxed);
    *pos = atomic_load_explicit(&g_cap_prog_last_pos, memory_order_relaxed);
}

/* The completions' progress for the early reader; false before the stream's first completion. */
static bool pfc_get(uint64_t *fc, uint64_t *pos) {
    cap_prog_get(fc, pos);
    return *fc != 0;
}
