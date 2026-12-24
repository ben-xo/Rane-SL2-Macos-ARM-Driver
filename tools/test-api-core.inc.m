// test-api-core.inc.m — the shared Api core (tools/RaneApiCore.inc.m) against a stand-in driver and box, the same in every
// driver whose Api is on the core (tools/shared.txt): CoreAudio's property calls are answered here, as the driver answers
// them (its PROP_HID_COMMAND, PROP_STATUS and PROP_UNSOL_QUEUE), with the box's replies. Needs no box and no driver.
// The framework's own test (tools/test-api-core.m) defines API_SOURCE (the framework's source, as a string),
// STATUS_FILL(st, connected) (a status packet, STATUS_T, that the framework reads as connected or not), TEST_REPORT (a
// report from its box, as bytes) and box_cases() (its own cases, run with no handle open), then includes this. A framework
// with its own names for Rane's calls maps the RH_ names used here to them, with PORT_THIS and PORT_OTHER (the port
// status callback's two values) and SET_REPORT_CALLBACK (the callback TEST_REPORT reaches). What runs follows the
// framework's own settings: CMD_BOOT_DEVICE (it asks the box 0x13 at connect) and CMD_PORT_STATUS (0x45). A framework
// whose EXTRA_LISTEN adds listeners of its own to the device says how many in EXTRA_LISTENERS.
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <stdio.h>
#ifndef EXTRA_LISTENERS
#define EXTRA_LISTENERS 0   /* the framework's own listeners on the device (EXTRA_LISTEN) */
#endif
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
static _Atomic uint64_t open_regid = 7;      // the registry entry ID of the device the driver has open (its status says)
static _Atomic int status_fails;            // a status read fails
static _Atomic int no_reply_0x45;           // this many more 0x45s get no reply

#define DEV 77
static OSStatus stub_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *out);
static OSStatus stub_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 sz, const void *in);
// The property listeners added and not removed, to call as the HAL would, from a thread of its own.
typedef struct { AudioObjectID o; AudioObjectPropertySelector sel; AudioObjectPropertyListenerProc p; } Listener;
static Listener listeners[32];
static int nlisteners, listens_added;
static OSStatus stub_listen(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) {
    @synchronized ([NSNull null]) { if (nlisteners < 32) listeners[nlisteners++] = (Listener){ o, a->mSelector, p }; listens_added++; }
    return 0;
}
static OSStatus stub_unlisten(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) {
    @synchronized ([NSNull null]) {
        for (int i = 0; i < nlisteners; i++)
            if (listeners[i].o == o && listeners[i].sel == a->mSelector && listeners[i].p == p) { listeners[i] = listeners[--nlisteners]; break; }
    }
    return 0;
}
#define AudioObjectGetPropertyData stub_get
#define AudioObjectSetPropertyData stub_set
#define AudioObjectAddPropertyListener stub_listen
#define AudioObjectRemovePropertyListener stub_unlisten
// IOKit's notifications: each kind's callback, called on the port's queue with the stand-in's services waiting in its
// iterator (1000: arrivals, 1001: removals), each service its registry entry ID + 100.
static dispatch_queue_t io_q;
static IOServiceMatchingCallback io_cb[2];
static uint64_t io_waiting[2][8];
static int io_nwaiting[2];
#define IONotificationPortCreate(port) ((IONotificationPortRef)(uintptr_t)1)
#define IONotificationPortSetDispatchQueue(port, q) ((void)(io_q = (q)))
static kern_return_t stub_add_match(IONotificationPortRef port, const char *type, CFDictionaryRef m, IOServiceMatchingCallback cb, void *rc, io_iterator_t *it) {
    CFRelease(m);
    int k = !strcmp(type, kIOTerminatedNotification);
    io_cb[k] = cb;
    *it = 1000 + k;
    return KERN_SUCCESS;
}
#define IOServiceAddMatchingNotification stub_add_match
static io_object_t stub_next(io_iterator_t it) {
    int k = (int)it - 1000;
    if (k < 0 || k > 1 || !io_nwaiting[k]) return 0;
    return (io_object_t)(100 + io_waiting[k][--io_nwaiting[k]]);
}
#define IOIteratorNext stub_next
// The USB registry: a box with this registry entry ID is attached (0: none).
static _Atomic uint64_t usb_entry;
#define IOServiceGetMatchingService(port, m) (CFRelease(m), (io_service_t)(atomic_load(&usb_entry) ? 1 : 0))
static kern_return_t stub_entry_id(io_registry_entry_t e, uint64_t *id) { *id = e >= 100 ? e - 100 : atomic_load(&usb_entry); return KERN_SUCCESS; }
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
        if (atomic_load(&status_fails)) return kAudioHardwareUnspecifiedError;
        st.status_layout = RANE_STATUS_LAYOUT;
        st.dev_regid = atomic_load(&open_regid);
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
    if (req[0] == 0x45 && atomic_load(&no_reply_0x45) > 0) { atomic_fetch_sub(&no_reply_0x45, 1); reply[1] ^= 0xFF; }   // no reply: another tag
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
static void settle(void) { usleep(120 * 1000); }   // for the core to act on what it was told (a first open: 20 ms later)

// ---- The core listening, not polling: its events, as the HAL and IOKit deliver them ----
// The HAL calls a listener from a thread of its own; IOKit calls its callbacks on the port's queue: so does the stand-in.
static void fire_prop(AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    @synchronized ([NSNull null]) {
        for (int i = 0; i < nlisteners; i++)
            if (listeners[i].sel == sel) {
                Listener l = listeners[i];
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ l.p(l.o, 1, &a, NULL); });
            }
    }
}
static void fire_io(int k, uint64_t id) {   // 0: a device arrived, 1: it went
    io_waiting[k][io_nwaiting[k]++] = id;
    IOServiceMatchingCallback cb = io_cb[k];
    dispatch_async(io_q, ^{ cb(NULL, (io_iterator_t)(1000 + k)); });
}
static int listening_on(AudioObjectID o) {
    int n = 0;
    @synchronized ([NSNull null]) { for (int i = 0; i < nlisteners; i++) n += listeners[i].o == o; }
    return n;
}
static void *closer_target;   // the handle a's port callback closes when it gets {0, 0}
static _Atomic int closed_in_callback;
static void port_closer(RH_usb_port_status_t *p) {
    atomic_fetch_add(&port_calls[0], 1); port_this[0] = PORT_THIS(p); port_other[0] = PORT_OTHER(p);
    if (PORT_THIS(p) == 0 && closer_target) { RH_close(closer_target); closer_target = NULL; atomic_store(&closed_in_callback, 1); }
}
static uint8_t test_report[HID_REPORT_LEN] = { TEST_REPORT };
static void queue_report(void) { @synchronized (queue) { [queue appendBytes:test_report length:sizeof test_report]; } }

int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    // A deadlock (a callback's close waiting for the queue it runs on) would hold the run up for ever: a FAIL instead.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        printf("FAIL: the run didn't end within 60 s (something waits for itself)\ntest-api-core: FAIL\n");
        exit(1);
    });
    queue = [NSMutableData new];
    atomic_store(&usb_entry, 7);
    // Two handles, each with its own callbacks; the first open's connect, 20 ms later, with no timer running.
    void *a = RH_open(), *b = RH_open();
    check("two opens give two handles, 1 and 2, as Rane's counter", a == (void *)1 && b == (void *)2);
    RH_set_usb_port_status_callback(a, (void *)port_a);
    RH_set_usb_port_status_callback(b, (void *)port_b);
    SET_REPORT_CALLBACK(a, (void *)hidi_a);
    SET_REPORT_CALLBACK(b, (void *)hidi_b);
    settle();
    // At connect, as Rane's HandleDeviceConnected: 0x13 asked only by a framework whose Rane original asks it, 0x45 where
    // the box has it, each port callback {1, 0}, once, from one connect sequence.
#ifdef CMD_BOOT_DEVICE
    bool boot_asked = asked_0x13 == 1;
#else
    bool boot_asked = asked_0x13 == 0;
#endif
#ifdef CMD_PORT_STATUS
    bool port_asked = asked_0x45 == 1;
#else
    bool port_asked = asked_0x45 == 0;
#endif
    check("at the first open: 0x13 and 0x45 asked once, as the framework's Rane original does, each handle's port callback {1, 0}",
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
    // A report queued, then the queue's notification: each handle's callback once.
    queue_report(); fire_prop(PROP_UNSOL_QUEUE); settle();
    check("a report reaches each handle's callback once, on the queue's notification", hidi_calls[0] == 1 && hidi_calls[1] == 1);
    // A failed status read, and the driver closing and opening the same device: not "gone", nothing told again.
    atomic_store(&status_fails, 1); fire_prop(PROP_STATUS); settle();
    atomic_store(&status_fails, 0); fire_prop(PROP_STATUS); settle();
    atomic_store(&box_attached, 0); fire_prop(PROP_STATUS); settle();
    atomic_store(&box_attached, 1); fire_prop(PROP_STATUS); settle();
    check("a failed status read, and the driver reopening the same device: no {0, 0}, no second port status",
          port_calls[0] == 1 && port_calls[1] == 1);
    // The device list changes (a relist, a coreaudiod restart: the same ID or not): the listeners moved to the device, and
    // a report queued while it was out of the list, which brought no notification, read as they are added.
    int added = listens_added;
    queue_report();
    fire_prop(kAudioHardwarePropertyDevices); settle();
    check("a device-list change: the listeners moved, and what was queued meanwhile read",
          listens_added == added + 2 + EXTRA_LISTENERS && listening_on(DEV) == 2 + EXTRA_LISTENERS && hidi_calls[0] == 2 && hidi_calls[1] == 2);
    // Another device going (a second box, a box in its loader): nothing. The told one going: {0, 0} once, to each; a report
    // after it isn't passed on.
    fire_io(1, 99); settle();
    bool other_quiet = port_calls[0] == 1;
    atomic_store(&box_attached, 0);
    fire_io(1, 7); settle();
    queue_report(); fire_prop(PROP_UNSOL_QUEUE); settle();
    check("only the told device's removal says gone: {0, 0} once to each, and nothing passed on after it",
          other_quiet && port_calls[0] == 2 && port_this[0] == 0 && port_calls[1] == 2 && hidi_calls[0] == 2);
    // The box back (its device arrives, then the driver has it open): the port status again.
    atomic_store(&open_regid, 8); atomic_store(&usb_entry, 8); atomic_store(&box_attached, 1);
    fire_io(0, 8); fire_prop(PROP_STATUS); settle();
    check("the box back: the port status once more, to each", port_calls[0] == 3 && port_this[0] == 1 && port_calls[1] == 3);
    // A box that restarts, its new device open before the old one's removal is handled: {0, 0}, then the new port status;
    // the old one's removal afterwards: nothing more.
    atomic_store(&open_regid, 9); fire_prop(PROP_STATUS); settle();
    bool gone_first = port_calls[0] == 5 && port_this[0] == 1;
    fire_io(1, 8); settle();
    check("a restart, the new device open first: {0, 0} then its port status; the old one's removal adds nothing",
          gone_first && port_calls[0] == 5);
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
    int a_calls = hidi_calls[0], b_calls = hidi_calls[1];
    queue_report(); fire_prop(PROP_UNSOL_QUEUE); settle();
    check("  and only the other gets the next report", hidi_calls[0] == a_calls && hidi_calls[1] == b_calls + 1);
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
    queue_report(); fire_prop(PROP_UNSOL_QUEUE);
    while (!atomic_load(&hidi_a_began)) usleep(1000);
    RH_close(b);
    int b_at_close = hidi_calls[1];
    settle();
    atomic_store(&hidi_slow, 0);
    check("a handle closed while another's callback runs: none of its callbacks after its close returns",
          b_at_close == hidi_calls[1] && b_at_close >= b_before);
    // A client closing a handle in the {0, 0} callback that IOKit's removal brings: done, no deadlock.
    b = RH_open();
    port_calls[0] = 0;
    closer_target = b;
    RH_set_usb_port_status_callback(a, (void *)port_closer);
    atomic_store(&box_attached, 0);
    fire_io(1, 9);
    for (int i = 0; i < 20 && !atomic_load(&closed_in_callback); i++) usleep(50 * 1000);
    check("a handle closed in the {0, 0} callback of a removal: done, no deadlock",
          atomic_load(&closed_in_callback) && port_calls[0] == 1 && SET_REPORT_CALLBACK(b, (void *)hidi_b) == RH_ERR_BAD_ARG);
    // With no handle open, a box arriving is asked nothing; a new session's first open gets its port status.
    RH_close(a);
    settle();
    int asked45 = atomic_load(&asked_0x45), asked13 = atomic_load(&asked_0x13);
    atomic_store(&open_regid, 10); atomic_store(&usb_entry, 10); atomic_store(&box_attached, 1);
    fire_io(0, 10); fire_prop(PROP_STATUS); settle();
    bool quiet = atomic_load(&asked_0x45) == asked45 && atomic_load(&asked_0x13) == asked13;
    port_calls[0] = 0;
    a = RH_open();
    RH_set_usb_port_status_callback(a, (void *)port_a);
    settle();
    check("nothing asked with no handle open; a new session's first open gets its port status",
          quiet && port_calls[0] == 1 && port_this[0] == 1);
#ifdef CMD_PORT_STATUS
    // 0x45 unanswered twice, then answered: asked again, one port status. Never answered: {0, 0} after CONNECT_TRIES, as
    // Rane's for a 0x45 that fails.
    port_calls[0] = 0;
    asked45 = atomic_load(&asked_0x45);
    atomic_store(&no_reply_0x45, 2); atomic_store(&open_regid, 11); fire_prop(PROP_STATUS);
    usleep(500 * 1000);
    check("0x45 unanswered twice, then answered: asked 3 times; {0, 0} for the device before, then one port status",
          atomic_load(&asked_0x45) == asked45 + 3 && port_calls[0] == 2 && port_this[0] == 1);
    asked45 = atomic_load(&asked_0x45);
    atomic_store(&no_reply_0x45, 1000); atomic_store(&open_regid, 12); fire_prop(PROP_STATUS);
    usleep((CONNECT_TRIES * CONNECT_RETRY_MS + 400) * 1000);
    atomic_store(&no_reply_0x45, 0);
    check("0x45 never answered: asked CONNECT_TRIES times, then {0, 0}",
          atomic_load(&asked_0x45) == asked45 + CONNECT_TRIES && port_calls[0] == 4 && port_this[0] == 0);
#endif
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
