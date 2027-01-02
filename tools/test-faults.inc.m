/* tools/test-faults.inc.m: the driver against a stand-in box whose USB calls throw or are refused (make faulttest), and on a macOS
   without currentMicroframeWithTime:. The same in the four drivers (tools/shared.txt). Each driver's
   tools/test-usb-faults.m defines DRIVER_SOURCE (its plug-in's source), DRIVER(fn) (its entry points' names),
   PROP_APP_DECKS and PROP_IN_SAFETY (its custom properties), declares box_cases (its own cases, run last), and includes
   this file; it has box_slot too (a capture packet of its box's). The driver's own source is built in, with the stand-in
   put where the opened device and interfaces go, and no box is looked for (IOServiceMatching gives nothing, unless a case
   says a device is attached), so it needs none and opens none. What it covers:
     1. Each USB call the driver makes under g_mutex throws in turn, from each way in: the mutex is free afterwards, the
        caller is told, nothing of the box is still held, and the next stream starts.
     2. GetZeroTimeStamp: a boundary has one host time, whenever it is asked for, while the clock's rate is being
        corrected.
     3. Playback after a long stall: the schedule restarts in the middle of a gap in capture, and what was missed before
        it isn't counted as sent too little. And the box's playback reserve, in a stream's first packets.
     4. The decks' thru (a box with decks): set by the first stream and by the end of the last, and by nothing in between:
        a second app, a brief stop, a rate change, a replug. Serato's as it left them (PROP_APP_DECKS), over a restart of
        the Mac too, and over the openings Serato DJ Pro 2.5.5 makes.
     5. The input safety offset on a USB 2 (EHCI) controller: the driver's choice, somebody's own, and the early read off where it's wrong.
     6. The USB clock from frame numbers: against the stand-in's own frames, whose start is known.
     7. A removal arriving while the box closes: the box's identity (g_dev_regid) is gone before it is marked
        disconnected. And a box that restarts while idle stays listed.
     8. USB calls refused in the ordinary way (an error, no exception) as the box is opened: the open fails there, says so
        and lets go; or keeps the device, where only its HID interface is still to come. And as a stream starts: the
        streaming setting of either audio interface.
     9. A stream whose second capture transfer comes wrong, or whose every transfer does (start_cases, which box_cases calls
        at each of the box's rates).
    10. The memory of the USB buffers gone while the driver still holds them, as macOS 12 to 14 takes it away when the box goes:
        as the box is opened, as a stream starts, and in mid-stream, under every reader and writer of a buffer. */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOUSBHost/IOUSBHost.h>
#import <objc/runtime.h>
#include <signal.h>
#include <stdio.h>
#include <sys/mman.h>
// A registry search finds nothing, unless a case says how many devices are attached (attached): then it gives them on an
// iterator of its own (2), once (the search after it, for the box to open, finds none).
static int attached;
#define IOServiceMatching(name) (attached ? CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, \
                                                                       &kCFTypeDictionaryValueCallBacks) : NULL)
static kern_return_t matching_services(mach_port_t p, CFDictionaryRef m, io_iterator_t *it) { CFRelease(m); *it = 2; return KERN_SUCCESS; }
#define IOServiceGetMatchingServices matching_services
static int services;   // how many the next notification's iterator has
// The box's HID interface among the device's own (iterator 3), for a case that has the driver look for it: not there yet,
// there, or held by another driver. main sets its number.
static enum { HID_ABSENT, HID_THERE, HID_HELD } hid_intf;
static int hid_ifnum, hid_asked;
static kern_return_t child_services(io_registry_entry_t e, const char *plane, io_iterator_t *it) {
    hid_asked = 0; *it = 3; return KERN_SUCCESS;
}
#define IORegistryEntryGetChildIterator child_services
static io_service_t next_service(io_iterator_t i) {
    if (i == 3) return hid_intf != HID_ABSENT && !hid_asked++ ? (io_service_t)1 : IO_OBJECT_NULL;
    if (i == 2) return attached > 0 ? attached--, (io_service_t)1 : IO_OBJECT_NULL;
    return services > 0 ? services--, (io_service_t)1 : IO_OBJECT_NULL;
}
#define IOIteratorNext next_service
#define IOObjectConformsTo(o, class) ((void)(o), !strcmp((class), "IOUSBHostInterface"))
static uint64_t services_regid;   // the registry entry ID the iterator's services have (0: none to read)
static kern_return_t service_regid(io_registry_entry_t e, uint64_t *id) {
    if (!services_regid) return KERN_INVALID_ARGUMENT;
    *id = services_regid;
    return KERN_SUCCESS;
}
#define IORegistryEntryGetRegistryEntryID service_regid
static int services_bcd;   // the bcdDevice the iterator's services have (-1: none to read); main starts it at the firmware's
static int services_vid, services_pid;   // their vendor and product IDs; main starts them at the box's
static bool services_named;   // they have a USB Product Name, as a box running its firmware does; main starts it true
/* A property the caller owns, as IORegistryEntryCreateCFProperty's: CF_RETURNS_RETAINED tells the static analyzer, as this
   name, without Create, doesn't. */
static CF_RETURNS_RETAINED CFTypeRef service_property(io_registry_entry_t e, CFStringRef key, CFAllocatorRef a, IOOptionBits o) {
    if (CFEqual(key, CFSTR("bInterfaceNumber"))) return CFNumberCreate(NULL, kCFNumberIntType, &hid_ifnum);
    if (CFEqual(key, CFSTR("UsbExclusiveOwner"))) return hid_intf == HID_HELD ? CFRetain(CFSTR("another driver")) : NULL;
    if (CFEqual(key, CFSTR("USB Product Name"))) return services_named ? CFRetain(CFSTR("stand-in")) : NULL;
    if (CFEqual(key, CFSTR("bcdDevice")) && services_bcd >= 0) return CFNumberCreate(NULL, kCFNumberIntType, &services_bcd);
    if (CFEqual(key, CFSTR("idVendor"))) return CFNumberCreate(NULL, kCFNumberIntType, &services_vid);
    if (CFEqual(key, CFSTR("idProduct"))) return CFNumberCreate(NULL, kCFNumberIntType, &services_pid);
    return IORegistryEntryCreateCFProperty(e, key, a, o);
}
#define IORegistryEntryCreateCFProperty service_property
#define IOObjectRelease(o) ((void)(o))
// Every atomic_store the driver makes is seen first (at_store), so the test can look at the moment between two of them.
#include <stdatomic.h>
static void at_store(const volatile void *obj, bool zero);
#undef atomic_store
#define atomic_store(obj, v) (at_store((const volatile void *)(obj), (v) == 0), atomic_store_explicit((obj), (v), memory_order_seq_cst))
// The log, counted: lines the driver logs by their reason alone (LOG("%{public}s", why)) that say thru was restored, and
// the lines for a device with the box's IDs that is neither its firmware nor its loader; and those that say a USB call was
// refused, or a buffer not allocated.
#include <os/log.h>
#include <stdarg.h>
static int restored_lines, unknown_lines, refused_lines;
static char faults_logged[64];        // the packets the driver's last line at a stream's stop says failed: "damaged counted, missed counted"
static char refused_setting[16];   // the interface whose streaming setting the last of those names
static void keep(const char *fmt, ...) {
    if (strstr(fmt, "was refused") || strstr(fmt, "buffer allocation failed")) refused_lines++;
    if (strstr(fmt, "neither its firmware nor its loader")) unknown_lines++;
    if (strstr(fmt, "streaming setting was refused")) {
        va_list which;
        va_start(which, fmt);
        snprintf(refused_setting, sizeof refused_setting, "%s", va_arg(which, const char *));
        va_end(which);
    }
    if (strstr(fmt, "packets that failed")) {
        va_list f;
        va_start(f, fmt);
        unsigned n[4];
        for (int i = 0; i < 4; i++) n[i] = va_arg(f, unsigned);
        va_end(f);
        snprintf(faults_logged, sizeof faults_logged, "%u %u, %u %u", n[0], n[1], n[2], n[3]);
    }
    const char *rest = strstr(fmt, "] ");   /* after the driver's "[SLn] " */
    if (!rest || strcmp(rest, "] %{public}s")) return;
    va_list a;
    va_start(a, fmt);
    const char *why = va_arg(a, const char *);
    va_end(a);
    if (strstr(why, "thru restored")) restored_lines++;
}
#undef os_log
#define os_log(log, fmt, ...) keep(fmt, ##__VA_ARGS__)
// The driver's own mappings of its USB buffers (engine/io-buffer.inc.m), counted: each one made is let go of once the buffer is.
#include <mach/mach_vm.h>
static _Atomic int views;       // made and not let go of
static _Atomic int views_made;  // made in all
static kern_return_t map_view(vm_map_t t, mach_vm_address_t *at, mach_vm_size_t n, mach_vm_offset_t mask, int flags, vm_map_t from,
                              mach_vm_address_t src, boolean_t copy, vm_prot_t *now, vm_prot_t *most, vm_inherit_t i) {
    kern_return_t kr = mach_vm_remap(t, at, n, mask, flags, from, src, copy, now, most, i);
    if (kr == KERN_SUCCESS) { atomic_fetch_add(&views, 1); atomic_fetch_add(&views_made, 1); }
    return kr;
}
static kern_return_t unmap_view(vm_map_t t, mach_vm_address_t at, mach_vm_size_t n) {
    kern_return_t kr = mach_vm_deallocate(t, at, n);
    if (kr == KERN_SUCCESS) atomic_fetch_sub(&views, 1);
    return kr;
}
#define mach_vm_remap map_view
#define mach_vm_deallocate unmap_view
#include DRIVER_SOURCE
#undef IOServiceMatching

typedef void (^Done)(IOReturn, NSUInteger);
static const char *throw_at = "";   // the method that throws
static int thrown;                  // how often it did
static bool frames_stuck;           // the frame number never changes
static int frame_asks;              // calls of frameNumberWithTime:
static dispatch_semaphore_t frame_held, frame_go;   // set, the next of them says it has come, and waits to be let go
static int thru_sent;               // thru commands sent to the box
static uint64_t seed_at_start;      // the timeline's number for the HAL as a stream's interfaces were last claimed
static uint64_t frame_zero;         // host time at which the stand-in's frame 1000 starts
static Done pending;                // the driver's queued read on the box's report pipe: its completion, for the test to run
static NSMutableData *pending_buf;  // its buffer
static __weak id pending_pipe;      // the pipe that read is queued on: aborting another leaves it
static bool other_port;             // the box says a computer is on its other USB port (0x45)
static bool port_silent;            // the box doesn't answer who is on its ports (0x45)
static bool decks_lost;             // the box's next answer reports every deck on USB audio, as its state read would
static bool decks_refused;          // the box refuses deck commands (no answer); it takes them otherwise
static uint64_t refuse_ahead;       // the capture pipe refuses a request further ahead than this many frames (0: none)
static int cap_ok, cap_refused;     // capture requests the stand-in took, and refused
static uint64_t refuse_play_ahead;  // the playback pipe refuses a request further ahead than this many frames (0: none)
static int play_ok, play_refused;   // playback requests the stand-in took (their frames in play_f), and refused
static uint64_t play_f[512];
static int cmds_sent;               // commands sent to the box
static uint8_t cmd_log[64];         // the first commands sent since cmds_sent was cleared
static bool cmd_deck[64];           // and whether each set a deck (is_deck_cmd)
static const char *refuse_at = "";  // the method that is refused (an error, no exception)
static int refuse_nth, refuse_n;    // from which of its calls on, and how many of them
static int refuse_calls;            // its calls so far
static bool configured;             // the device has a configuration already
static bool device_gone;            // the box has gone: macOS refuses every request, and its buffers' memory is gone
static int gone_at_cmd;             // the command, counted from here on, at which it goes (0: none)
static int gone_at_buffer;          // the buffer, counted from here on, that it goes as soon as it has given (0: none)

static void maybe_throw(SEL s) {
    if (strcmp(sel_getName(s), throw_at)) return;
    thrown++;
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"unrecognized selector (the test's)" userInfo:nil];
}

static void arm_refusal(const char *method, int nth, int n) {
    refuse_at = method; refuse_nth = nth; refuse_n = n; refuse_calls = refused_lines = 0;
}
static bool refused(SEL s, NSError **e) {
    if (!device_gone && (strcmp(sel_getName(s), refuse_at) || ++refuse_calls < refuse_nth || refuse_calls >= refuse_nth + refuse_n)) return false;
    if (e) *e = [NSError errorWithDomain:NSOSStatusErrorDomain code:kIOReturnNotResponding userInfo:nil];
    return true;
}

/* A buffer as IOUSBHost gives one: pages that macOS maps into the process, and on macOS 12 to 14 takes out again as the box
   goes, whoever still holds the object (memory_goes). */
typedef struct Pages { void *at; size_t bytes; struct Pages *next, **link; } Pages;
static Pages *mapped;   // every buffer's that is still held
static pthread_mutex_t mapped_mtx = PTHREAD_MUTEX_INITIALIZER;
@interface KernelBuffer : NSMutableData
@end
@implementation KernelBuffer { Pages *pages; NSUInteger length; }
- (instancetype)initWithLength:(NSUInteger)n {
    if (!(self = [super init])) return nil;
    length = n;
    pages = calloc(1, sizeof *pages);
    pages->bytes = (n + vm_page_mask) & ~(size_t)vm_page_mask;
    pages->at = mmap(NULL, pages->bytes, PROT_READ | PROT_WRITE, MAP_ANON | MAP_SHARED, -1, 0);
    pthread_mutex_lock(&mapped_mtx);
    pages->next = mapped; pages->link = &mapped;
    if (mapped) mapped->link = &pages->next;
    mapped = pages;
    pthread_mutex_unlock(&mapped_mtx);
    return self;
}
- (void)dealloc {
    pthread_mutex_lock(&mapped_mtx);
    *pages->link = pages->next;
    if (pages->next) pages->next->link = pages->link;
    pthread_mutex_unlock(&mapped_mtx);
    munmap(pages->at, pages->bytes);
    free(pages);
}
- (NSUInteger)length { return length; }
- (const void *)bytes { return pages->at; }
- (void *)mutableBytes { return pages->at; }
@end
static void memory_goes(void) {
    device_gone = true;
    pthread_mutex_lock(&mapped_mtx);
    for (Pages *p = mapped; p; p = p->next)   // nothing else may come to be at these addresses, so that touching one is always caught
        mmap(p->at, p->bytes, PROT_NONE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
    pthread_mutex_unlock(&mapped_mtx);
}
// Touching memory that is gone ends the process, as it ends coreaudiod's host for the driver: the test says where.
static const char *touching = "a case before the memory goes";
static void touched(int sig) {
    char line[256];
    int n = snprintf(line, sizeof line, "FAIL: the driver touched a USB buffer whose memory was gone (signal %d): %s\n", sig, touching);
    write(STDOUT_FILENO, line, (size_t)n);
    _exit(1);
}

// A command that sets a deck's routing, by the driver's deck facts (engine/deck.inc.m).
static bool is_deck_cmd(const uint8_t *c) {
#ifdef DECK_CMD
    if (c[0] != DECK_CMD) return false;
#if DECK_RANGE
    return true;
#else
    int d = c[5 + DECK_AT] - DECK_BASE;
    return d >= 0 && d % DECK_STRIDE == 0 && d / DECK_STRIDE < NDECKS;
#endif
#else
    (void)c;
    return false;
#endif
}

@interface Standin : NSObject
@end
@implementation Standin
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b completionTimeout:(NSTimeInterval)t error:(NSError **)e completionHandler:(Done)h {
    maybe_throw(_cmd);
    if (refused(_cmd, e)) return NO;
    if ((id)self == (id)g_hpipe_in) { pending_buf = b; pending = h; pending_pipe = self; }
    return YES;
}
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b transactionList:(void *)l transactionListCount:(NSUInteger)n firstFrameNumber:(uint64_t)f
                         options:(NSUInteger)o error:(NSError **)e completionHandler:(id)h {
    maybe_throw(_cmd);
    if (device_gone) return !refused(_cmd, e);
    if ((id)self == (id)g_ppipe) {
        if (refuse_play_ahead && f > [self frameNumberWithTime:NULL] + refuse_play_ahead) {
            play_refused++;
            if (e) *e = [NSError errorWithDomain:NSOSStatusErrorDomain code:kIOReturnBadArgument userInfo:nil];
            return NO;
        }
        if (play_ok < 512) play_f[play_ok] = f;
        play_ok++;
        return YES;
    }
    if ((id)self != (id)g_cpipe) return YES;
    if (refuse_ahead && f > [self frameNumberWithTime:NULL] + refuse_ahead) {
        cap_refused++;
        if (e) *e = [NSError errorWithDomain:NSOSStatusErrorDomain code:kIOReturnBadArgument userInfo:nil];
        return NO;
    }
    cap_ok++;
    return YES;
}
- (BOOL)sendIORequestWithData:(NSMutableData *)b bytesTransferred:(NSUInteger *)n completionTimeout:(NSTimeInterval)t error:(NSError **)e {
    maybe_throw(_cmd);
    if (gone_at_cmd && !--gone_at_cmd) memory_goes();
    if (device_gone) { cmds_sent++; return !refused(_cmd, e); }
    const uint8_t *c = b.bytes;
    if (cmds_sent < (int)sizeof cmd_log) { cmd_log[cmds_sent] = c[0]; cmd_deck[cmds_sent] = is_deck_cmd(c); }
    cmds_sent++;
    if (is_deck_cmd(c)) thru_sent++;
#ifdef DECK_CMD
    if (decks_lost) { decks_lost = false; for (int d = 0; d < NDECKS; d++) deck_reported(d, false); }
#endif
    bool deck = is_deck_cmd(c) && !decks_refused;
    if ((c[0] != CMD_PORT_STATUS || port_silent) && !deck) return NO;
    // Who is on the box's ports: this Mac on port A, and a computer on the other if other_port; or a deck taken (its tag
    // back). The reply comes on the queued read, as the box's does; every other command is refused.
    uint8_t r[HID_REPORT_LEN] = {0};
    memcpy(r, c, 5);
    if (!deck) { r[5] = 0; r[6] = other_port; }
    NSData *d = [NSData dataWithBytes:r length:sizeof r];
    dispatch_async(g_q, ^{
        Done h = pending; pending = nil;
        if (!h) return;
        memcpy(pending_buf.mutableBytes, d.bytes, HID_REPORT_LEN);
        h(kIOReturnSuccess, HID_REPORT_LEN);
    });
    return YES;
}
- (BOOL)clearStallWithError:(NSError **)e { maybe_throw(_cmd); return !refused(_cmd, e); }
- (BOOL)abortWithError:(NSError **)e { maybe_throw(_cmd); if (pending_pipe == self) pending = nil; return YES; }
- (BOOL)selectAlternateSetting:(NSUInteger)a error:(NSError **)e {
    maybe_throw(_cmd);
    if (refused(_cmd, e)) return NO;
#if !RATE_FIXED
    if (a) seed_at_start = atomic_load(&g_zts_seed);   // for the rate change's new timeline
#endif
    return YES;
}
- (void)destroy { maybe_throw(_cmd); }
- (id)copyPipeWithAddress:(NSUInteger)a error:(NSError **)e { maybe_throw(_cmd); return refused(_cmd, e) ? nil : [Standin new]; }
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)n error:(NSError **)e {
    maybe_throw(_cmd);
    if (refused(_cmd, e)) return nil;
    NSMutableData *d = [[KernelBuffer alloc] initWithLength:n];
    if (gone_at_buffer && !--gone_at_buffer) memory_goes();
    return d;
}
- (uint64_t)frameNumberWithTime:(uint64_t *)t {
    maybe_throw(_cmd);
    frame_asks++;
    dispatch_semaphore_t held = frame_held;
    if (held) { frame_held = nil; dispatch_semaphore_signal(held); dispatch_semaphore_wait(frame_go, DISPATCH_TIME_FOREVER); }
    uint64_t now = mach_absolute_time();
    if (t) *t = now;
    return 1000 + (frames_stuck ? 0 : (uint64_t)((double)(now - frame_zero) / ticks_per_ms()));
}
- (io_service_t)ioService { return IO_OBJECT_NULL; }
- (const void *)interfaceDescriptor { return NULL; }
- (const void *)configurationDescriptor {
    static const IOUSBConfigurationDescriptor cfg;
    return configured && (id)self == (id)g_dev ? &cfg : NULL;
}
- (BOOL)configureWithValue:(NSUInteger)v matchInterfaces:(BOOL)m error:(NSError **)e {
    maybe_throw(_cmd);
    if (refused(_cmd, e)) return NO;
    configured = v != 0;
    if (hid_intf == HID_HELD) hid_intf = HID_THERE;   // new interfaces, offered to nobody
    return YES;
}
- (id)forwardingTargetForSelector:(SEL)s { printf("FAIL: the stand-in has no %s\n", sel_getName(s)); exit(1); }
@end

// Opening the box's HID interface (IOUSBHostInterface's own init, replaced in main): a stand-in for it, unless another
// driver holds it.
static id open_intf(id __attribute__((ns_consumed)) self, SEL s, io_service_t svc, NSUInteger o, dispatch_queue_t q, NSError **e, id h)
    __attribute__((ns_returns_retained)) {
    if (hid_intf == HID_THERE) return [Standin new];
    if (e) *e = [NSError errorWithDomain:NSOSStatusErrorDomain code:kIOReturnExclusiveAccess userInfo:nil];
    return nil;
}

// macOS's side: the plug-in's storage (one number, -1: none), and nobody to tell of changes.
static int stored = -1;
static bool store_fails;   // the next writes to storage fail
static OSStatus host_copy(AudioServerPlugInHostRef h, CFStringRef key, CFPropertyListRef *v) {
    *v = NULL;
#ifdef DECK_CMD
    if (CFEqual(key, APP_THRU_STORAGE_KEY) && stored != -1)
        *v = stored == -2 ? (CFPropertyListRef)CFRetain(CFSTR("?")) : (CFPropertyListRef)CFNumberCreate(NULL, kCFNumberIntType, &stored);
#endif
    return 0;
}
static bool list_at_rate_store;   // the device is listed as the rate is stored: the HAL reads the rate meanwhile
static OSStatus host_write(AudioServerPlugInHostRef h, CFStringRef key, CFPropertyListRef v) {
    if (store_fails) return kAudioHardwareUnspecifiedError;
#ifdef RATE_STORAGE_KEY
    if (list_at_rate_store && CFEqual(key, RATE_STORAGE_KEY)) { list_at_rate_store = false; atomic_store(&g_hal_listed, true); }
#endif
#ifdef DECK_CMD
    if (CFEqual(key, APP_THRU_STORAGE_KEY)) { CFNumberGetValue(v, kCFNumberIntType, &stored); return 0; }
#endif
    // A rate change keeps the rate between the stream's stop and its restart: the interfaces are there to claim again.
    if (!g_play && !g_cap) { g_play = (id)[Standin new]; g_cap = (id)[Standin new]; }
    return 0;
}
static OSStatus host_delete(AudioServerPlugInHostRef h, CFStringRef key) { return 0; }
// It counts the device list's changes, and the device's DeviceIsAlive changes, by whether the device was in the list then (the HAL
// knows only a listed device: one it hasn't set up yet, it logs "the object is not valid"); and notes the configuration changes asked
// for, performing none: the test does, as the HAL would.
static _Atomic int list_changes, cfg_asked, alive_unlisted, alive_listed;
static _Atomic int queue_told, status_told;   // calls telling the HAL of the report queue, and of the status (prop_notify)
#ifdef PROP_SETTINGS
static _Atomic int settings_told;             // and of the settings property, where the driver has one
// Holds the next call in the HAL, and so prop_notify's queue: told_in says it's there, and it returns at told_go.
static _Atomic bool tell_held;
static dispatch_semaphore_t told_in, told_go;
#endif
static _Atomic UInt64 cfg_action;
static OSStatus host_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
#ifdef PROP_SETTINGS
    if (atomic_exchange(&tell_held, false)) {
        dispatch_semaphore_signal(told_in);
        dispatch_semaphore_wait(told_go, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    }
#endif
    for (UInt32 i = 0; i < n; i++) {
        if (a[i].mSelector == kAudioPlugInPropertyDeviceList) atomic_fetch_add(&list_changes, 1);
        if (o == kObjDevice && a[i].mSelector == kAudioDevicePropertyDeviceIsAlive)
            atomic_fetch_add(device_published() ? &alive_listed : &alive_unlisted, 1);
        if (o == kObjDevice && a[i].mSelector == PROP_UNSOL_QUEUE) atomic_fetch_add(&queue_told, 1);
        if (o == kObjDevice && a[i].mSelector == PROP_STATUS) atomic_fetch_add(&status_told, 1);
#ifdef PROP_SETTINGS
        if (o == kObjDevice && a[i].mSelector == PROP_SETTINGS) atomic_fetch_add(&settings_told, 1);
#endif
    }
    return 0;
}
static OSStatus host_request(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 action, void *info) {
    atomic_fetch_add(&cfg_asked, 1); atomic_store(&cfg_action, action);
    return 0;
}
static const AudioServerPlugInHostInterface host = { .PropertiesChanged = host_changed, .CopyFromStorage = host_copy, .WriteToStorage = host_write,
                                                     .DeleteFromStorage = host_delete, .RequestDeviceConfigurationChange = host_request };

static int failed;
// The moment the box is marked disconnected, while probing: a removal arriving then, on the hot-plug queue, takes the
// removed device for the open one if g_dev_regid still names it (on_usb_removed).
static bool probing;
static int marked_down, identity_left;
static int present_cleared;   // stores of false to g_box_present
static void at_store(const volatile void *obj, bool zero) {
    if (obj == (const volatile void *)&g_box_present && zero) present_cleared++;
    if (!probing || obj != (const volatile void *)&g_hw_connected || !zero) return;
    marked_down++;
    if (atomic_load(&g_dev_regid)) identity_left++;
}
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
           !g_cap_xf[0].buf && !atomic_load(&views) && !atomic_load(&g_io_running) && !atomic_load(&g_hw_connected);
}
// A box to open: the device and its interfaces, as find_box_service and usb_open_interface would leave them.
static void plug_in(void) {
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new]; g_play = (id)[Standin new]; g_cap = (id)[Standin new];
    g_hpipe_in = g_hpipe_out = nil;
    if (g_q) dispatch_sync(g_q, ^{   // a connection the case before left open: the driver's own close isn't asked to end it
        g_hbuf_in = nil; g_hbuf_out = nil;
        iobuf_unmap(&g_hin_bytes, HID_REPORT_LEN); iobuf_unmap(&g_hout_bytes, HID_REPORT_LEN);
    });
    configured = false;
    device_gone = false; gone_at_cmd = gone_at_buffer = 0;
    atomic_store(&g_hw_connected, false);
    g_has_microframes = false;
    atomic_store(&g_box_present, true);
    atomic_store(&g_box_settled, true);
}
// The stand-in after a stream's stop has taken its interfaces, as the driver finds them again for the next.
static void box_again(void) {
    if (!g_dev) plug_in();
    if (!g_play) g_play = (id)[Standin new];
    if (!g_cap) g_cap = (id)[Standin new];
    usb_ensure_hid();
}
// The box goes: one service in the iterator, and none attached after it (IOServiceMatching gives nothing).
static void unplug(void) {
    services = 1;
    on_usb_removed(NULL, 0);
    atomic_store(&g_box_present, true);
}
static bool stream_runs(void) {
    throw_at = "";
    plug_in();
    bool ok = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0 && atomic_load(&g_io_running);
    return DRIVER(StopIO)(NULL, kObjDevice, 7) == 0 && ok && !atomic_load(&g_io_running);
}

#ifdef DECK_CMD
// The decks the status shows on thru, and Serato's as the driver keeps them: bit d, deck d.
static unsigned decks_now(void) {
    unsigned m = 0;
    for (int d = 0; d < NDECKS; d++) if (g_st.thru[d]) m |= 1u << d;
    return m;
}
static unsigned app_thru_mask(void) {
    unsigned m = 0;
    for (int d = 0; d < NDECKS; d++) if (g_app_thru[d]) m |= 1u << d;
    return m;
}
#endif

#if !RATE_FIXED
// Another rate the box runs at (RATES), for a rate change.
static Float64 other_rate(void) {
    const Float64 rates[] = { RATES };
    for (size_t i = 0; i < sizeof rates / sizeof *rates; i++)
        if (rates[i] != g_sr) return rates[i];
    return g_sr;
}
#endif

/* The driver's: puts `frames` frames of audio in packet k of a transfer's buffer, or, with -1, leaves it unwritten but given as
   full. Gives the bytes the kernel would say came. */
static int box_slot(uint8_t *slots, int k, int frames);
/* A stream's start, at one of the box's rates: two seconds of capture for each case, and what the driver makes of them: the
   samples it counts against those the box sent, its clock, and how far playback gets from capture. The first transfer is
   always the box's stale data. Then:
     FAILED    the second's first packet fails
     UNWRITTEN the second's packets come as full ones, good by the kernel's word, but with nothing in them
     BOTH      the two together
     PARTLY    the two together, with the packet after the failed one written, as measured on an SL 4
     LAST_K    every transfer's last packet fails, and FIRST_K every transfer's first: a connection that damages packets
   At 44.1 kHz a full packet isn't live audio, so there only FAILED, PARTLY and FIRST_K were ever counted wrong. The box's clock is
   30 ppm off the bus's, as its packets' sizes would otherwise keep step with the USB frame, and each transfer's last
   packet would always be a long one at 44.1 kHz. */
static void start_cases(int rate) {
    enum { NORMAL, FAILED, UNWRITTEN, BOTH, PARTLY, LAST_K, FIRST_K, CASES };
    static const char *const what[CASES] = {
        [NORMAL] = "a stream's start", [FAILED] = "  the second transfer's first packet fails",
        [UNWRITTEN] = "  the second transfer's packets come as full ones with nothing in them", [BOTH] = "  both",
        [PARTLY] = "  both, but for one packet that was written", [LAST_K] = "  every transfer's last packet fails: it starts all the same",
        [FIRST_K] = "  every transfer's first packet fails: so too" };
    const double ppm_off = 30, box = rate * (1 + ppm_off * 1e-6);
#if !RATE_FIXED
    Float64 had_rate = g_sr;
    pthread_mutex_lock(&g_mutex); g_sr = rate; pthread_mutex_unlock(&g_mutex);
#endif
    for (int bad = 0; bad < CASES; bad++) {
        throw_at = ""; plug_in();
        bool ran = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
        uint32_t gen = atomic_load(&g_stream_gen);
        uint64_t fc = (uint64_t)dp_frame_at(mach_absolute_time()), sched = 0, packets = 0;
        uint64_t sent = 0, lost = 0;      // since the timeline's start: samples the box sent, and those in packets that failed
        int dropped = 0;                  // transfers before the one the stream starts from
        double apart = 0, ppm = 0;
        g_dp_started = true;              // the schedule is kept here, not on the stand-in's pipe
        for (int ms = 0; ran && ms < 2000; ms++, fc++) {
            // The transfer as the kernel gives it.
            IOUSBHostIsochronousTransaction t[CAP_PKTS] = {0};
            uint64_t t_sent = 0, t_lost = 0;
            bool second = ms == 1;
            for (int k = 0; k < CAP_PKTS; k++, packets++) {
                int n = (int)((uint64_t)((double)(packets + 1) * box / 8000) - (uint64_t)((double)packets * box / 8000));
                bool failed = k == 0 ? (second && (bad == FAILED || bad == BOTH || bad == PARTLY)) || (ms > 0 && bad == FIRST_K)
                                     : k == CAP_PKTS - 1 && ms > 0 && bad == LAST_K;
                bool empty = second && (bad == UNWRITTEN || bad == BOTH || (bad == PARTLY && k > 1));
                t[k].completeCount = (uint32_t)box_slot(g_cap_xf[0].buf.mutableBytes, k, failed ? 0 : empty ? -1 : n);
                t[k].status = failed ? kIOReturnOverrun : kIOReturnSuccess;
                if (failed && k == 0 && !atomic_load(&g_total_cap_frames)) continue;   // before the timeline starts
                t_sent += (uint64_t)n;
                if (failed) t_lost += (uint64_t)n;
            }
            cap_complete(0, fc, t, gen);
            uint64_t got = atomic_load(&g_total_cap_frames);
            if (!got) { dropped++; continue; }
            sent += t_sent; lost += t_lost;
            // Playback: 256 ms queued once 8 ms are captured, then another for each that comes.
            if (!sched && got >= (uint64_t)(rate / 125)) { dp_anchor(fc + 8); sched = fc + 8; }
            for (; sched && sched < fc + 264; sched++) {
                for (int k = 0; k < PLAY_PKTS; k++) g_dp_sent_cum += (uint64_t)dp_packet_frames();
                DPEntry *e = &g_dp_sched[sched & (DP_SCHED_N - 1)];
                e->sent_cum = g_dp_sent_cum;
                atomic_store(&e->frame, sched);
            }
            if (sched && fabs(g_dp_err - g_dp_reserve) > apart) apart = fabs(g_dp_err - g_dp_reserve);
            // The clock at its furthest from nominal, once it goes by the box's count (clk_track).
            uint64_t h; double s, tpf;
            clk_get(&h, &s, &tpf);
            double now = (nominal_tpf() / tpf - 1) * 1e6;
            if (got >= 8 * CLK_FIX_FRAMES && fabs(now) > fabs(ppm)) ppm = now;
        }
        double extra = (double)atomic_load(&g_total_cap_frames) - (double)sent;
        g_dp_started = false;
        DRIVER(StopIO)(NULL, kObjDevice, 7);
        /* The limits. The samples of a packet that came are counted exactly, always. Those of one that failed after the start
           are an estimate (cap_frames_in), from the clock's rate, and the error is all in them [measured: each case, 60 s]:
           1 for the part of a sample not yet filled, 2 as the packets lost hold a sample more or less than the average one,
           and what the clock's own limit makes of them. The clock: the box's 30 ppm, and 1 sample in the 8 * CLK_FIX_FRAMES
           it is first measured over, as packets come whole; 3 more where packets are estimated, as above. Playback: 3, as a
           normal start here comes to 2; and the estimate's error. */
        bool every = bad == LAST_K || bad == FIRST_K;
        double ppm_most = ppm_off + (every ? 4 : 1) * 1e6 / (8 * CLK_FIX_FRAMES);
        double extra_most = every ? 1 + 2 + (double)lost * ppm_most * 1e-6 : 0;
        int dropped_most = every ? CAP_START_MAX : bad == NORMAL ? 1 : 2;
        char where[200], name[200];
        snprintf(where, sizeof where, "%+.0f samples counted that weren't sent (at most %.1f), clock %+.0f ppm at its furthest (%.0f), playback %.0f samples off (%.1f), %d transfers dropped (%d)",
                 extra, extra_most, ppm, ppm_most, apart, 3 + extra_most, dropped, dropped_most);
        snprintf(name, sizeof name, "%s (%.1f kHz)", what[bad], rate / 1000.0);
        check(ran && fabs(extra) <= extra_most && fabs(ppm) <= ppm_most && apart <= 3 + extra_most && dropped <= dropped_most, name, where);
    }
#if !RATE_FIXED
    pthread_mutex_lock(&g_mutex); g_sr = had_rate; pthread_mutex_unlock(&g_mutex);
#endif
}

static bool no_buffers(void) { return !g_hbuf_in && !g_hbuf_out && !g_dp_data[0] && !g_cap_xf[0].buf && !atomic_load(&views) && !atomic_load(&g_hw_connected); }
/* The box goes, and macOS takes the buffers' memory out of the process before the driver hears of it: nothing the driver does
   until then may touch that memory. */
static void gone_cases(void) {
    unplug();
    int before = atomic_load(&views_made);
    bool all = stream_runs();
    unplug();
    check(all && atomic_load(&views_made) - before == 2 + DP_SLOTS + CAP_NXF && no_buffers(),
          "a stream maps each of its USB buffers once, and lets go of every one as the box goes", "");
    signal(SIGSEGV, touched); signal(SIGBUS, touched);
    throw_at = "";

    // As a buffer is given: the box isn't opened, or the stream not started, and the log says why.
    const struct { int nth; const char *what; } given[] = {
        { 1, "the box's report buffer" }, { 2, "its command buffer" }, { 3, "playback's first" }, { 3 + DP_SLOTS, "capture's first" } };
    for (size_t i = 0; i < sizeof given / sizeof *given; i++) {
        touching = given[i].what;
        plug_in();
        gone_at_buffer = given[i].nth; refused_lines = 0;
        OSStatus st = DRIVER(StartIO)(NULL, kObjDevice, 7);
        check(device_gone && st != 0 && refused_lines && g_io_clients == 0 && all_unlocked(),
              "the box goes as a buffer is made: no stream, and a line in the log", given[i].what);
        unplug();
        check(no_buffers() && stream_runs(), "  and the next stream starts", "");
    }

    // At the first command as the box is opened, and as a stream starts on an open box: the commands after it fail.
    for (int open = 0; open < 2; open++) {
        touching = open ? "a command as a stream starts" : "a command as the box is opened";
        unplug();
        plug_in();
        if (open) usb_ensure_hid();
        cmds_sent = 0; gone_at_cmd = 1;
        DRIVER(StartIO)(NULL, kObjDevice, 7);
        uint8_t reply[HID_REPORT_LEN];
        bool answered = hid_cmd(CMD_VERSION, NULL, 0, reply, NULL) || hid_cmd(CMD_VERSION, NULL, 0, reply, NULL);
        check(device_gone && cmds_sent > 1 && !answered && all_unlocked(), "the box goes at a command: those after it fail", touching);
        unplug();
        check(no_buffers() && stream_runs(), "  and the next stream starts", "");
    }

    // In mid-stream, under everything that reads or writes a buffer.
    unplug();
    plug_in();
    bool ran = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    uint32_t gen = atomic_load(&g_stream_gen);
    dispatch_sync(g_q, ^{ dp_start(gen); });
    // Before it goes, what the driver writes is in the buffer macOS sends, and it reads what macOS puts in its own.
    enum { MOST_CHANNELS = 16 };   // more than any of the boxes plays
    static float mix[4096 * MOST_CHANNELS];
    for (size_t i = 0; i < sizeof mix / sizeof *mix; i++) mix[i] = 0.5f;
    uint64_t from = atomic_load(&g_dp_x0);
    dp_write(mix, 4096, from);
    int heard = 0;
    for (int i = 0; i < g_dp_slots; i++) {
        const uint8_t *b = g_dp_data[i].bytes;
        for (NSUInteger k = 0; k < g_dp_data[i].length; k++) if (b[k]) { heard++; break; }
    }
    ((uint8_t *)g_cap_xf[0].buf.mutableBytes)[1] = 0xA5;
    bool same = g_cap_bytes[0][1] == 0xA5;
    check(ran && heard > 0 && same, "the driver's view of a USB buffer and macOS's are the same memory", "");

    memory_goes();
    touching = "playback's write on the IO thread";
    dp_write(mix, 4096, from);
    // A transfer whose frame is over on the bus, for the early read.
    touching = "capture's early read on the IO thread";
    uint64_t fc = (uint64_t)dp_frame_at(mach_absolute_time()) + 1000, pos = 20000;
    for (int k = 0; k < CAP_PKTS; k++) { g_cap_xf[0].tx[k].status = kIOReturnSuccess; g_cap_xf[0].tx[k].completeCount = FRAME_BYTES * (uint32_t)(g_sr / 8000); }
    atomic_store(&g_cap_idx_of[fc & (CAP_MAP_N - 1)], 0);
    atomic_store(&g_cap_tag[0], fc);
    dp_ref_publish(8 * (fc + 10), mach_absolute_time());
    cap_prog_publish(fc, pos);
    g_er_gen = 0;
    cap_read_early();
    bool looked = g_er_gen == gen;
    touching = "a capture transfer's completion";
    for (int i = 0; i < 4; i++) dispatch_sync(g_q, ^{
        IOUSBHostIsochronousTransaction t[CAP_PKTS] = {0};
        for (int k = 0; k < CAP_PKTS; k++) t[k].completeCount = FRAME_BYTES * (uint32_t)(g_sr / 8000);
        if (i) memset(g_cap_bytes[0], 0, g_cap_xf[0].buf.length);   // after the one always discarded, audio as the box sends it, not the driver's fill
        cap_complete(0, fc + (uint64_t)i, t, gen);
    });
    touching = "capture's next request";
    dispatch_sync(g_q, ^{ cap_submit(0, gen); });
    touching = "playback's next request";
    dispatch_sync(g_q, ^{ dp_submit(0, gen); });
    touching = "a report's completion";
    Done report = pending; pending = nil;
    if (report) dispatch_sync(g_q, ^{ report(kIOReturnSuccess, HID_REPORT_LEN); });
    touching = "a command in mid-stream";
    uint8_t reply[HID_REPORT_LEN];
    bool answered = hid_cmd(CMD_VERSION, NULL, 0, reply, NULL);
    check(looked && report && !answered && all_unlocked(), "the box goes in mid-stream: nothing touches the memory that went with it", "");
    touching = "the removal";
    unplug();
    g_io_clients = 0;
    check(no_buffers() && stream_runs(), "  and the next stream starts", "");
    signal(SIGSEGV, SIG_DFL); signal(SIGBUS, SIG_DFL);
}

/* A stream stopped while playback is starting on g_q, and each abort throws: the playback buffers are kept until the
   WriteMix that the start let back in is out of them. */
static void writer_case(void) {
    unplug();
    plug_in();
    bool ran = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    uint32_t gen = atomic_load(&g_stream_gen);
    dispatch_semaphore_t held = dispatch_semaphore_create(0), stopped = dispatch_semaphore_create(0);
    dispatch_time_t (^in_ms)(int) = ^(int ms) { return dispatch_time(DISPATCH_TIME_NOW, ms * (int64_t)NSEC_PER_MSEC); };
    // dp_start past its check that the stream is live, and held there, as it looks for a frame's start.
    g_has_microframes = false;
    frame_go = dispatch_semaphore_create(0);
    frame_held = held;
    dispatch_async(g_q, ^{ g_fn_edge_at = 0; dp_start(gen); });
    bool starting = dispatch_semaphore_wait(held, in_ms(5000)) == 0;
    // The stop, whose aborts throw (three: its own, and those of the close after it), and which then waits for g_q.
    throw_at = "abortWithError:"; thrown = 0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        DRIVER(StopIO)(NULL, kObjDevice, 7);
        dispatch_semaphore_signal(stopped);
    });
    for (int i = 0; i < 500 && thrown < 3; i++) usleep(10000);
    usleep(50000);
    // A WriteMix inside the schedule, as dp_start lets it in again.
    atomic_fetch_add(&g_dp_writers, 1);
    dispatch_semaphore_signal(frame_go);
    bool early = dispatch_semaphore_wait(stopped, in_ms(200)) == 0;
    bool kept = g_dp_ptr[0] != NULL;
    atomic_fetch_sub(&g_dp_writers, 1);
    bool ended = early || dispatch_semaphore_wait(stopped, in_ms(5000)) == 0;
    char where[96];
    snprintf(where, sizeof where, "started %d, held %d, thrown %d, kept %d, ended %d", ran, starting, thrown, kept, ended);
    throw_at = "";
    check(ran && starting && thrown >= 3 && kept && !early && ended && !atomic_load(&g_dp_active) && all_unlocked(),
          "a stop whose aborts throw, as playback starts: its buffers are kept until WriteMix is out of them", where);
    unplug();
    check(no_buffers() && stream_runs(), "  and the next stream starts", "");
}

int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    mach_timebase_info(&g_tb);   /* as the driver's Initialize does */
    frame_zero = mach_absolute_time();
    services_vid = VID; services_pid = kModels[0].pid; services_bcd = kModels[0].audio_bcd;   // the box, running its firmware
    services_named = true;
    hid_ifnum = IF_HID;
    Method init = class_getInstanceMethod([IOUSBHostInterface class], @selector(initWithIOService:options:queue:error:interestHandler:));
    check(init != NULL, "macOS has the call that opens an interface, for the stand-in to take its place", "");
    if (init) method_setImplementation(init, (IMP)open_intf);
    g_hotplug_q = dispatch_queue_create("test.hotplug", DISPATCH_QUEUE_SERIAL);
    check(stream_runs(), "a stream starts and stops on the stand-in", "");

    // Starting a stream.
    const char *start[] = { "clearStallWithError:", "copyPipeWithAddress:error:", "ioDataWithCapacity:error:", "selectAlternateSetting:error:",
        "frameNumberWithTime:", "enqueueIORequestWithData:completionTimeout:error:completionHandler:",
        "enqueueIORequestWithData:transactionList:transactionListCount:firstFrameNumber:options:error:completionHandler:" };
    for (size_t i = 0; i < sizeof start / sizeof *start; i++) {
        plug_in();
        throw_at = start[i]; thrown = 0;
        OSStatus st = DRIVER(StartIO)(NULL, kObjDevice, 7);
        check(thrown && st != 0 && g_io_clients == 0 && all_unlocked() && nothing_held(), "StartIO fails and lets go of everything", start[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // Stopping one, and the box going.
    const char *stop[] = { "abortWithError:", "selectAlternateSetting:error:", "destroy" };
    for (size_t i = 0; i < sizeof stop / sizeof *stop; i++) {
        throw_at = "";
        plug_in();
        bool ran = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
        throw_at = stop[i]; thrown = 0;
        DRIVER(StopIO)(NULL, kObjDevice, 7);
        check(ran && thrown && g_io_clients == 0 && all_unlocked() && nothing_held(), "StopIO ends and lets go of everything", stop[i]);
        throw_at = "";
        plug_in();
        ran = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
        throw_at = stop[i]; thrown = 0;
        pthread_mutex_lock(&g_mutex); usb_close_all(); g_io_clients = 0; pthread_mutex_unlock(&g_mutex);
        check(ran && thrown && all_unlocked() && nothing_held(), "an unplug ends and lets go of everything", stop[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // The box going with nothing streaming: only its HID side is open.
    const char *idle[] = { "abortWithError:", "destroy" };
    for (size_t i = 0; i < sizeof idle / sizeof *idle; i++) {
        throw_at = "";
        plug_in();
        g_play = nil; g_cap = nil;
        pthread_mutex_lock(&g_mutex);
        bool open = usb_ensure_hid();
        throw_at = idle[i]; thrown = 0;
        usb_close_all();
        pthread_mutex_unlock(&g_mutex);
        check(open && thrown && all_unlocked() && nothing_held(), "an unplug with nothing streaming lets go of everything", idle[i]);
        // The HID read queued before it completes after (with a report, as the box can send one): nothing of the closed
        // connection is read (its buffer is gone). Where the abort didn't throw, it took the read, as a real one does.
        Done done = pending; pending = nil;
        bool kept = done != nil;
        if (done) dispatch_sync(g_q, ^{ done(kIOReturnSuccess, HID_REPORT_LEN); });
        check((kept || strcmp(idle[i], "abortWithError:") != 0) && all_unlocked() && nothing_held(),
              "  and the HID read it had queued completes after it, harmlessly", idle[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // A removal arriving while the box closes, by an unplug and after a fault: its identity is gone before it is marked
    // disconnected, so on_usb_removed can't take a device for the one closing.
    throw_at = "";
    plug_in();
    probing = true; marked_down = identity_left = 0;
    pthread_mutex_lock(&g_mutex);
    usb_ensure_hid();
    usb_close_all();
    pthread_mutex_unlock(&g_mutex);
    plug_in();
    usb_fault();
    probing = false;
    check(marked_down >= 2 && identity_left == 0, "a removal while the box closes can't be taken for it: its identity goes first", "");
    check(stream_runs(), "  and the next stream starts", "");

    // A command to the box: that call alone fails.
    plug_in();
    throw_at = "sendIORequestWithData:bytesTransferred:completionTimeout:error:"; thrown = 0;
    pthread_mutex_lock(&g_mutex);
    uint8_t reply[HID_REPORT_LEN];
    bool answered = usb_ensure_hid() && hid_cmd(CMD_VERSION, NULL, 0, reply, NULL);
    pthread_mutex_unlock(&g_mutex);
    check(thrown && !answered && all_unlocked() && g_dev, "a command that throws fails by itself", throw_at);
    check(stream_runs(), "  and the next stream starts", "");

    // The other ways in: connecting, and a rate change in mid-stream (a box with more than one rate).
    plug_in();
    throw_at = "copyPipeWithAddress:error:"; thrown = 0;
    connect_box(CONNECT_TRIES - 1, atomic_load(&g_conn_gen));
    check(thrown && all_unlocked() && nothing_held(), "connecting fails and lets go of everything", throw_at);
    throw_at = "";
#if !RATE_FIXED
    plug_in();
    bool ran = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    throw_at = "destroy"; thrown = 0;
    DRIVER(PerformDeviceConfigurationChange)(NULL, kObjDevice, other_rate(), NULL);
    check(ran && thrown && all_unlocked() && nothing_held(), "a rate change in mid-stream lets go of everything", throw_at);
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    check(stream_runs(), "  and the next stream starts", "");
#endif

    // Opening the box, a USB call refused in turn (each of its calls), once the HID interface is open: the open ends there,
    // says so in the log and lets go of everything, and the next opens the box from scratch.
    const struct { const char *method; int calls; } opening[] = {
        { "copyPipeWithAddress:error:", 2 }, { "clearStallWithError:", 2 }, { "ioDataWithCapacity:error:", 2 },
        { "enqueueIORequestWithData:completionTimeout:error:completionHandler:", 1 } };
    for (size_t i = 0; i < sizeof opening / sizeof *opening; i++) for (int nth = 1; nth <= opening[i].calls; nth++) {
        plug_in();
        g_play = nil; g_cap = nil;
        pending = nil;
        arm_refusal(opening[i].method, nth, 1);
        pthread_mutex_lock(&g_mutex);
        bool opened = usb_ensure_hid();
        pthread_mutex_unlock(&g_mutex);
        char where[128];
        snprintf(where, sizeof where, "%s, call %d", opening[i].method, nth);
        check(!opened && refuse_calls >= nth && refused_lines == 1 && all_unlocked() && nothing_held() && !g_hbuf_in && !g_hbuf_out && !pending,
              "a call refused as the box is opened ends the open, with a line in the log, and lets go of everything", where);
        arm_refusal("", 0, 0);
        check(stream_runs() && g_hbuf_in && g_hbuf_out && pending, "  and the next stream starts", "");
        unplug();
    }

    // Starting a stream, the playback or the capture interface's streaming setting refused: StartIO fails and the log names the
    // interface; the audio interfaces are let go, the box stays open, and the next stream starts on it.
    const char *const setting[] = { "playback", "capture" };
    for (int i = 0; i < 2; i++) {
        box_again();
        id open_dev = g_dev;
        arm_refusal("selectAlternateSetting:error:", i + 1, 1);
        refused_setting[0] = 0;
        OSStatus st = DRIVER(StartIO)(NULL, kObjDevice, 7);
        check(st != 0 && refused_lines == 1 && !strcmp(refused_setting, setting[i]) && g_io_clients == 0 && !atomic_load(&g_io_running) &&
              !g_play && !g_cap && !g_ppipe && !g_cpipe && g_dev == open_dev && atomic_load(&g_hw_connected) && all_unlocked(),
              "a refused streaming setting ends the stream's start, named in the log, and the box stays open", setting[i]);
        arm_refusal("", 0, 0);
        box_again();
        bool starts = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0 && atomic_load(&g_io_running) && g_dev == open_dev;
        check(DRIVER(StopIO)(NULL, kObjDevice, 7) == 0 && starts, "  and the next stream starts on it", "");
        unplug();
    }

    // The HID interface still to come, after the device is configured (interfaces appear a little later), or its configuration
    // refused: the device is kept, and the next open finishes on it.
    hid_intf = HID_ABSENT;
    plug_in();
    g_hid = nil; g_play = nil; g_cap = nil;
    id dev = g_dev;
    pthread_mutex_lock(&g_mutex);
    arm_refusal("configureWithValue:matchInterfaces:error:", 1, 1);
    bool open1 = usb_ensure_hid();
    bool kept1 = g_dev == dev && refused_lines == 1 && !configured;
    bool open2 = usb_ensure_hid();
    bool kept2 = g_dev == dev && configured;
    hid_intf = HID_THERE;
    bool open3 = usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    check(!open1 && kept1 && !open2 && kept2 && open3 && g_dev == dev && g_hid,
          "a refused configuration, then a HID interface that appears late: the same device is opened by the third try", "");
    unplug();

    // The HID interface held by another driver, and the configuration that would take it back refused, 0 and 1 alike: the next
    // open sets it again.
    hid_intf = HID_HELD;
    plug_in();
    g_hid = nil; g_play = nil; g_cap = nil; g_hid_reconfigured = false;
    configured = true;
    pthread_mutex_lock(&g_mutex);
    arm_refusal("configureWithValue:matchInterfaces:error:", 1, 2);
    bool held_open = usb_ensure_hid();
    int held_lines = refused_lines;
    arm_refusal("", 0, 0);
    bool freed_open = usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    check(!held_open && held_lines == 1 && freed_open && g_hid,
          "a held HID interface: a refused configuration doesn't use up the one try at taking it back", "");
    unplug();
    hid_intf = HID_ABSENT; configured = false;

    // Work queued for a connection does nothing once another has started (g_conn_gen), and the settle check opens no box.
    box_again();
    uint32_t old_gen = atomic_fetch_add(&g_conn_gen, 1);   // a box arrived since
    cmds_sent = 0;
    settle_check("test", old_gen);
    bool old_check_quiet = cmds_sent == 0;
    settle_check("test", atomic_load(&g_conn_gen));
    bool new_check_runs = cmds_sent > 0;
    unplug();
    plug_in();   // attached, not open
    settle_check("test", atomic_load(&g_conn_gen));
    bool not_opened = !atomic_load(&g_hw_connected) && !g_hpipe_out;
    connect_box(1, old_gen);
    bool old_retry_quiet = !atomic_load(&g_hw_connected);
    check(old_check_quiet && new_check_runs && not_opened && old_retry_quiet,
          "a settle check or a retry for an earlier connection does nothing, and the settle check opens no box", "");
    unplug();

    // StartIO with no box attached (unplugged, or only one in its loader): refused, nothing opened.
    plug_in();
    atomic_store(&g_box_present, false);
    OSStatus no_box = DRIVER(StartIO)(NULL, kObjDevice, 7);
    check(no_box == kAudioHardwareNotRunningError && g_io_clients == 0 && !atomic_load(&g_io_running) && !atomic_load(&g_hw_connected),
          "StartIO with no box attached is refused and opens nothing", "");
    atomic_store(&g_box_present, true);
    check(stream_runs(), "  and with the box back, a stream starts", "");

    // A box with firmware arriving leaves boot mode as it is: another, in its loader, may still be attached.
    unplug();
    plug_in();
    atomic_store(&g_box_present, false);
    atomic_store(&g_boot_mode, true);       // a box in its loader arrived earlier
    services = 1;
    on_usb_added(NULL, 0);                  // a box with firmware (the stand-in's bcdDevice: the table's audio_bcd)
    check(atomic_load(&g_boot_mode) && atomic_load(&g_box_present), "a box with firmware arriving leaves boot mode on", "");
    atomic_store(&g_boot_mode, false);
    unplug();

    // What a device with the box's IDs is goes by its bcdDevice, where the table has one: its firmware's or its loader's
    // (audio_bcd and loader_bcd); any other, or none, is neither, and an arrival of one is left alone. Where the loader has
    // the firmware's bcdDevice (loader_if_no_strings), by its product name: none, the loader.
    if (kModels[0].audio_bcd >= 0) {
        services_bcd = kModels[0].audio_bcd;  bool fw = svc_kind((io_service_t)1) == SVC_AUDIO;
        services_bcd = kModels[0].loader_bcd; bool loader = svc_kind((io_service_t)1) == SVC_LOADER;
        services_bcd = 0x1234; bool odd = svc_kind((io_service_t)1) == SVC_UNKNOWN;
        services_bcd = -1;     bool no_bcd = svc_kind((io_service_t)1) == SVC_UNKNOWN;
        unplug();
        atomic_store(&g_box_present, false);
        services_bcd = 0x1234; services = 1;
        int unknown_before = unknown_lines;
        on_usb_added(NULL, 0);
        bool left_alone = !atomic_load(&g_box_present) && !atomic_load(&g_boot_mode) && unknown_lines == unknown_before + 1;
        services_bcd = kModels[0].audio_bcd;
        check(fw && loader && odd && no_bcd && left_alone, "a device with another bcdDevice, or none, is neither firmware nor loader: left alone, with a line in the log", "");
    }
    if (kModels[0].loader_if_no_strings) {
        bool fw = svc_kind((io_service_t)1) == SVC_AUDIO;
        services_named = false; bool loader = svc_kind((io_service_t)1) == SVC_LOADER;
        services_named = true;
        check(fw && loader, "a device with the box's IDs and a product name runs its firmware; without one, its loader", "");
    }

    // The box table (engine/models.inc.m): another product or vendor isn't a box. The row's own names and versions are the
    // driver's to check (box_cases).
    services_pid = kModels[0].pid + 1; bool other_pid = svc_kind((io_service_t)1) == SVC_NONE;
    services_pid = kModels[0].pid; services_vid = 0x05ac; bool other_vid = svc_kind((io_service_t)1) == SVC_NONE;   // Apple's
    services_vid = VID;
    check(other_pid && other_vid && usb_match_pid() == (NMODELS == 1 ? kModels[0].pid : -1), "the table: only the box's IDs are the box", "");
    atomic_store(&g_box_present, true);

    // The offset the HAL read is forgotten when the device leaves its list: after a replug, nothing is compared with it.
    g_host = &host;
    box_again();
    hal_sync();
    atomic_store(&g_hal_safety_us, 1500);   // as the HAL read it for this setup
    unplug();
    bool forgotten = atomic_load(&g_hal_safety_us) == -1;
    atomic_store(&list_changes, 0);
    relist_if_hal_stale();
    usleep(100 * 1000);
    check(forgotten && atomic_load(&list_changes) == 0, "the offset the HAL read is forgotten when the device leaves its list", "");
    g_host = NULL;

    // A box that restarts: its new device arriving while the old one is open gets nothing, nor does the old one; the old one's
    // removal opens the new one (below).
    box_again();
    atomic_store(&g_dev_regid, 7);
    uint32_t gen_before = atomic_load(&g_conn_gen);
    cmds_sent = 0;
    services = 1; services_regid = 9;
    on_usb_added(NULL, 0);
    check(cmds_sent == 0 && atomic_load(&g_conn_gen) == gen_before + 1 && atomic_load(&g_box_present) &&
          atomic_load(&g_dev_regid) == 7,
          "a box's new device arriving while the old one is open: nothing sent, the old connection's work ended, the new one not opened yet", "");
    // The old connection's queued work ends there: its settle check sends nothing to the old device.
    cmds_sent = 0;
    settle_check("After connecting", gen_before);
    bool old_quiet = cmds_sent == 0;
    // And if something other than its removal closes the old device (a USB error), its removal still opens the new one.
    usb_fault();
    uint32_t gen_waiting = atomic_load(&g_conn_gen);
    services = 1; services_regid = 7; attached = 1;
    on_usb_removed(NULL, 0);
    attached = 0;
    check(old_quiet && atomic_load(&g_conn_gen) == gen_waiting + 1 && atomic_load(&g_box_present),
          "  the old connection's settle check sends nothing; the old device's removal opens the new one, whatever closed it", "");
    atomic_fetch_add(&g_conn_gen, 1);      // the new connection's retries (the stand-in finds no box to open) stop
    usleep(150 * 1000);
    services_regid = 0;
    unplug();

    // A HAL thread asking for the box before its arrival has run (the passthrough, a rate or a configuration change) opens
    // nothing: no search is made for it until the arrival begins its connection. Had it opened the box, the arrival would
    // have waited for that device's removal as for an old one's, and no box would have been connected again.
    atomic_store(&g_box_present, false);
    attached = 1;
    pthread_mutex_lock(&g_mutex);
    bool too_soon = usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    check(!too_soon && attached == 1 && !g_dev && atomic_load(&g_dev_regid) == 0,
          "a box asked for before its arrival has run: not searched for, not opened", "");
    attached = 0;
    atomic_store(&g_box_present, true);

    // The arrival of the device that is open: connected, if it isn't yet; left alone if it is (the old one's removal came
    // first and opened it).
    plug_in();
    atomic_store(&g_box_present, false);
    atomic_store(&g_dev_regid, 9);
    gen_before = atomic_load(&g_conn_gen);
    services = 1; services_regid = 9;
    on_usb_added(NULL, 0);
    bool connected = atomic_load(&g_box_present) && atomic_load(&g_conn_gen) == gen_before + 1;
    atomic_fetch_add(&g_conn_gen, 1);      // its connection's retries stop
    gen_before = atomic_load(&g_conn_gen);
    cmds_sent = 0;
    services = 1; services_regid = 9;
    on_usb_added(NULL, 0);
    check(connected && atomic_load(&g_conn_gen) == gen_before && cmds_sent == 0,
          "the arrival of the device that is open: connected if it wasn't, left alone if it was", "");
    services_regid = 0;
    usleep(150 * 1000);
    unplug();

    // A box that restarts while idle: its new device is attached when the old one's removal runs. The removal closes the old
    // one and opens the new one as a new connection, and the device stays listed throughout: the box is never marked gone,
    // and the HAL is told nothing.
    g_host = &host;
    box_again();
    hal_sync();
    atomic_store(&g_dev_regid, 7);
    uint32_t gen_old = atomic_load(&g_conn_gen);
    atomic_store(&list_changes, 0);
    present_cleared = 0;
    services = 1; services_regid = 7;       // the removed device is the open one
    attached = 1;                           // and a box running its firmware is still attached
    on_usb_removed(NULL, 0);
    services_regid = 0; attached = 0;
    check(present_cleared == 0 && atomic_load(&list_changes) == 0 && device_published() && atomic_load(&g_conn_gen) == gen_old + 1
          && atomic_load(&g_box_present),
          "a box that restarts while idle stays listed: never marked gone, the HAL told nothing; its new device opened as a new connection", "");
    atomic_fetch_add(&g_conn_gen, 1);      // the new connection's retries (the stand-in finds no box to open) stop
    usleep(150 * 1000);
    g_host = NULL;
    unplug();

    // An unplug knows the device the driver has open by its registry entry ID (open_device_removed), and the close forgets it.
    bool gone[3] = { false, false, false };
    atomic_store(&g_dev_regid, 7);
    services_regid = 7; services = 1;
    bool ours_went = open_device_removed(0, &gone[0]);
    services_regid = 8; services = 1;
    bool other_went = open_device_removed(0, &gone[1]);
    atomic_store(&g_dev_regid, 0);
    services_regid = 7; services = 1;
    bool none_open = open_device_removed(0, &gone[2]);
    check(ours_went && !other_went && !none_open && gone[0] && gone[1] && gone[2],
          "an unplug knows the open device by its registry entry ID, and no other", "");
    plug_in();
    atomic_store(&g_dev_regid, 7);
    services_regid = 0;
    unplug();
    check(atomic_load(&g_dev_regid) == 0 && !g_dev, "  and the close forgets it", "");

    // The open asks the box's version before anything else: before the port status and the routing.
    plug_in();
    cmds_sent = 0;
    pthread_mutex_lock(&g_mutex);
    bool routed = false, opened = usb_open_hid(true, &routed);
    pthread_mutex_unlock(&g_mutex);
    int first_version = -1, first_port = -1, first_route = -1;
    for (int i = 0; i < cmds_sent && i < (int)sizeof cmd_log; i++) {
        if (cmd_log[i] == CMD_VERSION && first_version < 0) first_version = i;
        if (cmd_log[i] == CMD_PORT_STATUS && first_port < 0) first_port = i;
        if (cmd_deck[i] && first_route < 0) first_route = i;
    }
#ifndef DECK_CMD
    routed = true; first_route = first_version + 1;   // a box without decks has no routing to set
#endif
    check(opened && routed && first_version == 0 && first_port > first_version && first_route > first_version,
          "the open asks the version first, before the port status and the routing", "");
    unplug();

    // The timeline as the HAL reads it, over 1.5 s: the rate corrected every 10 ms, by as much as clk_track may (0.5%).
    clk_reset();
    Float64 zs = -1, ns; UInt64 zh = 0, nh, seed; int moved = 0, back = 0, bounds = 0, asked = 0; double gap = 0;
    for (uint64_t t0 = mach_absolute_time(), fixed = t0; (double)(mach_absolute_time() - t0) < 1500 * ticks_per_ms(); asked++) {
        if ((double)(mach_absolute_time() - fixed) > 10 * ticks_per_ms()) {
            fixed = mach_absolute_time();
            uint64_t ts = fixed - (uint64_t)(5 * ticks_per_ms());   // a capture handler's bus time is some ms ago
            clk_set(ts, clk_sample_at(ts), nominal_tpf() * (1 + 0.005 * ((asked % 3) - 1)), false);
        }
        DRIVER(GetZeroTimeStamp)(NULL, kObjDevice, 0, &ns, &nh, &seed);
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

    // Input missed in mid-stream: 50 USB frames with no capture request before a completion. The gap is filled, counted once, and
    // its time kept, for the status.
    throw_at = "";
    plug_in();
    bool streaming = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    cap_count_reset(&g_in_missed);
    atomic_store(&g_total_cap_frames, 1000);
    g_cap_next_fc = 100;
    IOUSBHostIsochronousTransaction none[CAP_PKTS] = {0};
    int64_t lost_t0 = (int64_t)time(NULL);
    cap_complete(0, 150, none, atomic_load(&g_stream_gen));
    check(streaming && atomic_load(&g_in_missed.n) == 1 && atomic_load(&g_in_missed.at) >= lost_t0, "input missed in mid-stream is counted once, with its time", "");
    DRIVER(StopIO)(NULL, kObjDevice, 7);

    // Input that is late: a read capture can't fill counts only once capture has caught up with ReadInput in this stream. Before,
    // the stream is still starting. Nothing is read early here, as the stand-in controller is a USB 2 one and finishes no packet
    // before its completion: capture has got to where the last completion put it (g_cap_head), or where a test says the early
    // reader did. The HAL reads 128 frames at a time.
    throw_at = "";
    plug_in();
    atomic_store(&g_late_input, true);
    bool reading = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    static float in[128 * 64];   // room for any box's input channels
    AudioServerPlugInIOCycleInfo cycle = {0};
    #define READ_AT(p) (cycle.mInputTime.mSampleTime = (double)(p), \
        DRIVER(DoIOOperation)(NULL, kObjDevice, kObjStreamIn, 7, kAudioServerPlugInIOOperationReadInput, 128, &cycle, in, NULL))
    #define HEAD atomic_load(&g_cap_head)
    // One capture transfer for the next USB frame: every packet good, but those in `mask` with status st.
    __block uint64_t cap_at = 100;
    void (^capture)(unsigned, IOReturn) = ^(unsigned mask, IOReturn st) {
        IOUSBHostIsochronousTransaction t[CAP_PKTS] = {0};
        for (int k = 0; k < CAP_PKTS; k++) {
            bool failed = mask >> k & 1;
            t[k].status = failed ? st : kIOReturnSuccess;
            t[k].completeCount = failed ? 0 : (uint32_t)(g_sr / 8000) * FRAME_BYTES;
        }
        cap_complete(0, cap_at++, t, atomic_load(&g_stream_gen));
    };
    // The counts since the last call, as "damaged missed late", with a second passed, so that the next fault counts.
    static uint64_t had[3];
    static char counted[64];
    const char *(^counts)(void) = ^{
        uint64_t n[3] = { atomic_load(&g_in_damaged.n), atomic_load(&g_in_missed.n), atomic_load(&g_in_late.n) };
        snprintf(counted, sizeof counted, "%llu %llu %llu", n[0] - had[0], n[1] - had[1], n[2] - had[2]);
        memcpy(had, n, sizeof n);
        cap_at += 1000; g_cap_next_fc += 1000;
        return (const char *)counted;
    };
    #define COUNTS(want, what) do { const char *c = counts(); check(reading && !strcmp(c, want), what, c); } while (0)
    const unsigned all = (1u << CAP_PKTS) - 1;
    // A stream's start: a read capture can fill, then one it can't before playback has started. Starting it holds up the
    // capture handler, so nothing read until then says anything of the input safety offset.
    atomic_store(&g_total_cap_frames, 1);
    counts();   // from here
    g_cap_next_fc = cap_at;
    while (HEAD < 128) capture(0, 0);
    READ_AT(HEAD - 128); READ_AT(HEAD - 50);
    bool waiting = !g_dp_started;
    capture(0, 0);
    check(waiting, "late input: a stream whose playback hasn't started yet", "");
    COUNTS("0 0 0", "  a read that comes up short before playback has started: nothing");
    for (int i = 0; i < 20 && !g_dp_started; i++) capture(0, 0);
    READ_AT(HEAD - 50);
    capture(0, 0);
    COUNTS("0 0 0", "  one just after, before capture has caught up again: nothing");
    READ_AT(HEAD - 128); READ_AT(HEAD - 50);
    capture(0, 0);
    COUNTS("0 0 1", "  once it has caught up, one that comes up short: late");
    atomic_store(&g_rd_served, false);   // the cases below start from a stream whose input hasn't caught up
    atomic_store(&g_total_cap_frames, 1000);
    counts();   // from here
    g_cap_next_fc = cap_at;
    capture(1u << 3, kIOReturnNotResponding);   // its first live packets come before the damaged one, so it counts
    COUNTS("1 0 0", "damaged, missed, late: a packet damaged on the way counts as damaged");
    capture(0, 0);
    READ_AT(HEAD - 50);
    capture(0, 0);
    COUNTS("0 0 0", "  a stream's first read, before capture has caught up: nothing");
    READ_AT(HEAD - 128);
    READ_AT(HEAD - 50); READ_AT(HEAD + 78); READ_AT(HEAD + 206);
    COUNTS("0 0 0", "  reads that come up short: nothing yet");
    capture(0, 0);
    COUNTS("0 0 1", "  the input they wanted then came whole: late, once");
    capture(1u << 2, kIOReturnUnderrun);
    COUNTS("1 0 0", "  damaged, as a USB 2 controller says it");
    capture(1u << 2, kIOReturnNoResources);
    COUNTS("0 1 0", "  an error of the Mac's own: missed");
    cap_at += 50;
    capture(0, 0);
    COUNTS("0 1 0", "  USB frames with no request: missed");
    capture(1u << 2, kIOReturnOverrun); capture(1u << 2, kIOReturnAborted);
    COUNTS("0 0 0", "  an overrun, and a request the driver took back: nothing");
    // The early reader stopped at the damaged packet, with good ones behind it: a read that starts past it is held up by it.
    int packet = (int)(g_sr / 8000);
    atomic_store(&g_er_busy, true);   // the early reader itself kept out, so that its position stays as given
    atomic_store(&g_cap_early_head, HEAD + 2 * packet);
    READ_AT(HEAD + 2 * packet - 100); READ_AT(HEAD + 3 * packet);
    atomic_store(&g_er_busy, false);
    capture(1u << 2, kIOReturnNotResponding);
    COUNTS("1 0 0", "  reads held up by a damaged packet: damaged, not late");
    READ_AT(HEAD - 50);
    cap_at += 50;
    capture(0, 0);
    COUNTS("0 1 0", "  a read held up by frames with no request: missed, not late");
    READ_AT(HEAD - 50);
    capture(1u << 2, kIOReturnNotResponding); capture(1u << 5, kIOReturnIOError);
    COUNTS("1 1 1", "  each cause in turn: each counted");
    // At most one a second each; a constant fault keeps climbing.
    for (int i = 0; i < 2500; i++) { READ_AT(HEAD - 50); capture(1u << 2 | 1u << 5, i % 2 ? kIOReturnNotResponding : kIOReturnIOError); }
    COUNTS("3 3 3", "  2.5 s of all three: three each");
    // A read noted in another stream says nothing of this one.
    READ_AT(HEAD - 50);
    atomic_fetch_add(&g_stream_gen, 1);
    capture(0, 0);
    capture(0, 0);
    COUNTS("0 0 0", "  a short read of the stream before: nothing");
    // An unplug fails every request queued, some before the driver hears of it: no fault. The log's line has the rest.
    for (int i = 0; i < 20; i++) capture(all, kIOReturnNotResponding);
    faults_logged[0] = 0;
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    COUNTS("0 0 0", "  an unplug: nothing");
    check(!strcmp(faults_logged, "2504 7, 2502 5"), "  the stream's stop logs the failed packets, damaged and missed, and how often each counted", faults_logged);
    // A stream with no failure logs nothing at its stop; nor does one whose only failures came before its first live packet.
    faults_logged[0] = 0;
    box_again();
    bool again = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    atomic_store(&g_total_cap_frames, 1000);
    g_cap_next_fc = cap_at;
    if (again) capture(1u, kIOReturnNotResponding);
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    COUNTS("0 0 0", "  a packet that failed before the stream's first live one: nothing");
    check(again && !faults_logged[0], "  and its stop logs nothing", faults_logged);
    atomic_store(&g_late_input, false);

    // The input safety offset the HAL reads, when coreaudiod starts with the box attached: it can set the device up before the box is
    // open, so at 1.5 ms. Once the box is open on a USB 2 controller, the device is set up again, and the HAL reads 6 ms.
    g_host = &host;
    atomic_store(&g_late_input, false);
    in_safety_apply();
    AudioObjectPropertyAddress sa = { kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain };
    UInt32 frames = 0, fsize = sizeof frames;
    DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    bool early = atomic_load(&g_hal_safety_us) == 1500;
    atomic_store(&g_late_input, true);   // as the open finds the controller
    box_again();
    connect_box(0, atomic_load(&g_conn_gen));
    usleep(900 * 1000);
    DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    check(early && atomic_load(&g_in_safety_us) == 6000 && atomic_load(&g_hal_safety_us) == 6000,
          "the HAL read 1.5 ms before the box opened on USB 2: set up again, it reads 6 ms", "");
    // The device taken out of the list and put back: DeviceIsAlive once, as it goes, and not as it comes back, when the HAL doesn't
    // know it yet.
    check(atomic_load(&alive_unlisted) >= 1 && atomic_load(&alive_listed) == 0,
          "DeviceIsAlive sent as the device leaves the list, never while it is being added", "");

    // A box unplugged while the device is being set up again: the HAL is told the device left once, as the relist takes it
    // out; neither the removal nor the relist's end tells it again.
    box_again();
    hal_sync();
    atomic_store(&list_changes, 0); atomic_store(&alive_unlisted, 0); atomic_store(&alive_listed, 0);
    dispatch_sync(g_hotplug_q, ^{ relist_device(); });
    services = 1;
    dispatch_sync(g_hotplug_q, ^{ on_usb_removed(NULL, 0); });
    usleep(700 * 1000);
    check(atomic_load(&list_changes) == 1 && atomic_load(&alive_unlisted) == 1 && atomic_load(&alive_listed) == 0 &&
          !device_published(), "a box unplugged during a relist: the HAL told once that the device left", "");
    atomic_store(&g_box_present, true);

    // The HAL is told when the report queue or the status changes (prop_notify), so a client listening reads it at once:
    // a burst of reports shares calls; a box closed by a fault and opened again tells it of the status; nothing is told
    // while the device is out of the HAL's list.
    box_again();
    hal_sync();
    usleep(50 * 1000);
    atomic_store(&queue_told, 0); atomic_store(&status_told, 0);
    uint8_t queued[HID_REPORT_LEN] = { 0x40 };
    for (int i = 0; i < 50; i++) unsol_push(queued);
    usleep(50 * 1000);
    int burst = atomic_load(&queue_told);
    usb_fault();
    box_again();
    usleep(50 * 1000);
    int reopened = atomic_load(&status_told);
    atomic_store(&g_hal_listed, false);
    atomic_store(&queue_told, 0); atomic_store(&status_told, 0);
    unsol_push(queued);
    usb_fault();
    usleep(50 * 1000);
    int unlisted_told = atomic_load(&queue_told) + atomic_load(&status_told);
    atomic_store(&g_hal_listed, true);
    box_again();
    check(burst >= 1 && burst < 50 && reopened >= 1 && unlisted_told == 0,
          "the HAL told of queued reports (a burst sharing calls) and of the status, never while the device is out of its list",
          "");
#ifdef PROP_SETTINGS
    // A driver's settings property: two changes made before the HAL is told share one call; nothing while out of the HAL's
    // list. The queue that tells it is held in an earlier call while both are made: left running, it can tell the HAL of the
    // first before the second is made, and two calls are right then.
    told_in = dispatch_semaphore_create(0); told_go = dispatch_semaphore_create(0);
    atomic_store(&settings_told, 0); atomic_store(&tell_held, true);
    prop_notify(PROP_NOTIFY_QUEUE);
    bool telling = dispatch_semaphore_wait(told_in, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0;
    prop_notify(PROP_NOTIFY_SETTINGS); prop_notify(PROP_NOTIFY_SETTINGS);
    dispatch_semaphore_signal(told_go);
    usleep(50 * 1000);
    int settings_burst = atomic_load(&settings_told);
    atomic_store(&g_hal_listed, false);
    prop_notify(PROP_NOTIFY_SETTINGS);
    usleep(50 * 1000);
    int settings_unlisted = atomic_load(&settings_told) - settings_burst;
    atomic_store(&g_hal_listed, true);
    check(telling && settings_burst == 1 && settings_unlisted == 0, "the HAL told of the settings property: two quick changes in one call, none while unlisted", "");
#endif

    // The status packet in the shared layout (plugin/RaneStatus.h): its whole length, the layout's mark, and the fields every
    // driver writes after it: the model's product ID, the open device's registry entry ID and the damaged input.
    atomic_store(&g_dev_regid, 0x1234);
    cap_count_reset(&g_in_damaged);
    cap_count(&g_in_damaged, 8000); cap_count(&g_in_damaged, 16000);
    AudioObjectPropertyAddress stp = { PROP_STATUS, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef std = NULL;
    UInt32 stsize = sizeof std;
    DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &stp, 0, NULL, stsize, &stsize, &std);
    RaneStatusPacket stp_got = {0};
    bool whole = std && CFDataGetLength(std) == (CFIndex)sizeof stp_got;
    if (whole) memcpy(&stp_got, CFDataGetBytePtr(std), sizeof stp_got);
    if (std) CFRelease(std);
    check(whole && stp_got.status_layout == RANE_STATUS_LAYOUT && stp_got.model_pid == box_model()->pid &&
          stp_got.dev_regid == 0x1234 && stp_got.connected == 1,
          "the status in the shared layout: its mark, the model's product ID, the open device's registry entry", "");
    check(stp_got.in_damaged == 2 && stp_got.in_damaged_at == (uint64_t)atomic_load(&g_in_damaged.at) && stp_got.in_damaged_at,
          "  and the damaged input, with its time", "");
    connection_begin();
    check(!atomic_load(&g_in_damaged.n) && !atomic_load(&g_in_damaged.at), "  which a new connection counts from nothing", "");

    // A box that restarts while clients stream: their stream ended with the old device, so the device leaves the HAL's list at
    // once and comes back half a second later (relist_device), and the clients are counted from zero.
    box_again();
    hal_sync();
    bool was_streaming = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    atomic_store(&g_dev_regid, 7);
    atomic_store(&list_changes, 0);
    services = 1; services_regid = 7;       // the removed device is the open one
    attached = 1;                           // and a box running its firmware is still attached
    dispatch_sync(g_hotplug_q, ^{ on_usb_removed(NULL, 0); });
    services_regid = 0; attached = 0;
    int left_at_once = atomic_load(&list_changes);
    usleep(700 * 1000);
    check(was_streaming && left_at_once == 1 && atomic_load(&list_changes) == 2 && g_io_clients == 0 && !atomic_load(&g_io_running)
          && device_published(), "a box that restarts while streaming: the device set up again for its clients, half a second later", "");
    atomic_fetch_add(&g_conn_gen, 1);      // the new connection's retries (the stand-in finds no box to open) stop
#ifdef STOP_WAIT_MS
    // The same with a stream running when the box opens: the device can't be set up again then. A second after the stream stops it
    // is (the wait after a stop, a box with decks: decks_back_after).
    atomic_store(&g_late_input, false);
    in_safety_apply();
    DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    box_again();
    bool through = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    atomic_store(&g_late_input, true);
    relist_if_hal_stale();   // as connect_box calls it after the open
    usleep(900 * 1000);
    bool held = atomic_load(&g_hal_safety_us) == 1500;
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    usleep((STOP_WAIT_MS + 900) * 1000);
    DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    check(through && held && atomic_load(&g_hal_safety_us) == 6000, "  and with a stream running then: set up again a second after it stops", "");
#endif
#if ENGINE_DEBUG
    // On trial in a debug build (the debug tool's cfgsafety 1): a new input safety offset by a configuration change, the device staying listed.
    // The driver asks the HAL for one and applies the offset only when the HAL performs it; the HAL then reads 4 ms. Switched off,
    // the device is taken out of the list and put back, as in a release build.
    {
        AudioObjectPropertyAddress ia = { PROP_IN_SAFETY, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        #define SET_SAFETY(us) ({ int v_ = (us); CFNumberRef n_ = CFNumberCreate(NULL, kCFNumberIntType, &v_); \
                                  OSStatus s_ = DRIVER(SetPropertyData)(NULL, kObjDevice, 1, &ia, 0, NULL, sizeof n_, &n_); CFRelease(n_); s_; })
#ifdef IDLE_RELIST_MS
        usleep((IDLE_RELIST_MS + 100) * 1000);   // the relist a stop queues once nothing has streamed is over
#endif
        atomic_store(&dbg_cfg_safety, true);
        atomic_store(&list_changes, 0); atomic_store(&cfg_asked, 0);
        bool set = SET_SAFETY(4000) == 0;
        usleep(200 * 1000);
        bool asked = set && atomic_load(&cfg_asked) == 1 && atomic_load(&cfg_action) == CFG_SAFETY && atomic_load(&list_changes) == 0 &&
                     atomic_load(&g_in_safety_us) == 6000;
        DRIVER(PerformDeviceConfigurationChange)(NULL, kObjDevice, CFG_SAFETY, NULL);
        DRIVER(GetPropertyData)(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
        check(asked && atomic_load(&g_in_safety_us) == 4000 && atomic_load(&g_hal_safety_us) == 4000 && atomic_load(&list_changes) == 0,
              "cfgsafety 1: a new offset asked for by a configuration change, applied when performed, the device still listed", "");
        atomic_store(&dbg_cfg_safety, false);
        atomic_store(&cfg_asked, 0);
        bool back = SET_SAFETY(6000) == 0;   // the driver's own: the choice given back
        usleep(800 * 1000);
        check(back && atomic_load(&cfg_asked) == 0 && atomic_load(&list_changes) == 2 && atomic_load(&g_in_safety_us) == 6000,
              "cfgsafety 0: the device taken out of the list and put back", "");
        #undef SET_SAFETY
    }
#endif
    // A box that has just arrived is listed once its first open has settled: after the try that opened it, once; or after
    // the last try, if none did. Not before.
    usleep(700 * 1000);   // the relists above are over
    unplug();
    plug_in();
    atomic_store(&g_box_settled, false);
    hal_sync();           // the HAL told it has gone
    atomic_store(&g_hal_safety_us, -1);   // nor has it read an offset for the next setup
    atomic_store(&list_changes, 0);
    throw_at = "copyPipeWithAddress:error:";
    connect_box(CONNECT_TRIES - 2, atomic_load(&g_conn_gen));   // fails, with one try left (in 100 ms)
    bool not_yet = atomic_load(&list_changes) == 0 && !device_published();
    throw_at = "";
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new];      // the box, as the next try finds it
    usleep(300 * 1000);
    check(not_yet && atomic_load(&list_changes) == 1 && device_published() && atomic_load(&g_hal_listed) && atomic_load(&g_hw_connected),
          "a box is listed once its first open has settled: after the try that opened it, once", "");
    unplug();
    plug_in();
    atomic_store(&g_box_settled, false);
    hal_sync();
    atomic_store(&g_hal_safety_us, -1);
    atomic_store(&list_changes, 0);
    throw_at = "copyPipeWithAddress:error:";
    connect_box(CONNECT_TRIES - 1, atomic_load(&g_conn_gen));   // the last try, and it fails
    throw_at = "";
    check(atomic_load(&list_changes) == 1 && device_published() && !atomic_load(&g_hw_connected),
          "  or after the last try, if none opened it", "");
    unplug();
    atomic_store(&g_late_input, false);
    in_safety_apply();
    g_host = NULL;

    // The capture queue on a USB 3 controller: 256 requests, so a completion stall up to about 250 ms loses no input. One the
    // controller refuses as too far ahead (here, more than 150 frames) waits until it is 64 ahead and is asked for once more,
    // not every 2 ms; all 256 are queued in the end (the stand-in completes none). The same on a USB 2 (EHCI) controller.
    throw_at = ""; plug_in(); atomic_store(&g_late_input, false);
    refuse_ahead = 150; cap_ok = cap_refused = 0;
    bool deep = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    int took = cap_ok, refused = cap_refused;
    usleep(400 * 1000);
    check(deep && took + refused == 256 && refused > 0 && cap_refused == refused && cap_ok == 256,
          "capture on a USB 3 controller: 256 requests, those refused as too far ahead asked for once more, later", "");
    printf("      %d taken at once, %d refused as too far ahead and taken later\n", took, refused);
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    refuse_ahead = 0; cap_ok = 0;
    box_again(); atomic_store(&g_late_input, true);
    bool shallow = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    check(shallow && cap_ok == CAP_NXF, "  and on a USB 2 (EHCI) controller: 256", "");
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    atomic_store(&g_late_input, false);

    // Playback on a USB 3 controller: 256 ms queued, so a stall up to about 250 ms doesn't empty it. A slot the controller
    // refuses as too far ahead (here, more than 150 frames) gives its frame back and stays out, once: the frames queued follow
    // on with none left without a transfer, and so do their positions. The same on a USB 2 (EHCI) controller.
    throw_at = ""; plug_in(); atomic_store(&g_late_input, false);
    refuse_play_ahead = 150; play_ok = play_refused = 0;
    bool streams = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    dp_start(atomic_load(&g_stream_gen));
    bool in_a_row = play_ok > 0 && play_ok <= 512;
    for (int i = 1; in_a_row && i < play_ok; i++) in_a_row = play_f[i] == play_f[0] + (uint64_t)i;
    bool follow_on = in_a_row;
    for (int i = 1; follow_on && i < play_ok; i++) {
        uint64_t a, b; uint16_t oa[PLAY_PKTS + 1], ob[PLAY_PKTS + 1]; uint8_t *ba, *bb;
        follow_on = dp_entry_get(play_f[i - 1], &a, oa, &ba) && dp_entry_get(play_f[i], &b, ob, &bb) && b == a + oa[PLAY_PKTS];
    }
    printf("      %d playback requests taken, %d refused as too far ahead\n", play_ok, play_refused);
    check(streams && play_ok + play_refused == DP_SLOTS && play_refused > 0 && in_a_row && follow_on,
          "playback on a USB 3 controller: 256 slots, those too far ahead left out once, the frames and positions in a row", "");
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    refuse_play_ahead = 0; play_ok = 0;
    box_again(); atomic_store(&g_late_input, true);
    bool shallow_play = DRIVER(StartIO)(NULL, kObjDevice, 7) == 0;
    dp_start(atomic_load(&g_stream_gen));
    check(shallow_play && play_ok == DP_SLOTS, "  and on a USB 2 (EHCI) controller: 256", "");
    DRIVER(StopIO)(NULL, kObjDevice, 7);
    atomic_store(&g_late_input, false);

    // The box's playback reserve: at 48 kHz, 6 samples a packet. A stream's first two packets carry one more each, the
    // steering then holds sent - captured at the reserve, and the latency reported has it. At 48 kHz: set where the rate can
    // be, and a box with one rate only if it is 48 kHz.
#if !RATE_FIXED
    g_sr = 48000;
#endif
    if (g_sr == 48000) {
        clk_reset();
        dp_anchor(1000);
        int first[6], sum = 0;
        for (int i = 0; i < 6; i++) sum += first[i] = dp_packet_frames();
        printf("      the first packets: %d %d %d %d %d %d samples\n", first[0], first[1], first[2], first[3], first[4], first[5]);
        check(DP_RESERVE == 2 && first[0] == 7 && first[1] == 7 && sum == 6 * 6 + DP_RESERVE && g_dp_reserve_left == 0,
              "a stream's first packets carry the reserve, two samples, one each", "");
        check(out_latency_frames() == 72 + DP_RESERVE, "and the output latency reported has it", "");
    }

    // The input safety offset on a USB 2 (EHCI) controller: the driver's own choice is longer there, somebody's own setting
    // comes first, and an early read that is wrong is turned off until the box is opened again. Set as an app sets it.
    throw_at = "";
    AudioObjectPropertyAddress ia = { PROP_IN_SAFETY, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    #define CHOOSE(us) ({ int v_ = (us); CFNumberRef n_ = CFNumberCreate(NULL, kCFNumberIntType, &v_); \
                          OSStatus s_ = DRIVER(SetPropertyData)(NULL, kObjDevice, 1, &ia, 0, NULL, sizeof n_, &n_); CFRelease(n_); s_; })
    #define SETTING() ({ CFNumberRef n_ = NULL; UInt32 z_ = 0; int v_ = -1; \
                         if (DRIVER(GetPropertyData)(NULL, kObjDevice, 1, &ia, 0, NULL, sizeof n_, &z_, &n_) == 0 && n_) { \
                             CFNumberGetValue(n_, kCFNumberIntType, &v_); CFRelease(n_); } v_; })
    atomic_store(&g_late_input, false);
    check(SETTING() == 1500, "on any other controller the driver chooses 1.5 ms", "");
    atomic_store(&g_late_input, true);
    in_safety_apply();
    check(SETTING() == 6000 && atomic_load(&g_in_safety_us) == 6000, "on a USB 2 controller it chooses 6 ms", "");
    check(CHOOSE(2000) == 0 && SETTING() == 2000, "a setting somebody chose comes first", "");
    atomic_store(&g_late_input, false);
    check(SETTING() == 2000, "  on any controller", "");
    atomic_store(&g_late_input, true);
    check(CHOOSE(6000) == 0 && atomic_load(&g_in_safety_set_us) == 0, "choosing the driver's own value gives the choice back to it", "");
    atomic_store(&g_late_input, false);
    check(SETTING() == 1500, "  so it is 1.5 ms again on another controller", "");
    atomic_store(&g_late_input, true);
    atomic_store(&g_early_state, EARLY_UNKNOWN);
    uint64_t had_xfers = g_er_xfers, had_differ = g_er_xfers_differ, had_placed = atomic_load(&g_er_placed);
    g_er_xfers = g_er_xfers_differ = 0; atomic_store(&g_er_placed, 0);
    early_read_judge();
    check(atomic_load(&g_early_state) == EARLY_NONE && !atomic_load(&g_er_off), "the early read judged there with nothing read early: left on", "");
    g_er_xfers = 1000; g_er_xfers_differ = 50; atomic_store(&g_er_placed, 1);
    early_read_judge();
    check(atomic_load(&g_early_state) == EARLY_NONE && !atomic_load(&g_er_off), "  and with 50 of 1000 transfers placed differently", "");
    g_er_xfers_differ = 51;
    early_read_judge();
    check(atomic_load(&g_early_state) == EARLY_NONE && atomic_load(&g_er_off), "  but with more, it is turned off", "");
    g_er_xfers = had_xfers; g_er_xfers_differ = had_differ; atomic_store(&g_er_placed, had_placed); atomic_store(&g_er_off, false);
    check(CHOOSE(8000) == 0 && atomic_load(&g_early_state) == EARLY_NONE,
          "  and a new setting leaves it so, without a stream (not \"not judged yet\")", "");
    check(CHOOSE(6000) == 0, "  (the setting given back)", "");
    atomic_store(&g_late_input, false);
    check(CHOOSE(1500) == 0 && atomic_load(&g_early_state) == EARLY_UNKNOWN, "  on another controller, judged again at the next stream", "");

#ifdef DECK_CMD
    // The decks: set by the first stream, put back on thru after the last, and nothing in between (g_decks_set). thru_sent counts
    // the commands to them; the stand-in takes none, but the driver notes what it set. Decks as a mask: bit d, deck d on thru.
    AudioObjectPropertyAddress da = { PROP_APP_DECKS, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    int one = 1;
    CFNumberRef yes = CFNumberCreate(NULL, kCFNumberIntType, &one);
    enum { ALL = (1 << NDECKS) - 1, FIRST = 1, SECOND = 2 };   // every deck; the first; the second
    #define DECKS(m) (decks_now() == (unsigned)(m))
    // The DJ sets the decks in an app: its commands through the driver's passthrough (deck_catch, which the passthrough calls
    // for a command the box took), and then, from a box that reports it (REPORTED), the box's report.
    #define CLIENT_SETS(m, reported) do { for (int d_ = 0; d_ < NDECKS; d_++) { \
        uint8_t req_[5 + HID_MAX_ARGS] = { DECK_CMD }, pl_[DECK_LEN] = DECK_TEMPLATE; \
        pl_[DECK_AT] = (uint8_t)(DECK_BASE + DECK_STRIDE * d_); \
        pl_[DECK_VALUE_AT] = ((m) >> d_ & 1) ? DECK_THRU_VALUE : DECK_USB_VALUE; \
        memcpy(req_ + 5, pl_, DECK_LEN); deck_catch(req_); \
        if (reported) deck_reported(d_, (m) >> d_ & 1); } } while (0)
    #define BY_HAND(m) CLIENT_SETS(m, true)
    #define APP_THRU(m) do { for (int d_ = 0; d_ < NDECKS; d_++) g_app_thru[d_] = (m) >> d_ & 1; } while (0)
    #define SERATO_ASKS() DRIVER(SetPropertyData)(NULL, kObjDevice, 1, &da, 0, NULL, sizeof yes, &yes)
    #define START(app) (thru_sent = 0, box_again(), DRIVER(StartIO)(NULL, kObjDevice, app) == 0)
    #define STOP(app) (DRIVER(StopIO)(NULL, kObjDevice, app), box_again())
    #define REST() usleep((STOP_WAIT_MS + 300) * 1000)
    enum { MUSIC = 8, OTHER = 9, SERATO = 7 };
    // Each app's client of the device, with its process: Serato's is the process that asks for its decks (pid 1, as
    // SERATO_ASKS gives it).
    AudioServerPlugInClientInfo serato_ci = { .mClientID = SERATO, .mProcessID = 1 }, music_ci = { .mClientID = MUSIC, .mProcessID = 2 },
                                other_ci = { .mClientID = OTHER, .mProcessID = 3 };
    DRIVER(AddDeviceClient)(NULL, kObjDevice, &serato_ci);
    DRIVER(AddDeviceClient)(NULL, kObjDevice, &music_ci);
    DRIVER(AddDeviceClient)(NULL, kObjDevice, &other_ci);
    throw_at = "";
    g_host = &host;
    box_again();
    set_idle_routing();
    check(START(MUSIC) && DECKS(0), "the first app: every deck to USB audio", "");
    BY_HAND(FIRST);
    check(START(OTHER) && DECKS(FIRST) && !thru_sent, "a second app starts: the deck put on thru stays", "");
    STOP(MUSIC);
    check(DECKS(FIRST) && !thru_sent, "one of two stops: it stays", "");
    STOP(OTHER);
    usleep(400 * 1000);
    check(START(OTHER) && DECKS(FIRST) && !thru_sent, "a brief stop: it stays", "");
#if !RATE_FIXED
    DRIVER(PerformDeviceConfigurationChange)(NULL, kObjDevice, other_rate(), NULL);
    box_again();
    check(DECKS(FIRST) && !thru_sent && atomic_load(&g_io_running), "a rate change: it stays", "");
    check(atomic_load(&g_zts_seed) > seed_at_start && atomic_load(&g_zts_last_s) == 0, "and the HAL is told of the new timeline after the restart, with nothing of the old", "");
#endif
    STOP(OTHER);
    check(DECKS(FIRST), "the last stops: not at once", "");
    REST();
    check(DECKS(ALL) && !g_decks_set && stored == -1, "but after the wait every deck is on thru, and nothing is kept", "");

    SERATO_ASKS();
    check(DECKS(0), "Serato, the first time: USB audio before it streams", "");
    check(START(SERATO) && DECKS(0) && !thru_sent, "its stream starts: nothing is sent to the decks", "");
    BY_HAND(FIRST);
    STOP(SERATO);
    check(stored == FIRST, "it stops, or crashes: how it left them is kept", "");
    REST();
    check(DECKS(ALL) && !g_app_here, "and every deck goes on thru", "");
    SERATO_ASKS();
    check(DECKS(FIRST), "it opens again: as it left them", "");
    thru_sent = 0;
    SERATO_ASKS();
    check(DECKS(FIRST) && !thru_sent, "it asks twice: nothing more is sent", "");
    usleep((RESUME_WAIT_MS + 400) * 1000);
    check(DECKS(ALL) && !g_decks_set && stored == FIRST, "it starts no stream: every deck on thru after 5 s", "");

    // A box that doesn't report a client's deck change (the SL 3 on firmware 2.31): what Serato set is still how it left
    // them, and what a replug mid-stream puts back.
    SERATO_ASKS();
    START(SERATO);
    CLIENT_SETS(SECOND, false);
    STOP(SERATO);
    bool kept_unreported = stored == SECOND;
    REST();
    SERATO_ASKS();
    START(SERATO);
    CLIENT_SETS(FIRST, false);
    unplug();
    unsigned resume = 0;
    for (int d = 0; d < NDECKS; d++) if (g_resume_thru[d]) resume |= 1u << d;
    check(kept_unreported && g_resume_pending && resume == FIRST,
          "a client's deck change the box doesn't report: kept as Serato's, and put back after a replug", "");
    g_resume_pending = false;
    box_again();
    set_idle_routing();
    stored = FIRST; APP_THRU(FIRST);

    // Deck commands the box doesn't take: neither the routing the driver knows nor the status changes, and the decks are
    // owed; the settle check sets them once the box takes them.
    box_again();
    set_usb_switches(true);
    decks_refused = true;
    bool refused_set = set_usb_switches(false);
    unsigned known_now = 0;
    for (int d = 0; d < NDECKS; d++) if (g_routing_known[d]) known_now |= 1u << d;
    bool unchanged = DECKS(0) && known_now == 0 && g_decks_owed;
    decks_refused = false;
    settle_box("Test", atomic_load(&g_conn_gen));
    check(!refused_set && unchanged && DECKS(ALL) && !g_decks_owed,
          "deck commands the box doesn't take: nothing noted as set, the decks owed, and set by the settle check", "");
    usleep((SETTLE_STATE_MS + 100) * 1000);

    // Serato's decks owed while nothing streams (the box didn't take them when it asked): the settle check sets them as
    // Serato's, and its stream then keeps them.
    REST();
    APP_THRU(FIRST);
    decks_refused = true;
    SERATO_ASKS();
    decks_refused = false;
    settle_box("Test", atomic_load(&g_conn_gen));
    bool paid = DECKS(FIRST) && g_decks_set && g_app_here;
    check(paid && START(SERATO) && DECKS(FIRST),
          "Serato's decks owed while idle: set by the settle check as Serato's, and its stream keeps them", "");
    STOP(SERATO);
    REST();
    usleep((SETTLE_STATE_MS + 100) * 1000);

    // Owed decks with no settle check to come: Serato's, owed as it asks, are set as its stream starts; and a stream's,
    // owed as it starts, are tried again within a second.
    decks_refused = true;
    SERATO_ASKS();
    decks_refused = false;
    bool at_start = START(SERATO) && DECKS(FIRST) && !g_decks_owed;
    STOP(SERATO);
    REST();
    decks_refused = true;
    bool music_owed = START(MUSIC) && DECKS(ALL) && g_decks_owed;
    decks_refused = false;
    usleep((OWED_RETRY_MS + 200) * 1000);
    check(at_start && music_owed && DECKS(0) && !g_decks_owed,
          "owed decks: Serato's set as its stream starts; a stream's tried again within a second", "");
    STOP(MUSIC);
    REST();

    // Serato's stream starting more than 5 s after it asked: the decks went back on thru meanwhile, and its stream gets its
    // own decks, not USB audio; another app's stream, after the same wait, gets USB audio; and once Serato's process has
    // gone, nothing is kept for it.
    SERATO_ASKS();
    usleep((RESUME_WAIT_MS + 400) * 1000);
    bool waited_thru = DECKS(ALL);
    bool late_own = START(SERATO) && DECKS(FIRST);
    STOP(SERATO);
    REST();
    SERATO_ASKS();
    usleep((RESUME_WAIT_MS + 400) * 1000);
    bool other_usb = START(MUSIC) && DECKS(0);
    STOP(MUSIC);
    REST();
    SERATO_ASKS();
    usleep((RESUME_WAIT_MS + 400) * 1000);
    DRIVER(RemoveDeviceClient)(NULL, kObjDevice, &serato_ci);
    bool app_forgotten = g_app_pid == 0;
    DRIVER(AddDeviceClient)(NULL, kObjDevice, &serato_ci);
    check(waited_thru && late_own && other_usb && app_forgotten,
          "Serato's stream starting long after it asked: its own decks; another app's then: USB audio; Serato gone: nothing kept", "");

    check(START(MUSIC) && DECKS(0), "Music first: USB audio", "");
    SERATO_ASKS();
    check(DECKS(0), "then Serato: the decks in use stay as they are", "");
    START(SERATO);
    BY_HAND(SECOND);
    unplug();
    check(g_resume_pending && !g_decks_set && stored == SECOND, "unplugged", "");
    box_again();
    connect_box(0, atomic_load(&g_conn_gen));
    check(DECKS(SECOND), "and back: as they were", "");
    APP_THRU(FIRST);   // from an older session, say
    SERATO_ASKS();
    check(DECKS(SECOND), "Serato asks: as at the unplug, not as in an older session", "");
    check(START(SERATO) && DECKS(SECOND), "its stream is back: still so", "");
    STOP(SERATO);
    REST();
    unplug();
    box_again();
    connect_box(0, atomic_load(&g_conn_gen));
    check(DECKS(ALL) && !g_decks_set, "unplugged with nothing streaming, and back: thru", "");

    // Serato DJ Pro 2.5.5's openings, as recorded (2026-12-17): it quits with each deck as the DJ left it, the decks go on
    // thru, and it opens. It asks for its decks (the Api, before its first question), asks the box four times, starts its
    // stream about 100 ms later, and asks four times more about 150 ms after that: it goes by that answer. Left: none on
    // thru, every other deck from the first, every other from the second, all.
    const unsigned left[4] = { 0, 0x55 & ALL, 0xAA & ALL, ALL };
    for (int k = 0; k < 4; k++) {
        SERATO_ASKS();                     // Serato opens, as it always does
        bool went = START(SERATO);
        BY_HAND(left[k]);                  // the DJ sets each deck in Serato
        STOP(SERATO);                      // and quits
        REST();
        bool on_thru = DECKS(ALL);
        SERATO_ASKS();
        usleep(100 * 1000);
        bool opened_again = START(SERATO);
        usleep(150 * 1000);
        bool as_left = DECKS(left[k]);
        char what[160];
        int n = snprintf(what, sizeof what, "an opening with the decks left");
        for (int d = 0; d < NDECKS && n < (int)sizeof what; d++) n += snprintf(what + n, sizeof what - n, " %s", left[k] >> d & 1 ? "THRU" : "INT");
        if (n < (int)sizeof what) snprintf(what + n, sizeof what - n, ": each as it was left, nothing sent as it starts");
        check(went && on_thru && opened_again && as_left && thru_sent == 0, what, "");
        STOP(SERATO);
        REST();
    }

    // The settle check after a connect: Serato asks for its decks during its state dump. Its put-back, 200 ms on, must leave them.
    APP_THRU(FIRST);
    box_again();
    set_idle_routing();
    settle_check("test", atomic_load(&g_conn_gen));
    usleep(50 * 1000);
    SERATO_ASKS();
    atomic_fetch_add(&g_thru_reports, NDECKS);   // the dump's reports of every deck, as the box sends them
    usleep((SETTLE_STATE_MS + 200) * 1000);
    check(DECKS(FIRST), "Serato asks during the settle check: its decks stay as it left them", "");
    usleep((RESUME_WAIT_MS + 400) * 1000);

    // The settle check puts back decks the box has lost: its dump reports them otherwise than the driver knows them.
    bool was_thru = DECKS(ALL);
    decks_lost = true;   // the box's state, read by the check: every deck on USB audio, which nothing set
    settle_check("test", atomic_load(&g_conn_gen));
    usleep((SETTLE_STATE_MS + 200) * 1000);
    decks_lost = false;
    bool all_known = true;
    for (int d = 0; d < NDECKS; d++) all_known = all_known && g_routing_known[d];
    check(was_thru && DECKS(ALL) && all_known, "the settle check puts back decks the box has lost", "");

    // A store that fails: logged, and tried again at the next stop, even with the decks as they were.
    stored = 0; APP_THRU(0);
    BY_HAND(ALL);
    store_fails = true; app_thru_note();
    bool held_back = stored == 0 && g_app_thru_unsaved;
    store_fails = false; app_thru_note();
    check(held_back && stored == ALL && !g_app_thru_unsaved, "a store of Serato's decks that fails is tried again at the next stop", "");

#if TWO_PORTS
    // With a computer on the other port, the box's switches are the other DJ's too: how this Serato leaves its decks isn't
    // noted, at its stop nor at the unplug of a changeover.
    int kept = stored;
    other_port = true;
    box_again();
    SERATO_ASKS();
    START(SERATO);
    BY_HAND(0x66 & ALL);   // the other DJ sets the middle decks
    STOP(SERATO);
    check(stored == kept, "a computer on the other port: Serato's stop keeps nothing of the other DJ's decks", "");
    SERATO_ASKS();
    START(SERATO);
    BY_HAND(0xBB & ALL);
    unplug();
    check(stored == kept, "  nor does unplugging this Mac in mid-stream", "");
    other_port = false;
    box_again();
    connect_box(0, atomic_load(&g_conn_gen));
    STOP(SERATO);
    REST();
    REST();

    // With a computer on the other port, a stream's start sends nothing, and the decks count as in use all the same: Serato
    // asking for its decks mid-stream, once that computer has gone, changes nothing under the stream. The decks going back
    // on thru after the stop send nothing either, and aren't logged as restored.
    other_port = true;
    box_again();
    restored_lines = 0;
    bool started = START(MUSIC);
    bool in_use = g_decks_set && !thru_sent;
    other_port = false;
    thru_sent = 0;
    SERATO_ASKS();
    check(started && in_use && !thru_sent, "a computer on the other port: the start sends nothing, and Serato's asking mid-stream changes nothing", "");
    other_port = true;
    STOP(MUSIC);
    check(restored_lines == 0, "  and the decks going back on thru after the stop, sending nothing, aren't logged as restored", "");
    other_port = false;
    box_again();
    START(MUSIC); STOP(MUSIC); REST();
    check(restored_lines == 1 && DECKS(ALL), "  with this Mac alone they are", "");
    usleep((RESUME_WAIT_MS + 400) * 1000);   // Serato's 5 s wait, from its asking above

    // A box that doesn't say who is on its ports as Serato asks for its decks: they are owed, and in use, and its stream's
    // start sets them as Serato left them (the stream's own decks are those it is owed).
    APP_THRU(0x04 & ALL ? 0x04 : 0x01);
    unsigned owed_mask = app_thru_mask();
    port_silent = true;
    box_again();
    SERATO_ASKS();
    bool owed = g_decks_owed && g_decks_set;
    port_silent = false;
    box_again();
    bool silent_start = START(SERATO);
    check(owed && silent_start && thru_sent && DECKS(owed_mask) && !g_decks_owed,
          "the box silent as Serato asks: its decks owed, and set as its stream starts", "");
    STOP(SERATO);
    REST();

    // A computer on the other port that goes without this Mac being told (its 0x46 missed while this Mac's reports were
    // off): the settle check asks who is on the ports, and the decks go back on thru as if it had been told.
    box_again();
    set_usb_switches(true);
    other_port = true;
    settle_box("Test", atomic_load(&g_conn_gen));
    bool seen_there = g_st.port_b != 0;
    other_port = false;
    settle_box("Test", atomic_load(&g_conn_gen));
    bool seen_gone = g_st.port_b == 0;
    usleep((RESUME_WAIT_MS + STOP_WAIT_MS + 500) * 1000);
    check(seen_there && seen_gone && DECKS(ALL),
          "a computer gone from the other port unannounced: noticed by the settle check, the decks back on thru", "");
#endif
#if RATE_BY_BOX
    // A connect reads the box's rate once, in the open (rate_at_connect), streaming or not: the decks' part adds no read.
    unplug();
    plug_in();
    cmds_sent = 0;
    connect_box(0, atomic_load(&g_conn_gen));
    int rate_reads = 0;
    for (int i = 0; i < cmds_sent && i < (int)sizeof cmd_log; i++) rate_reads += cmd_log[i] == CMD_GET_RATE;
    check(cmds_sent <= (int)sizeof cmd_log && rate_reads == 1, "a connect with nothing streaming reads the box's rate once", "");

    // The rate the box owns, against the HAL's handshake: the device listed at the first rate, nothing streaming.
    {
        const Float64 rates[] = { RATES };
        const uint32_t r1 = (uint32_t)rates[0], r2 = (uint32_t)rates[1];
        AudioServerPlugInHostRef host_was = g_host;
        g_host = &host;
        box_again();
        #define RATE_AT(r) do { pthread_mutex_lock(&g_mutex); g_sr = (r); pthread_mutex_unlock(&g_mutex); \
                                ST_LOCK(); g_st.box_rate = (r); ST_UNLOCK(); } while (0)
        // The switch moved and moved back before the HAL acted: the stale request takes the box's rate, not its own.
        RATE_AT(r1); atomic_store(&g_hal_listed, true); atomic_store(&cfg_asked, 0);
        rate_follow(r2, "Test");
        usleep(50 * 1000);
        bool asked = atomic_load(&cfg_asked) == 1 && atomic_load(&cfg_action) == r2;
        rate_follow(r1, "Test");
        config_change(kObjDevice, atomic_load(&cfg_action));   // the HAL acts on the first request
        check(asked && g_sr == r1, "the rate switch moved and moved back before the HAL acted: the device stays at the box's rate", "");
        // A request the HAL aborts: the next stream start asks for it again.
        RATE_AT(r1); atomic_store(&cfg_asked, 0);
        rate_follow(r2, "Test");
        usleep(50 * 1000);
        bool first = atomic_load(&cfg_asked) == 1;             // and the HAL aborts it: nothing changes
        bool started = DRIVER(StartIO)(NULL, kObjDevice, 5) == 0;
        usleep(50 * 1000);
        check(first && started && atomic_load(&cfg_asked) == 2 && atomic_load(&cfg_action) == r2,
              "a rate change the HAL aborted is asked for again as a stream starts", "");
        DRIVER(StopIO)(NULL, kObjDevice, 5);
        box_again();
        // The device listed between rate_follow's test and its write of the rate: the change is asked for too.
        RATE_AT(r1); atomic_store(&g_hal_listed, false); atomic_store(&cfg_asked, 0);
        list_at_rate_store = true;
        rate_follow(r2, "Test");
        usleep(50 * 1000);
        check(g_sr == r2 && atomic_load(&cfg_asked) == 1 && atomic_load(&cfg_action) == r2,
              "the device listed as the box's new rate is taken: the change is asked for as well", "");
        list_at_rate_store = false;
        RATE_AT(r1);
        #undef RATE_AT
        g_host = host_was;
    }
#endif

    stored = FIRST;
    APP_THRU(0);
    app_thru_load();
    check(g_app_thru[0] == 1 && app_thru_mask() == FIRST, "the Mac restarts: what was kept is read", "");
    const int silly[] = { ALL + 1, -1, 99, -2 };   // -2: a string in its place
    bool left_out = true;
    for (size_t i = 0; i < sizeof silly / sizeof *silly; i++) {
        stored = silly[i];
        APP_THRU(0);
        app_thru_load();
        left_out = left_out && app_thru_mask() == 0;
    }
    check(left_out, "a value that makes no sense isn't: USB audio", "");
    g_host = NULL;
    CFRelease(yes);
#endif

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
    // None found for over 500 ms, and the next look finds none either: the completions that follow at once don't each wait up
    // to a frame on the USB queue again; one after FN_RETRY_MS does.
    frames_stuck = true;
    g_fn_edge_at = mach_absolute_time() - (uint64_t)((FN_OVERDUE_MS + 10) * ticks_per_ms());
    g_fn_tried_at = 0;
    dp_ref_from_frames();
    frame_asks = 0;
    for (int i = 0; i < 5; i++) dp_ref_from_frames();
    int at_once = frame_asks;
    usleep((useconds_t)(FN_RETRY_MS * 1000 + 500));
    dp_ref_from_frames();
    printf("      %d frame number calls at the next 5 completions, %d after %.0f ms\n", at_once, frame_asks - at_once, FN_RETRY_MS);
    check(at_once == 0 && frame_asks > at_once, "an overdue frame start not found: looked for again only after a pause", "");
    frames_stuck = false;
    frames_stuck = true;
    plug_in();
    check(DRIVER(StartIO)(NULL, kObjDevice, 7) != 0 && all_unlocked() && !atomic_load(&g_io_running), "a frame number that never changes: no stream, and an error", "");
    frames_stuck = false;
    check(stream_runs(), "  and the next stream starts", "");

    // The box's memory gone before the driver hears of it.
    gone_cases();
    writer_case();

    // The driver's own cases.
    box_cases();

    printf("test-usb-faults: %s\n", failed ? "FAIL" : "PASS");
    fflush(stdout);
    _exit(failed != 0);   // a thru restore may still be waiting on the hot-plug queue
} }
