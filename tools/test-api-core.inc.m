// test-api-core.inc.m — the shared Api core (tools/RaneApiCore.inc.m) against a stand-in driver and box, the same in every
// driver whose Api is on the core (tools/shared.txt): CoreAudio's property calls are answered here, as the driver answers
// them (its PROP_HID_COMMAND, PROP_STATUS and PROP_UNSOL_QUEUE), with the box's replies. Needs no box and no driver.
// The framework's own test (tools/test-api-core.m) defines API_SOURCE (the framework's source, as a string),
// STATUS_FILL(st, connected) (a status packet, STATUS_T, that the framework reads as connected or not), TEST_REPORT (a
// report from its box, as bytes) and box_cases() (its own cases, run with no handle open), then includes this. A framework
// with its own names for Rane's calls maps the RH_ names used here to them, with PORT_THIS and PORT_OTHER (the port
// status callback's two values) and SET_REPORT_CALLBACK (the callback TEST_REPORT reaches). What runs follows the
// framework's own settings: CMD_BOOT_DEVICE (it asks the box 0x13 at connect) and CMD_PORT_STATUS (0x45).
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdatomic.h>

// ---- The stand-in driver and box ----
static _Atomic int box_attached = 1;        // the driver has the box open
static uint8_t boot_reply = 0x13;           // what the box answers 0x13 with: 0x13 itself, or a refusal (0xFF)
static uint8_t boot_device;                 // 0x13's [5]: 1 = in its loader
static uint8_t other_computer;              // 0x45's [6]
static uint8_t refused;                     // a command the box refuses (0xFF in [0]), or 0
static _Atomic int asked_0x13, asked_0x45;
static uint8_t req[64], reply[64];
static NSMutableData *queue;                // reports for the driver's queue property (PROP_UNSOL_QUEUE)
static int status_reads;

#define DEV 77
static OSStatus stub_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *out);
static OSStatus stub_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 sz, const void *in);
static OSStatus stub_listen(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) { return 0; }
#define AudioObjectGetPropertyData stub_get
#define AudioObjectSetPropertyData stub_set
#define AudioObjectAddPropertyListener stub_listen
// The USB registry: a box with this registry entry ID is attached (0: none).
static _Atomic uint64_t usb_entry;
#define IOServiceGetMatchingService(port, m) (CFRelease(m), (io_service_t)(atomic_load(&usb_entry) ? 1 : 0))
static kern_return_t stub_entry_id(io_registry_entry_t e, uint64_t *id) { *id = atomic_load(&usb_entry); return KERN_SUCCESS; }
#define IORegistryEntryGetRegistryEntryID stub_entry_id
#define IOObjectRelease(o) ((void)(o), KERN_SUCCESS)
#include API_SOURCE
#undef AudioObjectGetPropertyData

static OSStatus stub_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *out) {
    switch (a->mSelector) {
    case kAudioHardwarePropertyTranslateUIDToDevice:
        *(AudioObjectID *)out = atomic_load(&box_attached) ? DEV : kAudioObjectUnknown;
        return 0;
    case kAudioHardwarePropertyTranslateBundleIDToPlugIn:
        *(AudioObjectID *)out = 5;
        return 0;
    case PROP_STATUS: {
        STATUS_T st;
        STATUS_FILL(st, atomic_load(&box_attached));
        status_reads++;
        *(CFDataRef *)out = CFDataCreate(NULL, (const UInt8 *)&st, sizeof st);
        return 0;
    }
    case PROP_HID_COMMAND:
        *(CFDataRef *)out = CFDataCreate(NULL, reply, sizeof reply);
        return 0;
    case PROP_UNSOL_QUEUE: {
        @synchronized (queue) {
            *(CFDataRef *)out = queue.length ? CFDataCreate(NULL, queue.bytes, (CFIndex)queue.length) : NULL;
            queue.length = 0;
        }
        return *(CFDataRef *)out ? 0 : kAudioHardwareUnspecifiedError;
    }
    }
    return kAudioHardwareUnknownPropertyError;
}
// A command written to the driver's command property: the box's reply, tagged as the request, for the next read.
static OSStatus stub_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 sz, const void *in) {
    if (a->mSelector != PROP_HID_COMMAND) return kAudioHardwareUnknownPropertyError;
    CFDataRef d = *(CFDataRef *)in;
    memcpy(req, CFDataGetBytePtr(d), sizeof req);
    memset(reply, 0, sizeof reply);
    memcpy(reply, req, 5);
    if (req[0] == 0x13) { atomic_fetch_add(&asked_0x13, 1); reply[0] = boot_reply; reply[5] = boot_device; }
    if (req[0] == 0x45) { atomic_fetch_add(&asked_0x45, 1); reply[5] = 0; reply[6] = other_computer; }
    if (refused && req[0] == refused) reply[0] = 0xFF;
    return 0;
}

// ---- The clients ----
// A framework whose port status callback gives other fields, or whose reports reach another callback, says so in its
// wrapper; these are Rane's RH_ frameworks'.
#ifndef PORT_THIS
#define PORT_THIS(p)  ((p)->this_port)
#define PORT_OTHER(p) ((p)->other_port)
#endif
#ifndef SET_REPORT_CALLBACK
#define SET_REPORT_CALLBACK RH_set_hidimsg_callback   /* the callback TEST_REPORT reaches */
#endif
static _Atomic int port_calls[2], port_this[2], port_other[2], hidi_calls[2];
static void port_a(RH_usb_port_status_t *p) { atomic_fetch_add(&port_calls[0], 1); port_this[0] = PORT_THIS(p); port_other[0] = PORT_OTHER(p); }
__attribute__((unused)) static void port_b(RH_usb_port_status_t *p) { atomic_fetch_add(&port_calls[1], 1); port_this[1] = PORT_THIS(p); port_other[1] = PORT_OTHER(p); }
static _Atomic int hidi_slow;   // handle a's callback takes 100 ms, and says when it has begun
static _Atomic int hidi_a_began;
__attribute__((unused)) static void hidi_a(void *m) {
    atomic_store(&hidi_a_began, 1);
    if (atomic_load(&hidi_slow)) usleep(100 * 1000);
    atomic_fetch_add(&hidi_calls[0], 1);
}
__attribute__((unused)) static void hidi_b(void *m) { atomic_fetch_add(&hidi_calls[1], 1); }

static int failed;
static void check(const char *what, bool ok) { printf("%s: %s\n", ok ? "PASS" : "FAIL", what); failed += !ok; }
static void settle(void) { usleep(120 * 1000); }   // several polls (every 15 ms, the first 20 ms after the open)

int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    queue = [NSMutableData new];
    // Two handles, each with its own callbacks.
    void *a = RH_open(), *b = RH_open();
    check("two opens give two handles, 1 and 2, as Rane's counter", a == (void *)1 && b == (void *)2);
    RH_set_usb_port_status_callback(a, (void *)port_a);
    RH_set_usb_port_status_callback(b, (void *)port_b);
    SET_REPORT_CALLBACK(a, (void *)hidi_a);
    SET_REPORT_CALLBACK(b, (void *)hidi_b);
    settle();
    // At connect, as Rane's HandleDeviceConnected: 0x13 asked only by a framework whose Rane original asks it, 0x45 where
    // the box has it, each port callback {1, 0}.
#ifdef CMD_BOOT_DEVICE
    bool boot_asked = asked_0x13 >= 1;
#else
    bool boot_asked = asked_0x13 == 0;
#endif
#ifdef CMD_PORT_STATUS
    bool port_asked = asked_0x45 >= 1;
#else
    bool port_asked = asked_0x45 == 0;
#endif
    check("at connect: 0x13 and 0x45 asked as the framework's Rane original does, and every handle's port callback has {1, 0}",
          boot_asked && port_asked && port_calls[0] == 1 && port_calls[1] == 1 &&
          port_this[0] == 1 && port_other[0] == 0 && port_this[1] == 1);
#ifdef CMD_PORT_STATUS
    // RH_get_usb_port_status asks the box: {1, 0}; a computer on the other port would read {1, 2}.
    int st[2] = { -1, -1 };
    bool alone = RH_get_usb_port_status(a, (void *)st) == RH_OK && st[0] == 1 && st[1] == 0;
    other_computer = 1;
    bool other = RH_get_usb_port_status(a, (void *)st) == RH_OK && st[0] == 1 && st[1] == 2;
    other_computer = 0;
    check("the port status asked: {1, 0}, and {1, 2} with a computer on the other port", alone && other);
#endif
    // A report in the driver's queue reaches every handle's hidimsg callback, once.
    uint8_t r[64] = { TEST_REPORT };
    @synchronized (queue) { [queue appendBytes:r length:sizeof r]; }
    settle();
    check("a report reaches each handle's callback, once", hidi_calls[0] == 1 && hidi_calls[1] == 1);
    // The box goes: {0, 0} to each; it comes back: {1, 0} again.
    atomic_store(&box_attached, 0);
    settle();
    bool went = port_calls[0] == 2 && port_this[0] == 0 && port_calls[1] == 2;
    atomic_store(&box_attached, 1);
    settle();
    check("the box goes ({0, 0}) and comes back ({1, 0}), to each handle",
          went && port_calls[0] == 3 && port_this[0] == 1 && port_calls[1] == 3);
    // Rane's return codes: a reply the box refuses (0xFF) gets Rane's wrong-reply code (RH_ERR_WRONG_REPLY: 11 in the RH_
    // frameworks, as Rane's SendHidRequestInternal gives it; each framework maps it to its own Rane original's).
    // (The frameworks type the version's and the port status's buffers differently, with the same layout: void * here.)
    uint32_t v4[4]; uint8_t c8[8] = {0}, a8[8];
    refused = 0x01; int ver = RH_get_firmware_version(a, (void *)v4);
    refused = 0x37; int timer = RH_driver_timer(a, c8, 8, a8, 8);
    refused = 0;
    check("a refused reply gets Rane's wrong-reply code: the firmware version, the driver timer",
          ver == RH_ERR_WRONG_REPLY && timer == RH_ERR_WRONG_REPLY);
    // Closing (it returns nothing, as Rane's): a handle that isn't open is ignored; one closed takes its callbacks with it.
    RH_close((void *)999);
    check("a handle that isn't open is ignored", SET_REPORT_CALLBACK(b, (void *)hidi_b) == RH_OK);
    RH_close(a);
    check("one closes", SET_REPORT_CALLBACK(a, (void *)hidi_a) == RH_ERR_BAD_ARG);
    @synchronized (queue) { [queue appendBytes:r length:sizeof r]; }
    settle();
    check("  and only the other gets the next report", hidi_calls[0] == 1 && hidi_calls[1] == 2);
    RH_close(b);
    check("the last closes", SET_REPORT_CALLBACK(b, (void *)hidi_b) == RH_ERR_BAD_ARG);
    // A box in the USB registry that the driver doesn't open: the first call waits for it (READY_WAIT_MS) and gives up;
    // later calls for the same arrival don't wait again; a new arrival is waited for again.
    a = RH_open();
    atomic_store(&box_attached, 0); atomic_store(&usb_entry, 5);
    uint32_t vv[4];
    NSDate *t0 = [NSDate date];
    int first = RH_get_firmware_version(a, (void *)vv);
    double waited_first = -[t0 timeIntervalSinceNow];
    t0 = [NSDate date];
    int again = RH_get_firmware_version(a, (void *)vv);
    double waited_again = -[t0 timeIntervalSinceNow];
    atomic_store(&usb_entry, 6);
    t0 = [NSDate date];
    RH_get_firmware_version(a, (void *)vv);
    double waited_new = -[t0 timeIntervalSinceNow];
    atomic_store(&usb_entry, 0); atomic_store(&box_attached, 1);
    check("a box the driver doesn't open: waited for once (2 s), not again for the same arrival, again for a new one",
          first == RH_ERR_NOT_CONNECTED && again == RH_ERR_NOT_CONNECTED && waited_first > 1.8 && waited_again < 0.2 &&
          waited_new > 1.8);
    RH_close(a);
    // A handle closed while another's callback is running: none of its callbacks runs once its close has returned.
    a = RH_open(); b = RH_open();
    SET_REPORT_CALLBACK(a, (void *)hidi_a);
    SET_REPORT_CALLBACK(b, (void *)hidi_b);
    settle();
    atomic_store(&hidi_slow, 1); atomic_store(&hidi_a_began, 0);
    int b_before = hidi_calls[1];
    @synchronized (queue) { [queue appendBytes:r length:sizeof r]; }
    while (!atomic_load(&hidi_a_began)) usleep(1000);
    RH_close(b);
    int b_at_close = hidi_calls[1];
    settle();
    atomic_store(&hidi_slow, 0);
    check("a handle closed while another's callback runs: none of its callbacks after its close returns",
          b_at_close == hidi_calls[1] && b_at_close >= b_before);
    RH_close(a);
#ifdef CMD_BOOT_DEVICE
    // As a framework that asks the box 0x13 at connect, as Rane's SL4Api and Sixty Apis do: answered as not a boot device,
    // on to 0x45 and {1, 0}; refused, {0, 0}, as Rane's report it, with no 0x45.
    atomic_store(&asked_0x13, 0); atomic_store(&asked_0x45, 0); port_calls[0] = 0;
    // As a framework that asks the box 0x13 at connect, as Rane's SL4Api and Sixty Apis do: answered as not a boot device,
    // on to 0x45 and {1, 0}; refused, {0, 0}, as Rane's report it, with no 0x45.
    boot_reply = 0x13; boot_device = 0;
    void *h = RH_open();
    RH_set_usb_port_status_callback(h, (void *)port_a);
    settle();
    check("0x13 answered, not a boot device: the port asked (0x45), {1, 0} at connect",
          asked_0x13 >= 1 && asked_0x45 >= 1 && port_calls[0] == 1 && port_this[0] == 1 && port_other[0] == 0);
    RH_close(h);
    // 0x13 answered, not a boot device, but 0x45 refused: {0, 0}, as Rane's.
    port_calls[0] = 0; refused = 0x45;
    h = RH_open();
    RH_set_usb_port_status_callback(h, (void *)port_a);
    settle();
    refused = 0;
    check("0x13 answered, 0x45 refused: {0, 0}, as Rane's", port_calls[0] == 1 && port_this[0] == 0 && port_other[0] == 0);
    RH_close(h);
    boot_reply = 0xFF; asked_0x45 = 0; port_calls[0] = 0;
    h = RH_open();
    RH_set_usb_port_status_callback(h, (void *)port_a);
    settle();
    check("0x13 refused: {0, 0}, as Rane's, and no 0x45", port_calls[0] == 1 && port_this[0] == 0 && port_other[0] == 0 && asked_0x45 == 0);
    RH_close(h);
    // A box that answers 0x13 as a boot device: port 1, without 0x45.
    boot_reply = 0x13; boot_device = 1; asked_0x45 = 0; port_calls[0] = 0;
    h = RH_open();
    RH_set_usb_port_status_callback(h, (void *)port_a);
    settle();
    check("0x13 answered, a boot device: port 1, no 0x45", port_calls[0] == 1 && port_this[0] == 1 && asked_0x45 == 0);
    RH_close(h);
    boot_device = 0;
#endif
#ifdef CMD_PORT_STATUS
    // 0x45 refused, as a box that refuses it answers: {0, 0}, as Rane's.
    port_calls[0] = 0; refused = 0x45;
    void *p45 = RH_open();
    RH_set_usb_port_status_callback(p45, (void *)port_a);
    settle();
    refused = 0;
    check("0x45 refused at connect: {0, 0}, as Rane's", port_calls[0] == 1 && port_this[0] == 0 && port_other[0] == 0);
    RH_close(p45);
#endif
    // The framework's own cases, with no handle of these open.
    box_cases();
    // Rane's counter never gives a handle twice: a new open after every close gets a new one.
    void *later = RH_open();
    check("a new open after the last close: a handle never given before", (uintptr_t)later > (uintptr_t)b);
    RH_close(later);
    printf("test-api-core: %s\n", failed ? "FAIL" : "PASS");
    return failed != 0;
} }
