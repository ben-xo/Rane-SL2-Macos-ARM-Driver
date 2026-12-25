/* plugin/engine/deck.inc.m: the decks' analogue thru: when the driver sets it (the first stream's start, a while after
   the last one stops, Serato asking for its decks, a replug mid-stream), how it writes a deck (deck_write, from the box's
   facts), and how Serato's choice is kept, the same in the four drivers (tools/shared.txt). The driver's
   plugin/<BOX>Device.m includes it after hid_cmd, the status (g_st) and the globals it uses, with these defined:
   - NDECKS, and DECK_NAMES, one name per deck for the log ("left", "right");
   - the command that sets one deck: DECK_CMD, its payload DECK_LEN bytes long from the template DECK_TEMPLATE, with
     the deck's byte at DECK_AT (DECK_BASE + DECK_STRIDE * the deck) and its value at DECK_VALUE_AT (DECK_THRU_VALUE
     for analogue thru, DECK_USB_VALUE for USB audio);
   - DECK_RANGE: 1 if DECK_CMD writes a range of the box's controls (the payload: the first control, how many, then
     their values; a deck's control is its deck byte), as a client may write several decks at once; 0 if it sets one;
   - DECK_REPORTS_KNOWN: 1 if the box reports a deck only when it is changed (a command, or the DJ), so its report is
     the decks' routing from then on; 0 if it also reports changes of its own (a DSP starting up), which the settle check
     undoes;
   - SETTLE_STATE_MS: how long after box_read_state the box has reported every deck (0: in its reply);
   - TWO_PORTS: 1 for a box with a USB port for each of two computers, which share its one set of thru switches;
   - DECK_REPORT_ALL: the type of a report that gives every deck at once, which a client must not see half done (0 for
     none), its decks from byte DECK_REPORT_AT, a deck on USB audio non-zero;
   - APP_THRU_STORAGE_KEY, where Serato's decks are kept;
   - PROP_THRU, the thru property (thru_prop_get, thru_prop_set: the driver's property switch calls them), and its bit
     for prop_notify, PROP_NOTIFY_THRU.
   It isn't built on its own: it is part of the driver's one translation unit. The driver's engine doc describes this
   code, and its bug catalogue has its history.

   When the decks' thru is set. The driver sets it at two moments only; everything in between is the DJ's, by hand or
   through an app (a client's command, or the box's own report):
   - the first stream to start takes the decks off analogue thru: to USB audio, or, for Serato, to how it left them.
   - STOP_WAIT_MS after the last one stops they go back on thru, so that turntables reach the mixer with no app running.
   A stream that starts before then finds the decks as they are: an app's brief stop isn't its end (Serato DJ Pro 2.5.5
   stops and restarts its stream at launch, around a reconnect and at a rate change), and a burst of thru there would
   send timecode to the mixer. Nor does a second app's start, or one of two stopping, change them. And on a box with two
   ports, with a computer on each the driver sets nothing at all (set_thru).

   So there are two states, under g_mutex: the decks are on thru, or in use (g_decks_set). Two things take them into use
   before a stream does:
   - a replug mid-stream: the box forgets its decks without power. They are put back at connect, and again as the stream
     restarts, as they were at the unplug (g_resume_*), for a box back within RESUME_MAX_GAP_S (a replug, not a box
     plugged in again later).
   - Serato asking for its decks (the driver's app-decks property, from its Api). Rane's drivers never switched thru: an
     app set each deck, the box kept it, and the app found it so when it asked again. Serato 2.5.5 asks shortly before its
     stream starts. Told thru then, and off thru as its audio started, it turned each deck into the opposite of how it had
     been left. So it gets its decks back first (app_decks), as they were when its stream last stopped (g_app_thru, kept
     in the plug-in's storage, so over a restart of the Mac too).
   If no stream follows within RESUME_WAIT_MS, they go back on thru. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

static void relist_if_hal_stale(void);
static void rate_at_connect(void);

#define STOP_WAIT_MS     1000
#define RESUME_WAIT_MS   5000
#define RESUME_MAX_GAP_S 30
static const char *const kDeckNames[NDECKS] = { DECK_NAMES };
static bool     g_decks_set;                /* in use: off thru, or as the DJ has set them since */
static uint32_t g_decks_wait;               /* the latest wait for the decks to go back on thru: an older one does nothing. A
                                               stop, an unplug and Serato's asking each end the one under way */
static uint64_t g_resume_since;             /* host time of the unplug */
static bool     g_resume_pending;
static uint8_t  g_resume_thru[NDECKS];      /* each deck's thru state at the unplug, or as set by hand since: 1 = analogue thru */
static bool     g_app_here;                 /* Serato has asked for its decks since they were last on thru: note how it leaves them */
static bool     g_resume_app;               /* ... and had at the unplug */
static uint8_t  g_app_thru[NDECKS];         /* each deck as Serato left it: 1 = analogue thru; at first USB audio. Kept in
                                               storage as bit d: deck d on thru */
static _Atomic uint32_t g_thru_sets;        /* times the decks have been set, by the driver (set_thru) or by hand
                                               (deck_manual): the settle check leaves decks set after it began */
static _Atomic uint32_t g_thru_reports;     /* decks the box has reported (deck_reported), to see a state read arrive */
static uint8_t g_routing_known[NDECKS];     /* each deck's routing as the driver knows it (1 = thru; ST_LOCK): what it set,
                                               what a client set through it (deck_catch), and, where the box's report is the
                                               routing (DECK_REPORTS_KNOWN, or a computer on the other port), what the box
                                               reported. What the settle check puts back */

/* The device's clients and their processes (the HAL's AddDeviceClient and RemoveDeviceClient), so a stream's start knows
   whose it is: Serato's stream gets Serato's decks whenever it starts, however long after it asked. g_mutex. */
#define DECK_CLIENTS 32
static struct { UInt32 client; pid_t pid; } g_clients[DECK_CLIENTS];
static pid_t  g_app_pid;          /* the process that asked for Serato's decks (app_decks), until its last client goes */
static UInt32 g_starting_client;  /* the client whose StartIO is starting the stream (0: a restart, or none) */
static void deck_client_added(UInt32 client, pid_t pid) {
    pthread_mutex_lock(&g_mutex);
    for (int i = 0; i < DECK_CLIENTS; i++)
        if (!g_clients[i].client) { g_clients[i].client = client; g_clients[i].pid = pid; break; }
    pthread_mutex_unlock(&g_mutex);
}
static void deck_client_removed(UInt32 client) {
    pthread_mutex_lock(&g_mutex);
    bool app_left = g_app_pid != 0;
    for (int i = 0; i < DECK_CLIENTS; i++) {
        if (g_clients[i].client == client) g_clients[i].client = 0;
        else if (g_clients[i].client && g_clients[i].pid == g_app_pid) app_left = false;
    }
    if (app_left) g_app_pid = 0;
    pthread_mutex_unlock(&g_mutex);
}
static pid_t client_pid(UInt32 client) {
    for (int i = 0; client && i < DECK_CLIENTS; i++) if (g_clients[i].client == client) return g_clients[i].pid;
    return 0;
}

/* The decks, for the log: "left thru, right USB". */
static const char *deck_list(const uint8_t thru[NDECKS], char *buf, size_t size) {
    size_t at = 0;
    buf[0] = 0;
    for (int d = 0; d < NDECKS && at < size; d++)
        at += (size_t)snprintf(buf + at, size - at, "%s%s %s", d ? ", " : "", kDeckNames[d], thru[d] ? "thru" : "USB");
    return buf;
}

/* Deck d's thru in the status (1 = analogue thru), and in the routing the driver knows if known: a change is announced
   (PROP_NOTIFY_THRU), so a client listening to the thru property reads it at once. True if it changed. */
static bool deck_status(int d, bool thru, bool known) {
    ST_LOCK();
    bool changed = (g_st.thru[d] != 0) != thru;
    g_st.thru[d] = thru ? 1 : 0;
    if (known) g_routing_known[d] = g_st.thru[d];
    ST_UNLOCK();
    if (changed) prop_notify(PROP_NOTIFY_THRU);
    return changed;
}

/* Set deck d to analogue thru or USB audio: one command, which leaves the other decks and controls alone. The box confirms
   it with a report of its own, which reaches clients. True if the box answered and took it. */
static bool deck_write(int d, bool thru) {
    uint8_t pl[DECK_LEN] = DECK_TEMPLATE;
    pl[DECK_AT] = (uint8_t)(DECK_BASE + DECK_STRIDE * d);
    pl[DECK_VALUE_AT] = thru ? DECK_THRU_VALUE : DECK_USB_VALUE;
    return hid_cmd(DECK_CMD, pl, DECK_LEN, NULL, NULL);
}

#if DECK_REPORT_ALL
/* While set_thru runs, the decks it is setting (bit d: deck d on USB audio), else -1. It writes them one at a time, and the
   box reports the change in one or two reports of every deck, the first while it is half done. A client that reads the
   decks and then hears that would take it for a change, and Serato turns a deck round on one (app_decks). So such a report
   isn't passed on (report_for_clients). The box puts each deck's state into a report as it sends it, so one that comes after
   the last command's reply is the finished one. */
static _Atomic int g_decks_target = -1;
static bool report_for_clients(const uint8_t *b) {
    int t = atomic_load(&g_decks_target), got = 0;
    if (b[0] != DECK_REPORT_ALL || t < 0) return true;
    for (int d = 0; d < NDECKS; d++) got |= (b[DECK_REPORT_AT + d] ? 1 : 0) << d;
    return got == t;
}
#endif

static bool    g_decks_owed;              /* not set only because the box didn't answer, or didn't take a deck: tried again
                                             (owed_retry_later), at the next stream start and by the settle check (g_mutex) */
static uint8_t g_owed_thru[NDECKS];       /* ... these, or as set by hand since */
static uint32_t g_thru_calls;             /* set_thru's calls: a retry for owed decks stops once another has been made */
static bool    g_owed_retrying;           /* set_thru is called by the retry itself, which tries again on its own */
#define OWED_RETRY_MS 500
#define OWED_RETRIES  4
static void owed_retry_later(uint32_t call, int left);

#if TWO_PORTS
/* Ask the box who is on its ports (0x45), up to tries times (it may still be starting up), and note it in the status. True
   if it answered; *other: a computer is on the other port. A computer gone from the other port that this Mac wasn't told
   of (a 0x46 missed while its reports were off) is noticed here, and handled as if it had been (other_computer_left). */
static bool ports_ask(int tries, bool *other) {
    uint8_t r[HID_REPORT_LEN];
    bool said = false;
    for (int i = 0; i < tries && !said; i++) said = hid_cmd(CMD_PORT_STATUS, NULL, 0, r, NULL);
    if (!said) return false;
    uint8_t me = r[5] ? 2 : 1;
    ST_LOCK();
    bool was = g_st.port_b != 0;
    g_st.port_a = me; g_st.port_b = r[6] ? (uint8_t)(3 - me) : 0;
    ST_UNLOCK();
    *other = r[6] != 0;
    if (was && !*other) other_computer_left();
    return true;
}
#endif

/* Set every deck (1 = analogue thru), and the status with it. True if every deck was set. A deck the box didn't take keeps
   the routing the driver knew, and the decks are owed. On a box with two ports, with a computer on each the driver sets
   nothing: the box has one set of thru switches for both, and the DJs set them. A client's own commands don't come
   through here. The box is asked each time, as a report can be missed; no answer counts as a computer being there. */
static bool set_thru(const uint8_t thru[NDECKS]) {
    g_thru_calls++;
#if TWO_PORTS
    bool other = false, said = ports_ask(3, &other);
    g_decks_owed = !said;
    if (!said) {
        memcpy(g_owed_thru, thru, sizeof g_owed_thru);
        if (!g_owed_retrying) owed_retry_later(g_thru_calls, OWED_RETRIES);
    }
    if (!said || other) {
        LOG("The decks are left as they are: %{public}s", said ? "a computer is on the box's other USB port"
            : "the box didn't say whether a computer is on its other USB port");
        return false;
    }
#endif
    atomic_fetch_add(&g_thru_sets, 1);
#if DECK_REPORT_ALL
    int target = 0;
    for (int d = 0; d < NDECKS; d++) target |= (thru[d] ? 0 : 1) << d;
    atomic_store(&g_decks_target, target);
#endif
    bool all = true;
    for (int d = 0; d < NDECKS; d++) {
        if (!deck_write(d, thru[d])) { all = false; continue; }
        deck_status(d, thru[d], true);
    }
#if DECK_REPORT_ALL
    atomic_store(&g_decks_target, -1);
#endif
    g_decks_owed = !all;
    if (!all) {
        memcpy(g_owed_thru, thru, sizeof g_owed_thru);
        LOG("The box didn't take every deck's routing: tried again");
        if (!g_owed_retrying) owed_retry_later(g_thru_calls, OWED_RETRIES);
    }
    return all;
}

/* Owed decks tried again OWED_RETRY_MS from now, up to left times, for as long as no other setting has been made (call:
   set_thru's calls when they were owed) and the box is the same connection. Without it, decks owed at a stream's start
   or stop, long after the settle check, would stay as the box had them: a whole stream on thru, timecode to the mixer. */
static void owed_retry_later(uint32_t call, int left) {
    if (!g_hotplug_q) return;
    uint32_t gen = atomic_load(&g_conn_gen);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)OWED_RETRY_MS * NSEC_PER_MSEC), g_hotplug_q, ^{
        pthread_mutex_lock(&g_mutex);
        if (g_decks_owed && call == g_thru_calls && gen == atomic_load(&g_conn_gen) && atomic_load(&g_box_present) &&
            atomic_load(&g_hw_connected) && !atomic_load(&g_loader_open)) {
            g_owed_retrying = true;
            bool set = set_thru(g_owed_thru);
            g_owed_retrying = false;
            if (set) LOG("The decks the box didn't take are set now");
            else if (left > 1) owed_retry_later(g_thru_calls, left - 1);
        }
        pthread_mutex_unlock(&g_mutex);
    });
}
static bool set_usb_switches(bool usb_mode) {
    uint8_t thru[NDECKS];
    memset(thru, usb_mode ? 0 : 1, sizeof thru);
    return set_thru(thru);
}

/* The decks with nothing streaming: on thru, or as they were at the unplug while a replug's stream is awaited. True if they
   were set. On a box with two ports, with a computer on the other port they aren't (set_thru): the decks are the DJs',
   nothing is left to put back, and they aren't in use. A box that didn't answer is different: after a replug it has just
   powered up, and has kept nothing. The replug's decks stay owed, for the stream's restart and the settle check. */
static bool set_idle_routing(void) {
    g_decks_set = g_resume_pending;
    g_app_here = g_resume_pending && (g_resume_app || g_app_here);
    if (!g_resume_pending) return set_usb_switches(false);
    if (set_thru(g_resume_thru)) return true;
    if (!g_decks_owed) g_resume_pending = g_decks_set = g_app_here = false;
    return false;
}

/* How Serato left its decks, from and to the plug-in's storage. A value that makes no sense is left out. */
static void app_thru_load(void) {
    CFPropertyListRef v = NULL;
    if (!g_host || g_host->CopyFromStorage(g_host, APP_THRU_STORAGE_KEY, &v) != 0 || !v) return;
    int bits = -1;
    if (CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &bits) && bits >= 0 &&
        bits < 1 << NDECKS)
        for (int d = 0; d < NDECKS; d++) g_app_thru[d] = (bits >> d) & 1;
    CFRelease(v);
}
static bool g_app_thru_unsaved;   /* g_app_thru differs from what storage holds: the last write failed (tried again at the next stop) */
static void app_thru_note(void) {
    /* The routing the driver knows (g_routing_known): what Serato set through it is known whether or not the box reports
       the change. */
    uint8_t now[NDECKS];
    ST_LOCK();
    for (int d = 0; d < NDECKS; d++) now[d] = g_routing_known[d] ? 1 : 0;
    ST_UNLOCK();
    /* With a computer on the other port the switches are the other DJ's too (the box reports every change to both): what
       they show isn't how this Serato left its decks, so the last value noted alone stays kept. */
    if (TWO_PORTS && other_computer_here()) return;
    if (!memcmp(now, g_app_thru, sizeof now) && !g_app_thru_unsaved) return;
    memcpy(g_app_thru, now, sizeof now);
    /* Stored too, for the next session: a write that fails is logged once and tried again at the next stop. */
    int bits = 0;
    for (int d = 0; d < NDECKS; d++) bits |= now[d] << d;
    CFNumberRef n = g_host ? CFNumberCreate(NULL, kCFNumberIntType, &bits) : NULL;
    OSStatus st = n ? g_host->WriteToStorage(g_host, APP_THRU_STORAGE_KEY, n) : kAudioHardwareUnspecifiedError;
    if (n) CFRelease(n);
    if (st != 0 && !g_app_thru_unsaved) LOG_ERR("Serato's decks couldn't be stored for the next session (%d): tried again at the next stop", (int)st);
    g_app_thru_unsaved = st != 0;
}

/* Put the decks back on thru ms from now, unless the wait is ended first (g_decks_wait), a stream runs or the box has
   gone. why: what for, in the log. Under g_mutex. */
static void decks_back_after(uint32_t ms, const char *why) {
    uint32_t wait = ++g_decks_wait;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), g_hotplug_q, ^{
        pthread_mutex_lock(&g_mutex);
        if (wait == g_decks_wait && !atomic_load(&g_io_running)) {
            g_resume_pending = false;
            /* Logged only if the decks were set: with a computer on a two-port box's other port, nothing is sent. */
            if (atomic_load(&g_box_present) && usb_ensure_hid() && set_idle_routing()) LOG("%{public}s", why);
            /* The device set up again for the HAL, if a stream ran when the box opened and put that off (relist_device does
               nothing while one runs). Here, not at the stop itself: an app's brief stop would lose the device. */
            relist_if_hal_stale();
        }
        pthread_mutex_unlock(&g_mutex);
    });
}
static void thru_restore_later(void) { decks_back_after(STOP_WAIT_MS, "Analogue thru restored"); }

/* Serato asks for its decks back (the app-decks property; pid: its process), before it asks the box how they are. Decks in
   use stay as they are: those of an app that streams already, or of a stream that has only just stopped. If its stream
   doesn't start within RESUME_WAIT_MS the decks go back on thru, and its stream gets them when it does start
   (decks_at_stream_start). */
static void app_decks(pid_t pid) {
    pthread_mutex_lock(&g_mutex);
    g_app_pid = pid;
    if (atomic_load(&g_box_present) && usb_ensure_hid() && !atomic_load(&g_loader_open)) {
        /* The decks count as set even if nothing was sent (a two-port box with no answer to 0x45, or a computer on its
           other port): Serato's stream start must not then put them all on USB over the decks it is owed. */
        if (!g_decks_set) {
            if (set_thru(g_app_thru)) {
                char list[64];
                LOG("Serato's decks put back as it left them: %{public}s", deck_list(g_app_thru, list, sizeof list));
            }
            g_decks_set = true;
        }
        g_app_here = true;
        if (!atomic_load(&g_io_running)) decks_back_after(RESUME_WAIT_MS, "No stream started within 5 s: decks back on thru");
    }
    pthread_mutex_unlock(&g_mutex);
}

/* A stream starting (g_mutex held; g_starting_client: whose): the first stream takes the decks off thru (Serato's to its own
   decks); any other finds them in use and leaves them
   (see g_decks_set). After a replug they are sent again, as the box may have started up since they were put back; and decks
   in use that the box didn't take (Serato's, asked for just before) are set now. */
static void decks_at_stream_start(void) {
    /* The decks are in use from here, whether or not anything was sent (a computer on a two-port box's other port): nothing
       changes them while this stream runs. */
    if (g_resume_pending) {
        if (set_idle_routing()) LOG("Stream restarted after the replug: decks routed as before it");
        g_resume_pending = false;
    } else if (!g_decks_set && g_app_pid && client_pid(g_starting_client) == g_app_pid) {
        /* Serato's stream, starting after the decks went back on thru: its own decks, not USB audio over them. */
        g_app_here = true;
        char list[64];
        if (set_thru(g_app_thru)) LOG("Serato's stream started: its decks as it left them: %{public}s", deck_list(g_app_thru, list, sizeof list));
    } else if (!g_decks_set) {
        set_usb_switches(true);
    } else if (g_decks_owed && set_thru(g_owed_thru)) {
        LOG("Stream started: the decks the box didn't take are set now");
    }
    g_decks_set = true;
}
/* A stream stopping (g_mutex held): how Serato leaves its decks. */
static void decks_at_stream_stop(void) {
    if (g_app_here) app_thru_note();
}

/* The box reported deck d (the driver's report parser): the status follows it, and so does the routing the driver knows
   where the box's report is the routing. On a box with two ports, while a computer is on the other one, its DJ's changes
   reach this Mac only as reports, so they count too. */
static void deck_reported(int d, bool thru) {
    deck_status(d, thru, DECK_REPORTS_KNOWN || (TWO_PORTS && other_computer_here()));
    atomic_fetch_add(&g_thru_reports, 1);
}

/* Deck d set by hand (1 = analogue thru), taken by the box: the DJ's setting, which the driver's automatic paths keep.
   Each holds a copy of the decks it writes back later, and each copy follows: the routing the driver knows (how
   Serato's decks are kept, app_thru_note; a replug's resume, box_leaving; the settle check's next look), the decks owed
   (tried again by the owed retry, the settle check and the next stream start), a replug's decks (put back as its stream
   restarts; a copy nothing reads unless a replug is under way), and the settle check under way, which leaves the decks
   as they are now (g_thru_sets). The status waits for the box's own report (deck_reported): it shows what the box did,
   not what was asked. Under g_mutex. */
static void deck_manual(int d, bool thru) {
    ST_LOCK(); g_routing_known[d] = thru; ST_UNLOCK();
    g_owed_thru[d] = thru;
    g_resume_thru[d] = thru;
    atomic_fetch_add(&g_thru_sets, 1);
}

/* A client's command, sent through the driver's passthrough and taken by the box (req: [0] the command, [5..] its
   payload): if it sets decks the way deck_write does, each is set by hand (deck_manual), whether or not the box reports
   the change (a box's firmware may send no report for a client's command). The inverse of deck_write, over the same
   facts. Under g_mutex. */
static void deck_catch(const uint8_t *req) {
    const uint8_t *pl = req + 5, tmpl[DECK_LEN] = DECK_TEMPLATE;
    if (req[0] != DECK_CMD) return;
    for (int d = 0; d < NDECKS; d++) {
        int value = -1;
#if DECK_RANGE
        /* A range of controls: the first, how many, their values. */
        int at = DECK_BASE + DECK_STRIDE * d - pl[0];
        if (at >= 0 && at < pl[1] && 2 + at < HID_MAX_ARGS) value = pl[2 + at];
#else
        /* One deck's message: the template's bytes, the deck's byte, and a thru or USB value. */
        bool same = pl[DECK_AT] == DECK_BASE + DECK_STRIDE * d;
        for (int i = 0; i < DECK_LEN && same; i++)
            if (i != DECK_AT && i != DECK_VALUE_AT && pl[i] != tmpl[i]) same = false;
        if (same) value = pl[DECK_VALUE_AT];
#endif
        if (value != DECK_THRU_VALUE && value != DECK_USB_VALUE) continue;
        deck_manual(d, value == DECK_THRU_VALUE);
    }
    (void)tmpl;
}

/* The thru property (PROP_THRU). Read: each deck's thru as the status has it, NDECKS bytes (1 = analogue thru), while the
   box is connected. Written: [deck, 1 = analogue thru or 0 = USB audio], a deck set by hand, as a client's command is
   (deck_manual): the DJ's setting, which the THRU rules let either DJ make at any time, so it is written with a computer
   on a two-port box's other port too, where the driver's own settings (set_thru) aren't. The status waits for the box's
   report, which announces the change. */
static OSStatus thru_prop_get(CFDataRef *out) {
    if (!atomic_load(&g_hw_connected)) return kAudioHardwareNotRunningError;
    uint8_t v[NDECKS];
    ST_LOCK(); for (int d = 0; d < NDECKS; d++) v[d] = g_st.thru[d] ? 1 : 0; ST_UNLOCK();
    *out = CFDataCreate(kCFAllocatorDefault, v, NDECKS);
    return 0;
}
static OSStatus thru_prop_set(CFDataRef cd) {
    if (!cd || CFGetTypeID(cd) != CFDataGetTypeID() || CFDataGetLength(cd) != 2) return kAudioHardwareBadPropertySizeError;
    const UInt8 *b = CFDataGetBytePtr(cd);
    if (b[0] >= NDECKS || b[1] > 1) return kAudioHardwareIllegalOperationError;
    pthread_mutex_lock(&g_mutex);
    OSStatus st = kAudioHardwareNotRunningError;
    if (atomic_load(&g_box_present) && usb_ensure_hid() && !atomic_load(&g_loader_open)) {
        st = deck_write(b[0], b[1]) ? 0 : kAudioHardwareUnspecifiedError;
        if (!st) deck_manual(b[0], b[1]);
        else LOG("The box didn't take the %{public}s deck's %{public}s", kDeckNames[b[0]], b[1] ? "thru" : "USB audio");
    }
    pthread_mutex_unlock(&g_mutex);
    return st;
}

/* The settle check (engine/lifecycle.inc.m) for connection gen: what the box was set to can be lost after it was set (it
   finishes starting up after it is configured, and is suspended and resumed when the Mac sleeps). On the box open now,
   not one running Rane's bootstrap:
   - decks the box didn't answer about, or didn't take, when they were set (g_decks_owed): set now;
   - on a box with two ports, who is on them (ports_ask): a computer gone from the other one while this Mac's reports were
     off is noticed;
   - the rate (rate_reconcile);
   - the box's reports on again, streaming or not: if the try at connect was lost, this Mac would get none until the box
     connected again. It touches neither the decks nor the audio;
   - with nothing streaming, the decks read back (box_read_state) and, once every deck is in, still idle, put back as the
     driver knows them if the box has lost them. Not if the driver has set the decks itself meanwhile (Serato's put back,
     the thru after a stop): those are the decks now, and the copy is old.
   Each correction is logged. */
static void settle_box(const char *why, uint32_t gen) {
    pthread_mutex_lock(&g_mutex);
    bool idle = false;
    uint32_t seen = 0, sets = 0, known = 0;   /* known: the routing the driver knows, bit d = deck d on thru */
    if (atomic_load(&g_hw_connected) && !atomic_load(&g_loader_open)) {
        /* As they were asked for, streaming or not: Serato's (app_decks), a replug's, the idle routing's or a stream's. A
           later setting replaces them (set_thru), so they are always the latest. */
        if (g_decks_owed && set_thru(g_owed_thru)) LOG("%{public}s: the decks the box didn't take are set now", why);
        seen = atomic_load(&g_thru_reports); sets = atomic_load(&g_thru_sets);
        ST_LOCK(); for (int d = 0; d < NDECKS; d++) known |= (uint32_t)(g_routing_known[d] != 0) << d; ST_UNLOCK();
#if TWO_PORTS
        bool other;
        ports_ask(1, &other);
#endif
        rate_reconcile(why);
        idle = !atomic_load(&g_io_running);
        reports_on();
        if (idle) box_read_state();
    }
    pthread_mutex_unlock(&g_mutex);
    if (!idle) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, SETTLE_STATE_MS * NSEC_PER_MSEC), g_hotplug_q, ^{
        if (!atomic_load(&g_box_present) || gen != atomic_load(&g_conn_gen)) return;
        pthread_mutex_lock(&g_mutex);
        uint8_t k[NDECKS];
        bool lost = false;
        for (int d = 0; d < NDECKS; d++) k[d] = (known >> d) & 1;
        ST_LOCK();
        for (int d = 0; d < NDECKS; d++) if ((g_st.thru[d] != 0) != (k[d] != 0)) lost = true;
        ST_UNLOCK();
        char list[64];
        if (atomic_load(&g_thru_reports) - seen >= NDECKS && !atomic_load(&g_io_running) && lost &&
            atomic_load(&g_thru_sets) == sets && set_thru(k))
            LOG("%{public}s: the box had lost the decks' routing: put back (%{public}s)", why, deck_list(k, list, sizeof list));
        pthread_mutex_unlock(&g_mutex);
    });
}

/* The computer on the box's other port has gone (port_report). On a two-port box, if nothing streams here, it was the
   last one off, and it can't put the decks on thru any more: this one does, after the wait a replug gets (its cable may
   have been knocked), and then the wait after a stop. set_thru asks the box once more, so if it has come back nothing is
   sent. A one-port box never hears it. */
static void other_computer_left(void) {
#if TWO_PORTS
    if (!g_hotplug_q) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, RESUME_WAIT_MS * NSEC_PER_MSEC), g_hotplug_q, ^{
        pthread_mutex_lock(&g_mutex);
        if (!atomic_load(&g_io_running) && atomic_load(&g_box_present) && !g_resume_pending) thru_restore_later();
        pthread_mutex_unlock(&g_mutex);
    });
#endif
}

/* The lifecycle's hooks for the decks (engine/lifecycle.inc.m), under g_mutex.
   box_before_open: a box back long after the unplug isn't the same session. */
static void box_before_open(void) {
    if (g_resume_pending && (double)(mach_absolute_time() - g_resume_since) > RESUME_MAX_GAP_S * 1000.0 * ticks_per_ms())
        g_resume_pending = false;
}
/* box_connected: with nothing streaming, the decks on analogue thru (a box powers up with its own idea of them), as at
   stream stop, so turntables reach the mixer until an app streams; after a replug mid-stream, routed as they were
   (g_resume_pending), if the open hasn't sent them (routed); and, where the Mac owns the rate, the box set to it (a box
   that owns its rate is read at every open, a replug mid-stream included: the driver's open calls rate_at_connect). */
static void box_connected(bool routed) {
    if (!routed) { set_idle_routing(); g_box_routed = mach_absolute_time(); }
    /* Expecting a client back: if no stream starts meanwhile, thru after all. */
    if (g_resume_pending) {
        LOG("Decks routed as before the unplug; waiting %d s for the stream to restart (routed %.0f ms after the box appeared)",
            RESUME_WAIT_MS / 1000, (double)(g_box_routed - g_box_arrived) / ticks_per_ms());
        decks_back_after(RESUME_WAIT_MS, "No stream restarted within 5 s of the replug: decks back on thru");
    }
#if !RATE_BY_BOX
    rate_at_connect();
#endif
}
/* box_leaving: at an unplug with a client streaming, remember the decks' routing as the driver knows it, to restore after a
   replug (g_resume_pending); a deck wait under way is for a box that has gone. */
static void box_leaving(void) {
    if (g_io_clients > 0 && atomic_load(&g_io_running)) {
        ST_LOCK();
        for (int d = 0; d < NDECKS; d++) g_resume_thru[d] = g_routing_known[d] ? 1 : 0;
        ST_UNLOCK();
        g_resume_pending = true;
        g_resume_app = g_app_here;
        g_resume_since = mach_absolute_time();
    }
    g_decks_wait++;   /* the next replug waits again */
}
/* box_left: after the close, nothing has set the decks. */
static void box_left(void) { g_decks_set = g_app_here = false; }
