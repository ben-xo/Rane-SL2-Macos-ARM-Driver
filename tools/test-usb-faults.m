// test-usb-faults.m — the SL 2's driver against the shared fault test (tools/test-faults.inc.m, which says what it
// covers), and the SL 2's own cases (make faulttest). Needs no box, and opens none.
#define DRIVER_SOURCE  "SL2Device.m"
#define DRIVER(fn)     SL2_##fn
#define PROP_APP_DECKS kSL2PropAppDecks
#define PROP_IN_SAFETY kSL2PropInSafety
static void box_cases(void);
#include "test-faults.inc.m"

static void box_cases(void) {
    // The box table's row (engine/models.inc.m): its name, and which versions are Rane's bootstrap rather than firmware.
    check(!strcmp(svc_name((io_service_t)1), "Rane SL 2") && version_is_loader(1, 2, 0x4D252003) &&
          !version_is_loader(2, 0, 0x4D4376D8) && !version_is_loader(1, 10, 0x4D4376D8),
          "the SL 2's row: its name; 1.02 with its build stamp is Rane's bootstrap, 1.10 and 2.00 its firmware", "");
    check(!version_is_loader(1, 2, 0x4D4376D8) && !version_is_loader(1, 2, 0),
          "  a firmware that answers 1.02 with another build stamp, or none, isn't taken for the bootstrap", "");
}
