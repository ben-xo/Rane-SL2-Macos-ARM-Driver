/*
 * SL2Status.h — the driver's status packet ('sl2s'): the one definition, used by the driver
 * (plugin/SL2Device.m), SL2Api, sl2panel and the control panel (a C struct, so Swift sees the same
 * layout the driver writes). New fields go at the end, so an older client reads a newer packet
 * (clients zero-fill a shorter one).
 */
#ifndef SL2_STATUS_H
#define SL2_STATUS_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t connected;
    uint32_t streaming;
    uint32_t sample_rate;
    uint32_t version_maj;
    uint32_t version_min;
    uint8_t  serial[32];
    uint8_t  phono[4];       /* 1 = Phono, 0 = Line */
    uint8_t  thru[4];        /* 1 = analogue thru, 0 = USB audio */
    uint8_t  port_a;         /* this Mac's USB port on the box (0x45): 1 = A, 2 = B, 0 = not known; the SL 2 has one, A */
    uint8_t  port_b;         /* the box's other USB port: 1 = A, 2 = B, 0 = no computer there; always 0 on the SL 2 */
    uint64_t cap_frames;
    uint64_t play_frames;
    uint32_t boot_mode;      /* 1 = the box is in its USB bootloader; no audio until firmware is loaded */
    uint32_t debug_build;    /* 1 = this driver was built with SL2_DEBUG (make plugin DEBUG=1) */
    /* Input health (see "Early read" and the input safety offset) */
    uint32_t in_safety_us;          /* the input safety offset the HAL is using, in us */
    uint32_t early_read;            /* 0 = not judged yet on this connection, 1 = working, 2 = not working,
                                       3 = not possible on this Mac's USB controller (the driver chose the input offset for it) */
    uint32_t hub_depth;             /* USB hubs between the box and the Mac: 0 = connected directly */
    uint64_t in_dropouts;           /* IO cycles in which input wasn't captured in time, since the device was
                                       set up (the box connected, or the input safety offset changed) */
    uint32_t usb_link;              /* the box's USB link (0x0a): 2 = high speed, 1 = full speed (no audio),
                                       0 = not known */
    uint32_t in_lost;               /* times the Mac missed the box's input in mid-stream (a gap the driver filled
                                       with silence: "ms not captured"), since the box connected */
    uint64_t in_lost_at;            /* when it last did, in seconds since 1970; 0 = never */
    uint32_t in_safety_auto_us;     /* the input safety offset the driver chooses with no setting, for this box's USB
                                       controller, in us; 0 from a driver too old to say */
    uint32_t ext_power;             /* the box's power supply (note 0x60, docs/OPEN-QUESTIONS.md BOX-01): 2 = plugged in,
                                       1 = not, 0 = not known yet on this connection, or a driver too old to say */
} SL2StatusPacket;

/* The layout is fixed: clients read the packet by offset, including ones built apart from this repository, so a
   field never moves or changes size, and a new one goes after the last. The build fails if one moves, on every
   slice. */
_Static_assert(offsetof(SL2StatusPacket, connected)         ==   0, "status layout: connected");
_Static_assert(offsetof(SL2StatusPacket, streaming)         ==   4, "status layout: streaming");
_Static_assert(offsetof(SL2StatusPacket, sample_rate)       ==   8, "status layout: sample_rate");
_Static_assert(offsetof(SL2StatusPacket, version_maj)       ==  12, "status layout: version_maj");
_Static_assert(offsetof(SL2StatusPacket, version_min)       ==  16, "status layout: version_min");
_Static_assert(offsetof(SL2StatusPacket, serial)            ==  20, "status layout: serial");
_Static_assert(offsetof(SL2StatusPacket, phono)             ==  52, "status layout: phono");
_Static_assert(offsetof(SL2StatusPacket, thru)              ==  56, "status layout: thru");
_Static_assert(offsetof(SL2StatusPacket, port_a)            ==  60, "status layout: port_a");
_Static_assert(offsetof(SL2StatusPacket, port_b)            ==  61, "status layout: port_b");
_Static_assert(offsetof(SL2StatusPacket, cap_frames)        ==  64, "status layout: cap_frames");
_Static_assert(offsetof(SL2StatusPacket, play_frames)       ==  72, "status layout: play_frames");
_Static_assert(offsetof(SL2StatusPacket, boot_mode)         ==  80, "status layout: boot_mode");
_Static_assert(offsetof(SL2StatusPacket, debug_build)       ==  84, "status layout: debug_build");
_Static_assert(offsetof(SL2StatusPacket, in_safety_us)      ==  88, "status layout: in_safety_us");
_Static_assert(offsetof(SL2StatusPacket, early_read)        ==  92, "status layout: early_read");
_Static_assert(offsetof(SL2StatusPacket, hub_depth)         ==  96, "status layout: hub_depth");
_Static_assert(offsetof(SL2StatusPacket, in_dropouts)       == 104, "status layout: in_dropouts");
_Static_assert(offsetof(SL2StatusPacket, usb_link)          == 112, "status layout: usb_link");
_Static_assert(offsetof(SL2StatusPacket, in_lost)           == 116, "status layout: in_lost");
_Static_assert(offsetof(SL2StatusPacket, in_lost_at)        == 120, "status layout: in_lost_at");
_Static_assert(offsetof(SL2StatusPacket, in_safety_auto_us) == 128, "status layout: in_safety_auto_us");
_Static_assert(offsetof(SL2StatusPacket, ext_power)         == 132, "status layout: ext_power");
_Static_assert(sizeof(SL2StatusPacket)                      == 136, "status layout: size");

#endif
