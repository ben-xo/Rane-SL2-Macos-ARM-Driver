// test-api-core.m — SL2Api against the shared Api core test (tools/test-api-core.inc.m, which says what it covers), and
// SL2Api's own cases (make apicoretest). Needs no box and no driver. Built twice: as the SL 2's framework is (it never sends
// 0x13, which the SL 2 refuses), and with CMD_BOOT_DEVICE defined, as a framework whose Rane original asks the box 0x13.
#define API_SOURCE "SL2Api.m"
#define STATUS_FILL(st, on) ((st) = (RaneStatusPacket){ .connected = (uint32_t)(on) })
#define TEST_REPORT 0x40, 0x1C, 0xC5, 0x00, 0x13, 3, 0x91, 0x5C, 0x40   /* a deck's note, as the box reports it (0x40) */
static void box_cases(void);
#include "test-api-core.inc.m"

static void box_cases(void) {
    // Rane's return codes for SL2Api's own exports: a refused reply is 11 for the port speed and the sample rate;
    // RH_is_boot_device is 11 without asking (Rane's asks 0x13, which the SL 2 refuses).
    void *h = RH_open();
    settle();
    int n = 0;
    refused = 0x0a; int speed = RH_get_port_speed(h, &n);
    refused = 0x30; int rate = SL2_get_sample_rate(h, &n);
    refused = 0;
    int asked_before = atomic_load(&asked_0x13), boot = RH_is_boot_device(h, &n);
    check("SL2Api: a refused reply is 11 for the port speed and the sample rate; is_boot_device 11, not sent",
          speed == RH_ERR_WRONG_REPLY && rate == RH_ERR_WRONG_REPLY && boot == RH_ERR_WRONG_REPLY &&
          atomic_load(&asked_0x13) == asked_before);
    RH_close(h);
}
