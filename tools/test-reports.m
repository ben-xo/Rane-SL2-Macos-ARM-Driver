// test-reports.m — what the driver does with the reports the box sends (make reporttest): a note it doesn't know is logged
// once a connection and still goes to clients, note 0x00 is logged in mid-stream only, a report of a type it doesn't know is
// logged and goes to none, and a
// reply that comes too late isn't taken for one. The driver's
// own source, with a stand-in for the box's HID interface and the log's lines kept here. Needs no box, and opens none:
// usb_open_hid looks for one only when it has no device, and the stand-in is there first.
#import <Foundation/Foundation.h>
#import <IOUSBHost/IOUSBHost.h>
#include <os/log.h>
#include <stdarg.h>

static int lines;          // lines logged about what the box sent: what the driver doesn't know, and an overrun
static char line[256];     // the last of them
static void keep(const char *fmt, ...) {
    if (!strstr(fmt, "the driver doesn't know") && !strstr(fmt, "The box's input overran")) return;
    va_list a;
    va_start(a, fmt); vsnprintf(line, sizeof line, fmt, a); va_end(a);
    lines++;
}
#undef os_log
#define os_log(log, fmt, ...) keep(fmt, ##__VA_ARGS__)
#include "SL2Device.m"

typedef void (^Done)(IOReturn, NSUInteger);
static bool box_answers;
static uint8_t box_refuses;   // the box answers with this refusal (0: with the command)
static uint8_t last_cmd[HID_REPORT_LEN];
static Done pending;       // the read the driver keeps queued
static NSMutableData *pending_buf;

// Deliver 64 bytes from the box on the driver's USB queue, as a completion is.
static void from_box(const uint8_t *report) {
    Done d = pending;
    pending = nil;
    if (!d) { printf("FAIL: the driver has no read queued\n"); exit(1); }
    memcpy(pending_buf.mutableBytes, report, HID_REPORT_LEN);
    d(kIOReturnSuccess, HID_REPORT_LEN);
}
// A report of the box's own: its USB IDs where a reply has its tag, then a length and MIDI-style messages.
static void box_sends(uint8_t type, uint8_t len, const uint8_t *messages) {
    uint8_t bytes[HID_REPORT_LEN] = {type, 0x1C, 0xC5, 0x00, 0x13, len};
    memcpy(bytes + 6, messages, len);
    const uint8_t *r = bytes;
    dispatch_sync(g_q, ^{ from_box(r); });
}
#define NOTES(...) do { const uint8_t m[] = { __VA_ARGS__ }; box_sends(SL2_REPORT_HIDI, sizeof m, m); } while (0)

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
        NSData *d = [NSData dataWithBytes:r length:sizeof r];
        dispatch_async(g_q, ^{ from_box(d.bytes); });
    }
    return YES;
}
- (BOOL)clearStallWithError:(NSError **)e { return YES; }
- (id)copyPipeWithAddress:(NSUInteger)a error:(NSError **)e { return [Standin new]; }
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)n error:(NSError **)e { return [NSMutableData dataWithLength:n]; }
- (io_service_t)ioService { return IO_OBJECT_NULL; }
- (const void *)configurationDescriptor { static int configured; return &configured; }
- (id)forwardingTargetForSelector:(SEL)s { printf("FAIL: the stand-in has no %s\n", sel_getName(s)); exit(1); }
@end

static int failed;
static void check(const char *what, bool ok) { printf("%s: %s\n", ok ? "PASS" : "FAIL", what); failed += !ok; }
static bool connect_standin(void) {
    g_hpipe_in = g_hpipe_out = nil;
    atomic_store(&g_hw_connected, false);   /* as a close leaves it */
    return usb_open_hid(false, NULL);
}

int main(void) { @autoreleasepool {
    mach_timebase_info(&g_tb);   /* as SL2_Initialize does */
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new];
    box_answers = true;
    check("the driver connects to the stand-in", connect_standin());

    // The four notes it knows, as the box's state dump has them: to the clients, the status follows, nothing logged.
    uint64_t queued = g_unsol_w;
    NOTES(0x91, 0x5C, 0x40, 0x81, 0x5D, 0x40, 0x91, 0x61, 0x40, 0x91, 0x60, 0x40);
    check("the four known notes: passed to clients, none logged", g_unsol_w - queued == 1 && lines == 0);
    check("and the status has them", g_st.thru[0] == 1 && g_st.thru[1] == 0 && g_st.phono[0] == 1 && g_st.ext_power == 2);
    NOTES(0x81, 0x60, 0x40);
    check("the power supply out: the status says so", g_st.ext_power == 1 && lines == 0);

    // Note 0x00, as firmware 2.00 sends it, in bursts: logged only in mid-stream.
    #define BURST() for (int i = 0; i < 40; i++) NOTES(0x81, 0x00, 0x00)
    #define OVERRUN_AT(running, ms_in) do { \
        g_overrun_last = 0; \
        atomic_store(&g_io_running, (running)); \
        atomic_store(&g_stream_since, mach_absolute_time() - (uint64_t)((ms_in) * ticks_per_ms())); \
        BURST(); \
    } while (0)
    queued = g_unsol_w;
    OVERRUN_AT(true, 30);
    check("note 0x00 as a stream starts: not logged", lines == 0);
    OVERRUN_AT(false, 60000);
    check("note 0x00 after it stops: not logged", lines == 0);
    OVERRUN_AT(true, 60000);
    check("note 0x00 in mid-stream: logged once for the burst", lines == 1 && strstr(line, "The box's input overran"));
    printf("      %s\n", line);
    check("and all of it goes to clients", g_unsol_w - queued == 120);
    usleep((OVERRUN_REST_MS + 50) * 1000);
    lines = 0;
    BURST();
    check("a second time: logged again", lines == 1);
    atomic_store(&g_io_running, false);
    NOTES(0x91, 0x5D, 0x40, 0x91, 0x62, 0x40);
    check("an unknown note, beside a known one", lines == 2 && strstr(line, "0x62 (91 62 40") && g_st.thru[1] == 1);

    // A report of a type it doesn't know.
    queued = g_unsol_w;
    const uint8_t m[] = { 0x55 };
    box_sends(0x44, 1, m);
    check("an unknown type is logged", lines == 3 && strstr(line, "a type the driver doesn't know: 0x44 (01 55 00 00 00 00 00 00, not passed on"));
    printf("      %s\n", line);
    box_sends(0x44, 1, m);
    check("a second of the same type isn't", lines == 3);
    check("neither goes to a client", g_unsol_w == queued);

    // A reply after hid_cmd gave up (150 ms), and a refusal: each has the command's tag.
    box_answers = false;
    uint8_t reply[HID_REPORT_LEN];
    __block struct { uint8_t b[HID_REPORT_LEN]; } late = {{0}};
    check("a command with no answer fails", !hid_cmd(SL2_CMD_VERSION, NULL, 0, reply, NULL));
    memcpy(late.b, last_cmd, 5);
    dispatch_sync(g_q, ^{ from_box(late.b); });
    late.b[0] = SL2_REJECTED;
    dispatch_sync(g_q, ^{ from_box(late.b); });
    check("its late reply isn't logged, nor a late refusal", lines == 3);

    // The same after a reconnect.
    box_answers = true;
    check("the driver connects again", connect_standin() && lines == 3);
    NOTES(0x91, 0x62, 0x40); NOTES(0x91, 0x62, 0x40); box_sends(0x44, 1, m); box_sends(0x44, 1, m);
    check("both are logged again, once each", lines == 5);
    check("and a command is still answered", hid_cmd(SL2_CMD_VERSION, NULL, 0, reply, NULL));
    box_refuses = 0xFE;
    check("a refusal of 0xFD to 0xFF, with the command's tag, refuses it", !hid_cmd(SL2_CMD_VERSION, NULL, 0, reply, NULL) && reply[0] == 0xFE);
    box_refuses = 0;
    static uint8_t zero_tag[HID_REPORT_LEN] = { 0x47 };   // a report type no box sends, its tag bytes zero (as the SL 3's are)
    dispatch_sync(g_q, ^{ from_box(zero_tag); });
    check("a report with a zero tag is the box's own: logged once as one", lines == 6);

    // Each of the driver's own properties is in the list the HAL reads: one left out can't be read or set by any client.
    AudioObjectPropertyAddress pa = { kAudioObjectPropertyCustomPropertyInfoList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioServerPlugInCustomPropertyInfo listed[16];
    UInt32 size = 0, got = 0;
    SL2_GetPropertyDataSize(NULL, kObjDevice, 0, &pa, 0, NULL, &size);
    check("the list fits the test's room for it", size <= sizeof listed);   /* else make `listed` bigger */
    SL2_GetPropertyData(NULL, kObjDevice, 0, &pa, 0, NULL, sizeof listed, &got, listed);
    const UInt32 own[] = { kSL2PropHIDCommand, kSL2PropStatus, kSL2PropUnsolQueue, kSL2PropMeters, kSL2PropAppDecks, kSL2PropInSafety };
    int there = 0;
    for (size_t i = 0; i < sizeof own / sizeof *own; i++) {
        AudioObjectPropertyAddress oa = { own[i], kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        for (UInt32 k = 0; k < got / sizeof *listed; k++) there += listed[k].mSelector == own[i] && SL2_HasProperty(NULL, kObjDevice, 0, &oa);
    }
    check("each of the driver's own properties is declared, once", size == got && there == sizeof own / sizeof *own && got == sizeof own / sizeof *own * sizeof *listed);

    // The rate (engine/rate.inc.m), owned by the host on the SL 2: the box's rate corrected in the settle check, by a reply of
    // any other rate (the stand-in's is 0 Hz); left alone when the box doesn't answer; a rate it hasn't refused by format.
    box_answers = true; g_sr = 48000.0; memset(last_cmd, 0, sizeof last_cmd);
    pthread_mutex_lock(&g_mutex); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the box at another rate: set back to the device's", last_cmd[0] == SL2_CMD_SET_RATE && last_cmd[5] == 0xBB && last_cmd[6] == 0x80);
    box_answers = false; memset(last_cmd, 0, sizeof last_cmd);
    pthread_mutex_lock(&g_mutex); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the box not saying: nothing set", last_cmd[0] == SL2_CMD_GET_RATE);
    box_answers = true;
    check("a rate the box hasn't: refused", request_sample_rate(96000.0) == kAudioDeviceUnsupportedFormatError &&
                                            config_change(kObjDevice, 96000) == kAudioHardwareBadObjectError && g_sr == 48000.0);

    // The other USB port's reports (port_report), as a two-port box sends them ([5]: the other port's index): the status
    // follows, clients get each, none is logged as unknown. The SL 2 has one port, so this is the shared code alone.
    static const uint8_t none[1];
    uint64_t q0 = g_unsol_w; int lines0 = lines;
    box_sends(0x49, 1, none);   // a computer came on port B
    bool came = g_st.port_b == 2 && other_computer_here();
    box_sends(0x43, 0, none);   // a packet from it
    box_sends(0x46, 1, none);   // it went
    check("the other port: a computer coming and going, and its packet, reach the status and the clients",
          came && g_st.port_b == 0 && !other_computer_here() && g_unsol_w - q0 == 3 && lines == lines0);

    // The decks (engine/deck.inc.m), from the SL 2's facts: a deck's command, and the log's list of them.
    box_answers = true;
    deck_write(1, true);
    bool on = last_cmd[0] == SL2_CMD_HIDI && last_cmd[5] == 0x03 && last_cmd[6] == 0x90 && last_cmd[7] == 0x5D && last_cmd[8] == 0;
    deck_write(0, false);
    bool off = last_cmd[0] == SL2_CMD_HIDI && last_cmd[5] == 0x03 && last_cmd[6] == 0x80 && last_cmd[7] == 0x5C && last_cmd[8] == 0;
    check("a deck's command: Note On (thru) or Off (USB) of its note, 0x5C + the deck", on && off);
    char list[64]; const uint8_t decks[2] = { 1, 0 };
    check("the decks in the log: \"left thru, right USB\"", !strcmp(deck_list(decks, list, sizeof list), "left thru, right USB"));
    // A client's deck command through the passthrough: the routing the driver knows follows it; another note doesn't.
    uint8_t usb_right[HID_REPORT_LEN] = { SL2_CMD_HIDI, 1, 0, 0, 0, 0x03, 0x80, 0x5D, 0x00 };
    uint8_t other[HID_REPORT_LEN]     = { SL2_CMD_HIDI, 1, 0, 0, 0, 0x03, 0x90, 0x61, 0x00 };
    g_routing_known[0] = g_routing_known[1] = 1; g_st.thru[0] = g_st.thru[1] = 1;
    deck_catch(usb_right); deck_catch(other);
    check("a client's deck is caught (right deck to USB), another note isn't", g_routing_known[0] == 1 && g_routing_known[1] == 0 &&
                                                                                g_st.thru[0] == 1 && g_st.thru[1] == 0);

    printf("test-reports: %s\n", failed ? "FAIL" : "PASS");
    return failed != 0;
} }
