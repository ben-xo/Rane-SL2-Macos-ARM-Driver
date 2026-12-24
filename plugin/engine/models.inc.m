/* plugin/engine/models.inc.m: the box's models, one row each, and what the driver works out from a USB device with them:
   which model it is (svc_model), what it is to the driver (svc_kind), what to call it (svc_name), the USB matching
   (usb_match_pid), whether the open box runs Rane's bootstrap (version_is_loader), and the model the driver drives
   (box_model, box_adopt), the same in the four drivers (tools/shared.txt). A driver for one box has one row. The driver's
   plugin/<BOX>Device.m includes it after usb-close.inc.m, with VID and MODEL_ROWS (its rows, as a BoxModel initialiser
   list) defined, and MODEL_EXTRA (the fields its own code reads, after the shared ones) where it has any. It isn't built
   on its own: it is part of the driver's one translation unit. The driver's engine doc describes this code, and its bug
   catalogue has its history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

#ifndef MODEL_EXTRA
#define MODEL_EXTRA
#endif
typedef struct {
    uint16_t    pid;                  /* its USB product ID, running its firmware and in its loader */
    const char *product;              /* its name in the log, as the box calls itself on USB */
    int32_t     loader_bcd;           /* the bcdDevice of the box in its loader (bootloader or firmware updater); -1: none */
    int32_t     audio_bcd;            /* the bcdDevice of the box running its firmware; -1: any but the loader's */
    bool        loader_if_no_strings; /* the box in its loader has no product string (where its bcdDevice is the same) */
    uint16_t    bootstrap_version;    /* the version (major << 8 | minor) Rane's RAM-loaded bootstrap answers to 0x01, which
                                         enumerates as the firmware does; 0: none. Per row: one box's bootstrap version
                                         can be another's firmware */
    uint32_t    bootstrap_stamp;      /* the build stamp the bootstrap answers beside it (0x01's [7..10], big-endian), so
                                         a firmware that answered the same version isn't taken for it */
    const char *loader_log;           /* the log line for the box arriving in its loader, after its name */
    MODEL_EXTRA
} BoxModel;
static const BoxModel kModels[] = { MODEL_ROWS };
#define NMODELS (sizeof kModels / sizeof *kModels)

/* The model the driver drives: the first row, until a box of another one arrives with none attached (box_adopt). */
static const BoxModel *_Atomic g_model = &kModels[0];
static const BoxModel *box_model(void) { return atomic_load_explicit(&g_model, memory_order_relaxed); }

/* A number from a USB device's registry entry (its vendor or product ID, its bcdDevice), or -1. */
static int svc_int(io_service_t svc, CFStringRef key) {
    CFNumberRef n = IORegistryEntryCreateCFProperty(svc, key, kCFAllocatorDefault, 0);
    if (!n) return -1;
    int v = -1;
    CFNumberGetValue(n, kCFNumberIntType, &v);
    CFRelease(n);
    return v;
}
static int svc_bcd(io_service_t svc) { return svc_int(svc, CFSTR("bcdDevice")); }

/* The model a USB device is, by its IDs, or NULL. */
static const BoxModel *svc_model(io_service_t s) {
    if (svc_int(s, CFSTR(kUSBVendorID)) != VID) return NULL;
    int pid = svc_int(s, CFSTR(kUSBProductID));
    for (size_t i = 0; i < NMODELS; i++) if (kModels[i].pid == pid) return &kModels[i];
    return NULL;
}

/* The USB matching: one model's product ID, or -1 for every device of the vendor (several models). */
static int usb_match_pid(void) { return NMODELS == 1 ? kModels[0].pid : -1; }

/* What a USB device is to the driver: not a box; another model than the one driven; the box in its loader (its loader's
   bcdDevice, or no product string where that tells it); running its firmware; or neither. */
static SvcKind svc_kind(io_service_t s) {
    const BoxModel *m = svc_model(s);
    if (!m) return SVC_NONE;
    if (m != box_model()) return SVC_OTHER;
    int bcd = svc_bcd(s);
    if (m->loader_bcd >= 0 && bcd == m->loader_bcd) return SVC_LOADER;
    if (m->loader_if_no_strings) {
        /* "USB Product Name", by name: the SDK's kUSBProductString is that only for a deployment target of 10.14 or older,
           and "kUSBProductString" for the driver's. */
        CFTypeRef name = IORegistryEntryCreateCFProperty(s, CFSTR("USB Product Name"), kCFAllocatorDefault, 0);
        if (!name) return SVC_LOADER;
        CFRelease(name);
    }
    return m->audio_bcd < 0 || bcd == m->audio_bcd ? SVC_AUDIO : SVC_UNKNOWN;
}

/* What the start's log calls a device of the vendor. */
static const char *svc_name(io_service_t s) {
    const BoxModel *m = svc_model(s);
    return m ? m->product : "a Rane USB device this driver doesn't drive";
}

/* The open box runs Rane's bootstrap, not its firmware: by its version and its build stamp (0x01), as it enumerates as
   the firmware does. */
static bool version_is_loader(uint8_t maj, uint8_t min, uint32_t stamp) {
    const BoxModel *m = box_model();
    return m->bootstrap_version && (maj << 8 | min) == m->bootstrap_version && stamp == m->bootstrap_stamp;
}

/* A device arriving, before it is sorted: the first of a batch, with no box attached, makes its model the one driven. */
static void box_adopt(io_service_t s, bool first) {
    const BoxModel *m = svc_model(s);
    if (m && first && !atomic_load(&g_box_present) && !atomic_load(&g_boot_mode))
        atomic_store_explicit(&g_model, m, memory_order_relaxed);
}

/* A box of another model arrived while one is attached: left alone, and logged. */
static void note_other_device(io_service_t s) {
    const BoxModel *m = svc_model(s);   /* read again: a device gone meanwhile has no model */
    if (m) LOG("%{public}s connected while a %{public}s is attached: only one is used at a time", m->product, box_model()->product);
}

/* The box arrived in its loader. */
static void note_bootloader_device(void) {
    LOG("%{public}s %{public}s", box_model()->product, box_model()->loader_log);
}
