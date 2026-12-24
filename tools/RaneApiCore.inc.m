/* tools/RaneApiCore.inc.m: what the Api frameworks share beneath their exports, the same in the four drivers
   (tools/shared.txt): the open handles, each with its callbacks (Rane's NewClientConnection); finding the driver's device
   and status, and waiting for a box the driver is opening; one HID command at a time through the driver; listening to IOKit
   and the driver for the box coming and going and for its reports (no polling); and the connect sequence Rane's libraries run. Each Api
   (tools/<Box>Api.m) keeps its own exports, with Rane's names, types, return codes and behaviour for that box, and its own
   report dispatch. It defines, before including this file:
     API_SUBSYSTEM, API_EVENT_QUEUE  its log subsystem and its event queue's label (one per framework: several can be
                                     loaded in one process)
     DEVICE_UID, PLUGIN_BUNDLE       the driver's device UID and plug-in bundle ID
     PROP_HID_COMMAND, PROP_STATUS,  the driver's custom properties
     PROP_UNSOL_QUEUE
     STATUS_T                        the driver's status packet type (plugin/RaneStatus.h's RaneStatusPacket)
     VID, PID, BCD_RUNNING           the box's USB IDs; BCD_RUNNING (optional) its firmware's bcdDevice
     CMD_PORT_STATUS                 0x45, for a box that has it (optional: without it, a connect reports {1, 0}, as
                                     Rane's Sl3Api does); CMD_BOOT_DEVICE (optional): 0x13, for a framework whose Rane
                                     original asks it
     HID_REPORT_LEN, HID_MAX_ARGS    the HID report's size, and the arguments one carries
     RH_OK, RH_ERR_NO_REPLY,         its return codes
     RH_ERR_BAD_ARG, RH_ERR_WRONG_REPLY,
     RH_ERR_NOT_CONNECTED
     port_cb_t                       its port-status callback type, taking an RH_usb_port_status_t {this_port, other_port}
     CLIENT_CALLBACKS                its callbacks' members of a Client, including `port_cb_t port;`
   and, if it needs them:
     STATUS_CONNECTED(st)            whether status st says its box is open (default: st.connected; a driver that
                                     drives several models checks the model too)
     EXTRA_CONNECT(dev)              more to read from the driver at the box's connect, before the port status
     EXTRA_LISTEN(dev, add)          more of the driver's properties to listen to: called on the event queue as the core
                                     adds its listeners to the device (add true) and removes them (false)
   and declares `static void dispatch_report(const uint8_t pkt[HID_REPORT_LEN]);`, which passes one queued report to its
   clients' callbacks. State is file-static, with no Objective-C classes: each framework has its own copy. */

#ifndef STATUS_CONNECTED
#define STATUS_CONNECTED(st) ((st).connected)
#endif

#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>
#include <pthread.h>
#include <stdatomic.h>
#include <os/log.h>

/* One open handle and its callbacks: the framework's (CLIENT_CALLBACKS), which include port. */
typedef struct {
    uintptr_t id;
    CLIENT_CALLBACKS
} Client;

static pthread_mutex_t g_cmd_lock = PTHREAD_MUTEX_INITIALIZER;     /* one command at a time per process */
static uint32_t g_seq = 1;                                          /* request tags (under g_cmd_lock) */

static pthread_mutex_t g_state_lock = PTHREAD_MUTEX_INITIALIZER;   /* the fields below */
static Client   *g_clients;              /* open handles */
static int       g_nclients, g_cap_clients;
static uintptr_t g_next_handle = 1;      /* Rane's counter starts at 1 and never reuses a value */
static bool      g_ever_opened;          /* a handle has been opened in this process (read by SL4Api's _Z18SL4_set_sampleratei, which takes no handle) */
static int       g_buffer_ms = 5;        /* the control panel's latency setting (the framework's set_buffer_millisecs) */

static dispatch_queue_t  g_event_q;      /* where every event is handled and every callback runs, in order */
static _Atomic(pthread_t) g_event_thread; /* the thread running a block on g_event_q, while it runs (EVENT_Q_BLOCK) */
static int  g_this_port;                 /* this computer's port number, from 0x45 at connect (g_event_q) */

/* Every exported call is logged at debug level with its result, plus what was sent to and received
   from the box, so a client's use of the API can be followed without a debugger:
     log stream --level debug --predicate 'subsystem == "<API_SUBSYSTEM>"'
   Debug-level messages cost almost nothing unless a log stream asks for them. The box's own exports
   forward to RH_*, so they log under the RH_* name. */
static os_log_t api_log(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create(API_SUBSYSTEM, "api"); });
    return log;
}
#define TRACE(fmt, ...) os_log_debug(api_log(), "%{public}s" fmt, __func__, ##__VA_ARGS__)
#define RET(e) ({ int ret_ = (e); TRACE(" -> %d", ret_); ret_; })

/* ============================================================================
 * Handles
 * ============================================================================ */

/* The client for handle h, or NULL (call with g_state_lock held). */
static Client *client_locked(void *h) {
    for (int i = 0; i < g_nclients; i++)
        if (g_clients[i].id == (uintptr_t)h) return &g_clients[i];
    return NULL;
}

static bool handle_ok(void *h) {
    pthread_mutex_lock(&g_state_lock);
    bool ok = h != NULL && client_locked(h) != NULL;
    pthread_mutex_unlock(&g_state_lock);
    return ok;
}

/* A copy of every open client, for calling their callbacks without holding the lock (a callback
   may call back into the API). The caller frees it. */
static Client *clients_snapshot(int *n) {
    pthread_mutex_lock(&g_state_lock);
    *n = g_nclients;
    Client *copy = NULL;
    if (g_nclients > 0 && (copy = malloc(sizeof(Client) * (size_t)g_nclients)))
        memcpy(copy, g_clients, sizeof(Client) * (size_t)g_nclients);
    else
        *n = 0;
    pthread_mutex_unlock(&g_state_lock);
    return copy;
}

/* ============================================================================
 * The driver: its device, status and properties
 * ============================================================================ */

/* The box's CoreAudio device, cached; the cache is dropped whenever the system's device list
   changes (the device only exists while a box is attached). */
static _Atomic AudioObjectID g_dev = kAudioObjectUnknown;
static OSStatus devices_changed(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *c) {
    atomic_store(&g_dev, kAudioObjectUnknown);
    return 0;
}

static AudioObjectID find_hal_device(void) {
    /* Once per process: listen for changes to the device list, which drop the cache. */
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        AudioObjectPropertyAddress da = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        AudioObjectAddPropertyListener(kAudioObjectSystemObject, &da, devices_changed, NULL);
    });
    /* Use the cached device while there is one. */
    AudioObjectID dev = atomic_load(&g_dev);
    if (dev != kAudioObjectUnknown) return dev;
    /* Otherwise look it up by the HAL plug-in's device UID, and cache it. */
    AudioObjectPropertyAddress a = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef uid = CFSTR(DEVICE_UID);
    UInt32 sz = sizeof(dev);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof(uid), &uid, &sz, &dev) != noErr) return kAudioObjectUnknown;
    atomic_store(&g_dev, dev);
    return dev;
}

static bool hal_get_status(STATUS_T *outSt) {
    /* Without the driver's device there is no status. */
    AudioObjectID dev = find_hal_device();
    if (dev == kAudioObjectUnknown) return false;
    /* Read the status property, which the driver returns as a CFData. */
    AudioObjectPropertyAddress a = { PROP_STATUS, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof(d);
    bool ok = false;
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) == noErr && d) {
        /* Copy what the driver sent (zero-filling the rest if it is shorter); it counts as a status
           if it holds every field before boot_mode. */
        memset(outSt, 0, sizeof *outSt);
        CFIndex n = CFDataGetLength(d);
        memcpy(outSt, CFDataGetBytePtr(d), (size_t)(n < (CFIndex)sizeof *outSt ? n : (CFIndex)sizeof *outSt));
        ok = n >= (CFIndex)offsetof(STATUS_T, boot_mode);
        CFRelease(d);
    }
    return ok;
}

/* A matching dictionary for a box with the framework's IDs, the caller's to release (CF_RETURNS_RETAINED, for the static
   analyzer: the name has no Create or Copy). With BCD_RUNNING defined, only one running its firmware (a box in its
   loader, which the driver never opens, isn't one to wait for). */
static CF_RETURNS_RETAINED CFMutableDictionaryRef usb_box_matching(void) {
    CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);   /* the entry the driver opens (find_box_service) */
    if (!m) return NULL;
    int v = VID, p = PID;
    CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &v);
    CFNumberRef pn = CFNumberCreate(NULL, kCFNumberIntType, &p);
    CFDictionarySetValue(m, CFSTR(kUSBVendorID), vn);
    CFDictionarySetValue(m, CFSTR(kUSBProductID), pn);
    CFRelease(vn); CFRelease(pn);
#ifdef BCD_RUNNING
    int bcd = BCD_RUNNING;
    CFNumberRef bn = CFNumberCreate(NULL, kCFNumberIntType, &bcd);
    CFDictionarySetValue(m, CFSTR(kUSBDeviceReleaseNumber), bn);
    CFRelease(bn);
#endif
    return m;
}
/* The registry entry ID of such a box in the USB registry, or 0. */
static uint64_t usb_registry_entry(void) {
    CFMutableDictionaryRef m = usb_box_matching();
    if (!m) return 0;
    /* Any match means a box is attached. */
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, m);
    if (!s) return 0;
    uint64_t id = 0;
    if (IORegistryEntryGetRegistryEntryID(s, &id) != KERN_SUCCESS || !id) id = UINT64_MAX;   /* there, if not known by its ID */
    IOObjectRelease(s);
    return id;
}
static inline bool in_usb_registry(void) {   /* inline: not every framework calls it */ return usb_registry_entry() != 0; }

/* The box's HAL plug-in is loaded in coreaudiod. */
static bool driver_loaded(void) {
    AudioObjectPropertyAddress a = { kAudioHardwarePropertyTranslateBundleIDToPlugIn, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef bundle = CFSTR(PLUGIN_BUNDLE);
    AudioObjectID plugin = kAudioObjectUnknown;
    UInt32 sz = sizeof plugin;
    return AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof bundle, &bundle, &sz, &plugin) == noErr &&
           plugin != kAudioObjectUnknown;
}

/* The driver's device, ready for commands (it has opened the box): what Rane's library calls
   connected. Just after the box is plugged in, it is in the USB registry before the driver has
   opened it and listed its device: usually tens of milliseconds, about a second if macOS refuses
   the first open. A client that watches USB itself can call in that window (Serato DJ Pro 2.5.5
   sends its hardware check about 25 ms after the box appears, measured with an SL 2, and does not retry), so while the box
   is in the registry and the driver is loaded, wait for the device, up to READY_WAIT_MS. */
#define READY_WAIT_MS 2000
#define READY_POLL_MS 20
static _Atomic uint64_t g_ready_timed_out;   /* the box's registry entry whose wait timed out: not waited for again, so a
                                                box the driver never opens doesn't cost READY_WAIT_MS a call */
static AudioObjectID ready_hal_device(void) {
    for (int waited = 0; ; waited += READY_POLL_MS) {
        /* Ready: the device is listed and the driver reports the box open. */
        AudioObjectID dev = find_hal_device();
        STATUS_T st;
        bool have_st = dev != kAudioObjectUnknown && hal_get_status(&st);
        if (have_st && STATUS_CONNECTED(st)) return dev;
        /* Not ready, and not about to be: no box, a box in boot mode (which the driver never opens), no driver to open
           it, or the same arrival as a wait that timed out. */
        uint64_t entry = usb_registry_entry();
        if ((have_st && st.boot_mode) || !entry || entry == atomic_load(&g_ready_timed_out) || !driver_loaded())
            return kAudioObjectUnknown;
        /* Waited long enough for this arrival. */
        if (waited >= READY_WAIT_MS) {
            atomic_store(&g_ready_timed_out, entry);
            TRACE(": the driver hasn't opened the box within %d ms: not waited for again until it arrives again", READY_WAIT_MS);
            return kAudioObjectUnknown;
        }
        if (waited == 0) TRACE(": the box is attached but the driver has not opened it yet: waiting");
        usleep(READY_POLL_MS * 1000);
    }
}

static inline bool is_connected(void) {   /* inline: not every framework calls it */ return ready_hal_device() != kAudioObjectUnknown; }

/* Send one HID command through the driver and get the box's reply, whatever its opcode. RH_OK
   (reply_out holds the reply), RH_ERR_NOT_CONNECTED or RH_ERR_NO_REPLY. */
static int hid_request(uint8_t cmd, const uint8_t *args, size_t nargs, uint8_t *reply_out) {
    /* No driver device (after waiting for one that is on its way) means no box; otherwise take the
       lock so each command gets its own reply. */
    AudioObjectID dev = ready_hal_device();
    if (dev == kAudioObjectUnknown) return RH_ERR_NOT_CONNECTED;
    pthread_mutex_lock(&g_cmd_lock);

    /* Build the request: the driver sends it when it is written, and the next read returns the
       reply with our tag. */
    uint8_t req[HID_REPORT_LEN] = {0};
    req[0] = cmd;
    uint32_t seq = g_seq++;
    memcpy(req + 1, &seq, 4);
    if (args && nargs > 0) memcpy(req + 5, args, nargs > HID_MAX_ARGS ? HID_MAX_ARGS : nargs);
    AudioObjectPropertyAddress a = { PROP_HID_COMMAND, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef in = CFDataCreate(kCFAllocatorDefault, req, HID_REPORT_LEN);
    OSStatus st = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof(CFDataRef), &in);
    CFRelease(in);

    /* Read the reply back (the driver keeps it even when the write failed, so always take it). */
    int result = RH_ERR_NO_REPLY;
    CFDataRef out = NULL;
    UInt32 sz = sizeof(CFDataRef);
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &out) == noErr && out) {
        /* Copy at most one report, and accept it only if the write succeeded and it carries our tag. */
        uint8_t reply[HID_REPORT_LEN] = {0};
        CFIndex n = CFDataGetLength(out);
        memcpy(reply, CFDataGetBytePtr(out), (size_t)(n < HID_REPORT_LEN ? n : HID_REPORT_LEN));
        CFRelease(out);
        if (st == noErr && memcmp(reply + 1, req + 1, 4) == 0) {
            if (reply_out) memcpy(reply_out, reply, HID_REPORT_LEN);
            result = RH_OK;
        }
    }
    pthread_mutex_unlock(&g_cmd_lock);
    if (result == RH_OK && reply_out && reply_out[0] != cmd)
        TRACE(": command 0x%02x answered 0x%02x", cmd, reply_out[0]);
    return result;
}

/* As Rane's SendHidRequest: a reply with another opcode (0xFF, 0xFE, 0xFD) is RH_ERR_WRONG_REPLY. */
static int hid_command(uint8_t cmd, const uint8_t *args, size_t nargs, uint8_t reply[HID_REPORT_LEN]) {
    int e = hid_request(cmd, args, nargs, reply);
    if (e) return e;
    return reply[0] == cmd ? RH_OK : RH_ERR_WRONG_REPLY;
}

#ifdef CMD_PORT_STATUS
/* Ask the box which USB port this computer is on (0x45: [5] this port's index, 0 = A, 1 = B; [6] 1 = a computer is on the
   other), as port numbers: 1 = A, 2 = B; the other's, or 0 for no computer there. As hid_command returns. */
static int port_status_ask(int *this_port, int *other_port) {
    uint8_t r[HID_REPORT_LEN];
    int e = hid_command(CMD_PORT_STATUS, NULL, 0, r);
    if (e) return e;
    *this_port = r[5] ? 2 : 1;
    *other_port = r[6] ? (r[5] ? 1 : 2) : 0;
    return RH_OK;
}
#endif

/* The port-status callback of every handle that has one. */
static void notify_port_status(int this_port, int other_port) {
    TRACE(": port-status callback {%d, %d}", this_port, other_port);
    int n;
    Client *cs = clients_snapshot(&n);
    for (int i = 0; i < n; i++) {
        if (!cs[i].port) continue;
        RH_usb_port_status_t ps = { this_port, other_port };
        cs[i].port(&ps);
    }
    free(cs);
}

/* The box has become reachable (Rane's HandleDeviceConnected): learn this computer's port and tell the clients. Rane's
   asks first whether the box is a boot device: some of its libraries ask the box (0x13, CMD_BOOT_DEVICE), others their
   kernel extension. Here only a framework that defines CMD_BOOT_DEVICE asks, and as Rane's does: a box in its loader is
   reported as port 1 without asking more, and a 0x13 that fails or is answered with another command reports {0, 0}
   (Rane's SL4Api 2.0.1f1 and Sixty Apis). The other frameworks' boxes refuse 0x13 and their Rane originals never send
   it; for them the driver's having opened the box says it runs its firmware (it never opens one in its loader). Then
   0x45 gives this computer's port and whether a computer is on the other; a 0x45 that fails reports {0, 0}. A box
   without 0x45 (no CMD_PORT_STATUS: the SL 3, which refuses it) has one port: {1, 0}, as Rane's Sl3Api reports at every
   connect. connect_ask asks: RH_OK with the two ports, or the failed command's code (RH_ERR_WRONG_REPLY: refused);
   ev_try_connect tells the clients. */
static int connect_ask(int *this_port, int *other_port) {
#ifdef CMD_BOOT_DEVICE
    /* Boot device or not. */
    uint8_t r[HID_REPORT_LEN];
    int e = hid_command(CMD_BOOT_DEVICE, NULL, 0, r);
    if (e) return e;
    if (r[5] != 0) {
        *this_port = 1;
        *other_port = r[6] ? 2 : 0;
        return RH_OK;
    }
#endif
    /* This computer's port (index 0/1 -> 1/2), and the other port's if a computer is there. */
    *this_port = 1;
    *other_port = 0;
#ifdef CMD_PORT_STATUS
    return port_status_ask(this_port, other_port);
#else
    return RH_OK;
#endif
}

/* This process's queued reports, as a CFData of 64-byte reports (NULL if none). */
static CFDataRef read_queue(AudioObjectID dev) {
    AudioObjectPropertyAddress a = { PROP_UNSOL_QUEUE, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof(d);
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr) return NULL;
    return d;
}

/* Every block run on g_event_q is written with this, so a close called from it (a callback closing a handle) can tell it
   is on the queue, and doesn't wait for itself (close_handle). The thread is compared as pthread_equal does: macOS's
   pthread_t is a pointer. A macro, not a function returning a block: that would have ARC copy the block with
   objc_retainBlock, which isn't known to be on macOS 12 (tools/check-macos-calls.sh). */
#define EVENT_Q_BLOCK(...) ^{ atomic_store(&g_event_thread, pthread_self()); __VA_ARGS__; atomic_store(&g_event_thread, (pthread_t)NULL); }

/* ============================================================================
 * Events: the box coming and going, its reports, the connect sequence
 * ============================================================================
 * Rane's libraries learn of the box from IOKit and of its reports from their kernel extension, and tell their clients
 * "gone" only when the box's USB device goes. Here: the box's arrival and removal from IOKit's notifications; its reports
 * and whether the driver has it open from the driver's own notifications on its queue and status properties (the driver
 * tells the HAL of both: prop_notify). Every event only notes what it needs where it arrives and runs the rest on
 * g_event_q as a EVENT_Q_BLOCK, so the callbacks keep their order, and a client closing a handle in one doesn't wait for
 * itself. Nothing runs on a timer but the connect sequence's retry, which has a limit. */
static dispatch_queue_t g_iokit_q;             /* IOKit's notifications arrive here (the port's queue) */
static uint64_t g_told;                        /* the USB registry entry ID of the device the clients were last told about,
                                                  0 for none (g_event_q) */
static AudioObjectID g_listened = kAudioObjectUnknown;   /* the device the two property listeners are on (g_event_q) */
static uint32_t g_try_gen;                     /* the connect retries' generation: a newer try cancels an older (g_event_q) */
static int g_try_left;                         /* connect tries left for g_try_id (g_event_q) */
static uint64_t g_try_id;
#define CONNECT_TRIES    10
#define CONNECT_RETRY_MS 100
/* The registry entry IDs an IOKit callback found, carried to g_event_q (a block can't hold an array itself). */
typedef struct { uint64_t id[16]; int n; } EntryIDs;
static void ev_try_connect(void);

/* The device the driver has open, from its status: its registry entry ID, or, from a driver too old to say, any box
   attached. 0 if the driver doesn't have the box open. */
static uint64_t ev_open_entry(void) {
    STATUS_T st;
    AudioObjectID dev = find_hal_device();
    if (dev == kAudioObjectUnknown || !hal_get_status(&st) || !STATUS_CONNECTED(st)) return 0;
    if (st.status_layout == RANE_STATUS_LAYOUT && st.dev_regid) return st.dev_regid;
    return usb_registry_entry();
}

/* The queue read and its reports passed on, while the clients have been told of the box (before, dropped: Rane's clients
   never see what came before a connect). */
static void ev_read_queue(void) {
    AudioObjectID dev = find_hal_device();
    CFDataRef d = dev == kAudioObjectUnknown ? NULL : read_queue(dev);
    if (!d) return;
    CFIndex len = CFDataGetLength(d);
    const uint8_t *bytes = CFDataGetBytePtr(d);
    if (g_told) for (CFIndex off = 0; off + HID_REPORT_LEN <= len; off += HID_REPORT_LEN) dispatch_report(bytes + off);
    CFRelease(d);
}

/* The driver's queue or status changed (a HAL thread): on g_event_q, the reports read, then a connect tried. */
static OSStatus ev_property(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *c) {
    bool queued = false;
    for (UInt32 i = 0; i < n; i++) if (a[i].mSelector == PROP_UNSOL_QUEUE) queued = true;
    dispatch_async(g_event_q, EVENT_Q_BLOCK({ if (queued) ev_read_queue(); ev_try_connect(); }));
    return 0;
}

/* The listeners onto the device the list has now, whatever its ID (a coreaudiod restart may give the same one to a new
   device, with none of the old listeners): taken off the old, put on the new; then the queue read, since the driver
   registers this process as a reader at its first read, and a report queued while the device was out of the list
   brought no notification. */
static void ev_listen_device(void) {
    AudioObjectPropertyAddress q = { PROP_UNSOL_QUEUE, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectPropertyAddress st = { PROP_STATUS, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (g_listened != kAudioObjectUnknown) {
        AudioObjectRemovePropertyListener(g_listened, &q, ev_property, NULL);
        AudioObjectRemovePropertyListener(g_listened, &st, ev_property, NULL);
#ifdef EXTRA_LISTEN
        EXTRA_LISTEN(g_listened, false);
#endif
    }
    g_listened = find_hal_device();
    if (g_listened == kAudioObjectUnknown) return;
    AudioObjectAddPropertyListener(g_listened, &q, ev_property, NULL);
    AudioObjectAddPropertyListener(g_listened, &st, ev_property, NULL);
#ifdef EXTRA_LISTEN
    EXTRA_LISTEN(g_listened, true);
#endif
    ev_read_queue();
}

/* The device list changed (a HAL thread): the cached device dropped at once, as client threads read it; on g_event_q, the
   listeners moved and a connect tried. */
static OSStatus ev_devices(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *c) {
    atomic_store(&g_dev, kAudioObjectUnknown);
    dispatch_async(g_event_q, EVENT_Q_BLOCK({ ev_listen_device(); ev_try_connect(); }));
    return 0;
}

/* The registry entry IDs of an IOKit iterator's services, which also re-arms it. */
static EntryIDs ev_drain(io_iterator_t it) {
    EntryIDs ids = { .n = 0 };
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        uint64_t id = 0;
        if (ids.n < 16 && IORegistryEntryGetRegistryEntryID(s, &id) == KERN_SUCCESS) ids.id[ids.n++] = id;
        IOObjectRelease(s);
    }
    return ids;
}
/* A box's device arrived (IOKit's queue): on g_event_q, a connect tried (the driver may have it open by then; if not, its
   status notification brings the next try). */
static void ev_arrived(void *refcon, io_iterator_t it) {
    ev_drain(it);
    dispatch_async(g_event_q, EVENT_Q_BLOCK(ev_try_connect()));
}
/* A box's device went (IOKit's queue): on g_event_q, "gone" ({0, 0}) if it is the one the clients were told about, and
   only then; then a connect tried, as a restarted box's new device may already be open. */
static void ev_terminated(void *refcon, io_iterator_t it) {
    EntryIDs ids = ev_drain(it);
    dispatch_async(g_event_q, EVENT_Q_BLOCK({
        for (int i = 0; i < ids.n; i++)
            if (g_told && ids.id[i] == g_told) {
                g_told = 0;
                g_this_port = 0;
                notify_port_status(0, 0);
            }
        ev_try_connect();
    }));
}

/* The connect sequence, for the device the driver has open, once for each such device, while a handle is open: the
   queue's old reports dropped, then 0x13 and 0x45 (connect_ask). A command left without a reply is asked again
   CONNECT_RETRY_MS later, up to CONNECT_TRIES times for that device; then {0, 0}, as Rane's for a 0x45 that fails. A
   refusal is an answer: {0, 0} at once. Every event ends here; it does nothing when there's nothing new. */
static void ev_try_connect(void) {
    /* A handle open, the driver having a box open, and not the one the clients were told about. */
    pthread_mutex_lock(&g_state_lock);
    bool open = g_nclients > 0;
    pthread_mutex_unlock(&g_state_lock);
    uint64_t id = open ? ev_open_entry() : 0;
    if (!id || id == g_told) return;
    /* The driver has another device open than the one the clients were told about: that one has gone (a restarted box
       whose new device was opened before its old one's removal reached here), so "gone" comes first. */
    if (g_told) {
        g_told = 0;
        g_this_port = 0;
        notify_port_status(0, 0);
    }
    /* A new device's first try: its tries counted from the full number, any retry still to come for another cancelled. */
    if (id != g_try_id) { g_try_id = id; g_try_left = CONNECT_TRIES; }
    uint32_t gen = ++g_try_gen;
    if (g_try_left == CONNECT_TRIES) {
        AudioObjectID dev = find_hal_device();
        CFDataRef old = read_queue(dev);
        if (old) CFRelease(old);
#ifdef EXTRA_CONNECT
        EXTRA_CONNECT(dev);
#endif
    }
    int this_port, other_port;
    int e = connect_ask(&this_port, &other_port);
    if ((e == RH_ERR_NO_REPLY || e == RH_ERR_NOT_CONNECTED) && --g_try_left > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, CONNECT_RETRY_MS * NSEC_PER_MSEC), g_event_q,
                       EVENT_Q_BLOCK({ if (gen == g_try_gen) ev_try_connect(); }));
        return;
    }
    g_told = id;
    g_try_id = 0;
    g_this_port = e == RH_OK ? this_port : 0;
    if (e == RH_OK) notify_port_status(this_port, other_port);
    else notify_port_status(0, 0);
}

/* Once per process, on g_event_q: IOKit's notifications for the box's device (one matching dictionary each: each call
   takes one), their iterators drained to arm them; the device-list listener; the listeners on the device. The port and
   the listeners stay for the process, as the device-list listener does (IONotificationPortDestroy isn't known to be on
   macOS 12). */
static void ev_setup(void) {
    static bool done;
    if (done) return;
    done = true;
    g_iokit_q = dispatch_queue_create(API_EVENT_QUEUE ".iokit", DISPATCH_QUEUE_SERIAL);
    IONotificationPortRef port = IONotificationPortCreate(kIOMainPortDefault);
    if (port) {
        IONotificationPortSetDispatchQueue(port, g_iokit_q);
        io_iterator_t arrived = 0, gone = 0;
        CFMutableDictionaryRef m = usb_box_matching();
        if (m && IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, m, ev_arrived, NULL, &arrived) == KERN_SUCCESS)
            ev_drain(arrived);
        m = usb_box_matching();
        if (m && IOServiceAddMatchingNotification(port, kIOTerminatedNotification, m, ev_terminated, NULL, &gone) == KERN_SUCCESS)
            ev_drain(gone);
    }
    AudioObjectPropertyAddress da = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(kAudioObjectSystemObject, &da, ev_devices, NULL);
    ev_listen_device();
}

/* From each first open (no handle open before it): the events set up once for the process; the clients told of nothing
   yet, as Rane's new monitor thread starts; a connect tried 20 ms later, so a client that sets its callbacks right after
   its open gets the port status, as with Rane's (whose monitor thread takes about as long to open the box). Called with
   g_state_lock held. Closing the last handle stops nothing: the port and the listeners stay, with no client to tell. */
static void events_start_locked(void) {
    if (!g_event_q) g_event_q = dispatch_queue_create(API_EVENT_QUEUE, DISPATCH_QUEUE_SERIAL);
    if (g_nclients != 1) return;
    dispatch_async(g_event_q, EVENT_Q_BLOCK({ ev_setup(); g_told = 0; g_try_id = 0; }));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), g_event_q, EVENT_Q_BLOCK(ev_try_connect()));
}

/* A new handle, as Rane's NewClientConnection: a counter from 1, with its own callbacks; a first one starts the events.
   bufferMs is RH_open_private's initial buffer size (0 = keep the current one). */
static void *open_handle(int bufferMs) {
    pthread_mutex_lock(&g_state_lock);
    /* Make room for the new client. */
    if (g_nclients == g_cap_clients) {
        int cap = g_cap_clients ? g_cap_clients * 2 : 8;
        Client *grown = realloc(g_clients, sizeof(Client) * (size_t)cap);
        if (!grown) { pthread_mutex_unlock(&g_state_lock); return NULL; }
        g_clients = grown;
        g_cap_clients = cap;
    }
    /* Give it the next handle, with no callbacks. */
    uintptr_t id = g_next_handle++;
    g_clients[g_nclients++] = (Client){ .id = id };
    g_ever_opened = true;
    if (bufferMs >= 1 && bufferMs <= 50) g_buffer_ms = bufferMs;
    TRACE(": handle %lu, open handles %d", (unsigned long)id, g_nclients);
    /* The events, if this is the only handle. */
    events_start_locked();
    pthread_mutex_unlock(&g_state_lock);
    return (void *)id;
}

/* Set one of handle h's callbacks (a Client member): RH_OK, or RH_ERR_BAD_ARG for a handle that isn't open. */
#define SET_CALLBACK(h, field, cb) ({                                   \
        pthread_mutex_lock(&g_state_lock);                              \
        Client *c_ = (h) ? client_locked(h) : NULL;                     \
        if (c_) c_->field = (cb);                                       \
        pthread_mutex_unlock(&g_state_lock);                            \
        c_ ? RH_OK : RH_ERR_BAD_ARG; })

/* Forget handle h (an unknown one is ignored, as Rane's). True if it was open. Once it
   returns, none of h's callbacks runs: callbacks run on g_event_q from a snapshot of the clients (clients_snapshot), so
   the close waits for what that queue is doing, unless it is called from there (a callback closing a handle: every
   block on it is a EVENT_Q_BLOCK). */
static bool close_handle(void *h) {
    pthread_mutex_lock(&g_state_lock);
    Client *c = client_locked(h);
    bool was = c != NULL;
    if (c) {
        *c = g_clients[--g_nclients];
    }
    TRACE(": handle %lu %{public}s, open handles %d", (unsigned long)(uintptr_t)h, was ? "closed" : "unknown", g_nclients);
    dispatch_queue_t q = g_event_q;
    pthread_mutex_unlock(&g_state_lock);
    if (was && q && atomic_load(&g_event_thread) != pthread_self()) dispatch_sync(q, ^{});
    return was;
}
