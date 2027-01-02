/* plugin/engine/lifecycle.inc.m: the box arriving and leaving, on the hot-plug queue (connect_box, on_usb_added,
   on_usb_removed), watching for it (start_hotplug_monitor, start_power_monitor, usb_log_visible), the checks a while
   after connecting and after the Mac wakes (settle_check, on_power), and setting the device up again for a new input
   safety offset (relist_device, relist_if_hal_stale, relist_if_safety_changed),
   the same in the four drivers (tools/shared.txt). The driver's plugin/<BOX>Device.m includes it after
   engine/usb-close.inc.m, engine/capture-faults.inc.m and the globals it uses (g_added_iter, g_box_arrived,
   g_box_present, g_boot_mode, g_dev_regid, g_hal_safety_us, g_hotplug_q, g_hw_connected, g_notify_port, g_removed_iter,
   g_early_state, g_in_safety_us, g_io_clients, g_io_running, g_mutex, g_unlisted), with LOG_BOX
   defined (LOG with the box's name in front). The box's own part is declared below and defined outside this file: on a box
   with decks most of it by engine/deck.inc.m, the rest by the driver. It isn't built on its own: it is part of the
   driver's one translation unit. The driver's engine doc describes this code, and its bug catalogue has its history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

static bool box_arrivals_held(io_iterator_t iter);   /* a stand-in for the box holds USB arrivals (drained, ignored) */
/* The box's own part (engine/deck.inc.m on a box with decks), under g_mutex: before connect_box opens the box; the box
   opened with nothing streaming; before the box is closed after an unplug; after it is closed. */
static void box_before_open(void);
static void box_connected(bool routed);
static void box_leaving(void);
static void box_left(void);
static void settle_box(const char *why, uint32_t gen);   /* the settle check's work, for connection gen (see settle_check) */

/* Tell the HAL if the device's listing differs from what it was last told. A device it is about to set up gets the
   input safety offset for the controller as the open found it. */
static void hal_sync(void) {
    bool now = device_published();
    if (now == atomic_load(&g_hal_listed)) return;
    if (now) in_safety_apply();
    notify_device_list_changed();
}

/* Have the HAL set the device up again, so it reads a changed input safety offset (it reads safety
   offsets at device setup; neither PropertiesChanged nor a configuration change that changes nothing has it
   read them again): take the device out of the device list and put it back half a second later. Only with nothing
   streaming; on the hot-plug queue. A box unplugged meanwhile leaves the device out: the HAL is told nothing more. */
static void relist_device(void) {
    if (atomic_load(&g_io_running) || !device_published()) return;
    if (relist_other_way()) return;
    if (atomic_exchange(&g_unlisted, true)) return;   /* already being set up again */
    notify_device_list_changed();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), g_hotplug_q, ^{
        cap_count_reset(&g_in_late);
        atomic_store(&g_unlisted, false);
        hal_sync();
        if (atomic_load(&g_hal_listed))
            LOG("Device set up again: input safety offset %.1f ms", atomic_load(&g_in_safety_us) / 1000.0);
    });
}
/* ... if the HAL last read another offset than the driver's choice: after every open of the box, as the HAL can set the
   device up before the box is open (when coreaudiod starts with it attached, after an install or a boot), so before
   g_late_input is known. */
static void relist_if_hal_stale(void) {
    if (!g_hotplug_q) return;
    dispatch_async(g_hotplug_q, ^{
        int read = atomic_load(&g_hal_safety_us);
        if (read < 0 || read == in_safety_setting()) return;
        /* A stream running now keeps the offset the HAL read until it stops: say so, as that stream's input has it. */
        if (atomic_load(&g_io_running))
            LOG("The HAL set the device up with an input safety offset of %.1f ms, not %.1f ms: the device is set up again once "
                "nothing has streamed for a second", read / 1000.0, in_safety_setting() / 1000.0);
        relist_device();
    });
}
/* ... if the setting differs from the offset the device was set up with. */
static void relist_if_safety_changed(void) {
    if (!g_hotplug_q) return;
    dispatch_async(g_hotplug_q, ^{
        if (atomic_load(&g_in_safety_us) != in_safety_setting()) relist_device();
    });
}

/* What the box was set to can be lost after connect_box has set it: the box finishes starting up after it is
   configured, and it is suspended and resumed when the Mac sleeps. A while after connecting, and after the Mac wakes,
   the driver checks it (settle_box says what each box checks). */
#define SETTLE_CHECK_MS  2000
static void settle_check(const char *why, uint32_t gen) {
    /* Not after an unplug, not for an earlier connection, and not on a box that isn't open: the check doesn't open one. */
    if (!atomic_load(&g_box_present) || gen != atomic_load(&g_conn_gen) || !atomic_load(&g_hw_connected)) return;
    /* (Counted by tools/lifecycle.sh: one check for each connection that lasts.) */
    DBG_LOG("%{public}s: settle check, connection %u", why, gen);
    settle_box(why, gen);
}

/* Open a newly attached box, and set it up as the driver's own part says (box_connected). The first open can be
   refused ("exclusive open of usb object failed") while macOS is still setting the box up, about 1 connect in 30:
   retry for about a second. */
#define CONNECT_TRIES    10
#define CONNECT_RETRY_MS 100
static void connect_box(int attempt, uint32_t gen) {
    if (!atomic_load(&g_box_present) || gen != atomic_load(&g_conn_gen)) return;   /* unplugged, or replugged, meanwhile */
    /* Open it; unless a stream is already running, set it up. */
    pthread_mutex_lock(&g_mutex);
    bool routed = false;
    box_before_open();
    /* The routing goes as soon as the box is open, before its status is read (usb_open_hid). */
    bool ok = usb_open_hid(!atomic_load(&g_io_running), &routed);
    /* (Not when the open box runs a loader: it has no audio, and the firmware tools are using it. A box in its
       bootloader attached alongside doesn't stop this one.) */
    if (ok && !atomic_load(&g_io_running) && !atomic_load(&g_loader_open)) box_connected(routed);
    pthread_mutex_unlock(&g_mutex);
    /* The first open has settled, opened or out of tries: the device is listed now (hal_sync). */
    if (ok || attempt + 1 >= CONNECT_TRIES) {
        atomic_store(&g_box_settled, true);
        hal_sync();
    }
    if (ok) {
        if (attempt > 0) LOG_BOX(" opened on attempt %d", attempt + 1);
        relist_if_hal_stale();   /* the HAL may have set the device up before the box was open, so before g_late_input was known */
        /* Check again once the box has surely finished starting up (see settle_check). */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, SETTLE_CHECK_MS * NSEC_PER_MSEC), g_hotplug_q,
                       ^{ settle_check("After connecting", gen); });
        return;
    }
    /* Refused: try again on the hot-plug queue shortly, up to CONNECT_TRIES times in all. */
    if (attempt + 1 < CONNECT_TRIES)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, CONNECT_RETRY_MS * NSEC_PER_MSEC), g_hotplug_q,
                       ^{ connect_box(attempt + 1, gen); });
    else
        LOG_BOX(": could not open the box after %d attempts", CONNECT_TRIES);
}

/* A new connection of a box (an arrival, or a restarted box opened again): its early read is judged afresh, what
   goes wrong with its input counted afresh, and work queued for the last connection stops (g_conn_gen). Returns its
   number. */
static uint32_t connection_begin(void) {
    atomic_store(&g_early_state, EARLY_UNKNOWN);
    cap_count_reset(&g_in_late);
    cap_count_reset(&g_in_missed);
    cap_count_reset(&g_in_damaged);
    g_box_arrived = mach_absolute_time();
    return atomic_fetch_add(&g_conn_gen, 1) + 1;
}

/* Hot-plug: the box's USB devices appeared (on the hot-plug queue). */
static void on_usb_added(void *refcon, io_iterator_t iter) {
    if (box_arrivals_held(iter)) return;
    /* Which kinds arrived: running firmware and/or bootloader (draining also re-arms the iterator); and whether the device
       the driver has open is among them, by its registry entry ID (g_dev_regid). */
    io_service_t s;
    bool audio = false, bootloader = false, open_arrived = false;
    uint64_t open_id = atomic_load(&g_dev_regid);
    while ((s = IOIteratorNext(iter))) {
        box_adopt(s, !audio && !bootloader);
        SvcKind k = svc_kind(s);
        if (k == SVC_OTHER) note_other_device(s);
        else if (k == SVC_UNKNOWN) {
            /* The box, neither in its firmware nor in its loader: left alone. */
            LOG("USB: a device with the box's IDs and bcdDevice 0x%04x arrived: neither its firmware nor its loader, left "
                "alone", svc_bcd(s) & 0xffff);
        } else if (k != SVC_NONE) {
            bool loader = k == SVC_LOADER;
            bootloader |= loader;
            audio |= !loader;
            uint64_t rid = 0;
            if (!loader && open_id && IORegistryEntryGetRegistryEntryID(s, &rid) == KERN_SUCCESS && rid == open_id)
                open_arrived = true;
        }
        IOObjectRelease(s);
    }
    if (!audio && !bootloader) return;

    /* A box with firmware while another device is open: a box that restarted, whose new device arrived before the old
       one's removal. Nothing goes to either until that removal, which closes the old one and opens this one
       (on_usb_removed): the old connection's queued work (its settle check) ends here, and its number is kept. */
    if (audio && open_id && !open_arrived) {
        LOG_BOX(": a new USB device arrived while the old one is open: it is opened once the old one has gone");
        uint32_t ended = atomic_fetch_add(&g_conn_gen, 1) + 1;
        g_waiting_old = open_id;
        atomic_store(&g_waiting_gen, ended);
    }
    /* A box with firmware: open it (connect_box lists the device once that has settled), unless it is the device already
       open and connected (the old one's removal came first, and opened it). */
    else if (audio && !(open_arrived && atomic_load(&g_box_present))) {
        /* (Boot mode stays: a box in its bootloader may still be attached. Each removal works it out again from what is
           left.) */
        uint32_t gen = connection_begin();
        atomic_store(&g_box_present, true);
        LOG_BOX(" USB connected");
        connect_box(0, gen);
    }
    /* A box in its bootloader: only note it, so clients can see it needs its firmware. */
    if (bootloader) {
        atomic_store(&g_boot_mode, true);
        prop_notify(PROP_NOTIFY_STATUS);
        note_bootloader_device();
    }
    /* A box in its bootloader is listed at once: tell the HAL, which sets the device up. */
    hal_sync();
}

/* Drain the terminated iterator (which re-arms it): whether anything was removed, and whether the device the driver has
   open is among it. The open device is known by its registry entry ID (g_dev_regid, set when it is opened), which a
   terminated service still has: no lock is needed to read it, so a HAL thread holding g_mutex doesn't hold this up. */
static bool open_device_removed(io_iterator_t iter, bool *removed) {
    io_service_t s;
    bool ours = false;
    uint64_t open_id = atomic_load(&g_dev_regid);
    while ((s = IOIteratorNext(iter))) {
        uint64_t rid = 0;
        if (open_id && IORegistryEntryGetRegistryEntryID(s, &rid) == KERN_SUCCESS && rid == open_id) ours = true;
        IOObjectRelease(s);
        *removed = true;
    }
    return ours;
}

/* No box of the model the driver drives is left, but one of another model is (several models): take that one, half a
   second later (as relist_device). The HAL knows the device by its object ID, the same for every model: if it read the
   list only once the device was back, it would keep the old model's formats, and its IO buffers, which can be smaller
   than the new one's channels need. A box that arrives meanwhile waits for the list too. */
static void take_other_model(void) {
    atomic_store(&g_unlisted, true);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), g_hotplug_q, ^{
        atomic_store(&g_unlisted, false);
        io_iterator_t it = 0;
        CFMutableDictionaryRef m = atomic_load(&g_box_present) || atomic_load(&g_boot_mode) ? NULL : usb_matching();
        if (m && IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) == KERN_SUCCESS) {
            on_usb_added(NULL, it);
            IOObjectRelease(it);
        }
        hal_sync();
    });
}

/* Hot-plug: the box's USB devices went away (on the hot-plug queue). */
static void on_usb_removed(void *refcon, io_iterator_t iter) {
    /* Which devices went; stop if nothing was actually removed. */
    bool removed = false;
    bool ours = open_device_removed(iter, &removed);
    if (!removed) return;
    /* The removed service can no longer be asked what it was: see what is still attached. */
    bool audio, bootloader, other, streaming = false;
    scan_attached(&audio, &bootloader, &other);
    /* A box's new device waits (on_usb_added), no connection has started since, and the old device is no longer open. */
    uint32_t waiting = atomic_load(&g_waiting_gen);
    bool waited = audio && waiting && waiting == atomic_load(&g_conn_gen) && atomic_load(&g_dev_regid) != g_waiting_old;

    /* The box with firmware is gone, or the device the driver has open is (a box that restarted, whose
       new device arrived first): close everything that was open on it. */
    if ((!audio || ours) && atomic_load(&g_box_present)) {
        LOG_BOX(" USB disconnected");
        /* Under g_mutex: StartIO checks it there, so no stream starts on a box that is going. */
        pthread_mutex_lock(&g_mutex);
        if (!audio) { atomic_store(&g_box_present, false); atomic_store(&g_box_settled, false); }
        streaming = g_io_clients > 0;
        box_leaving();
        usb_close_all();
        box_left();
        /* The device leaves the HAL's list with the box, and a client using it again after a
           replug sends a new StartIO: start counting clients from zero. */
        if (g_io_clients) LOG("%u client(s) were streaming when the box was unplugged", g_io_clients);
        g_io_clients = 0;
        pthread_mutex_unlock(&g_mutex);
    }
    /* A box with firmware is still attached: a box that restarted, whose new device arrived while the old one was open
       (this is the old one's removal; or, while the new one waits, any removal once something else has closed the old
       one). Open it as a new connection; if clients were streaming, the HAL sets the device up again, so they stop and
       start again on it: their stream ended with the old device, and nothing else tells them. */
    if ((ours && audio) || waited) {
        connect_box(0, connection_begin());
        if (streaming) {
            LOG_BOX(" restarted while %{public}s: the device is set up again for its clients", "streaming");
            relist_device();
        }
    }
    /* Boot mode follows what is still attached (a box in its bootloader, or the open box running a loader); tell the
       HAL if the device left its list. */
    atomic_store(&g_boot_mode, bootloader || (atomic_load(&g_box_present) && atomic_load(&g_loader_open)));
    prop_notify(PROP_NOTIFY_STATUS);
    hal_sync();
    if (!audio && !bootloader && other) take_other_model();
}

/* System sleep and wake: the box is suspended with the Mac and resumed after it (see settle_check).
   Sleep itself is always allowed. */
static io_connect_t g_pm_root;
static IONotificationPortRef g_pm_port;
static io_object_t g_pm_notifier;
static void on_power(void *refcon, io_service_t svc, natural_t msg, void *arg) {
    switch (msg) {
        case kIOMessageCanSystemSleep:
        case kIOMessageSystemWillSleep:
            IOAllowPowerChange(g_pm_root, (long)arg);
            break;
        case kIOMessageSystemHasPoweredOn: {
            uint32_t gen = atomic_load(&g_conn_gen);   /* the connection open at the wake */
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * SETTLE_CHECK_MS * NSEC_PER_MSEC), g_hotplug_q,
                           ^{ settle_check("After the Mac woke", gen); });
            break;
        }
    }
}
static void start_power_monitor(void) {
    g_pm_root = IORegisterForSystemPower(NULL, &g_pm_port, on_power, &g_pm_notifier);
    if (!g_pm_root) { LOG("System wake notifications could not be set up: the box isn't checked again after a wake"); return; }
    IONotificationPortSetDispatchQueue(g_pm_port, g_hotplug_q);
}

/* What the driver can see on USB as it starts, logged once, one line per device with the box's vendor ID: what it is
   (svc_name), its product ID and bcdDevice; or that there is none. A box the USB registry lists that this doesn't name
   was invisible to the driver's own process, which tells a driver that can't see the box from one that saw it and failed
   to open it. */
static void usb_log_visible(void) {
    /* The same search as the hot-plug notifications'. */
    CFMutableDictionaryRef m = usb_matching();
    io_iterator_t it = 0;
    kern_return_t kr = m ? IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) : KERN_FAILURE;
    if (kr != KERN_SUCCESS) {
        LOG("USB at start: the USB registry couldn't be searched (0x%x)", kr);
        return;
    }
    /* Each device with the box's vendor ID it finds, then the count. */
    int n = 0;
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        if (svc_int(s, CFSTR(kUSBVendorID)) == VID) {
            /* ", in its loader" says what bcdDevice alone may not (a box whose loader and firmware have one). */
            LOG("USB at start: sees %{public}s (%04x:%04x), bcdDevice 0x%04x%{public}s", svc_name(s), VID,
                svc_int(s, CFSTR(kUSBProductID)) & 0xffff, svc_bcd(s) & 0xffff,
                svc_kind(s) == SVC_LOADER ? ", in its loader" : "");
            n++;
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    if (!n) LOG("USB at start: sees no box (vendor 0x%04x)", VID);
}

/* Watch for the box being plugged in and unplugged, and handle one already attached. */
static void start_hotplug_monitor(void) {
    /* A serial queue for hot-plug work, and an IOKit notification port that delivers onto it. */
    dispatch_queue_t hq = g_hotplug_q = dispatch_queue_create(DRIVER_ID ".hotplug", DISPATCH_QUEUE_SERIAL);
    g_notify_port = IONotificationPortCreate(kIOMainPortDefault);
    IONotificationPortSetDispatchQueue(g_notify_port, hq);

    /* Notifications for the box arriving and leaving (both delivered on the hot-plug queue). */
    kern_return_t k1 = IOServiceAddMatchingNotification(g_notify_port, kIOFirstMatchNotification, usb_matching(),
                                                        on_usb_added, NULL, &g_added_iter);
    kern_return_t k2 = IOServiceAddMatchingNotification(g_notify_port, kIOTerminatedNotification, usb_matching(),
                                                        on_usb_removed, NULL, &g_removed_iter);
    if (k1 != KERN_SUCCESS || k2 != KERN_SUCCESS)
        LOG("USB hot-plug notifications could not be set up (0x%x, 0x%x): plug and unplug won't be seen", k1, k2);

    /* Each iterator must be drained once to arm it. Do that on the hot-plug queue too, so a box
       already attached is handled there like any later arrival (not inside Initialize), after logging
       what the driver can see. */
    dispatch_async(hq, ^{
        usb_log_visible();
        on_usb_added(NULL, g_added_iter);
        io_service_t o;
        while ((o = IOIteratorNext(g_removed_iter))) IOObjectRelease(o);
    });
}
