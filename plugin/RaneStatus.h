/*
 * RaneStatus.h — the driver's status packet (its status property: 'sl2s', 'sl3s', 'sl4s', 'sixs'), the same in the four
 * Rane drivers (tools/shared.txt): the one definition, used by the driver, its Api framework, its status tool, its
 * control panel (a C struct, so Swift sees the same layout the driver writes) and its tests. New fields go at the end,
 * so an older client reads a newer packet (clients zero-fill a shorter one).
 *
 * Bytes 0 to 135 are one driver's packet as it was before the four shared one layout, and keep their place. From
 * status_layout on, the fields are known only in a packet at least sizeof(RaneStatusPacket) long whose status_layout is
 * RANE_STATUS_LAYOUT: an older driver's packet is shorter, or has another of its own fields there (a count, a time),
 * which no count or time equals.
 *
 * Some fields mean different things on different boxes, and a client shows them through its model table, never by their
 * value alone: phono and thru are per deck in the box's own deck order, on a box that has them and reports them; port_a
 * and port_b only on a box that answers 0x45; ext_power only on a box with a power supply input; boot_mode says the box
 * has no audio until its firmware is written, whether it is in a bootloader or a firmware updater.
 */
#ifndef RANE_STATUS_H
#define RANE_STATUS_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t connected;
    uint32_t streaming;
    uint32_t sample_rate;
    uint32_t version_maj;
    uint32_t version_min;
    uint8_t  serial[32];
    uint8_t  phono[4];       /* per deck: 1 = Phono, 0 = Line */
    uint8_t  thru[4];        /* per deck: 1 = analogue thru, 0 = USB audio */
    uint8_t  port_a;         /* this Mac's USB port on the box (0x45): 1 = A, 2 = B, 0 = not known */
    uint8_t  port_b;         /* the box's other USB port: 1 = A, 2 = B, 0 = no computer there */
    uint64_t cap_frames;
    uint64_t play_frames;
    uint32_t boot_mode;      /* 1 = the box is in its loader (a bootloader or a firmware updater): no audio until its
                                firmware is written */
    uint32_t debug_build;    /* 1 = this driver is a debug build (make plugin DEBUG=1) */
    /* Input health (see "Early read" and the input safety offset) */
    uint32_t in_safety_us;          /* the input safety offset the HAL is using, in us */
    uint32_t early_read;            /* 0 = not judged yet on this connection, 1 = working, 2 = not working,
                                       3 = only packets the kernel has finished, on this Mac's USB controller (the driver chose the input
                                       offset for it) */
    uint32_t hub_depth;             /* USB hubs between the box and the Mac: 0 = connected directly */
    /* Input that went wrong, by its cause; each counts at most once a second (engine/capture-faults.inc.m) */
    uint64_t in_late;               /* times the box's input came whole, but too late to use, since the device was
                                       set up (the box connected, or the input safety offset changed) */
    uint32_t usb_link;              /* the box's USB link (0x0a): 2 = high speed, 1 = full speed (no audio),
                                       0 = not known */
    uint32_t in_lost;               /* times the Mac missed the box's input in mid-stream (a gap the driver filled
                                       with silence: "ms not captured", or its USB controller's own error), since
                                       the box connected */
    uint64_t in_lost_at;            /* when it last did, in seconds since 1970; 0 = never */
    uint32_t in_safety_auto_us;     /* the input safety offset the driver chooses with no setting, for this box's USB
                                       controller, in us; 0 from a driver too old to say */
    uint32_t ext_power;             /* the box's power supply (docs/OPEN-QUESTIONS.md BOX-01): 2 = plugged in, 1 = not,
                                       0 = not known yet on this connection, or a driver too old to say */
    /* The shared layout's fields: known only where status_layout is RANE_STATUS_LAYOUT (above). */
    uint32_t status_layout;         /* RANE_STATUS_LAYOUT */
    uint32_t box_rate;              /* the box's own sample rate, as it last reported it or was set to; 0 = not known */
    uint32_t model_pid;             /* the USB product ID of the model the driver drives (its model table's row) */
    uint32_t simulated;             /* not 0 = the driver is running a stand-in for the box, not a box (RANE_SIMULATED_*) */
    uint64_t dev_regid;             /* the USB registry entry ID of the device the driver has open; 0 = none */
    uint8_t  overload[6];           /* a box's own overload flags, on a box that has them (HID 0x34/0x35); else 0 */
    uint8_t  reserved[2];
    uint64_t in_damaged;            /* times the box's input was damaged or lost on the way (a poor cable, plug, port or
                                       hub), since the box connected; counted as in_late and in_lost are */
    uint64_t in_damaged_at;         /* when it last was, in seconds since 1970; 0 = never */
} RaneStatusPacket;

/* The shared layout's mark: 'RST1' as four bytes, read as a number no count or time reaches. */
#define RANE_STATUS_LAYOUT 0x52535431u

/* simulated's values: which stand-in the driver runs in place of a box. */
#define RANE_SIMULATED        1   /* a stand-in for the box (a debug build's simulator or a test's stand-in) */
#define RANE_SIMULATED_REPLAY 2   /* a stand-in replaying a tester's recorded results */

/* The layout is fixed: clients read the packet by offset, including ones built apart from this repository, so a
   field never moves or changes size, and a new one goes after the last. The build fails if one moves, on every
   slice. */
_Static_assert(offsetof(RaneStatusPacket, connected)         ==   0, "status layout: connected");
_Static_assert(offsetof(RaneStatusPacket, streaming)         ==   4, "status layout: streaming");
_Static_assert(offsetof(RaneStatusPacket, sample_rate)       ==   8, "status layout: sample_rate");
_Static_assert(offsetof(RaneStatusPacket, version_maj)       ==  12, "status layout: version_maj");
_Static_assert(offsetof(RaneStatusPacket, version_min)       ==  16, "status layout: version_min");
_Static_assert(offsetof(RaneStatusPacket, serial)            ==  20, "status layout: serial");
_Static_assert(offsetof(RaneStatusPacket, phono)             ==  52, "status layout: phono");
_Static_assert(offsetof(RaneStatusPacket, thru)              ==  56, "status layout: thru");
_Static_assert(offsetof(RaneStatusPacket, port_a)            ==  60, "status layout: port_a");
_Static_assert(offsetof(RaneStatusPacket, port_b)            ==  61, "status layout: port_b");
_Static_assert(offsetof(RaneStatusPacket, cap_frames)        ==  64, "status layout: cap_frames");
_Static_assert(offsetof(RaneStatusPacket, play_frames)       ==  72, "status layout: play_frames");
_Static_assert(offsetof(RaneStatusPacket, boot_mode)         ==  80, "status layout: boot_mode");
_Static_assert(offsetof(RaneStatusPacket, debug_build)       ==  84, "status layout: debug_build");
_Static_assert(offsetof(RaneStatusPacket, in_safety_us)      ==  88, "status layout: in_safety_us");
_Static_assert(offsetof(RaneStatusPacket, early_read)        ==  92, "status layout: early_read");
_Static_assert(offsetof(RaneStatusPacket, hub_depth)         ==  96, "status layout: hub_depth");
_Static_assert(offsetof(RaneStatusPacket, in_late)           == 104, "status layout: in_late");
_Static_assert(offsetof(RaneStatusPacket, usb_link)          == 112, "status layout: usb_link");
_Static_assert(offsetof(RaneStatusPacket, in_lost)           == 116, "status layout: in_lost");
_Static_assert(offsetof(RaneStatusPacket, in_lost_at)        == 120, "status layout: in_lost_at");
_Static_assert(offsetof(RaneStatusPacket, in_safety_auto_us) == 128, "status layout: in_safety_auto_us");
_Static_assert(offsetof(RaneStatusPacket, ext_power)         == 132, "status layout: ext_power");
_Static_assert(offsetof(RaneStatusPacket, status_layout)     == 136, "status layout: status_layout");
_Static_assert(offsetof(RaneStatusPacket, box_rate)          == 140, "status layout: box_rate");
_Static_assert(offsetof(RaneStatusPacket, model_pid)         == 144, "status layout: model_pid");
_Static_assert(offsetof(RaneStatusPacket, simulated)         == 148, "status layout: simulated");
_Static_assert(offsetof(RaneStatusPacket, dev_regid)         == 152, "status layout: dev_regid");
_Static_assert(offsetof(RaneStatusPacket, overload)          == 160, "status layout: overload");
_Static_assert(offsetof(RaneStatusPacket, in_damaged)        == 168, "status layout: in_damaged");
_Static_assert(offsetof(RaneStatusPacket, in_damaged_at)     == 176, "status layout: in_damaged_at");
_Static_assert(sizeof(RaneStatusPacket)                      == 184, "status layout: size");

#endif
