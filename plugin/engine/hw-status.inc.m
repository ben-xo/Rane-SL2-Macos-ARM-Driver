/* plugin/engine/hw-status.inc.m: what the driver reads from a box it has just opened (hw_read_version,
   refresh_hw_status) and turning its reports on (reports_on), the same in the four drivers (tools/shared.txt). The
   driver's plugin/<BOX>Device.m includes it after hid_cmd and the globals it uses (g_boot_mode, g_dev, g_loader_open,
   g_st with ST_LOCK, and the status fields version_maj, version_min, usb_link, serial, port_a, port_b), with LOG_BOX
   and the command names CMD_VERSION, CMD_PORT_SPEED, CMD_PORT_STATUS and CMD_REPORTS defined, and STATE_BY_DUMP: 1 for
   a box that answers Rane's state dump (with CMD_HIDI defined), 0 for one whose driver defines box_read_state itself.
   version_is_loader is engine/models.inc.m's. It isn't built on its own: it is part of the driver's one translation
   unit. The driver's engine doc describes this code, and its bug catalogue has its history.

   The status fields the engine writes have one name and one meaning in every box's status header; each header keeps
   its own layout, which clients read by offset (and their types, which writes by name don't depend on):
     version_maj, version_min  the firmware's version (0x01), 0.00 = not read
     serial                    the USB serial-number string
     usb_link                  the box's USB link (0x0a): 2 = high speed, 1 = full speed (no audio), 0 = not known
     port_a                    this Mac's USB port on the box (0x45): 1 = A, 2 = B, 0 = not known
     port_b                    the box's other USB port: 1 = A, 2 = B, 0 = no computer there
     thru[d]                   deck d: 1 = analogue thru, 0 = USB audio (engine/deck.inc.m, a box with decks)
     box_rate                  the rate the box reports, in Hz (engine/rate.inc.m, a box that owns its rate)
   and, written by each driver from its box's own report: ext_power, the power supply: 2 = plugged in, 1 = not,
   0 = not known. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

static bool version_is_loader(uint8_t maj, uint8_t min, uint32_t stamp);   /* the open box runs a loader, not its firmware */
static void box_read_state(void);   /* ask the box for the state it reports (switches, decks), with its reports on */
#if STATE_BY_DUMP
/* The state the box reports (its switches, its decks' thru): Rane's state dump (Hidi SysEx F0 17 04 F7), which the box
   answers with a report of each, so they are known before they change. */
static void box_read_state(void) {
    uint8_t dump[5] = { 4, 0xF0, 0x17, 0x04, 0xF7 };
    hid_cmd(CMD_HIDI, dump, 5, NULL, NULL);
}
#endif

/* The box's unsolicited reports, which it sends only once 0x36 has enabled them, with exactly 1. The box clears the
   enable at every connect, and drops what it would have reported while it is off. */
static void reports_on(void) {
    uint8_t enable[1] = { 1 };
    hid_cmd(CMD_REPORTS, enable, 1, NULL, NULL);
}

/* The firmware version (0x01: [5] major, [6] minor, [7..10] the build stamp, big-endian), and whether the open box runs a
   loader, not its firmware (version_is_loader). Read first at open, before anything else is sent. bcdDevice says only which mode the box
   enumerated in, not the version. */
static void hw_read_version(void) {
    uint8_t r[64];
    uint8_t maj = 0, min = 0;   /* 0.00, not the previous box's, if this one doesn't answer */
    uint32_t stamp = 0;
    for (int attempt = 0; attempt < 2; attempt++) {   /* the box may still be starting up */
        if (hid_cmd(CMD_VERSION, NULL, 0, r, NULL)) {
            maj = r[5];
            min = r[6];
            stamp = (uint32_t)r[7] << 24 | (uint32_t)r[8] << 16 | (uint32_t)r[9] << 8 | r[10];
            break;
        }
    }
    ST_LOCK();
    g_st.version_maj = maj; g_st.version_min = min;
    g_st.port_a = g_st.port_b = 0;
    g_st.usb_link = 0;
    ST_UNLOCK();
    bool loader = version_is_loader(maj, min, stamp);
    atomic_store(&g_loader_open, loader);
    if (loader) {
        atomic_store(&g_boot_mode, true);
        prop_notify(PROP_NOTIFY_STATUS);
        LOG_BOX(" is running a firmware loader (%u.%02u), not its firmware: no audio until the firmware is written and "
                "the box restarted.", maj, min);
    }
}

/* The rest of the status, after the version: the USB link, the serial, the USB ports, and (on a box running its
   firmware) the reports turned on and the state the box reports. */
/* The box's other USB port, on a box with two (a computer on each: port A and port B). The same command family on every
   such box: 0x45 says which port this Mac is on and whether a computer is on the other (refresh_hw_status); the box
   reports a computer there going (0x46) or coming (0x49), with that port's index in [5] (0 = A, 1 = B); and it passes on
   packets from that computer (0x43, the other's 0x42). A box with one port sends none of them. */
enum { REPORT_BRIDGE = 0x43, REPORT_OTHER_GONE = 0x46, REPORT_OTHER_CAME = 0x49 };
static void other_computer_left(void);   /* what the driver does when the computer on the other port goes (engine/deck.inc.m) */
/* A computer is on the box's other port. */
static inline bool other_computer_here(void) {   /* inline: a driver without decks calls it nowhere */
    ST_LOCK(); bool here = g_st.port_b != 0; ST_UNLOCK();
    return here;
}
/* A report about the other port, or a packet from the computer there: the status follows it, clients get it, and when
   that computer goes, other_computer_left. True if b was one. */
static bool port_report(const uint8_t *b) {
    if (b[0] == REPORT_OTHER_GONE || b[0] == REPORT_OTHER_CAME) {
        ST_LOCK(); g_st.port_b = b[0] == REPORT_OTHER_CAME ? (b[5] ? 2 : 1) : 0; ST_UNLOCK();
        unsol_push(b);
        if (b[0] == REPORT_OTHER_GONE) other_computer_left();
        return true;
    }
    if (b[0] == REPORT_BRIDGE) { unsol_push(b); return true; }
    return false;
}

static void refresh_hw_status(void) {
    uint8_t r[64];
    /* USB speed (0x0a: 1 = full speed, 2 = high speed). At full speed the box offers only its HID interface, so there
       is no audio: say so, as the only other sign is a failed stream start. */
    if (hid_cmd(CMD_PORT_SPEED, NULL, 0, r, NULL)) {
        ST_LOCK(); g_st.usb_link = r[5]; ST_UNLOCK();
        if (r[5] == 1)
            LOG_BOX(" is on a full-speed (USB 1.1) link: no audio. Connect it to a USB 2.0 high-speed port.");
    }
    /* The serial, from the USB iSerialNumber string: fixed for each model, whatever the firmware. */
    CFTypeRef ser = IORegistryEntryCreateCFProperty(g_dev.ioService, CFSTR("USB Serial Number"), kCFAllocatorDefault, 0);
    if (ser) {
        char sb[sizeof g_st.serial] = {0};
        if (CFGetTypeID(ser) == CFStringGetTypeID() && CFStringGetCString((CFStringRef)ser, sb, sizeof sb, kCFStringEncodingUTF8)) {
            ST_LOCK(); memcpy(g_st.serial, sb, sizeof sb); ST_UNLOCK();
        }
        CFRelease(ser);
    }
    /* The USB ports (0x45: [5] this computer's port, 0 = A, 1 = B; [6] 1 = a computer is on the other one): port_a is
       this computer's port, 1 = A or 2 = B, and port_b the other computer's, or 0. A box with one port answers 00 00
       (port A, nobody else); one that refuses 0x45 leaves both 0. */
    uint8_t req_ports[1] = {0};
    if (hid_cmd(CMD_PORT_STATUS, req_ports, 1, r, NULL)) {
        uint8_t me = r[5] ? 2 : 1;
        ST_LOCK(); g_st.port_a = me; g_st.port_b = r[6] ? 3 - me : 0; ST_UNLOCK();
    }
    /* The reports, and the state they report (a loader has neither). */
    if (!atomic_load(&g_loader_open)) {
        reports_on();
        box_read_state();
    }
}
