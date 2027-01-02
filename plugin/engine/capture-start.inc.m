/* plugin/engine/capture-start.inc.m: which capture transfer a stream starts from (cap_start_discard, cap_first_live), the
   same in every Rane driver (tools/shared.txt). The driver's plugin/<BOX>Device.m includes it before its capture handler
   (cap_complete), after cap_bytes_live and its own cap_packet_written. It isn't built on its own: it is part of the
   driver's one translation unit, so its functions stay static and are inlined as the compiler sees fit. The driver's
   engine doc describes this code, and its bug catalogue has its history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

/* A stream's first capture transfer is never live audio: it starts with the box's stale packets. The stream starts from the
   first transfer after it that is whole. On a USB 2 (EHCI) controller macOS can finish the second about 0.05 ms into its
   1 ms: its first packet failed, and the seven still to come given as good and full, most of them never written
   [measured]. Counted, those put the clock up to about 1000 ppm fast, and too much is sent.
   Whether a packet was written is the driver's own check, cap_packet_written. It relies on two things:
   - The buffer is filled with the driver's mark before each request, and the kernel's count says where the packet ends: the
     check says only that each sample up to there was written, not that it belongs to this packet.
   - The wait has a limit, CAP_START_MAX, as a sample can look unwritten when it isn't: by chance, where the mark is a
     value that audio can have, or if the box sends a NaN, where the samples are floats. After it the stream starts with
     what there is, and so does one on a connection that damages every transfer. */
#define CAP_START_MAX  16      /* capture transfers (1 ms each) discarded at a stream's start, at most */
static int g_cap_start_n;      /* those discarded so far in this stream (g_q) */

/* Whether every packet of this transfer (its bytes, and the kernel's list) came, is live audio and was written. A live
   packet's count is never over the packet's size (cap_bytes_live). */
static bool cap_transfer_whole(const uint8_t *b, const IOUSBHostIsochronousTransaction *done) {
    for (int k = 0; k < CAP_PKTS; k++) {
        uint32_t cc = done[k].completeCount;
        if (done[k].status != kIOReturnSuccess || !cap_bytes_live(cc) || !cap_packet_written(b, k, cc)) return false;
#if ENGINE_DEBUG
        if (dbg_take_err_pkt()) return false;   /* test hook 0xF4: as if damaged */
#endif
    }
    return true;
}

/* Before the stream's first live packet: whether to discard this transfer (g_q). */
static bool cap_start_discard(const uint8_t *b, const IOUSBHostIsochronousTransaction *done) {
    if (g_cap_start_n >= CAP_START_MAX || (g_cap_start_n > 0 && cap_transfer_whole(b, done))) return false;
    g_cap_start_n++;
#if ENGINE_DEBUG
    if (g_cap_start_n > 1) {   /* after the first, which always is: each packet's length, and whether it was written */
        char line[CAP_PKTS * 32] = "";   /* a packet's entry is 25 characters at most */
        size_t at = 0;
        for (int k = 0; k < CAP_PKTS; k++) {
            uint32_t cc = done[k].completeCount;
            at += (size_t)snprintf(line + at, sizeof line - at, " %u%s", cc, cap_bytes_live(cc) && !cap_packet_written(b, k, cc) ? " (not written)" : "");
        }
        DBG_LOG("DBG stream start: transfer %d discarded, not whole; its packets' bytes:%{public}s", g_cap_start_n, line);
    }
#endif
    return true;
}

/* The transfer's first live packet, where the stream's timeline starts; CAP_PKTS if it has none. */
static int cap_first_live(const IOUSBHostIsochronousTransaction *done) {
    int k = 0;
    while (k < CAP_PKTS && !(done[k].status == kIOReturnSuccess && cap_bytes_live(done[k].completeCount))) k++;
    return k;
}
