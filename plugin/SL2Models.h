/*
 * SL2Models.h — the Rane SL 2: each fact that tells it from another Rane box, given once (plugin/RaneModel.h says how
 * the drivers' model tables work). The driver reads the macros; the tools and the Control Panel read the row,
 * kRaneModels[], which is built from them. Each value is [read] from the box's firmware and Rane's SL2Api and driver
 * (docs/SL2-COMMANDS.md), unless marked otherwise.
 */
#ifndef SL2_MODELS_H
#define SL2_MODELS_H
#include "RaneModel.h"

/* The driver: its log subsystem and the stem of its UIDs; its custom properties. */
#define SL2_DRIVER_ID        "com.rane.sl2"
#define SL2_DEVICE_UID       SL2_DRIVER_ID ".hal.device"   /* rane_device_uid's, for the SL 2's one model (no uid) */
#define SL2_MODEL_UID        SL2_DRIVER_ID ".hal.model"
#define kSL2PropHIDCommand   'sl2h'   /* CFDataRef (64B cmd in -> 64B reply out) */
#define kSL2PropStatus       'sl2s'   /* CFDataRef (RaneStatusPacket out) */
#define kSL2PropUnsolQueue   'sl2q'   /* CFDataRef (this client's queued 64B reports, oldest first) */
#define kSL2PropMeters       'sl2m'   /* CFDataRef (8 Float32: peak level of inputs 1-4, then outputs 1-4) */
#define kSL2PropAppDecks     'sl2d'   /* CFNumberRef: set by SL2Api inside Serato, which expects its decks back (app_decks); reads 1 from then until they go on thru */
#define kSL2PropInSafety     'sl2i'   /* CFNumberRef (int): the input safety offset setting in us; set with nothing streaming */
#define kSL2PropThru         'sl2t'   /* CFDataRef: read, each deck's thru (1 = analogue thru, 0 = USB audio), as the status has it;
                                         written, [deck, 1 or 0]: that deck set by hand. Announced when a deck changes */

/* Its USB identity: one product ID, running its firmware and in its bootloader alike; 0x0014 after HID 0x1A
   (docs/SL2-COMMANDS.md). */
#define SL2_VID              0x1cc5
#define SL2_PID              0x0013
#define SL2_ALT_PID          0x0014
#define SL2_NAME             "SL 2"        /* the audio device's name */
#define SL2_PRODUCT          "Rane SL 2"   /* the USB product string and model name */

/* Its audio: four channels each way, 24-bit samples left-justified in 32-bit words, 7 frames a microframe. */
#define SL2_NCH              4
#define SL2_FRAME_BYTES      16
#define SL2_PKT_MAX          112   /* wMaxPacketSize of EP 0x06 and EP 0x82 */
#define SL2_IN_NAMES(X)      X("Left Deck In L") X("Left Deck In R") X("Right Deck In L") X("Right Deck In R")
#define SL2_OUT_NAMES(X)     X("Left Deck Out L") X("Left Deck Out R") X("Right Deck Out L") X("Right Deck Out R")

/* Its rates: 44.1 kHz, which it powers up at, and 48 kHz, set by the computer (0x31). */
#define SL2_RATE_1           44100
#define SL2_RATE_2           48000
#define SL2_RATE_OWNER       RANE_RATE_HOST

/* Its decks: two, each with analogue thru, set by a Hidi note: 0x5C the left deck, 0x5D the right. */
#define SL2_THRU_PAIRS       2
#define SL2_THRU_BASE        0x5C
#define SL2_THRU_STRIDE      1

/* What it reports and has: one CD/PHONO switch for both decks (note 0x61); its power supply (note 0x60); no overload
   flags; one USB port. */
#define SL2_PHONO_SWITCHES   1
#define SL2_REPORTS_POWER    true
#define SL2_OVERLOAD_FLAGS   0
#define SL2_USB_PORTS        1

/* Its firmware: 2.00, the image in Rane's last driver (SL2Api 2.0.1f2), which sl2flash has written to SL 2s
   (tools/firmware/README.md); Rane's earlier drivers carry 1.10. */
#define SL2_FW_LATEST_MAJ    2
#define SL2_FW_LATEST_MIN    0
#define SL2_FLASHER_PROVEN   true

static const char *const kSL2InNames[] = { SL2_IN_NAMES(RANE_STR) };
static const char *const kSL2OutNames[] = { SL2_OUT_NAMES(RANE_STR) };
static const double kSL2Rates[] = { SL2_RATE_1, SL2_RATE_2 };
_Static_assert(sizeof kSL2InNames / sizeof *kSL2InNames == SL2_NCH && sizeof kSL2OutNames / sizeof *kSL2OutNames == SL2_NCH,
               "a name for each channel");

static const RaneModel kRaneModels[] = {
    { .pid = SL2_PID, .alt_pid = SL2_ALT_PID,
      .nch_out = SL2_NCH, .nch_in = SL2_NCH, .frame_out = SL2_FRAME_BYTES, .frame_in = SL2_FRAME_BYTES,
      .pkt_out = SL2_PKT_MAX, .pkt_in = SL2_PKT_MAX,
      .name = SL2_NAME, .product = SL2_PRODUCT, .uid = NULL, .out_names = kSL2OutNames, .in_names = kSL2InNames,
      .usb_ports = SL2_USB_PORTS, .fw_maj = SL2_FW_LATEST_MAJ, .fw_min = SL2_FW_LATEST_MIN,
      .title = SL2_NAME, .rates = kSL2Rates, .nrates = sizeof kSL2Rates / sizeof *kSL2Rates, .rate_owner = SL2_RATE_OWNER,
      .thru_pairs = SL2_THRU_PAIRS, .thru_base = SL2_THRU_BASE, .thru_stride = SL2_THRU_STRIDE,
      .phono_switches = SL2_PHONO_SWITCHES, .reports_power = SL2_REPORTS_POWER, .overload_flags = SL2_OVERLOAD_FLAGS,
      .flasher_proven = SL2_FLASHER_PROVEN },
};
#define RANE_NMODELS (sizeof kRaneModels / sizeof *kRaneModels)

#endif
