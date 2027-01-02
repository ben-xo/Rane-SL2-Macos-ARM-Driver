// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * Stand-ins for what sl2flash reads the box through, for tools/firmware/test-sl2flash-standin.sh: the USB registry
 * (the calls sl2flash.m makes are renamed to fake_* when it is built for the test) and the driver's passthrough
 * (tools/SL2Passthrough.h, in place of SL2Passthrough.m), and, for a box in its bootloader, the device the flasher opens
 * (test-fx2flash-standin.inc.m). Nothing here opens a device, so the test can't reach one.
 * The box is what the environment says:
 *   BOX        none, running, loader, blank, odd (an unknown bcdDevice) or two
 *   DRIVER     no: the driver has no device for the box
 *   VERSION    the firmware version the box gives, "2.00"; 1.02 is the bootstrap's; "": it doesn't answer
 *   EEPROM     a 64 KiB file, the box's EEPROM; AFTER, the version it gives once 0x16 has restarted it
 *   STREAMING  yes: an app is using the box
 *   FAIL       read, write, verify or restart: what goes wrong; or, as the bootstrap is loaded, one of
 *              test-fx2flash-standin.inc.m's
 * Each command that changes the box is logged to the file WROTE, so a test can tell that none was sent.
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#import "SL2Passthrough.h"

static const char *env(const char *k) { const char *v = getenv(k); return v ? v : ""; }
static bool is(const char *k, const char *v) { return strcmp(env(k), v) == 0; }
static bool g_restarted;
static uint8_t g_eeprom[SL2_EEPROM_SIZE];
static void wrote(const char *what) { FILE *f = fopen(env("WROTE"), "a"); if (f) { fprintf(f, "%s\n", what); fclose(f); } }
#include "test-fx2flash-standin.inc.m"
int fake_usleep(useconds_t us) { return 0; }
static void load_eeprom(void) {
    static bool loaded;
    if (loaded) return;
    loaded = true;
    FILE *f = fopen(env("EEPROM"), "rb");
    if (!f || fread(g_eeprom, 1, sizeof g_eeprom, f) != sizeof g_eeprom) { printf("stand-in: no EEPROM file\n"); exit(99); }
    fclose(f);
}

/* ---- the USB registry: iterator 1 gives the boxes, services 11 and 12; find_vid_pid asks for one ID at a time ---- */
static int g_left;
kern_return_t fake_match(mach_port_t port, CFDictionaryRef m, io_iterator_t *it) {
    int vid = [((__bridge NSDictionary *)m)[@"idVendor"] intValue];
    CFRelease(m);
    bool blank = is("BOX", "blank");
    g_left = is("BOX", "none") || (vid == 0x04b4) != blank ? 0 : is("BOX", "two") ? 2 : 1;
    if (g_gone || (g_restarted && is("FAIL", "restart"))) g_left = 0;
    *it = 1;
    return KERN_SUCCESS;
}
io_object_t fake_next(io_iterator_t it) { return g_left ? (io_object_t)(10 + g_left--) : IO_OBJECT_NULL; }
kern_return_t fake_release(io_object_t o) { return KERN_SUCCESS; }
kern_return_t fake_id(io_registry_entry_t e, uint64_t *id) { *id = e + (g_restarted ? 100 : 0); return KERN_SUCCESS; }
CFTypeRef fake_prop(io_registry_entry_t e, CFStringRef key, CFAllocatorRef a, IOOptionBits o) {
    int bcd = is("BOX", "loader") && !g_loaded ? 0 : is("BOX", "odd") ? 0x0200 : 0x0100;
    return CFNumberCreate(NULL, kCFNumberIntType, &bcd);
}

/* ---- the driver's passthrough ---- */
AudioObjectID sl2h_find_device(void) { return is("DRIVER", "no") ? kAudioObjectUnknown : 42; }
bool sl2h_version(AudioObjectID dev, uint8_t *maj, uint8_t *min) {
    unsigned a, b;
    if (g_gone) return false;
    if (sscanf(env(g_restarted ? "AFTER" : "VERSION"), "%u.%u", &a, &b) != 2) return false;
    *maj = (uint8_t)a; *min = (uint8_t)b;
    return true;
}
bool sl2h_is_streaming(AudioObjectID dev) { return is("STREAMING", "yes"); }
bool sl2h_command(AudioObjectID dev, uint8_t req[SL2_REPORT], uint8_t reply[SL2_REPORT]) {
    char s[16];
    snprintf(s, sizeof s, "0x%02x", req[0]);
    wrote(s);
    if (req[0] == 0x16) g_restarted = true;
    return true;
}
bool sl2h_eeprom_read(AudioObjectID dev, uint16_t addr, uint8_t out[SL2_EEPROM_BLOCK]) {
    load_eeprom();
    memcpy(out, g_eeprom + addr, SL2_EEPROM_BLOCK);
    return !(is("FAIL", "read") && addr == 0x2000);
}
bool sl2h_eeprom_write(AudioObjectID dev, uint16_t addr, const uint8_t data[SL2_EEPROM_BLOCK], uint8_t readback[SL2_EEPROM_BLOCK]) {
    load_eeprom();
    if (addr == 0) wrote("0x02");
    if (is("FAIL", "write") && addr == 0x2000) return false;
    memcpy(g_eeprom + addr, data, SL2_EEPROM_BLOCK);
    memcpy(readback, data, SL2_EEPROM_BLOCK);
    if (is("FAIL", "verify") && addr == 0x2000) g_eeprom[addr] ^= 1;
    return true;
}
