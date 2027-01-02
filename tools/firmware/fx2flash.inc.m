/* tools/firmware/fx2flash.inc.m: the flasher of an FX2-based Rane box, the same in every driver whose box is one
   (tools/shared.txt): the arguments, the search for the box, the images' checks, loading Rane's bootstrap into a box
   with no firmware running (stage 1), reading, backing up, writing and verifying the EEPROM through the driver's HID
   passthrough, and marking it bootable (0x16). How it works, and its safety rules, are in the box's flasher's header
   (tools/firmware/<box>flash.m) and tools/firmware/README.md.

   The box's flasher defines its table and includes this file, which is part of its one translation unit:
   - BOX_NAME, FLASHER, FLASHER_VERSION, FLASHER_ARGS_ONLY (the argument test's build), EXTRACTOR, DEFAULT_DIR,
     BACKUP_PREFIX; BOX_VID, BOX_PID;
   - the passthrough: BOXH(fn) (its <box>h_ calls), BOX_IS_BOOTSTRAP, EEPROM_SIZE, EEPROM_BLOCK, REPORT_LEN;
   - IMAGE_LEN (the EEPROM bytes the final image holds, from address 0), DOT_MASK (a progress dot each DOT_MASK + 1
     bytes);
   - HEADER_IDS, EEPROM_IDENT, KNOWN_FINALS, KNOWN_BOOTSTRAP_SHA256 (Rane's builds, by SHA-256);
   - its wording: TXT_NO_FW, TXT_COMES_UP_NO_FW, TXT_STARTS_NO_FW, TXT_RESTARTED_NO_FW, TXT_NO_FW_STATE, TXT_OPEN_NO_FW,
     TXT_IMAGE_SIZE, TXT_WRITING, TXT_REREAD, TXT_BOOT_BYTE, HELP_SAFETY;
   - HAS_UNKNOWN_STATE: 1 where box_state can tell a device that is neither running firmware nor without it;
   and, after the include, box_state, say_no_fw_box and (with HAS_UNKNOWN_STATE) say_unknown_box. */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOUSBHost/IOUSBHost.h>
#import <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#define LOG(fmt, ...) printf(fmt "\n", ##__VA_ARGS__)   /* io-buffer.inc.m's one line */
#include "../../plugin/engine/io-buffer.inc.m"

/* ---- the FX2 and Rane's EEPROM protocol, the same in every FX2-based Rane box ---- */

#define FX2_DEFAULT_VID  0x04b4
#define FX2_DEFAULT_PID  0x8613

#define FX2_CPUCS    0xE600   /* CPU control/status: bit 0 = 8051 in reset */
#define FX2_REQ_RAM  0xA0     /* EZ-USB vendor request: RAM read/write */
#define RAM_CHUNK    32

#define OP_FINALIZE  0x16
#define OP_BEGIN     0x17
#define HDR_BOOT     0xC2     /* EEPROM byte 0: boot the firmware */
#define HDR_NOBOOT   0xC0     /* EEPROM byte 0: USB identity only (no firmware runs: the EZ-USB's own device) */

#define RANE_HDR     0x40     /* header in front of the EEPROM contents in the final image */

#define EXIT_WOULD_WRITE 3

/* ---- the box's table, from its flasher's file ---- */

static const uint8_t kHeaderIds[6]   = { HEADER_IDS };
static const uint8_t kEepromIdent[5] = { HDR_NOBOOT, EEPROM_IDENT };
static const struct { const char *image_sha256, *eeprom_sha256; uint8_t maj, min; } kKnownFinals[] = { KNOWN_FINALS };
static const char *kKnownBootstrapSHA256 = KNOWN_BOOTSTRAP_SHA256;
static const char *kDefaultDir = DEFAULT_DIR;
#define BACKUP_NAME      BACKUP_PREFIX "-%Y%m%d-%H%M%S.bin"   /* strftime format */

/* The lengths the flow relies on: the EEPROM's addresses fit 16 bits, and the image is whole blocks within it. */
_Static_assert(EEPROM_SIZE <= 0x10000, "the EEPROM's addresses are 16 bits");
_Static_assert(IMAGE_LEN <= EEPROM_SIZE, "the image fits the EEPROM");
_Static_assert(IMAGE_LEN % EEPROM_BLOCK == 0, "the image is whole blocks");

/* The newest of Rane's known builds (major << 8 | minor): the firmware the box should run. */
static uint16_t best_final(void) {
    uint16_t v = 0;
    for (size_t i = 0; i < sizeof kKnownFinals / sizeof kKnownFinals[0]; i++)
        if ((kKnownFinals[i].maj << 8 | kKnownFinals[i].min) > v) v = (uint16_t)(kKnownFinals[i].maj << 8 | kKnownFinals[i].min);
    return v;
}

/* What a device with the box's IDs (or a blank FX2's) is: running firmware (its own or the bootstrap), with no
   firmware (the EZ-USB's own device: the box's loader, or a blank FX2), or neither. The box's file says, from the
   registry: only it reads the device's properties. bcd: the bcdDevice where the box's file reads it, for its
   messages; -1 otherwise. */
typedef enum { FW_RUNNING, FW_LOADER, FW_UNKNOWN } fw_state;
static fw_state box_state(io_service_t s, int vid, int *bcd);
typedef struct { io_service_t svc; int vid, bcd; fw_state state; uint64_t id; } box_t;
/* The box's line for a box with no firmware running, and (where the box's file can tell one) for neither. */
static void say_no_fw_box(const box_t *b);
#if HAS_UNKNOWN_STATE
static void say_unknown_box(const box_t *b);
#endif

/* ---- firmware images ---- */

/* The final image is a 0x40-byte Rane header — "Copyright 20?? Rane Corporation", the firmware
   version at 0x27/0x28, the payload length at 0x38 and its CRC-32 at 0x3C (both big-endian) —
   followed by the EEPROM contents, IMAGE_LEN bytes from address 0. */
static bool is_final_image(NSData *d) { return d.length > RANE_HDR && memcmp(d.bytes, "Copyright 20", 12) == 0; }

/* The bootstrap is raw 8051 code loaded at address 0; it starts with an LJMP (0x02). */
static bool is_bootstrap_image(NSData *d) { return d.length > 3 && d.length <= 0x4000 && ((const uint8_t *)d.bytes)[0] == 0x02; }

static uint32_t be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }

/* The SHA-256 of n bytes, as lower-case hex. */
static void sha256_hex(const void *p, size_t n, char out[2 * CC_SHA256_DIGEST_LENGTH + 1]) {
    uint8_t d[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(p, (CC_LONG)n, d);
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(out + 2 * i, 3, "%02x", d[i]);
}

static uint32_t crc32_std(const uint8_t *p, size_t n) {
    uint32_t c = 0xFFFFFFFFu;
    for (size_t i = 0; i < n; i++) { c ^= p[i]; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1u))); }
    return c ^ 0xFFFFFFFFu;
}

typedef struct { NSData *data; NSString *name; bool known; } image_t;   /* known: one of Rane's builds */

/* Keep the first candidate for a slot; a second one with different contents is ambiguous. */
static bool take(image_t *slot, NSData *x, NSString *f, const char *kind) {
    if (slot->data && ![slot->data isEqualToData:x]) {
        printf("both %s and %s look like the %s image; leave only one\n", slot->name.UTF8String, f.UTF8String, kind);
        return false;
    }
    if (!slot->data) { slot->data = x; slot->name = f; }
    return true;
}

/* Whether the bootstrap, if there is one, is Rane's known build (kKnownBootstrapSHA256), and say so. */
static void check_bootstrap(image_t *boot) {
    if (!boot->data) return;
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    sha256_hex(boot->data.bytes, boot->data.length, hex);
    boot->known = !strcmp(hex, kKnownBootstrapSHA256);
    printf("bootstrap   %s:\n  %lu bytes, %s\n", boot->name.UTF8String, (unsigned long)boot->data.length,
           boot->known ? "Rane's known build" : "NOT Rane's known build");
}

/* Pick the final image and the bootstrap out of DIR. Other .bin files (EEPROM dumps, the image
   for the direct reflash) are ignored. The bootstrap is checked whether or not there is a final image:
   --backup-only needs only the bootstrap. */
static bool load_images(const char *dir, image_t *final, image_t *boot) {
    NSString *d = [NSString stringWithUTF8String:dir];
    NSArray *files = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:d error:nil] sortedArrayUsingSelector:@selector(compare:)];
    if (!files) { printf("cannot read the firmware directory %s\n", dir); return false; }
    for (NSString *f in files) {
        if (![f.pathExtension isEqualToString:@"bin"]) continue;
        NSData *x = [NSData dataWithContentsOfFile:[d stringByAppendingPathComponent:f]];
        if (is_final_image(x)     && !take(final, x, f, "final"))     return false;
        if (is_bootstrap_image(x) && !take(boot,  x, f, "bootstrap")) return false;
    }
    if (!final->data) {
        printf("no final firmware image (\"Copyright 20.. Rane Corporation\" header) in %s\n", dir);
        check_bootstrap(boot);
        return false;
    }

    const char *name = final->name.UTF8String;
    const uint8_t *img = final->data.bytes;
    uint32_t plen = be32(img + 0x38), pcrc = be32(img + 0x3C);
    if (plen != IMAGE_LEN || final->data.length != RANE_HDR + plen) {
        printf("%s: payload is %u bytes (file %lu bytes); expected " TXT_IMAGE_SIZE "\n",
               name, plen, (unsigned long)final->data.length);
        return false;
    }
    uint32_t crc = crc32_std(img + RANE_HDR, plen);
    if (crc != pcrc) { printf("%s: CRC %08x does not match its header (%08x)\n", name, crc, pcrc); return false; }
    /* The box's IDs in the header, and the identity the box forces into EEPROM bytes 0-4 whenever block 0 is written
       (kHeaderIds, kEepromIdent): the image must hold the same, or the read-back would never match. */
    if (memcmp(img + 0x20, kHeaderIds, sizeof kHeaderIds) != 0 || memcmp(img + RANE_HDR, kEepromIdent, sizeof kEepromIdent) != 0) {
        printf("%s: not an " BOX_NAME " image (VID/PID %04X/%04X in its header and its EEPROM identity)\n", name, BOX_VID, BOX_PID);
        return false;
    }
    /* Rane's known builds, by SHA-256 (kKnownFinals, kKnownBootstrapSHA256). */
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    sha256_hex(img, final->data.length, hex);
    for (size_t i = 0; i < sizeof kKnownFinals / sizeof kKnownFinals[0]; i++)
        if (!strcmp(hex, kKnownFinals[i].image_sha256)) final->known = true;
    printf("final image %s:\n  firmware %u.%02u, CRC %08x,\n  %s\n", name, img[0x27], img[0x28], pcrc,
           final->known ? "a known Rane build" : "NOT a known Rane build (it passes the checks above)");
    check_bootstrap(boot);
    return true;
}

/* The firmware version in an EEPROM whose image range holds one of Rane's known builds, with either boot byte
   (0xC2 or 0xC0, the only byte that differs between a bootable box and one with no firmware running); false for
   anything else, a part-written EEPROM included. */
static bool eeprom_version(const uint8_t *eeprom, uint8_t *maj, uint8_t *min) {
    uint8_t *copy = malloc(IMAGE_LEN);
    memcpy(copy, eeprom, IMAGE_LEN);
    copy[0] = HDR_NOBOOT;
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    sha256_hex(copy, IMAGE_LEN, hex);
    free(copy);
    for (size_t i = 0; i < sizeof kKnownFinals / sizeof kKnownFinals[0]; i++)
        if (!strcmp(hex, kKnownFinals[i].eeprom_sha256)) { *maj = kKnownFinals[i].maj; *min = kKnownFinals[i].min; return true; }
    return false;
}

/* ---- the box on USB ---- */

static int find_vid_pid(int vid, int pid, box_t *out, int n, int max) {
    CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);   /* the entry the driver opens (find_box_service) */
    CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &vid), pn = CFNumberCreate(NULL, kCFNumberIntType, &pid);
    CFDictionarySetValue(m, CFSTR(kUSBVendorID), vn);
    CFDictionarySetValue(m, CFSTR(kUSBProductID), pn);
    CFRelease(vn); CFRelease(pn);
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return n;
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        if (n == max) { IOObjectRelease(s); continue; }
        out[n].svc = s;
        out[n].vid = vid;
        out[n].state = box_state(s, vid, &out[n].bcd);
        IORegistryEntryGetRegistryEntryID(s, &out[n].id);
        n++;
    }
    IOObjectRelease(it);
    return n;
}

/* Every attached box, with firmware or without, plus any FX2 with a blank EEPROM. */
static int find_boxes(box_t *out, int max) {
    int n = find_vid_pid(BOX_VID, BOX_PID, out, 0, max);
    return find_vid_pid(FX2_DEFAULT_VID, FX2_DEFAULT_PID, out, n, max);
}

static void release_boxes(box_t *b, int n) { for (int i = 0; i < n; i++) IOObjectRelease(b[i].svc); }

/* ---- stage 1: load the bootstrap into RAM over EP0 ---- */

static bool fx2_request(IOUSBHostDevice *dev, uint8_t type, uint16_t value, NSMutableData *buf, const char *what) {
    IOUSBDeviceRequest r = { .bmRequestType = type, .bRequest = FX2_REQ_RAM, .wValue = value, .wIndex = 0, .wLength = (uint16_t)buf.length };
    NSError *e = nil; NSUInteger n = 0;
    if (![dev sendDeviceRequest:r data:buf bytesTransferred:&n completionTimeout:2.0 error:&e] || n != buf.length) {
        printf("%s (wValue 0x%04x): control transfer failed: %s (%lu/%lu bytes)\n", what, value,
               e ? e.localizedDescription.UTF8String : "short transfer", (unsigned long)n, (unsigned long)buf.length);
        return false;
    }
    return true;
}

/* Halt the 8051, write the bootstrap into RAM and read it back, then let the 8051 run it. */
static bool stage1(io_service_t svc, NSData *boot) {
    dispatch_queue_t q = dispatch_queue_create(FLASHER ".stage1", DISPATCH_QUEUE_SERIAL);
    NSError *e = nil;
    IOUSBHostDevice *dev = nil;
    for (int attempt = 0; attempt < 10 && !dev; attempt++) {   /* in case another client is just letting go */
        dev = [[IOUSBHostDevice alloc] initWithIOService:svc options:IOUSBHostObjectInitOptionsNone queue:q error:&e interestHandler:nil];
        if (!dev) usleep(300000);
    }
    if (!dev) { printf("cannot open " TXT_OPEN_NO_FW ": %s\n", e.localizedDescription.UTF8String); return false; }

    const uint8_t *img = boot.bytes;
    size_t len = boot.length;
    bool ok = false;
    /* The requests' buffers, from the device's ioDataWithCapacity: (kernel memory the controller uses
       without bouncing; AGENTS.md, "Platform lessons"). Its length is fixed, and each request's wLength
       is its buffer's length (fx2_request), so each buffer is exactly one request's size: one byte for
       CPUCS, one RAM_CHUNK reused for every full chunk, and one for the image's last chunk if shorter.
       Each is read and written through a mapping of our own (engine/io-buffer.inc.m), which is still there
       if the box goes: then the next request fails, and says so. */
    size_t tail = len % RAM_CHUNK;
    NSMutableData *one = [dev ioDataWithCapacity:1 error:&e];
    NSMutableData *chunk = [dev ioDataWithCapacity:RAM_CHUNK error:&e];
    NSMutableData *last = tail ? [dev ioDataWithCapacity:tail error:&e] : nil;
    uint8_t *one_b = one ? iobuf_map(one, 1) : NULL, *chunk_b = chunk ? iobuf_map(chunk, RAM_CHUNK) : NULL;
    uint8_t *last_b = last ? iobuf_map(last, tail) : NULL;
    if (!one || !chunk || (tail && !last)) { printf("cannot allocate the requests' buffers: %s\n", e.localizedDescription.UTF8String); goto done; }
    if (!one_b || !chunk_b || (tail && !last_b)) { printf("cannot allocate the requests' buffers: their memory could not be mapped\n"); goto done; }
    /* Halt the 8051. */
    one_b[0] = 1;
    if (!fx2_request(dev, 0x40, FX2_CPUCS, one, "halt 8051")) goto done;
    /* Write the bootstrap into RAM, a chunk at a time. */
    for (size_t off = 0; off < len; off += RAM_CHUNK) {
        size_t n = (len - off < RAM_CHUNK) ? len - off : RAM_CHUNK;
        NSMutableData *d = n == RAM_CHUNK ? chunk : last;
        memcpy(n == RAM_CHUNK ? chunk_b : last_b, img + off, n);
        if (!fx2_request(dev, 0x40, (uint16_t)off, d, "write RAM")) goto done;
    }
    /* Read it back and compare. */
    for (size_t off = 0; off < len; off += RAM_CHUNK) {
        size_t n = (len - off < RAM_CHUNK) ? len - off : RAM_CHUNK;
        NSMutableData *d = n == RAM_CHUNK ? chunk : last;
        uint8_t *b = n == RAM_CHUNK ? chunk_b : last_b;
        memset(b, 0, n);
        if (!fx2_request(dev, 0xC0, (uint16_t)off, d, "read RAM")) goto done;
        if (memcmp(b, img + off, n) != 0) { printf("bootstrap RAM verify failed at 0x%04zx\n", off); goto done; }
    }
    printf("bootstrap written to RAM and verified; starting it\n");
    one_b[0] = 0;
    if (!fx2_request(dev, 0x40, FX2_CPUCS, one, "run 8051"))
        printf("(the run request did not complete cleanly; the box may already be restarting)\n");
    ok = true;
done:
    /* Release the buffers, and our mappings of them, before their device goes. */
    iobuf_unmap(&one_b, 1); iobuf_unmap(&chunk_b, RAM_CHUNK); iobuf_unmap(&last_b, tail);
    one = chunk = last = nil;
    [dev destroy];
    return ok;
}

/* ---- the EEPROM, through the driver ---- */

/* Poll command 0x01 until the box answers through the driver. The driver lists its device only
   while a box is attached, so the device is looked up again each time. */
static bool wait_for_answer(AudioObjectID *hal, double seconds, uint8_t *maj, uint8_t *min) {
    for (int i = 0; i < (int)(seconds * 4); i++) {
        *hal = BOXH(find_device)();
        if (*hal != kAudioObjectUnknown && BOXH(version)(*hal, maj, min)) return true;
        usleep(250000);
    }
    return false;
}

/* len bytes of the EEPROM from address 0, a block at a time. */
static bool read_eeprom(AudioObjectID hal, uint8_t *buf, uint32_t len, const char *what) {
    printf("%s", what); fflush(stdout);
    for (uint32_t a = 0; a < len; a += EEPROM_BLOCK) {
        if (!BOXH(eeprom_read)(hal, (uint16_t)a, buf + a)) { printf("\nEEPROM read failed at 0x%04x\n", a); return false; }
        if ((a & DOT_MASK) == 0) { printf("."); fflush(stdout); }
    }
    printf(" done\n");
    return true;
}

/* The whole EEPROM, before anything is written, into BACKUP_NAME here. It holds Rane's firmware: keep it out of any
   repository. */
static bool save_backup(const uint8_t *eeprom) {
    char name[64];
    time_t t = time(NULL);
    strftime(name, sizeof name, BACKUP_NAME, localtime(&t));
    /* Write it; fwrite may leave the last of it in stdio's buffer: write that out, have the system put
       the file on the disk, and close it, each checked, before the backup counts as saved. */
    int err = 0;
    FILE *f = fopen(name, "wb");
    if (!f) err = errno;
    else {
        if (fwrite(eeprom, 1, EEPROM_SIZE, f) != EEPROM_SIZE || fflush(f) != 0 || fsync(fileno(f)) != 0)
            err = errno ? errno : EIO;
        if (fclose(f) != 0 && !err) err = errno ? errno : EIO;
    }
    /* A failed backup is removed, so a short file is never taken for one. */
    if (err) {
        if (f) unlink(name);
        printf("cannot write the EEPROM backup %s (%s); nothing written to the box\n", name, strerror(err));
        return false;
    }
    printf("saved the EEPROM as it was to %s\n", name);
    return true;
}

/* 0x17, then every block of the image written and checked against the box's own read-back, then the image range
   read again and compared with the image. Leaves byte 0 at 0xC0 (not bootable). */
static bool program(AudioObjectID hal, const uint8_t *pay) {
    uint8_t req[REPORT_LEN] = { OP_BEGIN }, reply[REPORT_LEN];
    if (!BOXH(command)(hal, req, reply)) { printf("begin (0x17) was not acknowledged; nothing written\n"); return false; }
    printf(TXT_WRITING);
    fflush(stdout);
    for (uint32_t a = 0; a < IMAGE_LEN; a += EEPROM_BLOCK) {
        uint8_t rb[EEPROM_BLOCK];
        if (!BOXH(eeprom_write)(hal, (uint16_t)a, pay + a, rb)) { printf("\nwrite failed at 0x%04x\n", a); return false; }
        if (memcmp(rb, pay + a, EEPROM_BLOCK) != 0) { printf("\nwrite at 0x%04x read back different bytes\n", a); return false; }
        if ((a & DOT_MASK) == 0) { printf("."); fflush(stdout); }
    }
    printf(" done\n");

    uint8_t *buf = malloc(IMAGE_LEN);
    bool ok = read_eeprom(hal, buf, IMAGE_LEN, TXT_REREAD);
    if (ok) {
        for (uint32_t i = 0; i < IMAGE_LEN; i++) {
            if (buf[i] != pay[i]) {
                printf("verify failed at 0x%04x: image %02x, EEPROM %02x\n", i, pay[i], buf[i]);
                ok = false;
                break;
            }
        }
    }
    free(buf);
    if (ok) printf("EEPROM matches the image\n");
    return ok;
}

/* 0x16, then wait for the box to drop off the bus and come back running the firmware. Prints the verdict. */
static bool finalize(AudioObjectID hal, const uint8_t *final_hdr) {
    box_t b[4];
    int n = find_boxes(b, 4);
    uint64_t old_id = n ? b[0].id : 0;
    release_boxes(b, n);

    uint8_t req[REPORT_LEN] = { OP_FINALIZE }, reply[REPORT_LEN];
    if (BOXH(command)(hal, req, reply)) printf("EEPROM marked bootable (0x16); the box is restarting\n");
    else printf("0x16 was not acknowledged; waiting to see whether the box restarts anyway\n");

    /* The box disconnects, waits 1 s, resets, starts its firmware (loading its FPGA or DSP), then enumerates again.
       A device that is neither running firmware nor without it (FW_UNKNOWN) is waited past. */
    bool back = false;
    for (int i = 0; i < 300 && !back; i++) {
        usleep(100000);
        n = find_boxes(b, 4);
        for (int k = 0; k < n; k++) {
            if (b[k].id == old_id) continue;
            if (b[k].state == FW_RUNNING) back = true;
            else if (b[k].state == FW_LOADER) { printf(TXT_RESTARTED_NO_FW "\n"); release_boxes(b, n); return false; }
        }
        release_boxes(b, n);
    }
    if (!back) { printf("the box did not come back within 30 s\n"); return false; }

    uint8_t maj, min;
    if (!wait_for_answer(&hal, 15, &maj, &min)) { printf("the box is back but does not answer through the driver\n"); return false; }
    if (maj != final_hdr[0x27] || min != final_hdr[0x28]) {
        printf("the box is running firmware %u.%02u, not the image's %u.%02u\n", maj, min, final_hdr[0x27], final_hdr[0x28]);
        return false;
    }
    printf("done: the box is running firmware %u.%02u\n", maj, min);
    return true;
}

/* Ask before changing the box: a typed "yes", or --yes; never without a terminal to ask on. */
static bool confirm(bool yes) {
    if (yes) return true;
    if (!isatty(STDIN_FILENO)) { printf("not asking without a terminal: run again with --yes to go ahead\n"); return false; }
    printf("type yes to go ahead: ");
    fflush(stdout);
    char line[16] = {0};
    if (!fgets(line, sizeof line, stdin)) return false;
    return strncmp(line, "yes", 3) == 0;
}

/* ---- main ---- */

/* The usage: the three actions first, since one must be named. */
static void usage_to(FILE *out, const char *argv0) {
    fprintf(out,
        "usage: %s --update | --check | --backup-only [options]\n"
        "       %s --help | --version\n"
        "actions (exactly one; with none, nothing is done):\n"
        "  --update        write Rane's firmware into the " BOX_NAME "'s EEPROM, if it doesn't already hold it\n"
        "                  (saves the EEPROM first, and asks before writing)\n"
        "  --check         check the images and the box, and say what --update would do; changes nothing\n"
        "                  (--dry-run is the same)\n"
        "  --backup-only   save the EEPROM to " BACKUP_PREFIX "-<date>.bin; never writes the EEPROM. A running\n"
        "                  box is only read; a box " TXT_NO_FW " first has Rane's bootstrap loaded into\n"
        "                  its RAM to read it (asks first)\n"
        "options, with any action: --firmware DIR, --wait SECONDS, --blank-fx2\n"
        "options with --update or --backup-only (the actions that can change the box's state): --force, --yes\n", argv0, argv0);
}
/* A usage error: why, then the usage, on stderr; exit status 2. */
static int usage(const char *argv0, const char *why) {
    fprintf(stderr, "%s: %s\n\n", argv0, why);
    usage_to(stderr, argv0);
    return 2;
}
/* --help: what it does, the usage, each option, and the exit statuses, on stdout. */
static void help(const char *argv0) {
    printf(FLASHER ": write the Rane " BOX_NAME "'s firmware into its boot EEPROM over USB, through the driver.\n"
           "\n"
           HELP_SAFETY
           "\n");
    usage_to(stdout, argv0);
    printf("\n"
           "  (no action)     nothing: " FLASHER " changes the box only when told to by name\n"
           "  --firmware DIR  the directory holding the firmware images (*.bin, recognised by content); the default\n"
           "                  is %s\n"
           "  --wait SECONDS  wait up to this long for a box to be connected\n"
           "  --blank-fx2     also take a Cypress FX2 with a blank EEPROM (04b4:8613) as the " BOX_NAME "\n"
           "  --force         rewrite the EEPROM even if it already holds the image or newer firmware, write an image\n"
           "                  older than Rane's last, and take one that isn't one of Rane's known builds (it must\n"
           "                  pass every other check)\n"
           "  --yes           don't ask before changing the box\n"
           "  --help          this\n"
           "  --version       the version of the driver " FLASHER " came with\n"
           "\n"
           "Images come from your own copy of Rane's driver: tools/firmware/" EXTRACTOR ". Exit status:\n"
           "0 done, or nothing to do; 1 failed; 2 bad arguments (no action included); 3 (--check) the box needs\n"
           "writing. See tools/firmware/README.md.\n", kDefaultDir);
}

int main(int argc, char **argv) {
  @autoreleasepool {
    /* The arguments: exactly one action, and the options that go with it. Nothing below runs until
       they are valid, so a mistyped or missing action never reaches the box. */
    const char *dir = kDefaultDir;
    bool check = false, force = false, yes = false, blank_ok = false, backup_only = false;
    int actions = 0, waitsecs = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h")) { help(argv[0]); return 0; }
        else if (!strcmp(argv[i], "--version")) { printf(FLASHER " %s\n", FLASHER_VERSION); return 0; }
        else if (!strcmp(argv[i], "--update")) actions++;   /* the one action that is neither --check nor --backup-only */
        else if (!strcmp(argv[i], "--check") || !strcmp(argv[i], "--dry-run")) { check = true; actions++; }
        else if (!strcmp(argv[i], "--backup-only")) { backup_only = true; actions++; }
        else if (!strcmp(argv[i], "--force")) force = true;
        else if (!strcmp(argv[i], "--yes")) yes = true;
        else if (!strcmp(argv[i], "--firmware") && i + 1 < argc) dir = argv[++i];
        else if (!strcmp(argv[i], "--wait") && i + 1 < argc) waitsecs = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--blank-fx2")) blank_ok = true;
        else return usage(argv[0], "unknown argument");
    }
    if (actions == 0) return usage(argv[0], "no action given: name one (" FLASHER " never writes the box unless asked to)");
    if (actions > 1) return usage(argv[0], "more than one action given: name exactly one");
    /* --force and --yes change how the box is changed, so they go only with an action that can change
       it: --update, or --backup-only (which loads the bootstrap into a box with no firmware running). */
    if ((force || yes) && check) return usage(argv[0], "--force and --yes go with --update or --backup-only, not --check");
#ifdef FLASHER_ARGS_ONLY
    /* The argument test's build (tools/firmware/test-<flasher>-args.sh): report what was parsed and stop,
       before any image is read or any device is looked for. */
    printf("action %s; force %d; yes %d; firmware %s; wait %d; blank-fx2 %d\n",
           check ? "check" : backup_only ? "backup-only" : "update", force, yes, dir, waitsecs, blank_ok);
    return 0;
#endif

    /* Find the box: a running box answers 0x01 through the driver (its firmware, or the bootstrap if an earlier run
       loaded it); a box with no firmware running is loaded over EP0, but only once the driver is there to talk to the
       bootstrap afterwards. The driver lists its device only while a box is attached (one with no firmware running
       included; a blank FX2 not), so it is looked up each time. */
    AudioObjectID hal = kAudioObjectUnknown;
    box_t b[4];
    int n = 0;
    uint8_t maj = 0, min = 0;
    bool running = false, asked = false;
    for (int i = 0; ; i++) {
        n = find_boxes(b, 4);
        if (n > 1) { printf("%d " BOX_NAME "s (or blank FX2s) are connected; connect only the one to flash\n", n); release_boxes(b, n); return 1; }
        if (n == 1 && b[0].vid == FX2_DEFAULT_VID && !blank_ok) {
            printf("a Cypress FX2 with a blank EEPROM (04b4:8613) is connected. It may be an " BOX_NAME "\n"
                   "whose EEPROM is blank, or any other device built on an FX2.\n");
            printf("not touching it: if you are sure it is the " BOX_NAME ", run again with --blank-fx2\n");
            release_boxes(b, n);
            return 1;
        }
        hal = BOXH(find_device)();
        if (n == 1 && b[0].state == FW_LOADER && (b[0].vid != BOX_VID || hal != kAudioObjectUnknown)) break;
        if (n == 1 && b[0].state == FW_RUNNING && hal != kAudioObjectUnknown && BOXH(version)(hal, &maj, &min)) { running = true; break; }
        box_t seen_box = n ? b[0] : (box_t){0};
        int seen = n;
        release_boxes(b, n);
        /* Out of time: say which of no box, no driver, neither firmware nor none, or no answer it was. */
        if (i >= waitsecs * 4) {
            if (seen == 0) printf("no " BOX_NAME " found\n");
            else if (seen_box.state == FW_LOADER) printf("an " BOX_NAME " " TXT_NO_FW " is connected, but the " BOX_NAME " audio driver has no device for it (is it installed?): nothing loaded into the box\n");
#if HAS_UNKNOWN_STATE
            else if (seen_box.state == FW_UNKNOWN) say_unknown_box(&seen_box);
#endif
            else if (hal == kAudioObjectUnknown) printf("the " BOX_NAME " is connected, but the " BOX_NAME " audio driver has no device for it (is it installed?)\n");
            else printf("the " BOX_NAME " doesn't answer through the driver (if it was just connected, it may still be starting: run again with --wait 10)\n");
            return 1;
        }
        if (i == 0) printf("waiting up to %d s for an " BOX_NAME "...\n", waitsecs);
        usleep(250000);
    }

    /* The images, once there is a box to check them against, and before anything that can change it (a
       backup needs none, unless the bootstrap has to be loaded to read the EEPROM). */
    image_t final = {0}, boot = {0};
    if (!load_images(dir, &final, &boot) && !backup_only) { release_boxes(b, n); return 1; }
    const uint8_t *hdr = final.data.bytes, *pay = hdr + RANE_HDR;
    /* Only the newest of Rane's builds is written without --force: an older one would leave the box short of the
       firmware it should run, and an update is where it should go (AGENTS.md, "Work toward the best available
       firmware"). Before anything is loaded into the box. */
    uint16_t best = best_final();
    if (final.data && !force && !backup_only && (hdr[0x27] << 8 | hdr[0x28]) < best) {
        printf("%s firmware %u.%02u without --force: Rane's last for the " BOX_NAME " is %u.%02u\n",
               check ? "check: --update would not write" : "not writing", hdr[0x27], hdr[0x28], best >> 8, best & 0xFF);
        release_boxes(b, n);
        return 1;
    }
    if (final.data && !final.known && !force && !check && !backup_only) {
        printf("not writing a final image that isn't one of Rane's known builds without --force\n");
        release_boxes(b, n);
        return 1;
    }

    if (running) {
        release_boxes(b, n);
        printf(BOX_NAME " running %s %u.%02u\n", BOX_IS_BOOTSTRAP(maj, min) ? "Rane's firmware loader (the bootstrap)" : "firmware", maj, min);
    } else {
        say_no_fw_box(&b[0]);
        if (!boot.data) { printf("no bootstrap image in %s; it is needed for a box in this " TXT_NO_FW_STATE "\n", dir); release_boxes(b, n); return 1; }
        if (check) { printf("check: would load the bootstrap, then program the EEPROM\n"); release_boxes(b, n); return EXIT_WOULD_WRITE; }
        if (!boot.known && !force) { printf("not loading a bootstrap that isn't Rane's known build without --force\n"); release_boxes(b, n); return 1; }
        /* Ask once, before the bootstrap goes into RAM; the answer covers the rest of the job. */
        if (backup_only) printf(FLASHER " will load Rane's bootstrap into the box's RAM to read the EEPROM;\n"
                                "the box runs it until it is power-cycled, and its EEPROM is not changed\n");
        else printf(FLASHER " will load Rane's bootstrap into the box's RAM, save the EEPROM to a\n"
                    "backup file here, and write firmware %u.%02u to it\n", hdr[0x27], hdr[0x28]);
        if (!confirm(yes)) { printf("nothing changed\n"); release_boxes(b, n); return 1; }
        asked = true;
        bool ok = stage1(b[0].svc, boot.data);
        release_boxes(b, n);
        if (!ok) return 1;
        if (!wait_for_answer(&hal, 20, &maj, &min)) { printf("the bootstrap did not answer through the driver within 20 s (is the " BOX_NAME " driver installed?)\n"); return 1; }
        printf("bootstrap running (reports %u.%02u)\n", maj, min);
    }
    /* From here the box runs its firmware or the bootstrap (just loaded, or left running earlier). */
    bool bootstrap = BOX_IS_BOOTSTRAP(maj, min);
    if (BOXH(is_streaming)(hal)) { printf("the " BOX_NAME " is in use for audio; stop playback (or quit the app using it) and try again\n"); return 1; }

    /* Read the whole EEPROM: its image range decides what to do, and all of it is the backup. */
    uint8_t *cur = malloc(EEPROM_SIZE);
    if (!read_eeprom(hal, cur, EEPROM_SIZE, "reading the EEPROM")) { free(cur); return 1; }
    if (backup_only) {
        if (bootstrap) printf("the box runs the bootstrap until it is power-cycled; its EEPROM is unchanged\n");
        bool saved = save_backup(cur);
        free(cur);
        return saved ? 0 : 1;
    }
    bool same = memcmp(cur + 1, pay + 1, IMAGE_LEN - 1) == 0;
    uint8_t boot_hdr = cur[0];
    printf("EEPROM %s the image; " TXT_BOOT_BYTE " 0x%02x (%s)\n", same ? "matches" : "differs from", boot_hdr,
           boot_hdr == HDR_BOOT ? "bootable" : boot_hdr == HDR_NOBOOT ? "not bootable" : "invalid");

    /* Not over newer firmware: the box's version is that of the firmware it runs or, for a box on the
       bootstrap (which reports its own version), that of the known build in its EEPROM. If it is
       later than the image's, the EEPROM is left alone. */
    uint8_t have_maj = maj, have_min = min;
    bool have = running && !bootstrap;
    if (!have) have = eeprom_version(cur, &have_maj, &have_min);
    if (have && !same && !force && (hdr[0x27] << 8 | hdr[0x28]) < (have_maj << 8 | have_min)) {
        if (!bootstrap) {
            printf("the box runs firmware %u.%02u, newer than the image's %u.%02u: not writing it (--force writes it anyway)\n",
                   have_maj, have_min, hdr[0x27], hdr[0x28]);
            free(cur);
            return 0;
        }
        printf("The box runs the bootstrap until it is power-cycled, then " TXT_COMES_UP_NO_FW "; " FLASHER " with the\n"
               "%u.%02u images marks the EEPROM bootable again.\n", have_maj, have_min);
        printf("the EEPROM holds Rane's firmware %u.%02u, newer than the image's %u.%02u: not writing it (--force writes it anyway)\n",
               have_maj, have_min, hdr[0x27], hdr[0x28]);
        free(cur);
        return 1;
    }

    /* Decide: nothing to do, a check's answer, or save the backup and write. A box running the
       bootstrap is never "nothing to do": it stays on the bootstrap until 0x16 restarts it. */
    if (same && !force && running && boot_hdr == HDR_BOOT && !bootstrap) {
        printf("nothing to do (--force rewrites it anyway)\n");
        free(cur);
        return 0;
    }
    if (check) {
        printf("check: would %s\n", same && !force ? "mark the EEPROM bootable" : "program the EEPROM");
        free(cur);
        return EXIT_WOULD_WRITE;
    }
    /* Ask before the backup and the write, unless that was asked before the bootstrap went in. */
    if (!asked) {
        if (same && !force) printf(FLASHER " will save the EEPROM to a backup file here, then mark it bootable (0x16);\n"
                                  "the box restarts\n");
        else printf(FLASHER " will save the EEPROM to a backup file here, then write firmware %u.%02u\n"
                    "to it. From the first write until the end, the box " TXT_COMES_UP_NO_FW "\n"
                    "if it is power-cycled; if anything fails, run " FLASHER " --update again\n", hdr[0x27], hdr[0x28]);
        if (!confirm(yes)) { printf("nothing changed\n"); free(cur); return 1; }
    }
    bool saved = save_backup(cur);
    free(cur);
    if (!saved) return 1;
    if (same && !force) printf("the EEPROM already holds the image; only marking it bootable\n");
    else if (!program(hal, pay)) {
        printf("FAILED before the EEPROM was marked bootable. The box %s; run " FLASHER " --update again.\n",
               bootstrap ? "runs the bootstrap until it is power-cycled, then " TXT_STARTS_NO_FW
                         : "keeps running until it is power-cycled, then " TXT_STARTS_NO_FW);
        return 1;
    }
    return finalize(hal, hdr) ? 0 : 1;
  }
}
