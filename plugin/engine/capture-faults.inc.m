/* plugin/engine/capture-faults.inc.m: input that went wrong, counted by its cause (cap_fault_packet, cap_fault_short ..),
   the same in every Rane driver (tools/shared.txt). The driver's plugin/<BOX>Device.m includes it before its capture
   handler (cap_complete). It isn't built on its own: it is part of the driver's one translation unit, so its functions
   stay static and are inlined as the compiler sees fit. The driver's engine doc describes this code, and its bug
   catalogue has its history. */

/* Where input is wrong, the HAL gets silence. Three things can cause it, and each has its own count and its own cure:
   - Damaged: the box's data came damaged, or its answer never came. A poor cable, plug, port or hub does it. The packet's
     status is kIOReturnNotResponding on a USB 3 controller, kIOReturnUnderrun on a USB 2 one.
   - Missed: the Mac didn't collect it. No request was queued for its USB frame (cap_complete finds those gaps), or the
     controller failed one: any other error status.
   - Late: it came whole, after the HAL had asked for it. The input safety offset is there for that.
   What the statuses mean: docs/PLATFORM.md, "What a failed input packet's status means". Not counted at all:
   - kIOReturnAborted: a request the driver took back itself, as a stream stops.
   - kIOReturnOverrun: more data than was asked for, which a box can send as a stream starts.
   - A packet that came whole but isn't live audio.
   - Anything before the stream's first live packet.
   - Failures no good packet has followed. An unplug can fail the requests still queued, just as damage would, before
     the driver hears that the box has gone. What the stream recovers from was a fault; the rest was its end. */
static bool cap_damaged(IOReturn st) { return st == kIOReturnNotResponding || st == kIOReturnUnderrun; }

/* A cause's count, for the status. It counts at most one a second, so "3 times" means the same for each: a fault of a
   moment, which a person hears as one, counts once however many packets it took, and a constant one keeps climbing. */
#define CAP_FAULT_EVERY_UF  8000   /* a second, in microframes */
typedef struct {
    _Atomic uint64_t n;     /* times */
    _Atomic int64_t  at;    /* when it last happened (time()), counted or not; 0 = never */
    _Atomic uint64_t uf;    /* the microframe of the last one counted; 0 = none */
} CapCount;
static CapCount g_in_damaged, g_in_missed;   /* since the box connected */
static CapCount g_in_late;                   /* since the device was set up: the box connected, or the input safety offset
                                                changed (what is late at another offset says nothing about this one) */

/* It happened, at this microframe (g_q). True if it counted. */
static bool cap_count(CapCount *c, uint64_t uf) {
    atomic_store(&c->at, (int64_t)time(NULL));
    uint64_t was = atomic_load(&c->uf);
    if (was && uf - was < CAP_FAULT_EVERY_UF) return false;
    atomic_store(&c->uf, uf);
    atomic_fetch_add(&c->n, 1);
    return true;
}
/* From nothing again. */
static void cap_count_reset(CapCount *c) {
    atomic_store(&c->n, 0);
    atomic_store(&c->at, 0);
    atomic_store(&c->uf, 0);
}

/* The failed packets of one cause: how many, how often they counted, and the last one's microframe. */
typedef struct { uint32_t packets, times; uint64_t last; } CapFault;
/* The failed packets by status, for the log: a handful of statuses, the last row taking any beyond them. */
#define CAP_ERR_KINDS  6
typedef struct {
    CapFault damaged, missed;
    struct { IOReturn st; uint32_t n; } by[CAP_ERR_KINDS];
} CapFaults;
/* All on g_q. */
static CapFaults g_cap_faults;       /* this stream's */
static CapFaults g_cap_faults_new;   /* since the last good packet: not known yet to be faults */
static bool      g_cap_faults_live;  /* the stream has had a live packet */

/* Where the ring was last filled with silence, as timeline positions [from, to): cap_fault_late asks. A transfer fills at
   most one run for the gap before it and one for every other packet, so this holds the last few transfers' (g_q). */
#define CAP_FILLS  16
static struct { uint64_t from, to; } g_cap_fills[CAP_FILLS];
static unsigned g_cap_fill_at;       /* the latest run */

/* A read that came up short, for the next completion to explain (cap_fault_short): the timeline position where the input
   stopped, with the low 16 bits of the stream's generation above it. 0 = none. */
static _Atomic uint64_t g_cap_short;
#define CAP_SHORT(gen, pos)  ((uint64_t)(uint16_t)(gen) << 48 | ((pos) & 0xFFFFFFFFFFFFull))

/* A new stream: nothing has gone wrong yet. */
static void cap_faults_reset(void) {
    memset(&g_cap_faults, 0, sizeof g_cap_faults);
    memset(&g_cap_faults_new, 0, sizeof g_cap_faults_new);
    memset(g_cap_fills, 0, sizeof g_cap_fills);
    g_cap_faults_live = false;
    atomic_store(&g_cap_short, 0);
}

/* n packets of status st into f's table. */
static void cap_faults_by(CapFaults *f, IOReturn st, uint32_t n) {
    int i = 0;
    while (i < CAP_ERR_KINDS - 1 && f->by[i].n && f->by[i].st != st) i++;
    f->by[i].st = st;
    f->by[i].n += n;
}

/* The failures of one cause since the last good packet, w, into the stream's, f, and the status's count. */
static void cap_fault_add(CapFault *f, const CapFault *w, CapCount *c) {
    if (!w->packets) return;
    f->packets += w->packets;
    if (cap_count(c, w->last)) f->times++;
}

/* One capture packet, in the order they came: its status, whether it was live audio, and its microframe. */
static inline void cap_fault_packet(IOReturn st, bool live, uint64_t uf) {
    CapFaults *f = &g_cap_faults, *w = &g_cap_faults_new;
    if (st == kIOReturnSuccess) {
        /* A good one: what failed before it was a fault. */
        if (live) g_cap_faults_live = true;
        if (!w->by[0].n) return;
        cap_fault_add(&f->damaged, &w->damaged, &g_in_damaged);
        cap_fault_add(&f->missed, &w->missed, &g_in_missed);
        for (int i = 0; i < CAP_ERR_KINDS && w->by[i].n; i++) cap_faults_by(f, w->by[i].st, w->by[i].n);
        memset(w, 0, sizeof *w);
        return;
    }
    if (!g_cap_faults_live || st == kIOReturnAborted || st == kIOReturnOverrun) return;
    CapFault *c = cap_damaged(st) ? &w->damaged : &w->missed;
    c->packets++;
    c->last = uf;
    cap_faults_by(w, st, 1);
}

/* n frames of the ring from timeline position pos are the driver's silence, not the box's input. */
static void cap_fault_filled(uint64_t pos, uint64_t n) {
    if (g_cap_fills[g_cap_fill_at].to != pos) {
        g_cap_fill_at = (g_cap_fill_at + 1) % CAP_FILLS;
        g_cap_fills[g_cap_fill_at].from = pos;
    }
    g_cap_fills[g_cap_fill_at].to = pos + n;
}

/* The HAL's IO thread: a read wanted more than the input up to head, in stream gen. Only noted here (one atomic step), as
   why isn't known until the completion places the frame at head. Short reads until then are the same hold-up, and leave the
   note as it is. The first is kept if a second hold-up comes behind it too, which it can only if the first was late input
   that has come since: past a damaged or missed frame nothing is read before the completion. A completion is a few ms
   away, at most the quarter of a second the queue holds, so the second would come within the first's second, and not
   count. */
static inline void cap_fault_short(uint32_t gen, uint64_t head) {
    uint64_t none = 0;
    atomic_compare_exchange_strong_explicit(&g_cap_short, &none, CAP_SHORT(gen, head), memory_order_relaxed,
                                            memory_order_relaxed);
}

/* A completion, of microframe uf, has placed the input up to timeline position placed: if a read stopped short of it, was that input late? It
   was if the frame it stopped at came from the box. If the driver filled it with silence, it was damaged or missed, which
   is counted as that, and the good frames behind it were only held up by it. A note from another stream is dropped. */
static void cap_fault_late(uint32_t gen, uint64_t placed, uint64_t uf) {
    uint64_t s = atomic_load_explicit(&g_cap_short, memory_order_relaxed);
    if (!s) return;
    uint64_t at = s & 0xFFFFFFFFFFFFull;
    bool ours = s == CAP_SHORT(gen, at);
    if (ours && at >= placed) return;   /* not placed yet */
    for (int i = 0; ours && i < CAP_FILLS; i++)
        if (at >= g_cap_fills[i].from && at < g_cap_fills[i].to) ours = false;
    if (ours) cap_count(&g_in_late, uf);
    atomic_store_explicit(&g_cap_short, 0, memory_order_relaxed);
}

/* The stream has stopped, and g_q is drained: one line, only if any packet failed. */
static void cap_faults_log(void) {
    const CapFaults *f = &g_cap_faults;
    if (!f->by[0].n) return;
    char by[CAP_ERR_KINDS * 28] = ""; int o = 0;
    for (int i = 0; i < CAP_ERR_KINDS && f->by[i].n; i++)
        o += snprintf(by + o, sizeof by - (size_t)o, "%s%u x 0x%x", i ? ", " : "", f->by[i].n, f->by[i].st);
    LOG("Capture: packets that failed, filled with silence: %u damaged on the way (counted %u), %u the Mac didn't collect "
        "(counted %u): %{public}s", f->damaged.packets, f->damaged.times, f->missed.packets, f->missed.times, by);
}
