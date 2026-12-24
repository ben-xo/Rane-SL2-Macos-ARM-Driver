/*
 * RaneModel.h — what tells one Rane box from another: the struct each driver's plugin/<Box>Models.h fills, one row per
 * model, as kRaneModels[] (RANE_NMODELS of them). The same in every driver (tools/shared.txt).
 *
 * One definition per fact: <Box>Models.h gives each value once, as a macro where the driver needs it at compile time (to
 * size an array or test it with #if: C can't do either with a field of a static const struct), and initialises the
 * row from that macro. The driver reads the macros; the tools and the Control Panel read the row.
 *
 * Only the struct and its constants are here: a helper that reads kRaneModels comes after the table that defines it,
 * in <Box>Models.h or the file that includes it.
 */
#ifndef RANE_MODEL_H
#define RANE_MODEL_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

/* RaneModel.rate_owner: who sets the box's sample rate. #defines, not an enum, as drivers test them with #if (where an
   enum constant reads 0). */
#define RANE_RATE_HOST   0   /* the computer, through the driver: a rate the device lists */
#define RANE_RATE_BOX    1   /* the box, by its own control; the device lists the rate it is at */
#define RANE_RATE_FIXED  2   /* one rate, always */

typedef struct {
    /* As the Sixty-series' SixtyModel has them, in its order. */
    uint16_t pid;                   /* USB product ID of the running firmware */
    uint16_t alt_pid;               /* the product ID the box reconnects with after HID 0x1A, until it is power-cycled
                                       or sent 0x1B; no driver matches it; 0 = the model has no 0x1A */
    uint8_t  nch_out, nch_in;       /* audio channels to the box (EP 0x06) and from it (EP 0x82) */
    uint8_t  frame_out, frame_in;   /* bytes per frame, each way */
    uint16_t pkt_out, pkt_in;       /* wMaxPacketSize of EP 0x06 and EP 0x82 */
    const char *name;               /* the audio device's name (kAudioObjectPropertyName) */
    const char *product;            /* the USB product string, which is also the device's model name */
    const char *uid;                /* the model's part of its device and model UIDs (rane_device_uid); NULL where the
                                       driver has one model and the UIDs are the driver's own */
    const char *const *out_names;   /* the name of each channel to the box: nch_out of them */
    const char *const *in_names;    /* ... and from it: nch_in */
    const char *midi_name;          /* the MIDI device's name; NULL: the box presents no MIDI device */
    uint8_t midi_settings;          /* which MIDI settings the driver applies to its MIDI (SixtyModels.h); 0 = none */
    uint8_t offers;                 /* which MIDI settings the panels show (SixtyModels.h); 0 = none */
    uint8_t usb_ports;              /* the box's USB ports: 1, or 2 (two computers at once) */
    uint8_t fw_maj, fw_min;         /* the firmware in Rane's last driver for the model: the newest Rane released */
    const uint8_t *init_midi;       /* the MIDI Serato DJ Pro 2.5.5 sends the box on every connect; NULL: none */
    uint8_t init_midi_len;
    /* The rest. */
    const char *title;              /* the box as the panels title it ("SL 2", "Sixty-Four") */
    const double *rates;            /* the sample rates the box runs at, nrates of them, the one it powers up at first */
    uint8_t nrates;
    uint8_t rate_owner;             /* RANE_RATE_HOST, RANE_RATE_BOX or RANE_RATE_FIXED */
    uint8_t thru_pairs;             /* the stereo pairs, from the first, with an analogue thru (a deck's input straight to
                                       its output); 0: none */
    uint8_t thru_base, thru_stride; /* the Hidi note that sets the first such pair's thru, and the step to the next
                                       pair's; 0, 0 where thru is set otherwise (the driver's own deck code) */
    const char *const *pair_names;  /* each stereo pair, as the panels name it; NULL: from the channel names */
    uint8_t phono_switches;         /* the LINE / PHONO switches the box reports (RaneStatusPacket.phono) */
    bool reports_power;             /* whether the box reports its power supply (RaneStatusPacket.ext_power) */
    uint8_t overload_flags;         /* the overload flags the box reports (RaneStatusPacket.overload); 0: none */
    bool flasher_proven;            /* whether this driver's firmware tool has written this model's firmware */
} RaneModel;

/* The model's device UID (kAudioDevicePropertyDeviceUID): `driver_id` ".hal.device", then "." and the model's uid where
   it has one. Users' Audio MIDI Setup settings and saved MIDI settings are kept under it, so it never changes. */
static inline int rane_device_uid(char *out, size_t size, const char *driver_id, const RaneModel *m) {
    return m->uid ? snprintf(out, size, "%s.hal.device.%s", driver_id, m->uid) : snprintf(out, size, "%s.hal.device", driver_id);
}
/* ... and its model UID (kAudioDevicePropertyModelUID), the same way. */
static inline int rane_model_uid(char *out, size_t size, const char *driver_id, const RaneModel *m) {
    return m->uid ? snprintf(out, size, "%s.hal.model.%s", driver_id, m->uid) : snprintf(out, size, "%s.hal.model", driver_id);
}

/* A list macro's items (NAMES(X) expands to X(item) for each): as C strings, and as CFStrings (the driver's handlers). */
#define RANE_STR(s) s,
#define RANE_CFSTR(s) CFSTR(s),

#endif
