/* plugin/engine/usb-close.inc.m: closing the box after a disconnect or a fault, and telling the HAL the device list
   changed (usb_release_hid, usb_fault, usb_close_all, device_published, usb_matching, find_box_service, scan_attached,
   notify_device_list_changed), and that the device's report queue or status changed (prop_notify),
   the same in the four drivers (tools/shared.txt). The driver's plugin/<BOX>Device.m includes it after the
   globals it uses (g_boot_mode, g_box_present, g_box_settled, g_hal_safety_us, g_loader_open, g_cap, g_cpipe, g_dev, g_dev_regid, g_hbuf_in, g_hbuf_out, g_hin_bytes, g_hout_bytes, g_hid, g_host,
   g_hout_mtx, g_hpipe_in, g_hpipe_out, g_hw_connected, g_io_running, g_play, g_ppipe, g_q, g_stream_gen) and the
   names of its report queue and status properties (PROP_UNSOL_QUEUE, PROP_STATUS), prop_notify's declaration and its
   bits (`enum { PROP_NOTIFY_QUEUE = 1, PROP_NOTIFY_STATUS = 2 }`, before the first file that calls it; a driver whose
   device has a settings property that clients read, written apart from the status, names it PROP_SETTINGS and adds the
   bit PROP_NOTIFY_SETTINGS = 4; a driver with decks names its thru property PROP_THRU and adds PROP_NOTIFY_THRU = 8), and
   the
   box's own part, declared below and defined by the driver just after the include: usb_match_pid (the box's product ID, or -1 when the driver drives several), svc_kind (what a USB device is)
   and box_stand_in (a stand-in for a box is on). It isn't
   built on its own: it is part of the driver's one translation unit, so its functions stay static and are inlined as
   the compiler sees fit. The driver's engine doc describes this code, and its bug catalogue has its history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

/* What a USB device is to the driver (svc_kind): not a box; the box, running its firmware; the box in its bootloader
   or firmware updater; a box the driver doesn't drive now (another model, while one is attached); or a box in a state
   the driver doesn't know (neither its firmware nor its loader: another bcdDevice, or none), which it leaves alone and
   logs. */
typedef enum { SVC_NONE, SVC_AUDIO, SVC_LOADER, SVC_OTHER, SVC_UNKNOWN } SvcKind;
static int usb_match_pid(void);
static SvcKind svc_kind(io_service_t s);
static bool box_stand_in(void);

/* Release the HID side: its pipes, its interface and the device. */
static void usb_release_hid(void) {
    /* Abort the HID pipes, so the pending read completes and is not queued again. */
    if (g_hpipe_in)  [g_hpipe_in abortWithError:nil];
    if (g_hpipe_out) [g_hpipe_out abortWithError:nil];
    /* Release them and their buffers on g_q (where the read's completion runs), and not while hid_cmd
       is sending on the OUT pipe. */
    if (g_q) dispatch_sync(g_q, ^{
        pthread_mutex_lock(&g_hout_mtx);
        g_hpipe_in = nil; g_hpipe_out = nil;
        g_hbuf_in = nil; g_hbuf_out = nil;
        iobuf_unmap(&g_hin_bytes, HID_REPORT_LEN); iobuf_unmap(&g_hout_bytes, HID_REPORT_LEN);
        pthread_mutex_unlock(&g_hout_mtx);
    });
    /* Then the HID interface and the device itself; the next box is opened from scratch. */
    if (g_hid)  { [g_hid destroy]; g_hid = nil; }
    if (g_dev)  { [g_dev destroy]; g_dev = nil; }
    /* The box's identity first, then the connection: on_usb_removed, on another queue, must never take a device for the
       open one once this one is closing. */
    atomic_store(&g_dev_regid, 0);
    atomic_store(&g_loader_open, false);
    atomic_store(&g_hw_connected, false);
    prop_notify(PROP_NOTIFY_STATUS);
}

/* After an exception (usb_guard): end the stream, if any, and close the box, each step whatever the one before it
   did; then let go of every USB object still held, so the next use opens the box from scratch. */
static void usb_fault(void) {
    dp_stop();
    atomic_store(&g_io_running, false);
    atomic_fetch_add(&g_stream_gen, 1);
    usb_guard("closing the audio interfaces", ^{ usb_release_audio(); });
    usb_guard("closing the HID interface", ^{ usb_release_hid(); });
    /* What a step that threw left: on g_q, as in the two functions above. The schedule off again first, as
       usb_release_audio has it: that may have thrown before its own dp_stop, and a dp_start can have let WriteMix back in. */
    if (g_q) dispatch_sync(g_q, ^{
        dp_stop();
        dp_release();
        cap_release();
        g_cpipe = nil; g_ppipe = nil;
        pthread_mutex_lock(&g_hout_mtx);
        g_hpipe_in = nil; g_hpipe_out = nil;
        g_hbuf_in = nil; g_hbuf_out = nil;
        iobuf_unmap(&g_hin_bytes, HID_REPORT_LEN); iobuf_unmap(&g_hout_bytes, HID_REPORT_LEN);
        pthread_mutex_unlock(&g_hout_mtx);
    });
    g_cap = nil; g_play = nil; g_hid = nil; g_dev = nil;
    /* The box's identity first, then the connection: on_usb_removed, on another queue, must never take a device for the
       open one once this one is closing. */
    atomic_store(&g_dev_regid, 0);
    atomic_store(&g_loader_open, false);
    atomic_store(&g_hw_connected, false);
    prop_notify(PROP_NOTIFY_STATUS);
}

/* The box is gone: stop streaming, then release the HID side (on g_q, like the audio side). */
static void usb_close_all(void) {
    usb_stop_streaming(false);
    if (!usb_guard("closing the box", ^{ usb_release_hid(); })) usb_fault();
}

/* The device is published (in the plug-in's device list, so it shows in the system's device
   lists) only while a box is attached. A box in its bootloader or firmware updater keeps it published so
   clients can read boot_mode from the driver's status property. */
static _Atomic bool g_unlisted;     /* briefly out of the list, to be set up again (relist_device) */
/* Each connection of a box has a number: a box arriving, or a restarted box opened again, starts a new one. Work queued
   for a connection (connect_box's retries, the settle checks) does nothing once another has started. Only the hot-plug
   queue writes it. */
static _Atomic uint32_t g_conn_gen;
/* A box's new device, arriving while the old one was open (on_usb_added), waits: the number it ended the old connection
   at (0: none waits), and the old device's registry entry ID. While no connection has started since, a removal that
   finds the old device no longer open opens the new one, whatever closed the old one. Only the hot-plug queue writes
   them. */
static _Atomic uint32_t g_waiting_gen;
static uint64_t g_waiting_old;
static _Atomic bool g_box_settled;  /* the attached box's first open has settled: it opened, or every try failed */
static _Atomic bool g_hal_listed;   /* the device is in the list as the HAL was last told (notify_device_list_changed) */

/* Tell the HAL that the device's report queue (PROP_NOTIFY_QUEUE: a report was queued), its status
   (PROP_NOTIFY_STATUS: the box opened or closed, its boot mode changed) or, where the driver has one, its settings
   property (PROP_NOTIFY_SETTINGS: a client changed them) or its decks' thru (PROP_NOTIFY_THRU: a deck changed) has
   changed, so a client listening to it reads it at once. Called where those change, often with g_mutex held and inside a HAL call, and the status getter takes
   g_mutex: so the HAL is told from a queue of its own, and changes made before it is told share one call (the bits are
   taken as the call is made). Only while the HAL has the device listed: before it is added and while it is out of the
   list, the HAL doesn't know the device (it logs "the object is not valid" for a change on it), and a client finds the
   change when the list changes and it reads the device again. */
static _Atomic uint32_t g_prop_pending;
static void prop_notify(uint32_t what) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("prop-notify", DISPATCH_QUEUE_SERIAL); });
    /* A call already on its way takes this change too. */
    if (!g_host || (atomic_fetch_or(&g_prop_pending, what) & what)) return;
    dispatch_async(q, ^{
        uint32_t bits = atomic_exchange(&g_prop_pending, 0);
        if (!atomic_load(&g_hal_listed)) return;
        AudioObjectPropertyAddress a[4];
        UInt32 n = 0;
        if (bits & PROP_NOTIFY_QUEUE)
            a[n++] = (AudioObjectPropertyAddress){ PROP_UNSOL_QUEUE, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        if (bits & PROP_NOTIFY_STATUS)
            a[n++] = (AudioObjectPropertyAddress){ PROP_STATUS, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
#ifdef PROP_SETTINGS
        if (bits & PROP_NOTIFY_SETTINGS)
            a[n++] = (AudioObjectPropertyAddress){ PROP_SETTINGS, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
#endif
#ifdef PROP_THRU
        if (bits & PROP_NOTIFY_THRU)
            a[n++] = (AudioObjectPropertyAddress){ PROP_THRU, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
#endif
        if (n) g_host->PropertiesChanged(g_host, kObjDevice, n, a);
    });
}
static bool device_published(void) {
    if (atomic_load(&g_unlisted)) return false;
    if (box_stand_in()) return true;
    /* A box running its firmware is listed once its first open has settled, so the HAL sets the device up with what the
       open learnt (the controller, so the input safety offset; a box-set rate). */
    return (atomic_load(&g_box_present) && atomic_load(&g_box_settled)) || atomic_load(&g_boot_mode);
}

/* A matching dictionary for the driver's boxes (the caller owns it). The class is the modern entry's, which IOUSBHost
   opens: on an Intel Mac a device has an older one too (IOUSBDevice), a separate object that IOUSBHost refuses; on
   Apple silicon one entry answers to both names. With the box's vendor and product IDs (VID, usb_match_pid); a driver
   of several product IDs gets every USB device, and svc_kind picks out its boxes: IOUSBHostDevice matches a vendor ID
   only together with a product ID, so a vendor ID alone matches no device at all [measured: macOS 27.0.1, every USB
   device attached], and one dictionary can't hold several product IDs. CF_RETURNS_RETAINED tells the static analyzer
   the caller owns it, which its name, without Create or Copy, doesn't. */
static CF_RETURNS_RETAINED CFMutableDictionaryRef usb_matching(void) {
    CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);
    int v = VID, p = usb_match_pid();
    if (m && p >= 0) {
        CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &v);
        CFNumberRef pn = CFNumberCreate(NULL, kCFNumberIntType, &p);
        CFDictionarySetValue(m, CFSTR(kUSBVendorID), vn);
        CFDictionarySetValue(m, CFSTR(kUSBProductID), pn);
        CFRelease(vn); CFRelease(pn);
    }
    return m;
}

/* The attached box running its firmware (svc_kind: SVC_AUDIO), the first the search finds (the caller releases it), or
   IO_OBJECT_NULL. Nothing else is opened: a box in its bootloader stays untouched, so the firmware tools can reach it.
   Only for a connection the hot-plug queue has begun (g_box_present): a HAL thread (the passthrough, a rate or
   configuration change) can ask for the box before its arrival has run, and a device opened then would have the arrival
   wait for its removal as for an old device's. */
static io_service_t find_box_service(void) {
    if (!atomic_load(&g_box_present)) return IO_OBJECT_NULL;
    CFMutableDictionaryRef m = usb_matching();
    if (!m) return IO_OBJECT_NULL;
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return IO_OBJECT_NULL;
    io_service_t s, found = IO_OBJECT_NULL;
    while ((s = IOIteratorNext(it))) {
        if (!found && svc_kind(s) == SVC_AUDIO) found = s;
        else IOObjectRelease(s);
    }
    IOObjectRelease(it);
    return found;
}

/* Which boxes are attached now: running firmware and/or bootloader; and whether a box the driver doesn't drive now is
   (only where svc_kind can answer SVC_OTHER: several models). */
static void scan_attached(bool *audio, bool *bootloader, bool *other) {
    *audio = *bootloader = *other = false;
    /* The driver's boxes (usb_matching). */
    CFMutableDictionaryRef m = usb_matching();
    if (!m) return;
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return;
    /* Tell them apart (svc_kind). */
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        SvcKind k = svc_kind(s);
        if (k == SVC_LOADER)     *bootloader = true;
        else if (k == SVC_AUDIO) *audio = true;
        else if (k == SVC_OTHER) *other = true;
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
}

/* Tell the HAL the device list changed (the device appeared or went away), and that the device's
   IsAlive did. */
static void notify_device_list_changed(void) {
    if (!g_host) return;
    AudioObjectPropertyAddress plug[2] = {
        { kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
        { kAudioObjectPropertyOwnedObjects, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
    };
    AudioObjectPropertyAddress alive = {
        kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
    /* What the HAL is told, noted first, so it holds when the HAL acts on it. An input safety offset the HAL read
       belongs to the setup it read it for: once the device leaves the list, it hasn't read one for the next. */
    bool listed = device_published();
    atomic_store(&g_hal_listed, listed);
    if (!listed) atomic_store(&g_hal_safety_us, -1);
    /* The device's own change only when it goes: while it is being added the HAL doesn't know it yet, and
       logs "PropertiesChanged: the object is not valid" [measured on one of the Rane drivers: macOS 27.0.1]. */
    if (!device_published()) g_host->PropertiesChanged(g_host, kObjDevice, 1, &alive);
    g_host->PropertiesChanged(g_host, kObjPlugIn, 2, plug);
}
