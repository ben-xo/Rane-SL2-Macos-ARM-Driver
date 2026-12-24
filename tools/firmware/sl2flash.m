// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sl2flash — write the Rane SL 2's firmware into its boot EEPROM over USB.
 *
 *   sl2flash --update | --check | --backup-only [--firmware DIR] [--force] [--yes] [--wait SECONDS] [--blank-fx2]
 *
 *   Exactly one action. With none, sl2flash prints its usage and does nothing: it never writes the box
 *   unless asked to by name. --help (or -h) and --version print and exit at once, whatever else is given.
 *     --update        write the firmware into the box's EEPROM if it doesn't already hold it
 *     --check         check the images and the box (and compare a running box's EEPROM with
 *                     the image) and say what --update would do, without changing anything;
 *                     --dry-run is the same
 *     --backup-only   save the EEPROM to sl2-eeprom-backup-<date>.bin. It never writes the EEPROM. A
 *                     running box is only read; a box in its bootloader first has Rane's bootstrap
 *                     loaded into its RAM, after a typed "yes", to read the EEPROM, and runs it until
 *                     it is power-cycled. Needs no final image
 *   Options, with any action:
 *     --firmware DIR  directory holding the firmware images (*.bin, recognised by content);
 *                     default: /Library/Audio/Plug-Ins/HAL/SL2Device.firmware
 *     --wait SECONDS  wait up to this long for a box to be connected
 *     --blank-fx2     also take a Cypress FX2 with a blank EEPROM (04b4:8613) as the SL 2: any
 *                     other device built on a blank FX2 (a logic analyser, say) shows up the same
 *   Options for the actions that can change the box's state: --update, and --backup-only, which loads
 *   the bootstrap into the RAM of a box in its bootloader (and writes nothing to its EEPROM):
 *     --force         rewrite the EEPROM even if it already holds the image, or holds newer
 *                     firmware than the image; write a final image older than Rane's last (2.00); and
 *                     write a final image, or load a bootstrap, that is not one of Rane's known builds
 *                     (it must still pass every other check)
 *     --yes           don't ask before changing the box (without it, sl2flash asks for a typed "yes",
 *                     and changes nothing when there is no terminal to ask on)
 *
 *   The last line printed is the verdict, whole: what was done, what --update would do, or why it stopped.
 *   Exit status: 0 done, or nothing to do; 1 failed; 2 bad arguments (no action included); 3
 *   (--check only) the box needs writing.
 *
 * The SL 2 is a Cypress EZ-USB FX2 (8051) whose firmware lives in a 64 KiB I2C EEPROM. Byte 0
 * of the EEPROM is the FX2 boot header: 0xC2 boots the firmware (the box enumerates as
 * "Rane SL 2", bcdDevice 0x0100); 0xC0 gives the FX2 only the USB identity, so the box waits
 * in its bootloader ("Unnamed Device", bcdDevice 0x0000). An FX2 with a blank EEPROM
 * enumerates as the Cypress default device, 04b4:8613.
 *
 * Programming takes four commands on the box's EP1 command interface (docs/SL2-COMMANDS.md,
 * tools/firmware/UPLOAD-PROTOCOL.md): 0x17 marks the EEPROM non-bootable, 0x02 writes 32-byte
 * blocks, 0x03 reads blocks back, 0x16 marks the EEPROM bootable and restarts the box. The
 * running firmware implements them, and so does Rane's bootstrap, a small EEPROM programmer:
 *
 *   - a running box is programmed directly;
 *   - a box in its bootloader first has the bootstrap loaded into its RAM over EP0 with the
 *     EZ-USB 0xA0 vendor request ("stage 1"). The bootstrap then enumerates exactly like a
 *     running box (same descriptors, bcdDevice 0x0100) and is programmed the same way.
 *
 * The commands go through the HAL driver's 'sl2h' passthrough (tools/SL2Passthrough.h): the
 * driver holds the EP1 interface of a running box, and of the bootstrap, which looks the same
 * to it. So the driver must be installed, and no other 'sl2h' client (sl2panel, Serato) may run
 * during a flash. Stage 1 opens the bootloader directly (no root needed); the driver never
 * opens a box in that mode.
 *
 * The box is looked for first, then the images are checked, before anything that can change the box.
 * The EEPROM is read before anything is written to it. If it already holds the image, a running box
 * is left alone and a box running the bootstrap is only marked bootable again (0x16), unless --force
 * is given. A box running newer firmware than the image, or running the bootstrap with a newer one of
 * Rane's builds in its EEPROM, is left alone too, unless --force is given. Before it
 * loads the bootstrap or changes the EEPROM, sl2flash says what it will do and asks for a typed
 * "yes" (--yes skips the question; --backup-only on a running box doesn't ask). Before
 * anything is written, the whole EEPROM (64 KiB) is saved to sl2-eeprom-backup-<date>.bin in the
 * current directory; sl2flash stops if it can't save it.
 * Otherwise every block is written and read back, and then the whole EEPROM is read again and
 * compared with the image before 0x16 makes it bootable. If anything fails before 0x16, byte 0
 * stays 0xC0: a running box keeps working until it is power-cycled, then comes up in its
 * bootloader, and running sl2flash --update again finishes the job.
 *
 * The images come from the user's own copy of the official Rane / Serato driver
 * (tools/firmware/extract-sl2-firmware.py); they are not distributed with this project.
 * Build: make flash
 */
#import <Foundation/Foundation.h>
#import "SL2Passthrough.h"
#include "../../plugin/SL2Models.h"   /* the box's IDs */

/* ---- the SL 2: everything particular to the box. The flow is tools/firmware/fx2flash.inc.m, the same in every
   FX2-based Rane box; it lists what this table defines. ---- */

#define BOX_NAME        "SL 2"
#define FLASHER         "sl2flash"
#define FLASHER_VERSION SL2_VERSION
#ifdef SL2FLASH_ARGS_ONLY
#define FLASHER_ARGS_ONLY
#endif
#define EXTRACTOR       "extract-sl2-firmware.py"
#define DEFAULT_DIR     "/Library/Audio/Plug-Ins/HAL/SL2Device.firmware"
#define BACKUP_PREFIX   "sl2-eeprom-backup"

#define BOX_VID          SL2_VID
#define BOX_PID          SL2_PID
#define BCD_LOADER       0x0000   /* bootloader mode */
#define BCD_RUNNING      0x0100   /* running firmware, or the bootstrap */

/* The passthrough's calls and sizes (tools/SL2Passthrough.h). */
#define BOXH(fn)         sl2h_##fn
#define BOX_IS_BOOTSTRAP sl2_is_bootstrap
#define EEPROM_SIZE      SL2_EEPROM_SIZE
#define EEPROM_BLOCK     SL2_EEPROM_BLOCK
#define REPORT_LEN       SL2_REPORT
/* The final image holds the whole 64 KiB EEPROM. */
#define IMAGE_LEN        SL2_EEPROM_SIZE
#define DOT_MASK         0x3FFF

/* The SL 2's IDs in a final image: the Rane header's bytes 0x20-0x25 (01, the VID and the PID, both big-endian,
   then 01), and the EEPROM's identity header after its boot byte (0xC0), which the box forces into bytes 0..4
   whenever block 0 is written. */
#define HEADER_IDS       0x01, 0x1C, 0xC5, 0x00, 0x13, 0x01
#define EEPROM_IDENT     0xC5, 0x1C, 0x13, 0x00

/* Rane's known SL 2 builds, by the SHA-256 of the image file as tools/firmware/extract-sl2-firmware.py writes it
   (the extractor checks the same hashes): the final images of firmware 1.10 and 2.00, and the bootstrap, which is
   the same in every build. Anything else is written (or run) only with --force. The second hash of each final is
   that of the image's EEPROM contents (the file after its 0x40-byte header, boot header 0xC0), which tells the
   firmware a box on the bootstrap has in its EEPROM. */
#define KNOWN_FINALS \
    { "48edbaafd2ff5166732ccf61c25d6208724077882602a506851dca2dcc9075e0", \
      "a7921d564cc1fbc4ebfc87032dfb11e50bcc5316701c525cd8da4ca3e497969c", 1, 10 }, \
    { "c6d92094af190e26480f901633102221714347f1fccf12a8783dc406c5be26ea", \
      "86d0ac590ec682bc14103d8f77976baa30733ba6abd74582851c4e574a1d4225", 2, 0 },
#define KNOWN_BOOTSTRAP_SHA256 "2539364a5714a50a6e91389219199d2908c8977122d7d7139b343a54a8f1aaac"

/* The wording. The SL 2 with no firmware running is in its bootloader (bcdDevice 0x0000). */
#define TXT_NO_FW            "in its bootloader"
#define TXT_COMES_UP_NO_FW   "starts in its bootloader"
#define TXT_STARTS_NO_FW     "starts in its bootloader"
#define TXT_RESTARTED_NO_FW  "the box restarted in its bootloader, not the firmware"
#define TXT_NO_FW_STATE      "mode"
#define TXT_OPEN_NO_FW       "the bootloader"
#define TXT_IMAGE_SIZE       "the 64 KiB EEPROM contents"
#define TXT_WRITING          "EEPROM marked non-bootable (0x17); writing 64 KiB"
#define TXT_REREAD           "re-reading the whole EEPROM"
#define TXT_BOOT_BYTE        "boot header"
#define HELP_SAFETY \
    "It saves the EEPROM before writing, checks every image before it is sent, and verifies the whole EEPROM\n" \
    "before it marks the firmware bootable. A box left in its bootloader can be written again; a box that no\n" \
    "longer enumerates needs the EEPROM written directly (tools/firmware/RECOVERY.md).\n"
#define HAS_UNKNOWN_STATE    1

#include "fx2flash.inc.m"

/* ---- the SL 2's device hooks ---- */

static int svc_int(io_service_t s, CFStringRef key) {
    CFNumberRef n = IORegistryEntryCreateCFProperty(s, key, kCFAllocatorDefault, 0);
    if (!n) return -1;
    int v = -1;
    CFNumberGetValue(n, kCFNumberIntType, &v);
    CFRelease(n);
    return v;
}

/* By bcdDevice: 0x0100 runs firmware (its own or the bootstrap), 0x0000 is the bootloader, as is a blank FX2 by its
   VID; any other is neither. */
static fw_state box_state(io_service_t s, int vid, int *bcd) {
    *bcd = svc_int(s, CFSTR("bcdDevice"));
    if (vid == FX2_DEFAULT_VID || *bcd == BCD_LOADER) return FW_LOADER;
    return *bcd == BCD_RUNNING ? FW_RUNNING : FW_UNKNOWN;
}

static void say_no_fw_box(const box_t *b) {
    printf("SL 2 in its bootloader (%04x:%04x, bcdDevice 0x%04x)\n", b->vid, b->vid == BOX_VID ? BOX_PID : FX2_DEFAULT_PID, b->bcd);
}

static void say_unknown_box(const box_t *b) {
    printf("the SL 2 reports bcdDevice 0x%04x, neither running firmware (0x0100) nor its bootloader (0x0000): not touching it\n", b->bcd);
}
