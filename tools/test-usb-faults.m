// test-usb-faults.m — the SL 2's driver against the shared fault test (tools/test-faults.inc.m, which says what it
// covers), and the SL 2's own cases (make faulttest). Needs no box, and opens none.
#define DRIVER_SOURCE  "SL2Device.m"
#define DRIVER(fn)     SL2_##fn
#define PROP_APP_DECKS kSL2PropAppDecks
#define PROP_IN_SAFETY kSL2PropInSafety
static void box_cases(void);
static void mark_cases(void);
static void finished_cases(void);
#include "test-faults.inc.m"

static void box_cases(void) {
    // The box table's row (engine/models.inc.m): its name, and which versions are Rane's bootstrap rather than firmware.
    check(!strcmp(svc_name((io_service_t)1), "Rane SL 2") && version_is_loader(1, 2, 0x4D252003) &&
          !version_is_loader(2, 0, 0x4D4376D8) && !version_is_loader(1, 10, 0x4D4376D8),
          "the SL 2's row: its name; 1.02 with its build stamp is Rane's bootstrap, 1.10 and 2.00 its firmware", "");
    check(!version_is_loader(1, 2, 0x4D4376D8) && !version_is_loader(1, 2, 0),
          "  a firmware that answers 1.02 with another build stamp, or none, isn't taken for the bootstrap", "");
    mark_cases();
    finished_cases();
    start_cases(44100);
    start_cases(48000);
}

/* A packet slot as the early reader finds it: filled with CAP_MARK, then the first `frames` frames written by the box,
   each sample's three audio bytes random and its pad byte (the low byte) 0. */
static void slot_with(uint8_t *slot, int frames) {
    memset(slot, CAP_MARK, PKT_MAX);
    for (int i = 0; i < frames * NCH; i++) {
        uint32_t word = arc4random() << 8;                 // the pad byte 0, under any audio
        memcpy(slot + 4 * i, &word, 4);                    // little-endian, as the box's samples arrive
    }
}

/* Packet k of a transfer's buffer with `frames` frames in it, or, with -1, never written but given as full (start_cases): the
   bytes the kernel says came. */
static int box_slot(uint8_t *slots, int k, int frames) {
    slot_with(slots + k * PKT_MAX, frames < 0 ? 0 : frames);
    return frames < 0 ? PKT_MAX : frames * FRAME_BYTES;
}

/* The early reader's count of arrived frames (cap_marked_frames): exactly the frames written, whatever the audio; a
   frame stops the count until its last sample has come, and one whose first sample hasn't come does too. */
static void mark_cases(void) {
    uint8_t slot[PKT_MAX];
    char where[64];
    int wrong = 0, cases = 0;
    for (int round = 0; round < 200; round++)
        for (int f = 0; f <= PKT_MAX / FRAME_BYTES; f++) {
            slot_with(slot, f);
            cases++; wrong += cap_marked_frames(slot) != f;
        }
    snprintf(where, sizeof where, "%d of %d counts wrong", wrong, cases);
    check(wrong == 0, "the early reader counts exactly the frames written, from none to a full packet, whatever the audio",
          wrong ? where : "");
    // A frame still arriving: its first sample written, its last one not yet.
    slot_with(slot, 3);
    for (int i = 0; i < NCH - 1; i++) { uint32_t w = arc4random() << 8; memcpy(slot + 3 * FRAME_BYTES + 4 * i, &w, 4); }
    snprintf(where, sizeof where, "counted %d", cap_marked_frames(slot));
    check(cap_marked_frames(slot) == 3, "  a frame whose last sample hasn't come isn't counted", where);
    // Its first sample's pad byte still the mark: the frame isn't counted, whatever came after it.
    slot_with(slot, 5);
    slot[2 * FRAME_BYTES] = CAP_MARK;
    snprintf(where, sizeof where, "counted %d", cap_marked_frames(slot));
    check(cap_marked_frames(slot) == 2, "  nor is one whose first sample hasn't, nor any after it", where);
}

/* On a USB 2 controller the early reader reads the packets the kernel has finished, each with the frames the kernel counts,
   though the bytes past them read as another frame; and nothing of a packet it hasn't finished. */
static void finished_cases(void) {
    enum { FRAMES = 5, DONE = 6 };   // a packet's frames; packets the kernel has finished, of CAP_PKTS
    static uint8_t bytes[CAP_PKTS * PKT_MAX];
    uint8_t *had_bytes = g_cap_bytes[0];
    IOUSBHostIsochronousTransaction *tx = g_cap_xf[0].tx, had_tx[CAP_PKTS];
    memcpy(had_tx, tx, sizeof had_tx);
    bool had_running = atomic_load(&g_io_running), had_ehci = atomic_load(&g_late_input);
    uint64_t had_early = atomic_load(&g_cap_early_head), had_tag = atomic_load(&g_cap_tag[0]);
    const uint64_t fc = 5000, pos = 20000;
    int had_idx = atomic_load(&g_cap_idx_of[fc & (CAP_MAP_N - 1)]);
    for (int k = 0; k < CAP_PKTS; k++) {
        slot_with(bytes + k * PKT_MAX, FRAMES);
        memset(bytes + k * PKT_MAX + FRAMES * FRAME_BYTES, 0, FRAME_BYTES);   // past the audio: reads as a frame
        tx[k] = (IOUSBHostIsochronousTransaction){ .requestCount = PKT_MAX, .offset = (uint32_t)(k * PKT_MAX),
                                                   .completeCount = k < DONE ? FRAMES * FRAME_BYTES : 0 };
    }
    g_cap_bytes[0] = bytes;
    atomic_store(&g_cap_idx_of[fc & (CAP_MAP_N - 1)], 0);
    atomic_store(&g_cap_tag[0], fc);
    atomic_store(&g_io_running, true);
    atomic_store(&g_late_input, true);
    dp_ref_publish(8 * (fc + 10), mach_absolute_time());   // the whole frame is over on the bus
    cap_prog_publish(fc, pos);
    g_er_gen = 0;
    memset(&g_in_ring[(pos & RING_MASK) * NCH], 0, CAP_PKTS * FRAMES * NCH * sizeof(float));
    cap_read_early();
    long long read = (long long)(atomic_load(&g_cap_early_head) - pos);
    int wrong = 0;
    for (int f = 0; f < DONE * FRAMES; f++) {
        float want[NCH];
        cap_frame_to_float(bytes + f / FRAMES * PKT_MAX + f % FRAMES * FRAME_BYTES, want, NCH);
        wrong += memcmp(want, &g_in_ring[((pos + (uint64_t)f) & RING_MASK) * NCH], sizeof want) != 0;
    }
    char where[96];
    snprintf(where, sizeof where, "%lld frames read, %d not the packets'", read, wrong);
    check(read == DONE * FRAMES && !wrong, "on a USB 2 controller, the packets the kernel has finished are read before their completion, by its count", where);
    // One that failed, though it has a count: it and those after it are left to the completion, which fills and counts it.
    tx[2].status = kIOReturnUnderrun;
    g_er_gen = 0;
    cap_read_early();
    read = (long long)(atomic_load(&g_cap_early_head) - pos);
    snprintf(where, sizeof where, "%lld frames read", read);
    check(read == 2 * FRAMES, "  nothing from a packet that failed on, which is the completion's to fill and count", where);
    // One of an odd length: not whole frames, so not live audio, which the completion fills with silence. On a USB 3
    // controller too, where the marks give the length: there the bytes past a packet still have their mark.
    tx[2].status = kIOReturnSuccess; tx[2].completeCount = FRAMES * FRAME_BYTES + 5;
    for (int usb3 = 0; usb3 < 2; usb3++) {
        if (usb3) for (int k = 0; k < CAP_PKTS; k++) memset(bytes + k * PKT_MAX + FRAMES * FRAME_BYTES, CAP_MARK, FRAME_BYTES);
        atomic_store(&g_late_input, !usb3);
        g_er_gen = 0;
        cap_read_early();
        read = (long long)(atomic_load(&g_cap_early_head) - pos);
        snprintf(where, sizeof where, "%lld frames read", read);
        check(read == 2 * FRAMES, usb3 ? "  nor on a USB 3 controller" : "  nothing from a packet of an odd length on", where);
    }
    atomic_store(&g_late_input, true);
    // The early read found wrong there: nothing is read early.
    atomic_store(&g_er_off, true);
    atomic_store(&g_cap_early_head, pos);
    g_er_gen = 0;
    cap_read_early();
    check(atomic_load(&g_cap_early_head) == pos, "  nothing once it has been judged wrong on this connection", "");
    atomic_store(&g_er_off, false);
    // A Mac whose kernel fills no count in before the completion.
    for (int k = 0; k < CAP_PKTS; k++) { tx[k].status = kIOReturnSuccess; tx[k].completeCount = 0; }
    g_er_gen = 0;
    cap_read_early();
    read = (long long)(atomic_load(&g_cap_early_head) - pos);
    snprintf(where, sizeof where, "%lld frames read", read);
    check(read == 0, "  nothing where the kernel has given no count yet", where);
    // One whose audio isn't all there, whatever the kernel says: each sample counts.
    int early = 0;
    for (int i = 0; i < FRAMES * NCH; i++) {
        uint8_t was = bytes[4 * i];
        bytes[4 * i] = CAP_MARK;
        early += cap_frames_ready(bytes, FRAMES * FRAME_BYTES, true) != 0;
        bytes[4 * i] = was;
    }
    check(!early && cap_frames_ready(bytes, FRAMES * FRAME_BYTES, true) == FRAMES, "  nor one the kernel counts while any of its samples hasn't come", "");
    g_cap_bytes[0] = had_bytes;
    memcpy(tx, had_tx, sizeof had_tx);
    atomic_store(&g_cap_idx_of[fc & (CAP_MAP_N - 1)], had_idx);
    atomic_store(&g_cap_tag[0], had_tag);
    atomic_store(&g_io_running, had_running);
    atomic_store(&g_late_input, had_ehci);
    atomic_store(&g_cap_early_head, had_early);
    cap_prog_publish(0, 0);
    g_er_gen = 0;
}
