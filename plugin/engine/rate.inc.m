/* plugin/engine/rate.inc.m: the device's sample rate and the box's, made to agree: the rates the box has (rate_valid),
   the rate kept in the plug-in's storage (rate_load, rate_save), the box's own (read_box_rate), the clients' event when
   it changes (rate_event), what is done at connect, at a stream start and in the settle check (rate_at_connect,
   rate_at_stream_start, rate_reconcile), a client's request (request_sample_rate) and the HAL's configuration change
   (config_change), the same in the four drivers (tools/shared.txt). One policy, two owners:
   - RATE_BY_BOX 0: the host owns the rate. The driver's g_sr is set through the HAL's configuration-change handshake
     and sent to the box (CMD_SET_RATE), which is corrected whenever it is found at another rate.
   - RATE_BY_BOX 1: the box owns the rate (its rate input). The driver follows it (rate_follow): directly while the
     device isn't in the HAL's list, else by asking the HAL for a configuration change.
   - RATE_FIXED 1: the box has one rate and no command for it. Nothing here writes g_sr (the driver may make it const):
     there is nothing to send, follow or reconcile, and a client asking for another rate is refused.
   A box with one rate has nothing to reconcile under either owner. The driver's plugin/<BOX>Device.m includes it after
   engine/capture-faults.inc.m, hid_cmd, unsol_push and the globals it uses (g_sr, g_host, g_mutex, g_io_running,
   g_zts_seed, g_hal_listed), with
   RATE_BY_BOX, RATES (the rates, as a list of numbers), RATE_STORAGE_KEY, CMD_GET_RATE (0 for none) and
   RATE_GET_BYTES (the big-endian rate's length in its reply, from [5]), CMD_SET_RATE (host-owned), EVT_SAMPLE_RATE
   (the clients' event, [5..7] big-endian; host-owned) and BOX_NAME (the box's name, a string) defined. It isn't built on its own: it
   is part of the driver's one translation unit. The driver's engine doc describes this code, and its bug catalogue has
   its history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

static bool usb_ensure_hid(void);
static bool usb_open_all(void);
static void usb_stop_streaming(bool box_attached);

/* The rates the box has. */
static const Float64 kRates[] = { RATES };
static bool rate_valid(double r) {
    for (size_t i = 0; i < sizeof kRates / sizeof *kRates; i++) if (r == kRates[i]) return true;
    return false;
}

#if RATE_FIXED
/* One rate: nothing to do at connect, at a stream start or in the settle check. */
static void rate_at_connect(void) {}
static void rate_at_stream_start(void) {}
static void rate_reconcile(const char *why) { (void)why; }
/* A client sets the device's rate: its one rate is taken, any other refused. */
static OSStatus request_sample_rate(Float64 rate) {
    if (rate_valid(rate)) return kAudioHardwareNoError;
    LOG("A client asked for %.0f Hz: " BOX_NAME " runs at %.0f Hz only", rate, g_sr);
    return kAudioDeviceUnsupportedFormatError;
}
#else
/* The rate, from and to the plug-in's storage. */
static void rate_load(void) {
    CFPropertyListRef v = NULL;
    if (!g_host || g_host->CopyFromStorage(g_host, RATE_STORAGE_KEY, &v) != 0 || !v) return;
    double r = 0;
    if (CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)v, kCFNumberDoubleType, &r) && rate_valid(r))
        g_sr = r;
    CFRelease(v);
}
static void rate_save(void) {
    if (!g_host) return;
    CFNumberRef n = CFNumberCreate(NULL, kCFNumberDoubleType, &g_sr);
    if (!n) return;
    g_host->WriteToStorage(g_host, RATE_STORAGE_KEY, n);
    CFRelease(n);
}

/* The rate the box runs at, asked of it now, into *rate; false if it doesn't say (or has no such command). */
static bool read_box_rate(uint32_t *rate) {
    uint8_t r[HID_REPORT_LEN];
    if (!CMD_GET_RATE || !hid_cmd(CMD_GET_RATE, NULL, 0, r, NULL)) return false;
    *rate = 0;
    for (int i = 0; i < RATE_GET_BYTES; i++) *rate = *rate << 8 | r[5 + i];
    ST_LOCK(); g_st.box_rate = *rate; ST_UNLOCK();   /* the status's box_rate: as the box said */
    return true;
}

#if !RATE_BY_BOX
/* Tell clients the rate is now sr: an event in their report queue, as the box's own reports reach them. */
static void rate_event(int sr) {
    uint8_t pkt[HID_REPORT_LEN] = {0};
    pkt[0] = EVT_SAMPLE_RATE;
    pkt[5] = (uint8_t)((sr >> 16) & 0xFF);
    pkt[6] = (uint8_t)((sr >> 8) & 0xFF);
    pkt[7] = (uint8_t)(sr & 0xFF);
    unsol_push(pkt);
}
/* Host-owned: set the box to sr (CMD_SET_RATE, big-endian), and tell clients. */
static void send_hw_samplerate(int sr) {
    uint8_t pl[2] = { (uint8_t)((sr >> 8) & 0xFF), (uint8_t)(sr & 0xFF) };
    if (hid_cmd(CMD_SET_RATE, pl, 2, NULL, NULL)) { ST_LOCK(); g_st.box_rate = (uint32_t)sr; ST_UNLOCK(); }   /* as set */
    rate_event(sr);
}
#else
/* Box-owned: ask the HAL to switch the device to rate, asynchronously, as the caller may hold g_mutex and the HAL calls
   back at once. The HAL then stops IO and calls config_change, which takes the box's rate as it is by then. A request
   the HAL refuses is logged; the next stream start asks again (rate_at_stream_start). */
static void rate_request(uint32_t rate) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        OSStatus st = g_host ? g_host->RequestDeviceConfigurationChange(g_host, kObjDevice, (UInt64)rate, NULL) : 0;
        if (st) LOG("The HAL refused to switch the device to %u Hz (%d): asked again at the next stream start", rate, (int)st);
    });
}
/* Box-owned: the box runs at rate (why: what said so). Take it as the device's while the HAL hasn't been told of the
   device (it reads the rate when it sets it up), else ask the HAL to switch it (rate_request). */
static void rate_follow(uint32_t rate, const char *why) {
    if (!rate_valid((double)rate)) {
        LOG("%{public}s: the box reported a sample rate of %u Hz, which " BOX_NAME " doesn't have: ignored", why, rate);
        return;
    }
    ST_LOCK(); g_st.box_rate = rate; ST_UNLOCK();
    if ((Float64)rate == g_sr) return;
    if (!atomic_load(&g_hal_listed) && !atomic_load(&g_io_running)) {
        LOG("%{public}s: the box runs at %u Hz", why, rate);
        g_sr = rate;
        rate_save();
        /* The device listed between the test and the write may have had the old rate read: then ask for the change too
           (the HAL reads the rate again after it). */
        if (!atomic_load(&g_hal_listed)) return;
    } else {
        LOG("%{public}s: the box runs at %u Hz: switching the device from %.0f Hz", why, rate, g_sr);
    }
    rate_request(rate);
}
#endif

/* At connect (g_mutex held): host-owned, the box set to the device's rate (it powers up at its own), from box_connected
   with nothing streaming; box-owned, the device follows the box's, from the driver's open, at every open: the box's rate
   switch may have moved while it was unplugged, a replug mid-stream included. */
static void rate_at_connect(void) {
#if !RATE_BY_BOX
    send_hw_samplerate((int)g_sr);
#else
    uint32_t rate;
    if (read_box_rate(&rate)) rate_follow(rate, "Connect");
    else if (CMD_GET_RATE) LOG(BOX_NAME " did not report its sample rate");
#endif
}

/* At a stream start, before the stream's interfaces are set up (g_mutex held): host-owned, the box set to the device's
   rate once more. */
static void rate_at_stream_start(void) {
#if !RATE_BY_BOX
    send_hw_samplerate((int)g_sr);
#else
    /* Box-owned: a stream starting at another rate than the box's (a request the HAL refused or aborted): asked again. */
    ST_LOCK(); uint32_t rate = g_st.box_rate; ST_UNLOCK();
    if (rate_valid((double)rate) && (Float64)rate != g_sr) {
        LOG("Streaming at %.0f Hz while the box runs at %u Hz: the device is switched to the box's rate", g_sr, rate);
        rate_request(rate);
    }
#endif
}

/* The settle check (g_mutex held): the box's rate asked again, as it can change by itself (a DSP or FPGA starting up, a
   rate report missed). Host-owned: set back to the device's, and logged. Box-owned: followed. */
static void rate_reconcile(const char *why) {
    uint32_t rate;
    if (!read_box_rate(&rate)) return;
#if !RATE_BY_BOX
    if ((Float64)rate != g_sr) {
        LOG("%{public}s: the box was at %u Hz: set to %.0f Hz", why, rate, g_sr);
        send_hw_samplerate((int)g_sr);
    }
#else
    rate_follow(rate, why);
#endif
}

/* A client sets the device's rate (the nominal rate, or a stream's format). Host-owned: another rate is asked of the HAL,
   which then stops IO and calls config_change; the current one is just sent to the box again. Box-owned: only the box's
   rate is taken. */
static OSStatus request_sample_rate(Float64 rate) {
#if !RATE_BY_BOX
    if (!rate_valid(rate)) return kAudioDeviceUnsupportedFormatError;
    if (rate == g_sr) {
        pthread_mutex_lock(&g_mutex);
        if (usb_ensure_hid()) send_hw_samplerate((int)rate);
        pthread_mutex_unlock(&g_mutex);
        return kAudioHardwareNoError;
    }
    if (!g_host) return kAudioHardwareNotRunningError;
    return g_host->RequestDeviceConfigurationChange(g_host, kObjDevice, (UInt64)rate, NULL);
#else
    if (rate == g_sr) return kAudioHardwareNoError;
    LOG("A client asked for %.0f Hz: " BOX_NAME "'s sample rate is set on the box (now %.0f Hz)", rate, g_sr);
    return kAudioDeviceUnsupportedFormatError;
#endif
}
#endif   /* RATE_FIXED */

/* Setting the device up again another way than a relist (relist_device): true if done. On trial in a debug build
   (dbg_cfg_safety, the debug command 0xF2): a configuration change instead, which keeps the device listed. Apple's
   AudioServerPlugIn.h names "changing the safety offset" among the changes that go through it, and says the HAL works
   out what changed after PerformDeviceConfigurationChange returns; whether it reads the offset again then is what the
   trial finds out (the debug log says when the HAL reads it). */
static bool relist_other_way(void) {
#if ENGINE_DEBUG
    if (atomic_load(&dbg_cfg_safety) && g_host) {
        OSStatus st = g_host->RequestDeviceConfigurationChange(g_host, kObjDevice, CFG_SAFETY, NULL);
        DBG_LOG("DBG input safety offset %.1f ms asked for by a configuration change: %d", in_safety_setting() / 1000.0, (int)st);
        if (st == 0) return true;
    }
#endif
    return false;
}

/* The HAL's configuration change, with IO stopped (the driver's PerformDeviceConfigurationChange): a rate change (the
   action is the rate); and, on trial in a debug build, a new input safety offset (relist_device). The HAL re-reads the
   device's rate and formats once it returns, and caches the rate, so the rate changes no other way: the HAL would keep
   rendering at the cached rate into a box clocked at the new one. */
static OSStatus config_change(AudioObjectID id, UInt64 action) {
#if ENGINE_DEBUG
    if (id == kObjDevice && action == CFG_SAFETY) {
        in_safety_apply();
        cap_count_reset(&g_in_late);
        LOG("Device set up again: input safety offset %.1f ms (by a configuration change)", atomic_load(&g_in_safety_us) / 1000.0);
        return kAudioHardwareNoError;
    }
#endif
#if RATE_FIXED
    (void)action;
    return kAudioHardwareBadObjectError;   /* one rate: no rate change comes */
#else
    if (id != kObjDevice || !rate_valid((double)action)) return kAudioHardwareBadObjectError;
    Float64 rate = (Float64)action;
#if RATE_BY_BOX
    /* The box's rate as it last reported it, not the request's: its switch may have moved again since the request, and
       the HAL reads the rate again once this returns. */
    ST_LOCK(); uint32_t box = g_st.box_rate; ST_UNLOCK();
    if (rate_valid((double)box)) rate = box;
#endif
    pthread_mutex_lock(&g_mutex);
    if (rate != g_sr) {
        /* Stop any stream still running at the old rate. */
        bool was_streaming = atomic_load(&g_io_running);
        if (was_streaming) usb_stop_streaming(true);
        /* Switch the rate and start a new timeline at it. */
        g_sr = rate;
        rate_save();
        clk_reset();
#if RATE_BY_BOX
        /* The next stream start waits out the rest of the box's pause (rate_gap_wait), unless the restart below starts it. */
        if (!was_streaming)
            atomic_store(&g_rate_gap_until, atomic_load(&g_stream_stopped_at) + (uint64_t)(RATE_GAP_MS * ticks_per_ms()));
#endif
        /* Restart the stream at the new rate (which sets the box's, host-owned), or with none running, set the box's. */
        if (was_streaming) {
            if (!usb_open_all()) LOG("Could not restart streaming at %.0f Hz", g_sr);
        }
#if !RATE_BY_BOX
        else if (usb_ensure_hid()) {
            send_hw_samplerate((int)g_sr);
        }
#endif
        atomic_fetch_add(&g_zts_seed, 1);   /* a new timeline for the HAL: after the restart, which begins it once more */
        LOG("Sample rate changed to %.0f Hz", g_sr);
    }
    pthread_mutex_unlock(&g_mutex);
    return kAudioHardwareNoError;
#endif
}
