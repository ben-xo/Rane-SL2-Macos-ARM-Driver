// test-usb-faults.m — the SL 2's driver against the shared fault test (tools/test-faults.inc.m, which says what it
// covers), and the SL 2's own cases (make faulttest). Needs no box, and opens none.
#define DRIVER_SOURCE  "SL2Device.m"
#define DRIVER(fn)     SL2_##fn
#define PROP_APP_DECKS kSL2PropAppDecks
#define PROP_IN_SAFETY kSL2PropInSafety
static void box_cases(void);
static void mark_cases(void);
#include "test-faults.inc.m"

static void box_cases(void) {
    // The box table's row (engine/models.inc.m): its name, and which versions are Rane's bootstrap rather than firmware.
    check(!strcmp(svc_name((io_service_t)1), "Rane SL 2") && version_is_loader(1, 2, 0x4D252003) &&
          !version_is_loader(2, 0, 0x4D4376D8) && !version_is_loader(1, 10, 0x4D4376D8),
          "the SL 2's row: its name; 1.02 with its build stamp is Rane's bootstrap, 1.10 and 2.00 its firmware", "");
    check(!version_is_loader(1, 2, 0x4D4376D8) && !version_is_loader(1, 2, 0),
          "  a firmware that answers 1.02 with another build stamp, or none, isn't taken for the bootstrap", "");
    mark_cases();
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
