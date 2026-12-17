// test-usb-faults.m — the driver against a stand-in box whose USB calls throw (make faulttest), and on a macOS without
// currentMicroframeWithTime:. The driver's own source; the stand-in is put where the opened device and interfaces go, and
// no box is looked for (IOServiceMatching gives nothing), so it needs none and opens none.
//   1. Each USB call the driver makes under g_mutex throws in turn, from each way in: the mutex is free afterwards, the
//      caller is told, nothing of the box is still held, and the next stream starts.
//   2. GetZeroTimeStamp: a boundary has one host time, whenever it is asked for, while the clock's rate is being corrected.
//   3. Playback after a long stall: the schedule restarts in the middle of a gap in capture, and what was missed before it
//      isn't counted as sent too little.
//   4. An app's own decks (kSL2PropAppDecks): put back as it left them before its stream, left alone as it starts and stops, and on
//      thru again when it has gone; and any other app's go to USB audio and back, as before.
//   5. The USB clock from frame numbers: against the stand-in's own frames, whose start is known.
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOUSBHost/IOUSBHost.h>
#include <stdio.h>
#define IOServiceMatching(name) NULL
#include "SL2Device.m"
#undef IOServiceMatching

typedef void (^Done)(IOReturn, NSUInteger);
static const char *throw_at = "";   // the method that throws
static int thrown;                  // how often it did
static bool frames_stuck;           // the frame number never changes
static int thru_sent;               // thru commands sent to the box
static uint64_t frame_zero;         // host time at which the stand-in's frame 1000 starts

static void maybe_throw(SEL s) {
    if (strcmp(sel_getName(s), throw_at)) return;
    thrown++;
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"unrecognized selector (the test's)" userInfo:nil];
}

@interface Standin : NSObject
@end
@implementation Standin
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b completionTimeout:(NSTimeInterval)t error:(NSError **)e completionHandler:(Done)h { maybe_throw(_cmd); return YES; }
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b transactionList:(void *)l transactionListCount:(NSUInteger)n firstFrameNumber:(uint64_t)f
                         options:(NSUInteger)o error:(NSError **)e completionHandler:(id)h { maybe_throw(_cmd); return YES; }
- (BOOL)sendIORequestWithData:(NSMutableData *)b bytesTransferred:(NSUInteger *)n completionTimeout:(NSTimeInterval)t error:(NSError **)e {
    maybe_throw(_cmd);
    const uint8_t *c = b.bytes;
    if (c[0] == SL2_CMD_HIDI && (c[7] == SL2_NOTE_THRU_DECK1 || c[7] == SL2_NOTE_THRU_DECK1 + 1)) thru_sent++;
    return NO;
}
- (BOOL)clearStallWithError:(NSError **)e { maybe_throw(_cmd); return YES; }
- (BOOL)abortWithError:(NSError **)e { maybe_throw(_cmd); return YES; }
- (BOOL)selectAlternateSetting:(NSUInteger)a error:(NSError **)e { maybe_throw(_cmd); return YES; }
- (void)destroy { maybe_throw(_cmd); }
- (id)copyPipeWithAddress:(NSUInteger)a error:(NSError **)e { maybe_throw(_cmd); return [Standin new]; }
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)n error:(NSError **)e { maybe_throw(_cmd); return [NSMutableData dataWithLength:n]; }
- (uint64_t)frameNumberWithTime:(uint64_t *)t {
    maybe_throw(_cmd);
    uint64_t now = mach_absolute_time();
    if (t) *t = now;
    return 1000 + (frames_stuck ? 0 : (uint64_t)((double)(now - frame_zero) / ticks_per_ms()));
}
- (io_service_t)ioService { return IO_OBJECT_NULL; }
- (const void *)interfaceDescriptor { return NULL; }
- (const void *)configurationDescriptor { return NULL; }
- (BOOL)configureWithValue:(NSUInteger)v matchInterfaces:(BOOL)m error:(NSError **)e { maybe_throw(_cmd); return YES; }
- (id)forwardingTargetForSelector:(SEL)s { printf("FAIL: the stand-in has no %s\n", sel_getName(s)); exit(1); }
@end

static int failed;
static void check(bool ok, const char *what, const char *where) {
    printf("%s: %s%s%s\n", ok ? "PASS" : "FAIL", what, *where ? ": " : "", where);
    failed += !ok;
}
static bool unlocked(pthread_mutex_t *m) {
    if (pthread_mutex_trylock(m)) return false;
    pthread_mutex_unlock(m);
    return true;
}
static bool all_unlocked(void) { return unlocked(&g_mutex) && unlocked(&g_hid_mtx) && unlocked(&g_hout_mtx) && unlocked(&g_reply_mtx); }
static bool nothing_held(void) {
    return !g_dev && !g_hid && !g_play && !g_cap && !g_hpipe_in && !g_hpipe_out && !g_cpipe && !g_ppipe && !g_dp_data[0] &&
           !g_cap_xf[0].buf && !atomic_load(&g_io_running) && !atomic_load(&g_hw_connected);
}
// A box to open: the device and its interfaces, as find_sl2_service and usb_open_interface would leave them.
static void plug_in(void) {
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new]; g_play = (id)[Standin new]; g_cap = (id)[Standin new];
    g_hpipe_in = g_hpipe_out = nil;
    g_has_microframes = false;
    atomic_store(&g_box_present, true);
}
static bool stream_runs(void) {
    throw_at = "";
    plug_in();
    bool ok = SL2_StartIO(NULL, kObjDevice, 7) == 0 && atomic_load(&g_io_running);
    return SL2_StopIO(NULL, kObjDevice, 7) == 0 && ok && !atomic_load(&g_io_running);
}

int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    mach_timebase_info(&g_tb);   /* as SL2_Initialize does */
    frame_zero = mach_absolute_time();
    g_hotplug_q = dispatch_queue_create("test.hotplug", DISPATCH_QUEUE_SERIAL);
    check(stream_runs(), "a stream starts and stops on the stand-in", "");

    // Starting a stream.
    const char *start[] = { "clearStallWithError:", "copyPipeWithAddress:error:", "ioDataWithCapacity:error:", "selectAlternateSetting:error:",
        "frameNumberWithTime:", "enqueueIORequestWithData:completionTimeout:error:completionHandler:",
        "enqueueIORequestWithData:transactionList:transactionListCount:firstFrameNumber:options:error:completionHandler:" };
    for (size_t i = 0; i < sizeof start / sizeof *start; i++) {
        plug_in();
        throw_at = start[i]; thrown = 0;
        OSStatus st = SL2_StartIO(NULL, kObjDevice, 7);
        check(thrown && st != 0 && g_io_clients == 0 && all_unlocked() && nothing_held(), "StartIO fails and lets go of everything", start[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // Stopping one, and the box going.
    const char *stop[] = { "abortWithError:", "selectAlternateSetting:error:", "destroy" };
    for (size_t i = 0; i < sizeof stop / sizeof *stop; i++) {
        throw_at = "";
        plug_in();
        bool ran = SL2_StartIO(NULL, kObjDevice, 7) == 0;
        throw_at = stop[i]; thrown = 0;
        SL2_StopIO(NULL, kObjDevice, 7);
        check(ran && thrown && g_io_clients == 0 && all_unlocked() && nothing_held(), "StopIO ends and lets go of everything", stop[i]);
        throw_at = "";
        plug_in();
        ran = SL2_StartIO(NULL, kObjDevice, 7) == 0;
        throw_at = stop[i]; thrown = 0;
        pthread_mutex_lock(&g_mutex); usb_close_all(); g_io_clients = 0; pthread_mutex_unlock(&g_mutex);
        check(ran && thrown && all_unlocked() && nothing_held(), "an unplug ends and lets go of everything", stop[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // A command to the box: that call alone fails.
    plug_in();
    throw_at = "sendIORequestWithData:bytesTransferred:completionTimeout:error:"; thrown = 0;
    pthread_mutex_lock(&g_mutex);
    uint8_t reply[HID_REPORT_LEN];
    bool answered = usb_ensure_hid() && hid_cmd(SL2_CMD_VERSION, NULL, 0, reply, NULL);
    pthread_mutex_unlock(&g_mutex);
    check(thrown && !answered && all_unlocked() && g_dev, "a command that throws fails by itself", throw_at);
    check(stream_runs(), "  and the next stream starts", "");

    // The other ways in: connecting, and a rate change in mid-stream.
    plug_in();
    throw_at = "copyPipeWithAddress:error:"; thrown = 0;
    connect_box(CONNECT_TRIES - 1);
    check(thrown && all_unlocked() && nothing_held(), "connecting fails and lets go of everything", throw_at);
    throw_at = "";
    plug_in();
    bool ran = SL2_StartIO(NULL, kObjDevice, 7) == 0;
    throw_at = "destroy"; thrown = 0;
    SL2_PerformDeviceConfigurationChange(NULL, kObjDevice, g_sr == 44100 ? 48000 : 44100, NULL);
    check(ran && thrown && all_unlocked() && nothing_held(), "a rate change in mid-stream lets go of everything", throw_at);
    SL2_StopIO(NULL, kObjDevice, 7);
    check(stream_runs(), "  and the next stream starts", "");

    // The timeline as the HAL reads it, over 1.5 s: the rate corrected every 10 ms, by as much as clk_track may (0.5%).
    clk_reset();
    Float64 zs = -1, ns; UInt64 zh = 0, nh, seed; int moved = 0, back = 0, bounds = 0, asked = 0; double gap = 0;
    for (uint64_t t0 = mach_absolute_time(), fixed = t0; (double)(mach_absolute_time() - t0) < 1500 * ticks_per_ms(); asked++) {
        if ((double)(mach_absolute_time() - fixed) > 10 * ticks_per_ms()) {
            fixed = mach_absolute_time();
            uint64_t ts = fixed - (uint64_t)(5 * ticks_per_ms());   // a capture handler's bus time is some ms ago
            clk_set(ts, clk_sample_at(ts), nominal_tpf() * (1 + 0.005 * ((asked % 3) - 1)), false);
        }
        SL2_GetZeroTimeStamp(NULL, kObjDevice, 0, &ns, &nh, &seed);
        if (ns < zs || nh > mach_absolute_time()) back++;
        if (ns == zs && nh != zh) moved++;
        if (ns > zs && zs >= 0) { bounds++; double e = fabs((double)(nh - zh) / (ZTS_PERIOD_FRAMES * nominal_tpf()) - 1); if (e > gap) gap = e; }
        zs = ns; zh = nh;
    }
    printf("      asked %d times over %d boundaries\n", asked, bounds);
    check(bounds >= 3 && !moved && !back && gap <= 0.0051, "a boundary of the timeline keeps its host time while the rate changes", "");

    // A stall: capture stops at frame 880, the schedule restarts at 1000, capture is back at 1004. The driver sends what the box
    // takes, so the sent count and the captured one have to agree from there on.
    g_dp_started = true;
    dp_anchor(1000);
    long sent = 0;
    double off = 0;
    for (uint64_t f = 1000; f < 1040; f++) {
        for (int k = 0; k < PLAY_PKTS; k++) sent += dp_packet_frames();
        DPEntry *e = &g_dp_sched[f & (DP_SCHED_N - 1)];
        e->sent_cum = (uint64_t)sent;
        atomic_store(&e->frame, f);
        int ms = (int)(g_sr / 1000);
        if (f == 1004) dp_track_capture(f, ms, 124, 124 * (uint64_t)ms);
        if (f > 1004) dp_track_capture(f, ms, 0, 0);
        if (f >= 1004 && fabs(g_dp_err) > off) off = fabs(g_dp_err);
    }
    printf("      sent and captured at most %.0f samples apart\n", off);
    check(off < 60, "after a stall, what was missed before playback restarted isn't made up for", "");
    g_dp_started = false;
    dp_release();

    // The decks. thru_sent counts the commands to them; the stand-in takes none, but the driver notes what it set.
    AudioObjectPropertyAddress da = { kSL2PropAppDecks, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    int one = 1;
    CFNumberRef yes = CFNumberCreate(NULL, kCFNumberIntType, &one);
    #define DECKS(l, r) (g_st.thru[0] == (l) && g_st.thru[1] == (r))
    #define ASK() SL2_SetPropertyData(NULL, kObjDevice, 1, &da, 0, NULL, sizeof yes, &yes)
    #define REST() usleep((STOP_WAIT_MS + 300) * 1000)
    throw_at = "";
    plug_in();
    usb_ensure_hid();
    set_usb_switches(false);
    ASK();
    check(DECKS(0, 0) && g_app_live, "an app's decks, the first time: USB audio before it streams", "");
    thru_sent = 0;
    bool went = SL2_StartIO(NULL, kObjDevice, 7) == 0;
    check(went && DECKS(0, 0) && thru_sent == 0, "its stream starts: nothing is sent to the decks", "");
    g_st.thru[0] = 1;   // the app puts its left deck on thru
    SL2_StopIO(NULL, kObjDevice, 7);
    check(DECKS(1, 0), "it stops: the decks stay for now", "");
    plug_in(); usb_ensure_hid(); went = SL2_StartIO(NULL, kObjDevice, 7) == 0;
    check(went && DECKS(1, 0), "it starts again at once: still its own", "");
    SL2_StopIO(NULL, kObjDevice, 7);
    plug_in(); usb_ensure_hid(); REST();
    check(DECKS(1, 1) && !g_app_live, "it has gone: both decks on thru", "");
    plug_in(); usb_ensure_hid(); went = SL2_StartIO(NULL, kObjDevice, 8) == 0;
    check(went && DECKS(0, 0), "another app streams: both on USB audio", "");
    ASK();
    check(DECKS(0, 0), "asked for while something streams: the decks are left alone", "");
    SL2_StopIO(NULL, kObjDevice, 8);
    plug_in(); usb_ensure_hid(); REST();
    check(DECKS(1, 1), "it stops: both on thru", "");
    ASK();
    check(DECKS(1, 0), "the first app again: its decks as it left them, left on thru and right on USB audio", "");
    usleep((RESUME_WAIT_MS + 400) * 1000);
    check(DECKS(1, 1) && !g_app_live, "and it starts no stream: both on thru after a while", "");
    ASK();
    check(DECKS(1, 0), "which doesn't change what it left", "");
    CFRelease(yes);

    // The clock from frame numbers. The error: where the driver thinks the bus is, against where the stand-in's is, over 2 s
    // of refreshing as a stream does, at every point of a frame. Within half of the early read's wait (CAP_SETTLE_UF).
    throw_at = "";
    plug_in();
    g_fn_edge_at = 0;
    dp_ref_refresh();
    double worst = 0, limit = CAP_SETTLE_UF / 8.0 / 2;
    for (int i = 0; i < 6000; i++) {
        usleep(300);
        dp_ref_refresh();
        uint64_t now = mach_absolute_time();
        double err = fabs(dp_frame_at(now) - (1000 + (double)(now - frame_zero) / ticks_per_ms()));
        if (err > worst) worst = err;
    }
    printf("      at most %.4f ms out\n", worst);
    check(g_fn_edge_at && worst < limit, "the USB clock from frame numbers is within 0.0625 ms", "");
    frames_stuck = true;
    plug_in();
    check(SL2_StartIO(NULL, kObjDevice, 7) != 0 && all_unlocked() && !atomic_load(&g_io_running), "a frame number that never changes: no stream, and an error", "");
    frames_stuck = false;
    check(stream_runs(), "  and the next stream starts", "");

    printf("test-usb-faults: %s\n", failed ? "FAIL" : "PASS");
    fflush(stdout);
    _exit(failed != 0);   // a thru restore may still be waiting on the hot-plug queue
} }
