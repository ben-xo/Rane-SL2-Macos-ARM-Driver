/* tools/test-reports.inc.m: what the driver does with what the box sends on its HID IN pipe (make reporttest). The same in
   the four drivers (tools/shared.txt). Each driver's tools/test-reports.m defines DRIVER_SOURCE (its plug-in's source),
   DRIVER(fn) (its entry points' names), OWN_PROPS (its custom properties, as an initialiser list), and KEEP_ALSO (text of a
   further log line to count, or "" for none), declares box_cases (its own cases: the notes or reports its box sends), and
   includes this file. The driver's own source is built in, with a stand-in for the box's HID interface and the log's
   lines kept here. Needs no box, and opens none: usb_open_hid looks for one only when it has no device, and the stand-in
   is there first. What it covers, for every box:
     - a report of a type the driver doesn't know is logged once a connection and goes to no client;
     - a reply that comes after hid_cmd gave up, or a late refusal, isn't taken for a report;
     - a refusal (0xFD to 0xFF) with the command's tag refuses it; a report with a zero tag is the box's own;
     - each of the driver's own properties is declared, once;
     - the rate, by who owns it (RATE_BY_BOX, RATE_FIXED);
     - the other USB port's reports (port_report);
     - a deck's command, caught as a client's (deck_catch), for a box with decks, and kept by the driver's automatic
       paths: the settle check, the owed retry, a replug's restart (deck_manual);
     - the thru property (PROP_THRU), for a box with decks: a deck set through it as by hand, written with a computer on
       a two-port box's other port too, read back, refused when it can't be set, and each change announced. */
#import <Foundation/Foundation.h>
#import <IOUSBHost/IOUSBHost.h>
#include <os/log.h>
#include <stdarg.h>

static int lines;          // lines logged about what the box sent: what the driver doesn't know, and KEEP_ALSO
static char line[256];     // the last of them
static int logged;         // every line logged
static void keep(const char *fmt, ...) {
    logged++;
    if (!strstr(fmt, "the driver doesn't know") && !(*KEEP_ALSO && strstr(fmt, KEEP_ALSO))) return;
    va_list a;
    va_start(a, fmt); vsnprintf(line, sizeof line, fmt, a); va_end(a);
    lines++;
}
#undef os_log
#define os_log(log, fmt, ...) keep(fmt, ##__VA_ARGS__)
#include DRIVER_SOURCE

typedef void (^Done)(IOReturn, NSUInteger);
static bool box_answers;
static uint8_t box_refuses;   // the box answers with this refusal (0: with the command)
static uint8_t box_lacks;     // a command the box hasn't: it refuses it (0xFF) at once, as a firmware that doesn't know it does (0: none)
static uint32_t box_rate;     // a box that owns its rate answers CMD_GET_RATE with this (0: zeros, as to any command)
static bool box_other_port;   // a two-port box answers CMD_PORT_STATUS with a computer on its other port
static uint8_t last_cmd[HID_REPORT_LEN];
static Done pending;          // the read the driver keeps queued
static NSMutableData *pending_buf;

// Deliver 64 bytes from the box on the driver's USB queue, as a completion is.
static void from_box(const uint8_t *report) {
    Done d = pending;
    pending = nil;
    if (!d) { printf("FAIL: the driver has no read queued\n"); exit(1); }
    memcpy(pending_buf.mutableBytes, report, HID_REPORT_LEN);
    d(kIOReturnSuccess, HID_REPORT_LEN);
}
// A report of the box's own: its USB IDs where a reply has its tag, then a length and n bytes.
static void box_sends(uint8_t type, const uint8_t *bytes, uint8_t n) {
    uint8_t b[HID_REPORT_LEN] = {type, VID >> 8, VID & 0xFF, kModels[0].pid >> 8, kModels[0].pid & 0xFF, n};
    memcpy(b + 6, bytes, n);
    const uint8_t *r = b;
    dispatch_sync(g_q, ^{ from_box(r); });
}

@interface Standin : NSObject
@end
@implementation Standin
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b completionTimeout:(NSTimeInterval)t error:(NSError **)e completionHandler:(Done)h {
    pending_buf = b; pending = h;
    return YES;
}
- (BOOL)sendIORequestWithData:(NSMutableData *)b bytesTransferred:(NSUInteger *)n completionTimeout:(NSTimeInterval)t error:(NSError **)e {
    memcpy(last_cmd, b.bytes, HID_REPORT_LEN);
    if (box_answers) {
        uint8_t r[HID_REPORT_LEN] = {0};
        memcpy(r, last_cmd, 5);
        if (box_refuses) r[0] = box_refuses;
        if (box_lacks && last_cmd[0] == box_lacks) r[0] = 0xFF;
#ifdef CMD_PORT_STATUS
        if (box_other_port && last_cmd[0] == CMD_PORT_STATUS) r[6] = 1;
#endif
#if RATE_BY_BOX
        if (r[0] == CMD_GET_RATE && box_rate) { r[5] = box_rate >> 16; r[6] = box_rate >> 8; r[7] = box_rate; }
#endif
        NSData *d = [NSData dataWithBytes:r length:sizeof r];
        dispatch_async(g_q, ^{ from_box(d.bytes); });
    }
    return YES;
}
- (BOOL)clearStallWithError:(NSError **)e { return YES; }
- (BOOL)abortWithError:(NSError **)e { return YES; }
- (void)destroy {}
- (id)copyPipeWithAddress:(NSUInteger)a error:(NSError **)e { return [Standin new]; }
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)n error:(NSError **)e { return [NSMutableData dataWithLength:n]; }
- (io_service_t)ioService { return IO_OBJECT_NULL; }
- (const void *)configurationDescriptor { static int configured; return &configured; }
- (id)forwardingTargetForSelector:(SEL)s { printf("FAIL: the stand-in has no %s\n", sel_getName(s)); exit(1); }
@end

#ifdef DECK_CMD
// Deck d set by hand, as a client's command through the passthrough reaches the driver: deck_write's bytes, sent and
// taken, then caught (deck_catch).
static void dj_sets(int d, bool thru) {
    pthread_mutex_lock(&g_mutex);
    deck_write(d, thru);
    uint8_t cmd[HID_REPORT_LEN];
    memcpy(cmd, last_cmd, sizeof cmd);
    deck_catch(cmd);
    pthread_mutex_unlock(&g_mutex);
}

// The HAL, as far as the thru property's tests need it: it counts the thru property's changes it is told of.
static _Atomic int thru_told;
static OSStatus host_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    for (UInt32 i = 0; i < n; i++) if (a[i].mSelector == PROP_THRU) atomic_fetch_add(&thru_told, 1);
    return 0;
}
static OSStatus host_copy(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *v) { *v = NULL; return kAudioHardwareUnspecifiedError; }
static OSStatus host_write(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef v) { return 0; }
static OSStatus host_config(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void *i) { return 0; }
static AudioServerPlugInHostInterface stub_host = { .PropertiesChanged = host_changed, .CopyFromStorage = host_copy,
                                                    .WriteToStorage = host_write, .RequestDeviceConfigurationChange = host_config };
// The changes the HAL was told of since before: waits up to 1 s for one (prop_notify tells it from a queue of its own).
static int thru_told_since(int before) {
    for (int i = 0; i < 100 && atomic_load(&thru_told) == before; i++) usleep(10000);
    return atomic_load(&thru_told) - before;
}
// The thru property written: n bytes.
static OSStatus thru_set(const uint8_t *v, CFIndex n) {
    AudioObjectPropertyAddress ta = { PROP_THRU, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef cd = CFDataCreate(kCFAllocatorDefault, v, n);
    OSStatus st = DRIVER(SetPropertyData)(NULL, kObjDevice, 0, &ta, 0, NULL, sizeof cd, &cd);
    CFRelease(cd);
    return st;
}
#endif

static int failed;
static void check(const char *what, bool ok) { printf("%s: %s\n", ok ? "PASS" : "FAIL", what); failed += !ok; }
// The driver opens the stand-in afresh, as after a close.
static bool connect_standin(void) {
    g_hpipe_in = g_hpipe_out = nil;
    atomic_store(&g_hw_connected, false);
    return usb_open_hid(false, NULL);
}

int main(void) { @autoreleasepool {
    mach_timebase_info(&g_tb);   /* as the driver's Initialize does */
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new];
    box_answers = true;
    check("the driver connects to the stand-in", connect_standin());

    // The driver's own cases: what its box sends.
    box_cases();

    // A report of a type it doesn't know: logged once a connection, to no client.
    int lines0 = lines;
    uint64_t queued = g_unsol_w;
    box_sends(0x55, (const uint8_t[]){ 0x12 }, 1);
    check("an unknown type is logged", lines == lines0 + 1 && strstr(line, "a report of a type the driver doesn't know: 0x55"));
    printf("      %s\n", line);
    box_sends(0x55, (const uint8_t[]){ 0x34 }, 1);
    check("a second of the same type isn't", lines == lines0 + 1);
    check("neither goes to a client", g_unsol_w == queued);

    // A reply after hid_cmd gave up (150 ms), and a refusal: each has the command's tag.
    box_answers = false;
    lines0 = lines;
    uint8_t reply[HID_REPORT_LEN];
    __block struct { uint8_t b[HID_REPORT_LEN]; } late = {{0}};
    check("a command with no answer fails", !hid_cmd(CMD_VERSION, NULL, 0, reply, NULL));
    memcpy(late.b, last_cmd, 5);
    dispatch_sync(g_q, ^{ from_box(late.b); });
    late.b[0] = 0xFF;
    dispatch_sync(g_q, ^{ from_box(late.b); });
    check("its late reply isn't logged, nor a late refusal", lines == lines0);

    // After a reconnect: logged again, once; commands answered and refused.
    box_answers = true;
    check("the driver connects again", connect_standin() && lines == lines0);
    box_sends(0x55, (const uint8_t[]){ 0x12 }, 1); box_sends(0x55, (const uint8_t[]){ 0x12 }, 1);
    check("the unknown type is logged again, once", lines == lines0 + 1 && strstr(line, "0x55"));
    check("and a command is still answered", hid_cmd(CMD_VERSION, NULL, 0, reply, NULL));
    box_refuses = 0xFE;
    check("a refusal of 0xFD to 0xFF, with the command's tag, refuses it", !hid_cmd(CMD_VERSION, NULL, 0, reply, NULL) && reply[0] == 0xFE);
    box_refuses = 0;
    static uint8_t zero_tag[HID_REPORT_LEN] = { 0x47 };   // a report type no box sends, its tag bytes zero (as some boxes' are)
    lines0 = lines;
    dispatch_sync(g_q, ^{ from_box(zero_tag); });
    check("a report with a zero tag is the box's own: logged once as one", lines == lines0 + 1);

    // Each of the driver's own properties is in the list the HAL reads: one left out can't be read or set by any client.
    AudioObjectPropertyAddress pa = { kAudioObjectPropertyCustomPropertyInfoList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioServerPlugInCustomPropertyInfo listed[16];
    UInt32 size = 0, got = 0;
    DRIVER(GetPropertyDataSize)(NULL, kObjDevice, 0, &pa, 0, NULL, &size);
    check("the list fits the test's room for it", size <= sizeof listed);   /* else make `listed` bigger */
    DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &pa, 0, NULL, sizeof listed, &got, listed);
    const UInt32 own[] = { OWN_PROPS };
    int there = 0;
    for (size_t i = 0; i < sizeof own / sizeof *own; i++) {
        AudioObjectPropertyAddress oa = { own[i], kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        for (UInt32 k = 0; k < got / sizeof *listed; k++) there += listed[k].mSelector == own[i] && DRIVER(HasProperty)(NULL, kObjDevice, 0, &oa);
    }
    check("each of the driver's own properties is declared, once", size == got && there == sizeof own / sizeof *own && got == sizeof own / sizeof *own * sizeof *listed);

    // The rate (engine/rate.inc.m), by who owns it.
    const Float64 rates[] = { RATES };
    Float64 first = rates[0], unheard = 8000.0;   // a rate no box has
#if RATE_FIXED
    // One rate: it is taken, any other refused.
    check("one rate: it is taken, another refused",
          request_sample_rate(first) == kAudioHardwareNoError && request_sample_rate(unheard) == kAudioDeviceUnsupportedFormatError);
#elif RATE_BY_BOX
    // Owned by the box: in the settle check, the device follows the box's rate (at once, while the HAL hasn't listed the
    // device); a box that doesn't answer changes nothing; a client's other rate is refused, and the configuration change
    // takes only a rate the box has.
    Float64 second = sizeof rates / sizeof *rates > 1 ? rates[1] : rates[0];
    box_answers = true; box_rate = (uint32_t)second; g_sr = first; atomic_store(&g_hal_listed, false);
    pthread_mutex_lock(&g_mutex); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the box at another rate, the device not listed: followed at once", g_sr == second);
    box_answers = false; g_sr = first;
    pthread_mutex_lock(&g_mutex); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the box not saying: nothing changes", g_sr == first && last_cmd[0] == CMD_GET_RATE);
    box_answers = true; box_rate = 0;
    check("a client's other rate, and a rate the box hasn't: refused",
          request_sample_rate(second) == kAudioDeviceUnsupportedFormatError && request_sample_rate(first) == kAudioHardwareNoError &&
          config_change(kObjDevice, (UInt64)unheard) == kAudioHardwareBadObjectError && g_sr == first);
#else
    // Owned by the Mac: the box's rate corrected in the settle check, by a reply of any other rate (the stand-in's is 0 Hz);
    // left alone when the box doesn't answer; a rate it hasn't refused by format.
    box_answers = true; g_sr = first; memset(last_cmd, 0, sizeof last_cmd);
    pthread_mutex_lock(&g_mutex); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the box at another rate: set back to the device's", last_cmd[0] == CMD_SET_RATE);
    box_answers = false; memset(last_cmd, 0, sizeof last_cmd);
    pthread_mutex_lock(&g_mutex); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the box not saying: nothing set", last_cmd[0] == CMD_GET_RATE);
    box_answers = true;
    check("a rate the box hasn't: refused", request_sample_rate(unheard) == kAudioDeviceUnsupportedFormatError &&
                                            config_change(kObjDevice, (UInt64)unheard) == kAudioHardwareBadObjectError && g_sr == first);
#endif
    (void)first; (void)unheard;

    // The other USB port's reports (port_report), as a two-port box sends them ([5]: the other port's index): the status
    // follows, clients get each, none is logged as unknown. A box with one port never sends them; the code is the same.
    static const uint8_t none[1];
    uint64_t q0 = g_unsol_w;
    lines0 = lines;
    box_sends(0x49, none, 1);   // a computer came on port B
    bool came = g_st.port_b == 2 && other_computer_here();
    box_sends(0x43, none, 0);   // a packet from it
    box_sends(0x46, none, 1);   // it went
    check("the other port: a computer coming and going, and its packet, reach the status and the clients",
          came && g_st.port_b == 0 && !other_computer_here() && g_unsol_w - q0 == 3 && lines == lines0);

#ifdef DECK_CMD
    // A deck's command, as deck_write sends it, caught as a client's through the passthrough (deck_catch, its inverse): the
    // routing the driver knows follows it, for each deck and each way; the status waits for the box's report.
    bool caught = true;
    for (int d = 0; d < NDECKS; d++) {
        for (int thru = 0; thru <= 1; thru++) {
            uint8_t cmd[HID_REPORT_LEN];
            g_routing_known[d] = !thru;
            deck_write(d, thru);
            memcpy(cmd, last_cmd, sizeof cmd);
            uint8_t status = g_st.thru[d];
            deck_catch(cmd);
            caught = caught && g_routing_known[d] == thru && g_st.thru[d] == status;
        }
    }
    check("each deck's command, either way, is caught as a client's; the status waits for the box's report", caught);

    // A deck set by hand is kept by each automatic path that holds its own copy of the decks (deck_manual): the DJ
    // switches the first deck to USB audio while the decks are known on thru.
    if (!g_hotplug_q) g_hotplug_q = dispatch_queue_create("test-hotplug", DISPATCH_QUEUE_SERIAL);
    atomic_store(&g_box_present, true); atomic_store(&g_io_running, false);
    uint8_t on_thru[NDECKS];
    memset(on_thru, 1, sizeof on_thru);
    // The settle check: set by hand in its wait for the box's state, then every deck reported as the box has them.
    for (int d = 0; d < NDECKS; d++) { g_routing_known[d] = 1; g_st.thru[d] = 1; }
    dispatch_suspend(g_hotplug_q);   // its second half waits here, whatever SETTLE_STATE_MS is
    settle_box("Test", atomic_load(&g_conn_gen));
    dj_sets(0, false);
    for (int d = 0; d < NDECKS; d++) deck_reported(d, d != 0);
    dispatch_resume(g_hotplug_q);
    usleep((SETTLE_STATE_MS + 100) * 1000);
    dispatch_sync(g_hotplug_q, ^{});
    check("a deck set by hand during the settle check's wait is kept", g_routing_known[0] == 0);
    // The owed retry: the decks set while the box refused, then the deck set by hand before the retry.
    for (int d = 0; d < NDECKS; d++) g_routing_known[d] = 1;
    box_lacks = DECK_CMD;
    pthread_mutex_lock(&g_mutex); bool set = set_thru(on_thru); pthread_mutex_unlock(&g_mutex);
    box_lacks = 0;
    dj_sets(0, false);
    usleep((OWED_RETRY_MS + 200) * 1000);
    dispatch_sync(g_hotplug_q, ^{});
    check("a deck set by hand before the owed retry is kept", !set && !g_decks_owed && g_routing_known[0] == 0);
    // A replug mid-stream: the decks as at the unplug, then the deck set by hand before the stream restarts.
    pthread_mutex_lock(&g_mutex);
    memcpy(g_resume_thru, on_thru, sizeof on_thru);
    g_resume_pending = true; g_resume_since = mach_absolute_time();
    pthread_mutex_unlock(&g_mutex);
    dj_sets(0, false);
    pthread_mutex_lock(&g_mutex); decks_at_stream_start(); g_decks_set = false; pthread_mutex_unlock(&g_mutex);
    check("a deck set by hand before a replug's stream restarts is kept", g_routing_known[0] == 0 && !g_resume_pending);

    // The thru property: the HAL is the stand-in from here, and has the device listed.
    g_host = &stub_host; atomic_store(&g_hal_listed, true);
    AudioObjectPropertyAddress ta = { PROP_THRU, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    Boolean settable = false;
    DRIVER(IsPropertySettable)(NULL, kObjDevice, 0, &ta, &settable);
    check("the thru property can be set", settable);
    // Each deck set either way through it: deck_write's command, the choice kept as one made by hand, the status left to
    // the box's report.
    bool as_written = true;
    for (int d = 0; d < NDECKS; d++) {
        for (int thru = 0; thru <= 1; thru++) {
            g_routing_known[d] = !thru; g_owed_thru[d] = !thru;
            uint8_t status = g_st.thru[d], sent[HID_REPORT_LEN];
            OSStatus st = thru_set((const uint8_t[]){ (uint8_t)d, (uint8_t)thru }, 2);
            memcpy(sent, last_cmd, sizeof sent);
            pthread_mutex_lock(&g_mutex); deck_write(d, thru); pthread_mutex_unlock(&g_mutex);
            as_written = as_written && st == 0 && sent[0] == last_cmd[0] && !memcmp(sent + 5, last_cmd + 5, HID_REPORT_LEN - 5) &&
                         g_routing_known[d] == thru && g_owed_thru[d] == thru && g_st.thru[d] == status;
        }
    }
    check("each deck set through the thru property: deck_write's command, kept as set by hand; the status waits for the box", as_written);
    // Read: each deck as the status has it.
    for (int d = 0; d < NDECKS; d++) g_st.thru[d] = d & 1;
    CFDataRef read = NULL;
    UInt32 got_size = 0;
    bool read_ok = DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &ta, 0, NULL, sizeof read, &got_size, &read) == 0 && read &&
                   CFDataGetLength(read) == NDECKS;
    for (int d = 0; read_ok && d < NDECKS; d++) read_ok = CFDataGetBytePtr(read)[d] == (d & 1);
    if (read) CFRelease(read);
    check("read: each deck's thru as the status has it", read_ok);
    // A deck the box reports changed is announced, once; the same value again isn't.
    int before = atomic_load(&thru_told);
    deck_reported(0, !g_st.thru[0]);
    int told = thru_told_since(before);
    check("a deck the box reports changed: the HAL is told of the thru property", told == 1);
    before = atomic_load(&thru_told);
    bool again = deck_status(0, g_st.thru[0], false);
    usleep(100000);
    check("the same value again: not a change, and nothing told", !again && atomic_load(&thru_told) == before);
    // Refused: a value of another size, a deck or value out of range, a box that doesn't take it, no box; and read with no
    // box. Nothing is kept from a refusal.
    g_routing_known[0] = 1;
    OSStatus size_st = thru_set((const uint8_t[]){ 0, 0, 0 }, 3);
    OSStatus deck_st = thru_set((const uint8_t[]){ NDECKS, 0 }, 2), value_st = thru_set((const uint8_t[]){ 0, 2 }, 2);
    box_answers = false;
    OSStatus untaken = thru_set((const uint8_t[]){ 0, 0 }, 2);
    box_answers = true;
    atomic_store(&g_box_present, false);
    OSStatus absent = thru_set((const uint8_t[]){ 0, 0 }, 2);
    atomic_store(&g_box_present, true);
    check("refused: another size, a deck or value out of range, not taken, no box; nothing kept",
          size_st == kAudioHardwareBadPropertySizeError && deck_st == kAudioHardwareIllegalOperationError &&
          value_st == kAudioHardwareIllegalOperationError && untaken == kAudioHardwareUnspecifiedError &&
          absent == kAudioHardwareNotRunningError && g_routing_known[0] == 1);
    atomic_store(&g_hw_connected, false);
    read = NULL;
    OSStatus unread = DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &ta, 0, NULL, sizeof read, &got_size, &read);
    atomic_store(&g_hw_connected, true);
    check("read with no box connected: refused", unread == kAudioHardwareNotRunningError && !read);
#if TWO_PORTS
    // A computer on the other port: the driver's own setting sends nothing, and a deck set by hand is written (the THRU
    // rules: either DJ sets the decks; the driver doesn't).
    box_other_port = true;
    memset(last_cmd, 0, sizeof last_cmd);
    pthread_mutex_lock(&g_mutex); bool drivers = set_thru(on_thru); pthread_mutex_unlock(&g_mutex);
    bool none_sent = last_cmd[0] != DECK_CMD;
    OSStatus by_hand = thru_set((const uint8_t[]){ 0, 0 }, 2);
    check("a computer on the other port: the driver's setting sends nothing, a deck set by hand is written",
          !drivers && none_sent && by_hand == 0 && last_cmd[0] == DECK_CMD);
    box_other_port = false;
#endif
    g_host = NULL;
#endif

    printf("test-reports: %s\n", failed ? "FAIL" : "PASS");
    return failed != 0;
} }
