# SL 2 audio engine: low-latency streaming design, measurements and bug catalogue

This document describes how the SL 2 HAL plug-in (`plugin/SL2Device.m`) moves audio between CoreAudio and the
box, and how it handles the box coming and going and talking to clients (Serato, Rane's control panel). It
explains why the design looks the way it does, and lists each bug found while building it, with the symptom,
cause, fix and a way to test for it again. The catalogue is written to guide the same work in the SL 3 and
SL 4 drivers, which share much of this architecture.

> **Fixing a playback or capture bug? Start here.**
> 1. Build and install a debug driver: `make install DEBUG=1`, and the test tools:
>    `make latency`.
> 2. Connect a loopback cable from Left Deck Out L to Left Deck In L, with the CD/PHONO switch on **CD**
>    (`tools/latency/README.md`).
> 3. Run `tools/latency/restartcheck.sh` and `tools/latency/dptest.sh 60`. Both print PASS or FAIL. The driver's
>    counters should read as in [Testing](#testing).
> 4. Reproduce stalls and errors on demand with `tools/latency/bin/sl2dbg` (stall the USB queue, error capture
>    packets), and read the driver's log with `tools/latency/logq.sh`.
> 5. The [bug catalogue](#bug-catalogue) gives each past bug's symptom and regression test.

> **For maintainers: porting these fixes to the SL 3 / SL 4?** `docs/MAINTAINING.md`, section 5, has the porting table: which
> fixes apply directly, which only with the deep-schedule design, and which are SL 2 only.

## Results

The measurements use a loopback cable from Left Deck Out L to Left Deck In L (line level), at 44.1 kHz
unless noted.

- **Unreported latency** is the delay beyond what the HAL's timestamps account for, found by playing clicks
  and locating them in the captured input (`tools/latency/rtlat.c`).
- **Estimated DVS round trip** adds the HAL's own per-cycle gap (safety offsets and IO buffers). It
  approximates input jack → application → output jack, for an application that responds in the same IO cycle.

| Driver | IO buffer | Unreported latency | Est. DVS round trip | Glitches under load |
|---|---|---|---|---|
| Baseline (`0672a0e`, before the latency work) | 128 frames | 76 ms | ~105 ms | — |
| Shallow queue, aligned timeline, 3 transfers | 128 frames | 4.2 ms | ~32 ms | dropouts about once a minute |
| Deep schedule with late writes, capture from completions | 128 frames | 2.8 ms | 18.6 ms | none in 10 min, idle and all cores loaded |
| Deep schedule, 48 kHz, release build | 128 frames | 2.7 ms | 18.0 ms | none in a 10 s check, idle |
| Deep schedule, Serato "USB buffer size" 1 ms | 45 frames (1 ms) | — | ≈15 ms (calculated) | none heard; driver counters clean |
| **Deep schedule + early capture read** (this design), measured | 128 frames | 2.9 ms | **12.2 ms** | none in 10 min, idle and all cores loaded |
| **Deep schedule + early capture read**, measured | **64 frames** | 2.9 ms | **9.3 ms** | none in 150 s with six x264 encodes running |
| Deep schedule + early capture read, 48 kHz, release build | 64 / 128 frames | 2.8 ms | **8.9 / 11.6 ms** | none in a 30 s check, idle |
| Deep schedule + early capture read, release build: Serato's 1 ms | **45 frames** | 2.8 ms | **8.3 ms** | none in 60 s idle and 150 s with six x264 encodes; no input dropouts |

**Round trip by IO buffer size** (`make hwtest`, debug build, firmware 2.00, box behind two USB hubs;
every click found at every size):

| IO buffer (frames) | 32 | 45 | 48 | 64 | 128 | 256 | 512 |
|---|---|---|---|---|---|---|---|
| 44.1 kHz | 7.8 ms | 8.3 ms | 8.5 ms | 9.2 ms | 12.1 ms | 17.9 ms | 29.5 ms |
| 48 kHz | 7.5 ms | 8.1 ms | 8.2 ms | 8.9 ms | 11.5 ms | 16.9 ms | 27.5 ms |

**Capture packet sizes** (same run, 3 s at each rate): at 44.1 kHz 11,635 packets of 5 frames and 12,205
of 6 (5.512 on average, for 5.5125); at 48 kHz 23,723 of 6, with 78 of 5 and 63 of 7 (0.6%), where the
box corrects its clock.

**Stream start** (entry 72; a Mac17,9 (Apple M5 Pro) on macOS 27.0.1, firmware 2.00, one hub, debug build). With a stream's first capture transfer
discarded, `startcheck` found no audio from the earlier stream in 10 of 10 silent streams at each rate;
the release 1.4.2 driver, which kept it, gave 12 frames of the earlier stream's tone in 19 of 20 (3 in
one). In 40 two-second streams at each rate, sent − captured stayed within 2 frames, and one stream (at
44.1 kHz) had an odd packet, 26 bytes, in the discarded transfer. The latency is unchanged: `rtlat` at
64 frames found 123 frames unreported at 44.1 kHz and 129 at 48 kHz, and `make hwtest`'s round trips at
32–512 frames were within 0.1 ms of the table above.

**Across a Mac sleep** (at 44.1 kHz and at 48 kHz, with nothing streaming) the box kept both decks on thru
and its rate: the settle check found nothing to correct.

**Serato's "USB buffer size" is the CoreAudio IO buffer size.** Serato DJ Pro (2.5.5, from its code) turns
the setting into frames (1 ms is 45 frames at 44.1 kHz, after rounding to the device's alignment) and sets
`kAudioDevicePropertyBufferFrameSize` through PortAudio, restarting its stream. It tells neither SL2Api
nor the box. The HAL owns that property; the plug-in only sees IO cycles of that size. So it is the
"IO buffer" in the tables here, which counts twice in the round trip, and the input safety offset (counted
once) is separate from it.

**Blind test.** Serato DJ was run with real decks and timecode, with USB buffer size at 1 ms. The two builds,
`0672a0e` and the deep-schedule build, were assigned to "A" and "B" at random. The tester judged A "much
laggier" than B, conclusively. A was the old driver.

At a 64-frame IO buffer, the round trip breaks down as:

| Part | Time |
|---|---|
| 2 × IO buffer | 2.9 ms |
| input safety offset | 1.5 ms |
| output safety offset | 2 ms |
| output latency | 1.5 ms and 2 samples |
| the box (FIFO, converters) | ~1.3 ms |

## Background

What macOS does with any box is in `docs/PLATFORM.md`: the HAL's timeline, how late USB completions can be, and the
platform facts worth knowing. This is the SL 2's own USB side.

- The SL 2 is a USB 2.0 high-speed device with isochronous endpoints: OUT 0x06 (asynchronous) and IN 0x82
  (implicit feedback). Both have `wMaxPacketSize` 112, which is 7 frames of 16 bytes per 125 µs microframe.
  On a full-speed (USB 1.1) link the box offers only its HID interface, and there is no audio.
- The driver uses `IOUSBHostPipe` transaction-list transfers of 8 packets, which is 1 ms each.
- *Implicit feedback* means the box tells the host how many frames to send by how many it sends: OUT
  packet sizes should follow IN packet sizes.

## Design

### 1. Timeline clock (`clk_*`)

Its code is `plugin/engine/clock.inc.m`, and following the box's clock `plugin/engine/clock-track.inc.m`, the same in
the four Rane drivers, which `plugin/SL2Device.m` includes.

- **The timeline is a line:** sample `g_clk_sample` at host time `g_clk_host`, advancing one sample every
  `g_clk_tpf` host ticks.
  - It starts when streaming starts and never jumps.
  - It is published under a sequence lock, because `GetZeroTimeStamp` reads it on the HAL's IO thread.
    Readers on the IO thread are bounded: after 64 tries they use the last good copy rather than spin.
- **`clk_track` keeps it on the box's clock.** Every 2048 captured frames it re-anchors the line where it is,
  so the line stays continuous. It sets the rate to the box's measured average plus a correction that pulls
  the line onto the box's real captured-frame count over 2 s. The SL 2 tested runs about −105 ppm against
  nominal 44.1 kHz, and the tracker holds the phase error under 2 frames.
- **Times are bus times.**
  - A capture transfer's frame number gives its time on the bus, through a (microframe, host time)
    reference from `currentMicroframeWithTime:` (on macOS 12 to 15, which don't have it, from when
    `frameNumberWithTime:`'s number changes: entry 89). This is refreshed at most every 0.5 ms and read through a
    bounded sequence lock (`dp_ref_*`; `usb_frame_time` and `dp_frame_at` convert both ways).
  - Completion `timeStamp`s are not used. They record when the stack processed the transfer, which can be
    many ms after the bus.
  - The `frameNumberWithTime:` and microframe counters were checked to agree.

### 2. Capture

- **Placement on the timeline:**
  - The first captured frame goes at the timeline position matching its bus time (`g_cap_base`). Every
    later frame follows it contiguously in the input ring.
  - Capture publishes how far it has written (`g_cap_head`). ReadInput reads the ring at the HAL's input
    sample time, and returns silence for any position capture has not written yet, or wrote so long ago that
    the ring may have wrapped over it. A late capture therefore costs a short gap, never old audio.
- **Frames the host doesn't receive are filled with silence.** The box clocks a frame of audio whether or not
  the host gets it. An errored packet, or USB frames with no capture request queued (see below), are filled
  with silence at the box's measured rate (carrying the fraction of a frame to the next fill) and counted as
  captured. The ring, the clock tracker and the playback steering then all count what the box clocked.
- **A stream's first capture transfer (1 ms) is discarded.** When capture starts (alternate setting 1),
  the box's FX2 sends two packets of its buffer's stale contents first (96 bytes, 6 frames, each;
  `docs/SL2-COMMANDS.md`, "Audio streaming"): the end of the previous stream's audio, which clients heard
  as 12 frames of it again at the start of the next stream. Rarely, a packet of an odd length (26 bytes)
  follows within the same millisecond. The timeline is placed on the first live packet after that, by its
  bus time, so the latency is unchanged. Throughout a stream, a packet that isn't
  whole frames within one frame of the rate's frames per microframe (5–6 frames at 44.1 kHz, 5–7 at
  48 kHz) is treated as errored and filled with silence (`cap_bytes_live`); Rane's kext takes the same
  frame counts as audio. The early reader leaves such a packet to the completion. Entry 72.
  - So is each transfer after it until one is whole: eight packets that came, are live audio and were written
    (`cap_packet_written`). At most 16 in all (`CAP_START_MAX`), after which the stream starts with what there is, as on a
    connection that damages every transfer. A normal stream starts from its second transfer. Its code is
    `plugin/engine/capture-start.inc.m`, the same in the four Rane drivers. Entry 143.
- **Capture survives a long completion stall.** Each of the capture transfers is re-queued from its own
  completion: 256 (`CAP_NXF`), so a stall up to about 250 ms loses nothing. A request refused for a frame more than 64
  ahead waits until it is 64 ahead (`CAP_FAR`). After a stall longer than the queue, the next frame has passed: the request is re-anchored
  `DP_START_LEAD` frames ahead of the bus, and the frames skipped are filled when the next completion
  arrives (logged as "Capture: N ms not captured").
- **ReadInput doesn't wait for completions (the early read).**
  - [early-read.html][early-read] shows it in an interactive diagram: GitHub shows the page as code, so download it and
    open it in a browser.
  - Completions are delivered late: capture handlers ran at most 1.5 ms after their frame's bus start
    99.99% of the time, but up to 7.6 ms idle, and 12–18 ms with the Mac swapping. An input that
    waited for them would need a safety offset that long, and a longer stall would still leave a gap.
  - The data itself is on time. The controller writes each packet into the transfer's buffer during the
    packet's own microframe: measured, every packet was in memory before its microframe ended, with
    heap and `ioDataWithCapacity:` buffers alike.
  - So ReadInput, on the HAL's real-time IO thread, reads the packets that have arrived since the last
    completion out of the queued buffers and places them in the ring itself (`cap_read_early`), once
    their microframe has been over for one more microframe (a packet can be caught part-written during
    its own).
  - A packet's frame count is only reported with its completion, so each buffer is filled with `0xFF`
    before it is queued. A real sample's low byte is always 0 (24-bit audio, left-justified), so the
    frames whose first byte reads 0 are the ones that arrived. A packet with none is left to the
    completion (missing or errored), as is one the kernel has already marked errored in the transfer's
    transaction list, which it updates in our array 0–2 ms after the microframe.
  - Every build counts the capture samples whose pad byte isn't 0, and at stream stop logs one error
    line if any weren't: "capture: assumption broken: N of M samples had a non-zero pad byte (the early
    read relies on it)".
  - The early reader starts from the completions' progress (the next USB frame, and the timeline position
    of its first frame) and places frames where the completion will. The completion stays in charge: it
    writes the same frames again and keeps the clock tracking, steering, meters and silence fills. If it
    placed frames differently, the early reader's position for that frame no longer matches and it
    starts again from the completion's.
  - A buffer is tagged with its USB frame while queued and 0 while it is refilled. The early reader checks
    the tag before and after each packet, so a refilled buffer never reaches the ring.
- **The input safety offset is 1.5 ms by default. It was measured, not assumed.**
  - With the early read, the least margin (how far ahead of the read the captured frames reached) was the
    offset less about 0.35 ms idle, and less 0.75–0.9 ms under load. At 1 ms the margin under load fell
    to 0.23 ms; at 1.5 ms it stayed 0.6–0.73 ms (5 min idle, 5 min all cores busy, six x264 encodes).
  - It is a setting (`sl2i`, 0.5–20 ms; the SL 2 Control Panel and `sl2panel safety <ms>` set it), kept in
    the plug-in's storage, which the HAL keeps across restarts.
  - The HAL only reads safety offsets when it sets the device up, so the setting changes only with nothing
    streaming. The driver then takes the device out of the device list for half a second, which sets it up
    again (`relist_device`). The value the property reports changes only at that moment, so it is always
    the value the HAL is using.
- **Where the early read doesn't work, the driver says so.**
  - Each stream judges the early read once it has a second of capture and ReadInput has asked for half a
    second of it (`early_read_judge`; an app that only plays doesn't read input, and leaves it unjudged).
    It works if it placed frames, and the completions placed at most 5% of the transfers it read from
    differently. It counts transfers, not frames, because one errored packet can shift hundreds of the
    frames after it. This needs no signal at the inputs: silence is all zero bytes, distinct from the
    marks.
  - If it doesn't work (a USB controller that copies the data in only at completion, or a box whose pad
    bytes aren't 0), the driver logs it and reports it in the status, and the SL 2 Control Panel asks for an
    input safety offset of 8 ms, which covers completion delivery. The driver doesn't change the setting by
    itself: applying it takes the device out of the device list for a moment, which apps holding it idle
    (or the system's default output) would see as the device going away. Changing the setting has the next
    stream judge afresh. `sl2dbg noearly 1` *(debug)* switches the early reader off to test this.
- **On a USB 2 (EHCI) controller the driver chooses a longer offset by itself: 6 ms, and reads only finished packets early**
  (`g_late_input`). Only older Macs have one; every other Mac keeps 1.5 ms.
  - It is decided when the box is opened, from the controller's class in the registry (`AppleUSBEHCI` among the box's ancestors),
    before the device is listed. So no app sees it change, and nothing changes while a stream runs. If the box
    opens only at a retry, the device is set up again then.
  - A setting somebody chose comes first. Setting the driver's own value gives the choice back to it.
  - Measured on a 2010 MacBook Air with macOS 12.7.6, 40 s tests, idle and busy, at both rates: 2 ms, 13 to 31 glitches; 4 ms, 1 to
    5; 6 ms, none. The round trip at a 64-frame buffer is 13.7 ms at 44.1 kHz and 13.4 ms at 48 kHz (9.7 ms at 2 ms). Over 15 min
    at 6 ms, busy for 5 of them: at 48 kHz no glitch; at 44.1 kHz none but for one minute in the busy part, with stalls of up
    to 197 ms, which no such offset covers. In that minute macOS's Notification Centre widgets logged more than in any other of
    the two runs; whether they caused it isn't known.
  - What load it takes, at 6 ms [measured: the same Air, the debug build, a 128-frame buffer, a glitch test on a loop while each
    load ran, 20 s per load at 6 to 12 ms and 120 s at 6 ms, 2026-12-18]: idle, one or both
    cores busy, and `log show` run over and over gave no input glitch. A load saturating memory bandwidth (both cores, 3.3 to 3.5
    GB/s) gave about 2 brief glitches a minute, now and then with a stall of 57 to 131 ms. 8, 10 and 12 ms did no better: the
    glitches come from rare long stalls in completion delivery, which no offset a DJ would accept covers, so 6 ms stays. Serato in
    REL hears such a glitch as a dropout and a small lasting slip (the DVS test on the same Air). The user docs therefore say only
    what was measured: heavy background work on an older Mac can cause brief input dropouts; close other apps while playing. Not
    measured: Serato itself under these loads, and any other kind of load (disk, other USB traffic, graphics), so the user docs give
    no examples of one.
  - The marks can't give a packet's length there. A packet is written in whole 64-byte blocks, and the rest of its last block holds
    audio of earlier packets (where it could be traced), so one that ends inside a block reads as longer than it is (entry 142). Going by the marks alone, about
    70% of the frames placed at 48 kHz were wrong, and at 44.1 kHz, where a count of 7 isn't allowed, under 1% could be placed.
  - So ReadInput takes a packet only once the kernel has finished it, with the kernel's count (`cap_frames_ready`): up to
    about 0.8 ms after the packet's microframe ends. Each of its samples must have replaced its mark too. A completion
    handler started late no longer makes a gap: with stalls of 20 and 60 ms (`sl2dbg stall`) there was none, and the least
    margin at 6 ms was 5.0 ms. The glitches under load above were measured with the early read off.
  - Each stream is judged there too, by the frames placed differently alone: over 5% of transfers, and the early read is off
    until the box is connected again, which the log says. The offset allows for that.
- **Input health is reported.** The status (`sl2s`) carries the offset in use, the early read's judgement,
  how often input came too late to use since the device was set
  up (the box connected, or the offset changed: what is late at another offset says nothing about this one),
  how often the Mac missed input since the box connected, and when it last did (input that never
  came, which no offset helps), how often input was damaged on the way, and when it last was, and how many USB hubs the box is behind
  (its ancestors in the I/O Registry that are USB devices). The SL 2 Control Panel warns about the early
  read, and about damaged, missed and late input, and shows the hub count. Note `0x00`
  (firmware 2.00) comes with every such gap, but isn't what's counted: the driver's own count works with
  any firmware. A high-speed hub
  adds no latency that matters here (it forwards packets within microseconds, inside the 125 us
  microframe schedule); every figure in this document was measured through two.
- **Input that goes wrong is counted by its cause.** The HAL gets silence for all of it, but the cure differs:

  | Cause | What happened | How the driver knows |
  |---|---|---|
  | Late | it came whole, after the HAL had asked for it | ReadInput came up short, and the completion then placed a good packet there |
  | Missed | the Mac didn't collect it | a gap in the USB frames captured, or a packet that failed with an error of the Mac's own |
  | Damaged | it was damaged or lost on the way | a packet's status (`docs/PLATFORM.md`, "What a failed input packet's status means") |

  - ReadInput can't tell why it came up short, so it only notes where the input stopped, in one atomic step
    (`cap_fault_short`). The completion that places that frame decides (`cap_fault_late`): a good packet was late; silence
    the driver put there itself was damaged or missed, and is counted as that alone, with the good frames behind it that it
    held up.
  - Each cause counts at most once a second, so "3 times" means the same for each: a brief fault, which a person hears as
    one, counts once, and a constant one keeps climbing. The log has every gap, and at a stream's stop one line with the
    packets that failed, by status.
  - A failed packet counts only once a good one follows it: an unplug can fail the requests still queued, and that is no
    fault of the cable. The stream's start doesn't count either (input is late only once playback has started and capture
    has caught up with ReadInput), nor what is unresolved when a stream stops.

**Where the code is.**

The counts by cause (`cap_fault_*`, `cap_count`) are `plugin/engine/capture-faults.inc.m`, the same in the four Rane
drivers, which `plugin/SL2Device.m` includes.

The completions' progress, which the early reader reads (`cap_prog_*`, `pfc_get`), is `plugin/engine/capture-progress.inc.m`,
the same in the four Rane drivers, which `plugin/SL2Device.m` includes.

The samples, both ways, are `plugin/engine/samples.h`, the same in the four drivers: `plugin/SL2Mix.h` sets the SL 2's
format, `SAMPLE_S32` (a 32-bit integer, the audio in its top 24 bits, the box's low byte 0), and includes it.
`sample_out` clips each playback sample to full scale (a NaN to 0) and stores it; `cap_frame_to_float` scales each
captured sample's top 24 bits to a float and counts those whose low byte wasn't 0 (`g_cap_pad_nonzero`). The format is
fixed when the driver is built, so the IO thread makes no call or branch for it.

### 3. Playback: deep schedule with late writes (`dp_*`)

Its USB frame clock (`dp_ref_*`) is `plugin/engine/frame-clock.inc.m`, and its start and steering (`dp_start`,
`dp_track_capture`) `plugin/engine/playback-start.inc.m`, the same in the four Rane drivers, which `plugin/SL2Device.m`
includes.

**The approach.**
- 256 transfers of 1 ms are kept queued ahead (`DP_SLOTS`), on USB 3 and EHCI controllers alike, in buffers from
  `-[IOUSBHostObject ioDataWithCapacity:]`, zero-filled when submitted. A slot whose
  request the controller refuses for a frame more than 128 ahead (`DP_FAR`) gives the frame back and stays out for the
  rest of the stream, so the schedule is as deep as the controller allows.
- WriteMix writes each sample straight into the queued transfer that will carry it, while that transfer is
  still at least 1 USB frame (1 ms, `DP_WRITE_GUARD_FRAMES`) from starting.
- Completions only queue new transfers at the far end of the schedule. So a stall in completion delivery does
  not interrupt the audio unless it outlasts the queue: about 250 ms at small IO buffers (the 256 ms queued, less how far
  ahead the HAL writes, about two IO buffers plus the safety offset).

**Why late writes work.**
- The controller reads a transfer's buffer when the transfer starts, not when it is submitted. Apple DTS
  describes this as the intended use of the isochronous API (developer forums thread 853369), while noting
  that exactly when a controller reads the buffer is implementation-specific.
- Queueing transfers well ahead and writing the audio into them late comes from that thread and from the
  [E-MU Tracker Pre plug-in](https://github.com/bbatarelo/emu-apple-silicon) (MIT), which plays this way.
- It was verified on the SL 2: 59,473 transfers were written 1–2 frames before their start, with 0 missed,
  and the tone written into them came through continuously.

**The schedule ring.**
- `g_dp_sched[1024]` is indexed by USB frame. For each queued frame it holds the timeline position of its
  first sample, each packet's sample offset, its cumulative sent count and its buffer.
- An entry is published, with its frame number as a sequence-lock tag, only after its enqueue succeeds.
- WriteMix finds a sample's frame by estimating from the **newest published frame** (`g_dp_newest`) and
  stepping. It takes no locks and makes no IOKit calls.

**Timing budget.**
- A schedule's first frame (`dp_anchor`) carries the timeline position `DP_OUT_LATENCY_MS` (1.5 ms) before
  that frame's start. Every sample then plays 1.5 ms after its timeline position.
- The HAL writes each sample `DP_OUT_SAFETY_MS` (2 ms) ahead of "now". Together these 3.5 ms cover the up-to-
  1 ms span of positions within a frame plus the 1 ms guard, leaving 1.5 ms of margin for a late IO thread.

**Packet sizes.**
- Sizes are fixed when a transfer is queued, up to 256 ms before it plays, so they cannot be copied from
  capture packets.
- They are predicted from the clock tracker's rate and steered so that the cumulative frames sent through
  each USB frame stay `DP_RESERVE` (2) ahead of the cumulative frames captured through it (`dp_track_capture`,
  over about 1 s): the box's playback reserve, which a stream's first packets carry as silence (entry 87). The
  captured count includes silence-filled frames (see Capture).
- The SL 2 accepts predicted sizes. The sent − captured difference stays within ±2 frames of the reserve.

**Refusals and recovery.**
- A refused enqueue publishes nothing. Its timeline positions move to the next frame, so the audio stays
  continuous, and it is not counted as sent, so the steering makes up the frames the box missed.
- A slot is never lost: after 4 refusals it is retried 2 ms later.
- If the schedule runs dry, it re-anchors 8 frames ahead of the bus (`DP_START_LEAD`). That only happens
  when it reaches less than 4 frames ahead (`DP_DRY_LEAD`), after a stall of nearly the schedule's length.

**Several clients.**
- When a second application plays to the device, the HAL calls WriteMix from more than one IO thread in
  turn. The calls never overlap and never repeat a timeline position: each carries the full mix for its
  stretch.
- So WriteMix overwrites; it does not mix. This was measured with Serato and a second client playing
  together, and both were heard.

**Stream start and stop.**
- Each stream has a generation number (`g_stream_gen`), bumped when it starts and when it stops. Every USB
  completion and retry carries the generation it was queued in and does nothing once it has moved on, so
  work left over from a stopped stream never touches the next one.
- `dp_stop` switches the schedule off and waits for any WriteMix still inside `dp_write`.
- `usb_release_audio` aborts the pipes, waits for the USB queue (`dispatch_sync`), and aborts them again:
  a handler that checked the generation just before the stop can queue one more transfer after the first
  abort, and nothing can queue one after the wait. It then frees the buffers and pipes **on the USB
  queue**, so no completion handler is still using them, then puts the interfaces back to alternate
  setting 0 and destroys them. The buffers keep the playback interface claimed until they are freed.
  Every failure path of `usb_open_all` uses the same function.

### 4. Reported properties

| Property | Value |
|---|---|
| Output device latency | 1.5 ms and the 2 samples of the reserve (68 frames at 44.1 kHz) |
| Output safety offset | 2 ms |
| Input device latency | 32 frames |
| Input safety offset | 1.5 ms (the default setting; 8 ms recommended where the early read doesn't work) |
| Output stream latency | 32 frames |
| Input stream latency | 0 |
| Zero-timestamp period | 16384 frames |

Clients add device and stream latency, so the reported total is 68 + 32 + 32 + 0 = 132 frames, or 2.99 ms,
at 44.1 kHz, and 74 + 32 + 32 + 0 = 138 frames, or 2.88 ms, at 48 kHz. The loopback measures 2.8–2.9 ms and
2.7 ms (129 frames, at IO buffers from 32 to 512 frames): `rtlat`'s unreported latency, since input moved to bus
time. The reserve's two samples (0.04 ms) don't show at `rtlat`'s 0.1 ms: 2.8 and 2.7 ms with and without them. The report is within about 0.15 ms at both rates, on the safe side. Most of it is fixed by design (the 1.5 ms output latency) or by
the box's converters and buffers, so it should not vary between Macs; a different USB controller might
shift it slightly. Both rates have been measured on one Mac.

### 4a. Output volume (`vol_*`)

Its code is `plugin/engine/volume.inc.m`, the same in the three SL drivers, which `plugin/SL2Device.m` includes after
the SL 2's own sizes and tables (`kVolNames`, `kVolObjs`, the level range).

The SL 2 has no volume control of its own. No HID command sets a level, and the FPGA that carries the
audio gets no level from the host: after configuring it, the firmware only ever sends it one constant
word, when the LINE/PHONO switch moves. Rane's own driver had none either; its volume hooks were empty.
So the driver scales the samples itself: a master **Output Volume** and **Output Mute**, which the
menu-bar slider and the volume keys use, and a **volume for each output channel**, shown per channel
in Audio MIDI Setup. All run from −64 to 0 dB, with the bottom silent. The slider follows CoreAudio's
standard volume curve (its "2 over 1" transfer function: the slider position is the square of the
level's position in the dB range), as the Mac's built-in output and Apple-driven USB interfaces do, so
half-way is about −19 dB and each volume-key step is about 2 dB near the top and 3 dB around the middle.
The steps get coarser towards the bottom, where the last one goes from −48 dB to silence, as on the
Mac's own outputs.
A channel's gain is the master's times its own. The master is needed: without one, the HAL's virtual
main volume (the volume keys) moves only the preferred stereo pair, channels 1–2, because the four
channels are discrete rather than a speaker layout it could follow, so the keys would turn down one
deck and not the other.

- **Where:** in `ProcessMix`, which the HAL calls in place on the mix of all its clients, in the same IO
  cycle, just before WriteMix. It adds no buffering and moves no timing; the deep schedule, the reported
  latencies and the safety offsets are unchanged. At 0 dB, unmuted, no sample is touched. A change of
  level ramps at a fixed rate (5 ms for the full range, across IO cycles if need be), so a step doesn't
  click at any buffer size; a stream starts at the current level.
- **Every client follows it, Serato included**, so turning the volume down while Serato plays turns down
  the decks' output to the mixer. Like any device's, the volume and mute are remembered: the HAL saves
  them and sets them again when the device reappears (after a replug or a restart of coreaudiod). The
  driver keeps them only in memory.

Measured through the loopback cable (44.1 kHz, 128-frame buffer): clicks drop by exactly the volume
(−20.0 dB at −20 dB), whether set on the channel or with the volume keys (which set the master and
leave the channels' own levels), a level set on another channel leaves them alone, and they are gone
when muted. The volume control doesn't change the DVS round trip: at 0 dB it measures the
same as without the volume control. `rtlat` reads quieter clicks one to three frames later, but a click at half
amplitude reads the same with no volume applied: its fixed detection threshold is crossed by the
converters' pre-ringing, which is smaller on a quieter click. It is not latency.

### 5. Sample-rate changes

- The Mac sets the SL 2's rate (`RATE_BY_BOX 0`): the box is set to the device's rate at connect and at every stream
  start, and the settle check (`rate_reconcile`) sets it back if it is found at another.
- Rates change through `RequestDeviceConfigurationChange` / `PerformDeviceConfigurationChange`.
- `0x31` from a client over `sl2h` to the other supported rate is routed the same way: the box only gets it
  from Perform, so the HAL's rate and the box's change together.
- The zero-timestamp seed is bumped, so the HAL resyncs.
- The chosen rate is kept in the plug-in's storage and restored at Initialize (44.1 kHz by default): the HAL
  keeps a device's controls, but not its rate.

**Where the code is.** The rate policy is `plugin/engine/rate.inc.m`, the same in the four drivers.

### 6. Connect, disconnect and status

- **The device is listed only while a box is attached, once its first open has settled.** The plug-in's device
  list, owned objects and UID lookup include the device only then: once `connect_box` has opened the box, or tried
  every time and failed (a box that won't open is still listed, and its status says it isn't connected), so the HAL
  sets the device up with what the open learnt, such as the controller's input safety offset. `hal_sync` tells the HAL
  (`PropertiesChanged`) whenever the listing differs from what it was last told (`g_hal_listed`). A box in its USB
  bootloader keeps the device listed from its arrival, so clients can read `boot_mode` from the status.
- **Opening the box at connect.** `connect_box` opens the device once and keeps it; if its HID interface is
  not registered yet (interfaces appear asynchronously after configuring), it looks again, every 100 ms for
  up to a second. The first open is occasionally refused while macOS is still setting the box up. A step refused
  once that interface is open (a pipe, clearing its halt, a buffer, the first read) ends the open and undoes it, so
  the next try starts from scratch (`usb_open_hid`; entry 138).
- **No other driver gets the interfaces.** The box is configured with `matchInterfaces:NO`, as its command
  interface (3) is HID-class and macOS's HID driver would otherwise take it whenever it got there first.
  If it is held anyway, the driver sets configuration 0 and then 1, again without matching, and opens the
  new interface. Both EP1 endpoints' halt is cleared at every open, which resets their data toggles.
- **At connect, with nothing streaming,** the decks are put on analogue thru (or as before a replug
  mid-stream) as soon as the box's version is read, before its other status queries: a box that has just
  powered up passes thru or not depending on a board input until then. The version goes first because only
  its `0x01` reply tells Rane's bootstrap from the firmware (entry 46), and the bootstrap gets no routing.
  The box is then given the driver's sample rate (it powers up at 44.1 kHz). The link speed is checked
  (`0x0a`): the status carries it, and at full speed the log, `sl2panel` and the control panel say there is
  no audio.
- **A settle check** runs 2 s after connecting and 4 s after the Mac wakes (`IORegisterForSystemPower`): the
  rate is sent again if `0x30` reports another; the box's reports are turned on again (`0x36`), streaming or
  not, in case the try at connect was lost; and with nothing streaming a state dump is requested and any
  deck whose routing differs from what the driver knows (`g_routing_known`: what it set, what a client set
  through it, caught by `deck_catch`, or what the box last reported) is put back. Each correction is logged.
- **Rane's bootstrap** (the RAM-loaded EEPROM writer `sl2flash` loads into a box in its bootloader)
  enumerates exactly like the firmware, bcdDevice `0x0100` included. The driver knows it by its `0x01` reply
  (`01 02`), reports it as boot mode, sends it nothing at connect beyond the status read, and refuses to
  stream from it. The firmware tools reach it through `sl2h`.
- **Status.** At open the driver clears the previous box's version, port status and link speed, asks the
  box for them, enables the box's unsolicited reports (`0x36`) and asks for a state dump
  (`0x41` SysEx `F0 17 04 F7`). The reports give each deck's thru state and the LINE/PHONO switch (one
  physical switch for both decks, note `0x61`, On = phono), which the `sl2s` status carries.
- **Unplugging while streaming.** The stream stops (nothing is sent to the box), and the client count is
  reset: the device leaves the HAL's list, and a client using it again after a replug sends a new StartIO.
  Observed: the HAL does send a StopIO shortly after the device disappears; it is logged and ignored.
  If a client was streaming, each deck's thru state is remembered: a box back within 30 s gets that
  routing at connect and at the next stream start, and goes back on thru if no stream starts within 5 s.
- The decks' policy below is `plugin/engine/deck.inc.m`, the same in the three SL drivers. A deck's command comes from
  the box's facts (`deck_write`: on the SL 2, a Hidi Note On or Off of note 0x5C + the deck, through 0x41). The SL 2
  uses neither `TWO_PORTS` nor `DECK_REPORT_ALL`, which are for other boxes.
- **The decks' thru is set at two moments only** (`g_decks_set`). The first stream to start takes the decks off
  thru: to USB audio or, for Serato, to how it left them (entry 94). 1 s after the last one stops
  (`STOP_WAIT_MS`) they go back on thru. Nothing in between changes them: a second client, one of two stopping,
  a stop shorter than that second, a rate change or a replug. What the DJ or an app sets meanwhile stays.
- **StartIO fails** (`kAudioHardwareNotRunningError`) when the box can't be opened, rather than running a
  timeline with no box behind it.

**Where the code is.**

How the driver reads the HID IN pipe is `plugin/engine/hid-rules.inc.m`, the same in the four drivers: a refusal is
0xFD to 0xFF (`reply_refused`); the awaited reply is its command or a refusal with its tag, or a rejection while an
EEPROM write (0x02) is awaited, which the box answers with a stale tag (`reply_is_awaited`); and a report that isn't
is the box's own when its tag bytes [1..3] are 1C C5 00 or zero (`report_is_boxs`), else a reply that came too late.

What the driver reads from a box it has just opened is `plugin/engine/hw-status.inc.m`, the same in the four drivers:
the version first (`hw_read_version`: 0x01, and `version_is_loader` for Rane's bootstrap), then `refresh_hw_status`:
the USB link (0x0a), the serial string, the USB ports (0x45: `port_a` 1 = A, the SL 2's one port; `port_b` 0), and on
a box running its firmware the reports turned on (0x36) and the state it reports (`box_read_state`, the SL 2's state
dump).

Every read and write of a USB buffer goes through a second mapping of its memory, the driver's own (`iobuf_map`,
`plugin/engine/io-buffer.inc.m`, the same in the four drivers, and in their firmware flashers). On macOS 12 to 14 the
kernel takes the buffer's own mapping out of the process as the box goes, before the driver hears of it: a use of `bytes`
or `mutableBytes` after that crashes the driver. The driver's own stays until it lets go of it (`iobuf_unmap`), and the
requests are still given the buffer itself. Entry 144.

Closing the box and telling the HAL the device list changed (`usb_release_hid` to `notify_device_list_changed`) is
`plugin/engine/usb-close.inc.m`, the same in the four drivers. What a USB device is to the driver comes from the box
table, `plugin/engine/models.inc.m`: one row per model (the SL 2 has one), with its product ID and name, the bcdDevice of
its bootloader (0x0000) and of its firmware (0x0100), and the version Rane's bootstrap answers (1.02); `svc_model`,
`svc_kind`, `svc_name`, `usb_match_pid` and `version_is_loader` read it. The box arriving and leaving, the settle check after connecting and after a wake, and setting the device up again
for a new input safety offset (`connect_box`, `on_usb_added`, `on_usb_removed`, `settle_check`, `on_power`,
`relist_device`) are `plugin/engine/lifecycle.inc.m`, also the same in the four drivers. (`take_other_model` is for a driver of several models: the SL 2's has one.) Its part for the decks and
the rate at connect (`box_before_open`, `box_connected`), the decks at an unplug (`box_leaving`, `box_left`) and what
the settle check checks (`settle_box`) is `plugin/engine/deck.inc.m`. A removal knows the device the driver has open by its registry entry ID (`g_dev_regid`, set when the device is
opened and cleared when it closes), which a terminated service still has, so it needs no lock. A box that is attached but not running its firmware is one state: the device is listed in
boot mode, the box gets no routing, no rate and no settle check, and isn't streamed from. It is recognised from USB
before it is opened (`svc_kind`: the SL 2's USB bootloader, bcdDevice 0x0000, which is never opened), or from its
version once it is open (`version_is_loader`: Rane's bootstrap, the RAM-loaded EEPROM writer, which enumerates exactly
like the firmware and answers 1.02; `g_loader_open`). The hot-plug notifications, the scan of what is attached and the
search for the box to open all use one matching dictionary (`usb_matching`: the SL 2's vendor and product IDs); as it
starts, the driver logs each SL 2 that search finds ("USB at start: sees Rane SL 2 (1cc5:0013), bcdDevice
0x0100", with ", in its loader" after a box in bootloader mode), or that it finds none.

The shared code also handles boxes with two USB ports (`TWO_PORTS`, `port_report`, `other_computer_left`);
the SL 2 has one.

### 7. The HID path for clients (`sl2h`, `sl2s`, `sl2q`, `sl2m`, `sl2i`, `sl2d`, `sl2t`)

- **`sl2h`:** writing a 64-byte command sends it to the box and keeps the reply for the calling process; the
  next read returns it once, and a read never sends anything. The driver tags each request with its own
  sequence number and puts the client's tag back in the reply. Every command waits for its reply except
  `0x06`, which gets none; a reply of `0xFF` with the request's tag means the box refused the command.
  No opcode is blocked (Rane's software has no explicit gate either), so EEPROM-writing commands can be sent:
  see `docs/SL2-COMMANDS.md`.
- **`sl2q`:** the box's unsolicited `0x40` reports and the driver's own events (`0x4F`: sample rate), kept
  in a ring of 256 with a read position per client process, so every client gets every report. The driver tells
  the HAL each time it queues one (`prop_notify`), so a client listening to `sl2q` reads it at once.
- **`sl2s`:** the status (connected, streaming, rate, version, serial, thru and LINE/PHONO, frame counts,
  boot mode, debug build, and the input health: the input safety offset in use, the early read's judgement,
  input late, missed and damaged, and USB hubs). Reading it has no side effects. Fields are only ever
  added at the end, so a client copies what it knows and older drivers read as zeros. Its layout is
  `plugin/RaneStatus.h`, the same in the four drivers: the SL 2's bytes 0 to 135 where they always were, then
  `status_layout` (`RANE_STATUS_LAYOUT`, 'RST1'), the box's own rate as it last said or was set to, the model's
  product ID, whether a stand-in runs, the open device's USB registry entry ID, the overload flags of a box that
  has them (0 on the SL 2), and the damaged input. A client reads those only in a packet that long with that mark. The driver tells the HAL
  when the box opens or closes and when its boot mode changes (`prop_notify`, after every store of those).
- `prop_notify` tells the HAL from a queue of its own, as the places these change often hold `g_mutex` inside a HAL
  call and the `sl2s` getter takes it; changes made before it is told share one call; and only while the HAL has the
  device listed (before then, and while it is out of the list, a client finds the change when the list changes). A
  deck's thru changing is told the same way (`PROP_THRU`, `PROP_NOTIFY_THRU`), for `sl2t`. `sl2i`'s value in use is in
  the status, and `sl2d` is only written, by SL2Api. The SL 2 has no settings property (`PROP_SETTINGS`), which is for
  other boxes.
- **`sl2i`:** the input safety offset setting, in microseconds, as a CFNumber. Writing it is refused while a
  stream runs (see Capture).
- **`sl2d`:** Serato asking for its decks back. SL2Api writes it inside Serato DJ Pro (`ask_for_decks`), any value, before its state
  dump. With the decks on thru and the box open, the driver puts them as Serato left them, and back on thru if no stream starts
  within 5 s (`app_decks`, entry 94); decks in use stay as they are. Reading it gives 1 from that ask until the decks go back on
  thru, else 0.
- **`sl2t`:** the decks' thru. Reading it gives each deck's thru as the status has it, one byte a deck (1 analogue
  thru, 0 USB audio), while the box is connected. Writing [deck, 1 or 0] sets that deck by hand, as a client's own
  command does: `deck_write`, then `deck_manual` (entry 137). The status waits for the box's report. The driver tells
  the HAL when a deck's value changes (`deck_status`): the box's report, the driver's own setting. Refusals: no box or
  Rane's loader open (not running), a value not 2 bytes (bad size), a deck or value out of range (illegal), not taken
  (unspecified). The SL 2 Control Panel switches a deck through it, and listens to it so its switches follow a change
  made elsewhere at once; it reads the decks from the status. Serato and `sl2panel` send their own commands over
  `sl2h`, as with Rane's driver.
- **`sl2m`:** level meters for the control panel: the peak level (0–1) of each input channel as captured and
  each output channel as sent (after the volume) since the last read, which resets them. The driver
  measures only while some client has read them in the last second, so they cost nothing otherwise. There
  is one set, so two clients reading at once share the peaks between them. They move only while a stream
  runs: with no app using the SL 2 the decks are on thru and the box sends no audio.
- **No heartbeat.** The driver doesn't send `0x37`: the firmware doesn't check for it, and a 45 s loopback
  test with no `0x37` at all passed with full level and no glitches. It is sent only when a client asks
  (Serato's hardware check, below).

### 8. SL2Api (`tools/SL2Api.m`)

- A replacement for Rane's `SL2Api.framework`, the library Serato DJ Pro 2.5.5 and Rane's "SL 2 Audio Control
  Panel" load. Newer Serato versions don't load it.
- Every exported function matches Rane's (compared with its disassembly) in arguments, results and return
  codes (12 not connected, 8 bad handle or argument, 4 no reply, 11 a reply of another command, such as the box's
  refusal); `RH_close` and `SL2_close` return nothing. Serato 2.5.5 imports seven: `SL2_open`,
  `SL2_close`, `SL2_driver_timer` (its genuine-hardware check: `0x37` challenge and answer),
  `SL2_get_usb_port_status`, `SL2_get_all_controls` (the state dump), `SL2_send_hidimsg` (per-deck thru),
  `SL2_set_hidimsg_callback`.
- Each `RH_open` gives a handle of its own, with its own callbacks (Rane's `NewClientConnection`), so two clients in
  one process don't replace each other's. SL2Api listens, with no polling: to IOKit for the box's USB device arriving
  and going, as Rane's monitor thread did, and to the driver's `sl2q` and `sl2s`, which the driver says have changed
  (`prop_notify`). Reports are read when `sl2q` changes and passed to every handle's callbacks on SL2Api's own queue.
  When the driver has a box open that the clients haven't been told of (also 20 ms after a first open), SL2Api asks
  it `0x45`, as Rane's `HandleDeviceConnected` does, and calls the port-status callbacks with the answer, `{1, 0}`
  (a command left without a reply is asked again, 10 times, 100 ms apart). `{0, 0}` ("gone") only when the USB device
  they were told of goes: a failed status read, a device-list change, a coreaudiod restart or the driver closing and
  opening the box again tells them nothing. `RH_get_usb_port_status` asks `0x45` too. It never sends `0x13`: Rane's SL2Api asked its kernel
  extension whether the box was a boot device, and the driver never opens one in its bootloader.
- The handles, the driver's device and status, commands, the events and that connect sequence are the shared Api core,
  `tools/RaneApiCore.inc.m`, the same in the four drivers; `tools/SL2Api.m` keeps Rane's SL2Api exports and its report
  dispatch. `make apicoretest` runs SL2Api on the core against a stand-in driver and box.
- It exports Rane's 2.0.1f2 names and no others: `make api` checks each slice against `tools/api-exports/SL2Api.txt`
  (`tools/check-api-exports.sh`).
- Firmware update and re-enumeration (`0x1a`) are deliberately not done: the update calls never send
  anything and return 12, and `RH_`/`SL2_set_alt_product_id` return 4, so no caller takes the box as
  updated (`RH_set_update_firmware_from_embedded` does nothing in Rane's either, and returns what Rane's
  does). `SL2_is_C0_device` stays 0, so the control panel never starts an automatic update.
  `tools/firmware/sl2flash` updates the firmware, with safeguards.
- Every exported call is logged at debug level with its result, the challenge and answer, and the Hidi
  bytes sent and received: `log stream --level debug --predicate 'subsystem == "com.rane.sl2api"'`.
- `sl2apitest` (`make apitest`) loads the framework from the path Serato 2.5.5 uses and checks the seven
  calls as Serato makes them: the hardware-check answer, the state dump through the callback, and each
  deck's thru switched and restored. Serato 2.5.5 is Intel-only, so run it as `arch -x86_64 ./sl2apitest`
  as well as natively.
- Tested with `sl2apitest` (both slices), and Serato DJ Pro 2.5.5 with turntables on
  macOS 27: the hardware check passes, Rel/Abs are unlocked, thru switches per deck, and an unplug and
  replug is picked up again.
- Rane's control panel worked with it on 2026-11-08, when the package still shipped that panel. The SL 2 Control Panel
  replaced it the same day, and it isn't tested any more.

## Bug catalogue

Each entry: symptom → cause → fix → how to test for it again. Tests marked *(debug)* need a debug
build; *(hook)* uses `tools/latency/bin/sl2dbg`.

An entry that names only another box was seen there. "Its entry N" is in that box's catalogue, and isn't needed to
follow the entry here. What is still to run on an SL 2 is in `docs/TO-TEST.md`.

### Audio engine

1. **48 kHz falls back to 44.1 kHz and plays sharp.**
   - Cause: the rate setters changed the driver and the box without telling the HAL, which kept its cached
     rate.
   - Fix: the configuration-change handshake.
   - Test: select 48 kHz while playing; pitch must be right and the menu must stay at 48 kHz.
   - `0bee6e0`.
2. **Gap after the first buffer of every playback.**
   - Cause: the timeline anchor was moved to the first capture packet about 33 ms after IO began, so the
     HAL saw its timestamps jump (`TimeStampOutOfLine`).
   - Fix: the anchor stays fixed per stream, and capture is placed on the timeline.
   - Test: play from cold; no gap, and no `TimeStampOutOfLine` in coreaudiod's log.
   - `0672a0e`.
3. **About 56 ms of hidden output latency.**
   - Cause: the playback reader started from ring position 0, while the HAL was already writing at its
     current timeline position, which was 56 ms on by the time playback started.
   - Fix: the reader starts at the matching timeline position. This is superseded by the deep schedule,
     which places samples by timeline position directly.
   - Test: loopback round trip (`rtlat`).
   - `0a1f064`.
4. **The timeline drifts against the box.**
   - Cause: `ticks_per_frame` was a slow moving average applied to the whole elapsed time, so each update
     rescaled the past and slid the timeline against the box's frame count.
   - Fix: the `clk_track` re-anchoring loop.
   - Test: reader position against timeline stays constant over minutes, and `DBG clk` phase error stays
     under 2 frames *(debug)*.
   - `243583a`.
5. **Reported latency was wrong.**
   - Cause: the driver reported 32 frames of output latency and a 64-frame safety offset, regardless of the
     real figures.
   - Fix: report the real output latency and safety offset.
   - Test: hidden latency in `rtlat` against the reported total.
   - `0a1f064`.
6. **Silence for the rest of the stream after a playback restart.**
   - Cause: the restart recomputed the reader base without subtracting the frames already played.
   - Fix: subtract them. The restart path was removed with the deep schedule.
   - `23f4ede`.
7. **Dropouts about once a minute with a shallow playback queue.**
   - Cause: a completion stall longer than the queue lead meant the next transfer's frame had passed. The
     enqueue was refused and that transfer chain ended.
   - Fix: the deep schedule. Interim mitigations (skip ahead, retry) are in `23f4ede`.
   - Test: `dptest.sh` (5 min idle and loaded).
   - `fa4b4d0`.
8. **Input safety offset was 20 ms on a wrong premise.**
   - Cause: it was based on the belief that capture completions arrive 10–20 ms late. Measured from bus
     time, 99.99% arrive within 1.5 ms and the worst is about 7.6 ms.
   - Fix: 8 ms; since the early capture read (entry 44), 1.5 ms.
   - `fa4b4d0` (20 → 4 ms), `1168377` (measurement), `a91aad6` (8 ms).
9. **The second stream fails with "Failed to claim Play/Cap interfaces".**
   - Cause: `ioDataWithCapacity:` buffers outlived the stream and kept the interface claimed.
   - Fix: release them at stream stop, after waiting for WriteMix to leave the schedule.
   - Test: three streams in a row (`restartcheck.sh`).
   - `96866aa`.
10. **The first transfer was refused at +4 frames.**
    - Fix: start at +8.
    - Test: no `enqueue refused for frame` at stream start (`restartcheck.sh`).
    - `0022ccb`.
11. **Playback goes silent after about 50 s.**
    - Cause: WriteMix estimated a sample's frame from the stream start at the nominal rate, which drifted
      about 0.1 frame/s at −105 ppm until the bounded search missed.
    - Fix: estimate from a recent frame.
    - Test: `sinetest` for over 2 min; `unscheduled` stays flat *(debug)*.
    - `8a05f12`.
12. **Frames never sent were counted as sent, and slots could be lost.**
    - Cause: a refused frame's positions and count were committed before the enqueue. Three refusals ended
      a slot permanently.
    - Fix: publish after success, roll positions forward, retry later.
    - `7341046`.
13. **The schedule ring was not a correct sequence lock.** The IO thread could also spin on a preempted
    writer.
    - Fix: proper writer and reader fences, a re-check of the tag, and bounded readers with a last-good
      fallback.
    - `fd08549`.
14. **The schedule was too short for large IO buffers.**
    - Cause: the HAL writes about `2 × buffer + safety` ahead, and 64 ms did not cover large buffers during
      stalls.
    - Fix: 128 transfers, and a write guard of 1 ms (was 0.25 ms), the margin the late-write experiment
      validated.
    - `e33861e`.
15. **Capture timing came from completion stamps.**
    - Cause: completion stamps include the stack's hold, which skewed the clock and the delay measurements.
    - Fix: bus time from the microframe reference.
    - `dbacee9`.
16. **Errored capture packets biased the steering.**
    - Cause: they added nothing to the captured count, which lowered the output rate target and drained the
      box's FIFO.
    - Fix: count them in the steering (completed by entry 20).
    - `3c7e6a6`.
17. **Every stream re-anchored immediately.**
    - Cause: the dry-schedule threshold equalled the start lead.
    - Fix: a separate `DP_DRY_LEAD` of 4.
    - Test: `resyncs 0` at stream start *(debug)*.
    - `19b5328`.
18. **A second application's audio was dropped.**
    - Cause: a new HAL IO thread, started when another client began playing, seeded its frame estimate from
      the stream start. 13 minutes in, that was about 80 frames off.
    - Fix: estimate from the newest published frame.
    - Test: stream for several minutes, then play a second client; `unscheduled` stays at 0 *(debug)*.
    - `90025d8`.
19. **Capture stops for good after a completion stall of more than ~64 ms.**
    - Cause: a re-queued capture request for a frame that had passed was refused, and a refused request
      never completes, so each of the 64 transfers dropped out in turn.
    - Fix: check the enqueue; re-anchor ahead of the bus; fill the frames not captured with silence.
    - Test: `sl2dbg stall 100` during `sinetest` *(hook)*: one gap, the log's "not captured" line, then clean.
    - `3c8b1e9`.
20. **Each errored capture packet moved playback ~6 frames against the timeline.**
    - Cause: the ring and the clock tracker didn't count errored packets while the steering did (entry 16);
      about 12 errors used up the write margin. A whole-packet fill size then over-counted slightly.
    - Fix: fill errored packets with silence at the box's measured rate and count them everywhere.
    - Test: `sl2dbg errpkts 20` during `sinetest` *(hook)*: a ~3 ms gap, sent − captured within ±2 of the reserve.
    - `3c8b1e9`, `4c16c53`.
21. **A late capture handed the HAL 1.36-second-old audio.**
    - Cause: ReadInput didn't check how far capture had written, so it returned the ring's previous lap.
    - Fix: capture's write head; silence beyond it.
    - Test: `sl2dbg stall 20` during `sinetest` *(hook)*: a short silent gap, no burst of old sine.
    - `3c8b1e9`.
22. **Stopping a stream could crash coreaudiod.**
    - Cause: buffers, pipes and interfaces were freed on the stopping thread while a USB completion handler
      could still be using them.
    - Fix: free them on the USB queue (`dispatch_sync`); `dp_start` does nothing once its stream is over.
    - Test: repeated rate changes and unplugs mid-stream; coreaudiod's pid stays the same.
    - `66d164d`.
23. **Completions from a stopped stream ran inside the next one.**
    - Cause: they only checked "is a stream running?"; after a quick stop/start a stale one could queue a
      transfer twice.
    - Fix: stream generations.
    - Test: as entry 22.
    - `66d164d`.
24. **A failed start left the interfaces claimed; they were never destroyed.**
    - Fix: one release path (`usb_release_audio`), used by stop and every failure; interfaces destroyed.
    - `66d164d`.
25. **A client streaming through an unplug got silence after the replug; StartIO succeeded with no box.**
    - Cause: the client count survived the unplug, and StartIO returned 0 whether or not streaming started.
    - Fix: reset the count on unplug; StartIO returns an error when the box can't be opened.
    - Test: play in Music, unplug, replug: playback resumes on the SL 2 (the log shows the late StopIO
      ignored and a fresh start).
    - `66d164d`.
26. **Opening at connect could re-open the device, ran inside Initialize, left a stale rate, and failed
    silently at full speed.**
    - Fix: open once and look again for the HID interface; drain the hot-plug iterators on their queue; set
      the rate at connect; check the link speed.
    - Test: replug with nothing playing: one "USB connected", sl2panel shows the driver's rate.
    - `ca22fea`.
27. **Property reads wrote past the caller's buffer.**
    - Cause: `GetPropertyData` ignored `inDataSize`. Also: `OwnedObjects` ignored its class qualifier;
      thread-local storage on the IO thread.
    - Fix: check the size first; clamp arrays, refuse a single value that doesn't fit.
    - Test: a one-ID Streams read returns 4 bytes and leaves the next word untouched; `devprobe` unchanged.
    - `797a7aa`.
28. **`sl2h` replayed commands, mixed up clients and misread replies.**
    - Cause: a read sent the last command written (after `sl2flash`, any read restarted the box); one slot
      for all processes; replies to `0x40`+ not waited for; rejections taken for timeouts; reports drained by
      whichever client read first.
    - Fix: send on write, reply per client, wait for every reply, `0xFF` = refused, a report queue per client.
    - Test: a bare read of `sl2h` returns zeros and changes nothing; `sl2dump` reads the EEPROM intact.
    - `9e53511`.
29. **The `0x37` heartbeat was unnecessary.**
    - Cause: an early belief that the box only passes audio while it flows; the firmware never checks it.
    - Fix: stop sending it (tested: 45 s loopback without it, full level, no glitches).
    - `5490729`.
30. **The zero-timestamp period was below the HAL's documented minimum** (2048 < 10923).
    - Fix: 16384.
    - Test: `restartcheck.sh`, `dptest.sh 60`; no `TimeStampOutOfLine` in coreaudiod's log.
    - `48cfe9f`.
31. **The reported latency was 0.9 ms more than measured.**
    - Cause: both streams added 32 frames on top of the device latency.
    - Fix: input stream latency 0 (130 frames reported vs 123 measured).
    - Test: `rtlat`'s hidden latency vs the reported total (`devprobe`).
    - `73f5784`.

### Connect, status and clients

32. **SL2Api's exported functions didn't match Rane's: Serato's hardware check and thru control broken.**
    - Cause: `SL2_driver_timer` and `SL2_send_hidimsg` had the wrong signatures (and most other exports had
      wrong signatures or return codes), written without Rane's framework to compare against.
    - Fix: every export matches Rane's; the control panel's disconnect event; the latency slider of Rane's
      control panel (`RH_set_buffer_millisecs`; Serato doesn't use it, see Results).
    - Test: `sl2apitest` (the seven functions Serato imports, called as Serato does); Rane's control panel;
      Serato DJ Pro 2.5.5 with turntables (the hardware check passes, Rel/Abs unlock, per-deck thru).
    - `014a0b2`.
33. **`RH_get_all_controls` sent `0x42`, which the firmware doesn't implement.**
    - Fix: the state-dump SysEx, as Rane's does. `7c14d7a`.
34. **SL2Api's firmware versions had the wrong layout, and asked with `0x10`, which no SL box implements**
    (**[read]** none of the three boxes' command tables has it: `docs/SL2-COMMANDS.md` and the SL 3's and SL 4's).
    - Fix: Rane's layouts (`{major, minor, 0, stamp}`, `{1, 10}`) and `0x01`. `7dd60cb`, `494af13`.
35. **The SL 2 stayed in the system's device lists with no box attached.**
    - Fix: the device is listed only while a box is attached (a bootloader-mode box keeps it).
    - Test: unplug: it disappears from Audio MIDI Setup; replug: it returns. `19b09a4`.
36. **The status always reported LINE.**
    - Cause: reports never enabled (`0x36`), note `0x61` misparsed, no state request at open.
    - Test: flip the switch; `sl2panel` follows; also after a replug on PHONO. `69f21fd`.
37. **After a replug, turntables didn't reach the mixer until a stream had run.**
    - Cause: the box powers up with thru on or off depending on a board input; nothing set it at connect.
    - Test: replug with nothing playing; `sl2panel` shows ANALOG THRU. `717c184`.
38. **A refused first open at connect left the decks off thru.**
    - Fix: retry the open for about a second (about 1 connect in 30 is refused at first). `a60bc35`.
39. **The status packet's playback frame count stayed at 0.** `226c7d2`.
40. **`sl2panel phono` / `line` did nothing**: LINE/PHONO is a physical switch. `08cf301`.
41. **`sl2panel` said "driver not loaded" with the box just unplugged.** `3c5b37e`.
42. **Test scripts passed silently against a release build, and the release build forwarded debug commands to
    the box.** `cde1bd7`.
43. **After an unplug and replug, Serato DJ Pro 2.5.5 lost the SL 2 until it was restarted.**
    - Cause: Serato watches USB itself and sends its hardware check about 25 ms after the box appears,
      before the driver has opened the box and listed its device; SL2Api answered 12 (not connected), and
      Serato doesn't retry.
    - Fix: SL2Api waits up to 2 s for the device while the box is in the USB registry and the driver is
      loaded.
    - Test: replug with Serato 2.5.5 open; it picks the box up again (SL2Api's log shows the wait).
      `de68e8d`.
44. **Input waited for capture completions: an 8 ms input safety offset, and a gap on longer stalls.**
    - Cause: captured frames reached the ring only from the completion handler, which can be delivered
      7.6 ms late idle and 12–18 ms late under heavy load, although the data is in memory during its
      microframe.
    - Fix: the early read (ReadInput places arrived packets from the queued buffers, counted by marking
      the buffers), and an input safety offset of 1.5 ms.
    - Test: `make hwtest` "early capture read" *(debug)*: `sl2dbg stall 20` during `sinetest`, no gap and
      the counters clean; `dptest.sh`; `rtlat` at 64 frames
      (≈9.3 ms DVS round trip); `DBG early read` counters *(debug)*.
    - `19669c5`, `ffbe09c`.
45. **A box that didn't answer `0x01` kept the previous box's version in the status.**
    - Cause: `refresh_hw_status` set the version and port status only when the box answered.
    - Fix: both are cleared before the box is asked. Found in review; not observed.
    - Test: replug; `sl2panel` shows the box's own version. `c48eed0`.
46. **The driver treated Rane's bootstrap as a working SL 2.**
    - Cause: the bootstrap enumerates exactly like the firmware (bcdDevice `0x0100`), and opening the box
      cleared boot mode. The status said the firmware was running, connect sent thru (`0x41`, which the
      bootstrap rejects) and the rate, and a StartIO would have tried to stream.
    - Fix: the bootstrap is known by its version (`01 02`): boot mode, no commands at connect beyond the
      status read, no streaming; boot mode after a removal accounts for it. Found in review; not observed.
    - Test: run `sl2flash` on a box in its bootloader and watch `sl2panel` while the bootstrap runs
      ("running Rane's firmware loader (1.02)"). `92d05ac`.
47. **The start-up log line said `SL2Device <private> (<private>)`.**
    - Cause: `%s` in `os_log` is redacted. Fix: `%{public}s`. Test: `log show` after an install. `597fe17`.
48. **A full-speed connection looked like a working box.**
    - Cause: the link speed (`0x0a`) was only logged.
    - Fix: `usb_link` in the status; `sl2panel` and the control panel warn; `hwtest` requires high speed.
    - Test: `sl2panel` shows "USB Link: high speed"; a USB 1.1 hub shows the warning [untested; `docs/TO-TEST.md`]. `5eac987`.
49. **The sample rate went back to 44.1 kHz whenever coreaudiod restarted.**
    - Cause: the driver started at 44.1 kHz, and the HAL doesn't store a device's rate (its settings hold
      the SL 2's volume and mute, not its rate).
    - Fix: the rate is kept in the plug-in's storage and restored at Initialize.
    - Test: 48 kHz in Audio MIDI Setup, `sudo killall coreaudiod`, `sl2panel` shows 48000 Hz. `3de0273`.
50. **Nothing checked thru and the rate after connect, or after the Mac slept.**
    - Cause: `connect_box` set them once. The SL 3's firmware resets both whenever its DSP boots, after
      connect and after a USB resume; the SL 2 keeps both (the test below), so the check is a safeguard.
    - Fix: the settle check (Design, section 6), which logs any correction.
    - Test: `make hwtest`, "after the Mac sleeps"; the log after a sleep shows whether the
      box needed a correction. Seen on an SL 2 at both rates: it kept both (the SL 3's firmware doesn't).
      `19f00ce`.
51. **`sl2flash` would take any blank FX2 for an SL 2, and kept no copy of the EEPROM it replaced.**
    - Fix: a blank FX2 (`04b4:8613`) only with `--blank-fx2`; the whole EEPROM is saved to
      `sl2-eeprom-backup-<date>.bin` before anything is written, and `sl2flash` stops if it can't save it.
    - Test: `sl2flash --force` on a running box writes the backup. `bcedf7f`, `ce5271a`.
52. **The firmware extractor read only the 1.0.1f4 driver, and checked only the header's CRC.**
    - Fix: the images are carved at the offsets of the three known builds (1.0.1f4, 1.0.3f1, 2.0.1f2) and
      checked against their SHA-256; the .pkg, an expanded package, a folder or SL2Api itself is accepted.
    - Test: run it on each driver package. `9ebb50a`.
53. **After a replug mid-stream, both decks came back on thru, and Serato adopted it.**
    - Cause: `connect_box` put both decks on thru at every connect with nothing streaming; the client,
      restarting its stream by itself, takes each deck's thru state from the box first. Seen on an SL 3
      with Serato DJ Pro 2.5.5 (every deck back in THRU, timecode sent to the mixer).
    - Fix: the routing at the unplug is remembered and restored at connect and at the next stream start,
      for a box back within 30 s; thru after all if no stream starts within 5 s.
    - Test: Serato 2.5.5 streaming in REL, unplug and replug: the decks stay in REL (done on an SL 2: Serato
      restarted its stream 0.3 s after the replug, the decks stayed in REL and the music carried on);
      `make hwtest`, "unplug and replug, mid-stream". `00b0418`.

54. **`sl2flash` would write older firmware over newer, and a backup needed a flash.**
    - Cause: it wrote whenever the EEPROM differed from the image. `Firmware-SL2.command` installs 1.10
      (the Scratch Live driver), so on a box updated to 2.00 both offered to "write the firmware".
    - Fix: a running box on a later version than the image is left alone unless `--force`;
      `--backup-only` saves the EEPROM and changes nothing.
    - Test: with 1.10 installed and the box on 2.00, `--dry-run` and a plain run refuse; `--backup-only`
      writes a backup identical to the 2.00 image. `af4baeb`.
55. **A successful flash ended "the box is back but does not answer through the driver".**
    - Cause: after `0x16` sl2flash polled the device ID it found at the start, which leaves the HAL's list
      while the box restarts (entry 35).
    - Fix: the device is looked up again on each poll.
    - Test: `sl2flash --firmware DIR --force` with the 2.00 images ends "done: the box is running firmware 2.00".
      `e817c64`.
56. **The control panel showed driver 1.0.0 with a 1.3.0 build installed.**
    - Cause: `install-sl2.sh` replaced only the binary; the panel reads the bundle's `Info.plist`.
    - Fix: the script installs `plugin/Device-Info.plist` too. Test: `make install`; the panel shows
      1.3.0. `b3d6fa0`.
57. **After a userspace reboot with the box attached, the SL 2 was unusable until replugged.**
    - Cause: the box was configured with its interfaces offered for matching, and its command interface
      is HID-class; the reboot re-ran matching while coreaudiod was down, and macOS's HID driver took it.
      Once that driver had used it, the box also dropped every command on a new pipe (EP1 data toggle).
    - Fix: configure with `matchInterfaces:NO`; if the interface is held, set the configuration again;
      clear EP1's halt at every open (Design, section 6).
    - Test: configure the box with matching from a small tool while the driver is moved aside, then put
      the driver back: it logs "setting the box's configuration again" and the box works. `fceeeba`.
58. **hwtest missed a real Mac sleep.**
    - Cause: it looked for an 8 s jump in the wall clock, and the Mac woke into a DarkWake 8 s after
      sleeping, where processes run again.
    - Fix: the sleep and the full wake are read from `pmset -g log`. `1850b62`.
59. **A second unplug before the stream restarted could put the decks on thru a second after the replug.**
    - Cause: the replug fallbacks were told apart only by a number bumped at a mid-stream unplug, so the
      first replug's fallback was still current after a second unplug and replug.
    - Fix: each replug that restores the routing takes a new number, and every unplug moves it on, so a
      fallback still waiting when the box goes again does nothing (the hardware test found that case: the
      first fix alone let it fire with the box away, and the next replug went to thru). Found in review.
      `4e04600`, `c69b7db`.
    - Test (done on an SL 2): unplug mid-stream, replug, unplug again within 5 s, replug within 30 s of the
      first unplug: "Decks routed as before the unplug" after each replug, and one "No stream restarted"
      line, 5 s after the last.
60. **Any failure to open the HID interface reset the box's configuration.**
    - Cause: the open's error was thrown away, so every failure was taken for another driver holding it.
    - Fix: the configuration is reset only when the interface has a holder (`UsbExclusiveOwner`); the log
      names it and the error. Found in review. `843eb13`.
61. **A restarting box whose new device arrived first kept the driver on the old device.**
    - Cause: the removal closed the open box only if no SL 2 was left attached, and took boot mode from the
      status's version, refreshed only at an open.
    - Fix: the removal closes the device the driver has open if it went, and opens the one attached; boot
      mode from a flag set when the open box answers 1.02. Found in review; not observed. `8b899c6`.
62. **The settle check put a deck back on thru that a client had put on USB on purpose.**
    - Fix: it compares the state dump with the routing the driver last knew, which a client's change
      reaches as a report. Found in review. `88aa514`.
    - Test: `sl2panel usb` with nothing streaming, sleep and wake the Mac: the deck stays on USB.
63. **`sl2flash --dry-run --backup-only` loaded the bootstrap into a box in its bootloader.**
    - Fix: the two options are refused together. Found in review. `deb7a50`.
64. **Playback could be let back in after a stop, and its buffers freed under WriteMix.**
    - Cause: `dp_start` (on g_q) checks the stream generation and only later sets `g_dp_active`; a stop
      between the two had its `dp_stop` undone, and `dp_release` freed the schedule under a WriteMix.
    - Fix: `dp_stop` again inside `usb_release_audio`'s block on g_q, before `dp_release`. `2a7e594`.
65. **A rate change while streaming sent the rate twice.** Fix: only the case with nothing streaming
    sends it separately. `eb2d573`.
66. **One refused HID read stopped every command until a replug; an erroring one spun on g_q.**
    - Fix: a refused enqueue is retried after 100 ms; after an errored read the halt is cleared and the
      next read queued 10 ms later; each error logged once. `0d52ca9`.
67. **A reply arriving as its command timed out could be taken by the next command.**
    - Fix: the match, copy and signal in `hid_read`, and `hid_cmd`'s wait set-up and timeout, under one
      mutex; a reply handed over as the wait ends is taken. `2aa1876`.
68. **The `sl2s` status could be read torn.** Fix: every write to it and the copy returned under one
    lock, never held across a HID command. `2a179d7`.
69. **A StopIO from before an unplug could stop the stream started after the replug.**
    - Fix: clients are counted by ID; a StopIO from one not counted is ignored. `ec45ccd`.
70. **SL2Api waited 2 s per call with a box in its bootloader attached.** Fix: the wait also stops when
    the status says `boot_mode`. `a9f5f18`.
71. **The status struct was written out four times.** Fix: one definition, `plugin/SL2Status.h`.
    `e205f4d`.

Entries 64-71 came from the code review of the SL 3 port, which shares this code; none was seen on the
hardware. Test: `make hwtest` (every one is on the paths it runs).

72. **Every stream began with the end of the previous stream's audio.**
    - Cause: selecting capture's alternate setting 1 makes the box's FX2 reset its endpoint and commit two
      IN packets of its buffer's stale contents (FX2 1.10 `0x19B3–0x19D0`, 2.00 `0x1A21–0x1A3E`), the
      previous stream's last 12 frames. The driver selects it at every stream start, so every stream got
      them; Rane's kext selects it once, when it loads. Rarely, a packet of backed-up data of an odd
      length (26 bytes, 1.6 frames) follows in the same millisecond.
    - Fix: the stream's first capture transfer is discarded, and the timeline placed on the next live
      packet by its bus time. A packet that isn't whole frames within one frame of the rate's frames per
      microframe is treated as errored, in the completion and in the early read (`cap_bytes_live`), as
      Rane's kext resets streaming on a packet outside 5–6 frames at 44.1 kHz or 5–7 at 48 kHz.
    - Found on the SL 4, which shares this code, and confirmed in the SL 2's firmware and Rane's SL 2 kext.
      Measured on an SL 2 (firmware 2.00): 12 frames of the earlier stream's tone in 19 of 20 silent
      streams (3 in one), at both rates.
    - Test: `tools/latency/bin/startcheck "SL 2" 1 1 10` with the loopback cable (in `make hwtest
      ARGS="--loopback"`): "0 of 10". *(debug)* The "odd capture packet" log lines say "discarded at
      stream start", and every stream's `DBG dp result` has sent − captured within 2 frames. With the fix:
      0 of 10 at each rate, sent − captured within 2 frames in 80 streams, the latency unchanged (123
      frames at 44.1 kHz).
    - `c2bf773`, `c3e7d6d`.
73. **`sl2flash --wait` gave up at once when no box was attached.**
    - Cause: it looked the driver's device up once, before the wait, and the driver lists its device only
      while a box is attached.
    - Fix: the device is looked up on each pass of the wait. A box in its bootloader is loaded only once
      the driver lists a device for it, so the bootstrap is never loaded with no driver to talk to it.
    - Test: unplug the box, run `sl2flash --dry-run --wait 30`, plug it in: the dry run reports.
      `ae8414f`, `f0190b7`.
74. **A box left on Rane's bootstrap could get "nothing to do", and stay without audio.**
    - Cause: the bootstrap answers `0x01` (1.02) and enumerates like the running firmware, so it took the
      running path. With the image in the EEPROM already marked bootable (`0x16` written, but the box
      didn't restart), that meant "nothing to do".
    - Fix: whether the box runs the bootstrap is worked out once. It is never "nothing to do": `0x16`
      restarts it. `--backup-only` and a failed write say the box stays on the bootstrap.
    - Test: needs a box on the bootstrap with EEPROM byte 0 = `0xC2`; not run, since only `0x17` and a
      power cycle put a box in its bootloader. `948dbb6`.
75. **A backup that didn't reach the disk could be reported as saved.**
    - Cause: `sl2flash` and `sl2dump` checked `fwrite`'s count, but not `fclose`'s, and nothing flushed or
      synced the file.
    - Fix: `fflush`, `fsync` and `fclose`, each checked; if any fails, nothing is written to the box.
    - Test: on a volume with less than 64 KiB free, both report the failure. `620fbe0`, `dd0860b`.

Entries 73-75 came from a review of the SL 2, SL 3 and SL 4 firmware tools.

76. **The settle check and the unplug handler read the decks' routing without the status lock.**
    - Cause: `g_st.thru` is written under `g_st_lock` (entry 68), but `settle_check` (twice) and
      `on_usb_removed` read it under `g_mutex` only.
    - Fix: those reads take `g_st_lock`, as the SL 4's do. Found in an alignment audit of the three drivers;
      not seen on the hardware (single-byte reads). Test: `make hwtest` (the sleep and replug steps run both).
77. **A second SL 2 in its bootloader stopped the working one streaming.**
    - Cause: streaming (`usb_open_all`), thru and the rate at connect (`connect_box`) and the settle check
      were gated on boot mode, which is set when any attached box needs its firmware, not only when the
      box the driver has open runs Rane's bootstrap. [read]
    - Fix: the three gates test the open box (`g_bootstrap_open`, from its `0x01` version); boot mode
      stays for the status and the device list.
    - Found in the alignment audit of the three drivers (the SL 3 had the same gates; its fix, ported).
    - Test: two SL 2s attached, one in its bootloader (or a device enumerating as `1CC5:0013` at
      bcdDevice `0x0000`): the working one streams, and thru and the rate are set at connect. Not run: it
      needs a second box. With one box, `make hwtest` as before.
    - `8672746`.
78. **`sl2flash` wrote older firmware over a newer build in the EEPROM of a box in its bootloader.**
    - Cause: the downgrade check (entry 54) took the box's version from its answer to `0x01`, and skipped
      the bootstrap, which answers with its own version (1.02). A box in its bootloader whose EEPROM still
      held 2.00 (byte 0 `0xC0`) got the 1.10 images written over it without `--force`.
    - Fix: for a box on the bootstrap, the EEPROM read back is hashed with byte 0 taken as `0xC0` and
      compared with the known builds' EEPROM hashes; a newer known build is left alone unless `--force`.
    - Test: the backup of a box running 2.00, byte 0 set to `0xC0`, hashes to the table's 2.00 entry; a box
      in its bootloader holding 2.00 with the 1.10 images installed is refused. `2fecdad`.
79. **A failed EEPROM backup or dump left a short file under the backup's name, with no reason given.**
    - Cause: `sl2flash` and `sl2dump` printed a fixed message when the write failed, and left the file.
    - Fix: both remove the file they created and print `strerror` with its name.
    - Test: in a read-only directory, "Permission denied" and no file; on a full volume, "No space left on
      device" and no file. `86e312e`.
80. **`sl2flash` lacked the SL 3's and SL 4's flashers' checks.**
    - Cause: the flashers grew separately. `sl4flash` asks for a typed "yes", writes only Rane's known
      image without `--force`, and says whether the box, the driver or the box's answer is missing;
      `sl3flash` checks the IDs in the Rane header.
    - Fix: `sl2flash` does all of these (`--yes`, the known images' and bootstrap's SHA-256 with `--force`,
      header bytes `0x20`-`0x25` = `01 1C C5 00 13 01`), takes `--check` as `sl4flash` does (`--dry-run`
      still works), and keeps the SL 2's values in one block at the top. `Firmware-SL2.command` passes
      `--yes` after its own question.
    - Test: `sl2flash --check` reports the installed images as known; a plain run asks, and `no`, or no
      terminal without `--yes`, leaves the box unchanged; an image with one byte changed and its CRC
      fixed is refused without `--force`. `1cee429`, `7968ca4`, `05ace1a`, `5cb26a4`, `2b2f6e9`, `1ab3e0e`.

Entries 78-80 came from aligning the SL 2's, SL 3's and SL 4's flashers.

81. **SL2Api reported a firmware update and an alternate product ID it never did as done.**
    - Cause: `RH_`/`SL2_set_update_firmware`, `SL2_set_update_firmware_from_embedded` and
      `RH_`/`SL2_set_alt_product_id` were no-ops returning 0. In Rane's SL2Api (1.0.1f4, 1.0.3f1) the
      updates write the firmware and alt-PID sends `0x1a`; Rane's control panel, which calls
      `SL2_set_update_firmware_from_embedded`, takes 0 as success.
    - Fix: none of them sends anything. The updates return 12 (not connected) and log "use sl2flash", and
      alt-PID returns 4 (not done) with a box attached, 12 without, as the SL 4's SL4Api does. Bad handles
      still return 8. `RH_set_update_firmware_from_embedded`, a no-op in Rane's too (0 with a box, 12
      without), now matches Rane's. Serato DJ Pro 2.5.5 looks none of these up.
    - Test: a program that loads this SL2Api build (never Rane's, where these calls really update the box)
      checks each call: 8 with a null handle; with a box, 12 for the updates, 4 for alt-PID, 0 for
      `RH_set_update_firmware_from_embedded`.
82. **A transaction list that crossed a memory page could panic the Mac.**
    - Symptom: a kernel panic in Apple's XHCI driver (`AppleUSBXHCIIsochronousRequest::update`, a write
      fault). It came within seconds of a stream starting, three times in three runs, on macOS 27.0.1, with this
      driver, built from its round-p1 tree.
    - Cause: the playback schedule's transaction lists (8 × 28 = 224 bytes each) were one static array,
      whose position the build fixes.
      - In that build, one list started 0x3f30 into a 16 KiB page, so its last transaction ran onto the
        next page. The kernel faulted writing that transaction's `timeStamp`, at the first bytes of the
        next page [read: the panic reports against the kernelcache, and `nm`].
      - Lists that cross a page with less of the list before the boundary haven't panicked. One rule fits
        every build checked: a list is fatal when 192 bytes or more lie before the boundary [inferred].
      - Any change to the code or data moves the lists, so any build can land on the fatal side. The
        released 1.4.0-1.4.3 builds each had a list crossing a page in the arm64 slice, though not on the
        fatal side, and one on the fatal side in the x86_64 slice (4 KiB pages) [read: `nm` on the
        packaged binaries].
      - The capture lists were `calloc`'ed, so their placement varied from run to run.
    - Fix: every transaction list, playback and capture, is a `TxList`: one 256-byte block, aligned to
      256. 256 divides every page size, so no list crosses one.
    - Found from the panic reports: the process lists showed an SL 2 stream starting at each panic. The
      faulting address then matched this driver's list layout to the byte.
    - Test: `make plugin` runs `tools/check-txlists.sh` (`nm`: `g_dp_tx` and `g_cap_tx` aligned to 256
      bytes in every slice), and `make hwtest` runs it on the installed driver before any stream.
      `2f12e85`.
83. **A transfer could still be queued when a stream's endpoints were removed.**
    - Symptom: none seen. It is a narrow race in the stop path [read].
    - Cause: `cap_submit` and `dp_submit` run on the USB queue. Each checks `stream_live()` and then
      queues its transfer a few microseconds later. The stop moves the generation on and aborts both pipes
      from the HAL's thread. A handler or retry that passed its check just before can therefore queue a
      transfer after the abort has returned. That transfer is still queued when `usb_release_audio`
      selects alternate setting 0 (no endpoints) and destroys the interface.
    - Fix: `usb_release_audio` aborts both pipes, waits for the USB queue, and aborts them again before
      it releases anything. After the wait nothing more is queued, and the second abort takes what was.
    - Found reading the stop path for the analysis of the kernel panics in entry 82 (on the SL 3, whose
      stop path is the same). The race can't explain those panics, which had another cause.
    - Test: a debug build logs, at each stop, the transfers still queued after each abort
      (`dbg_xf_queued`). `tools/stoplog.sh` reads those lines for `tools/latency/restartcheck.sh` and `make
      validate`, by entry 86's rule.
      The race itself can't be produced on demand.
    - `c379c30`.
84. **After a replug mid-stream, or at a client's launch, the decks passed thru for a few hundred ms.**
    - Symptom: an audible burst of the turntables' timecode at the mixer, with Serato DJ Pro 2.5.5: after a
      replug mid-stream, and at every launch. Measured on the SL 4; the SL 2's stop and connect worked the
      same way.
    - Cause, two parts:
      - Serato DJ Pro 2.5.5 stops and restarts its stream at launch and around a reconnect. The driver put
        the decks on thru as soon as the last stream stopped, so each of those stops passed thru until the
        restart: on the SL 4, 131 ms after a replug, 320 ms at a launch, 194 ms around a rate change
        [measured: driver log, 2026-12-03].
      - A box that has just powered up passes thru or not depending on a board input (entry 37) until the
        host routes it. The driver routed it only after all its status queries: on the SL 4, 72 ms after
        it appeared, or 272 ms when the first open was refused [measured].
    - Fix: thru at a stop waits 1 s (`STOP_WAIT_MS`, `thru_restore_later`), and a stream starting or an
      unplug cancels it. A start cancels it only once it routes the decks to USB, so a start that fails
      still gets thru. At connect the routing goes as soon as the box's version is read, before the other
      status queries (`usb_open_hid`). The version read (`hw_read_version`) goes first because only it tells
      Rane's bootstrap from the firmware, and the bootstrap gets no routing (entry 46). The time before the
      box enumerates can't be shortened from the Mac.
    - Found: a booth test of the SL 4 with Serato DJ Pro 2.5.5, and its driver log (the SL 4's entry 12).
    - Test: `make hwtest`, "thru held across a stream restart" (two streams back to back: no thru read in
      between, and one restore logged, after the second). After a replug mid-stream, the driver logs how
      long the routing took ("routed N ms after the box appeared").
    - Commits `c98febe` (the stop wait), `957e3b0` (cancelled only by a start that routes), `eebe7e5` (routing
      at connect), `2849c0b` (the test).
85. **Playback data from a client that wasn't audio reached the box as a full-scale buzz.**
    - Symptom: a harsh buzz at the mixer, with Serato DJ Pro 2.5.5 left running across a rate change. Seen
      on the SL 4, after a change of its SAMPLE RATE switch: the driver's meters read +680 dB. Not seen on
      the SL 2, whose ProcessMix and conversion were the same.
    - Cause: the client wrote values around 1e34 into its outputs, mixed with small ones. The driver took
      every sample as audio: the volume and the meters used them, and the conversion to the box's integer
      samples clipped them to full scale. A NaN, converted to an integer, is undefined in C (full scale on
      Intel).
    - Fix: in ProcessMix, before the volume and the meters, a channel whose samples in that IO buffer
      include one that isn't finite or is beyond +24 dBFS (|x| > 16, `MIX_MAX_AUDIO`) is silenced for the
      buffer (`mix_mute_non_audio`). The whole channel, not just the bad samples: the values under the limit
      would still crackle. Overs up to 16 are a client's real audio and clip as before. The conversion
      (`sample_out`) makes NaN 0. Every build logs one line at stream stop if it muted any ("playback: client
      sent N of M samples that were not audio (muted)"). Both functions are in `plugin/engine/samples.h`.
    - Found: on the SL 4, from its meters and driver log (the SL 4's 625c48e).
    - Test: `make mixtest` (`tools/test-mix.c`, on the host): audio with overs up to 16 untouched; NaN,
      ±Inf and 16.0001 silence only their channel; 1e34 data on outputs 1-2 leaves 3-4 untouched; the
      conversion clips and maps NaN to 0. A client that sends such data on demand isn't available, so it
      isn't tested on the box.
    - `f46a944`.
86. **A stop can find all 192 transfers still queued after the second abort.** Open: what the driver logs to
    tell the two causes apart.
    - Symptom: a debug build's "DBG stop: 192 transfer(s) queued and not completed after the second abort",
      every transfer of the stream (64 capture, 128 playback). Seen on the SL 3, whose stop path is the same:
      once, at the end of dptest's loaded stream at 44.1 kHz; 1 of 212 stops in the SL 3's validation run, and
      1 of about 1,100 across the SL 2's, SL 3's and SL 4's runs. The stop path is the same in v1.4.3. The
      next stop counted 0, so the transfers did complete, later [measured: the SL 3's driver logs].
    - Cause, not yet known. Two candidates:
      - The kernel delivered the aborted transfers' completions to the USB queue late, after the release
        block had run: completion delivery stalls for 5–30 ms whatever the priority (`AGENTS.md`, "Platform
        lessons"). Of that range, 5–11 ms about once a minute was measured here, and up to 30 ms under load is
        other projects' report (`docs/PLATFORM.md`, "Completion latency"); this stop came under dptest's load. The more
        likely, as the next stop counted 0 [inferred].
      - An abort returned early, without aborting. It can't be ruled out: both aborts passed `error:nil`, so
        a refused abort went unseen.
    - Diagnostics, no change to behaviour:
      - Every build logs an abort that returns NO, with its error ("Stop: the capture pipe's first abort
        failed: …"; `usb_abort`). A line there points to the abort; none, with the debug line below, to
        late delivery. After "USB disconnected", a failed abort is expected and means nothing: the box is
        gone ("Unable to abort IO.", `0xE00002F0`, at every unplug mid-stream on the SL 3).
      - A debug build times the transfers still queued when the buffers are released: "DBG stop: the last
        queued transfer completed N ms after the release" once the count reaches 0 (`dbg_xf_done`), or, if
        it hasn't by the next stream's start, "DBG stop: still N transfer(s) queued X ms after the last
        release, at this stream's start". A time within the 5–30 ms stalls fits late delivery. A count still
        there at the next start means the transfers outlived their buffers' release, which entry 83's
        second abort is there to prevent.
    - Found: the SL 3's validation runs, then its trace of the stop path.
    - Test: `make plugin` and `make plugin DEBUG=1`, with 0 warnings, check-txlists and check-kernel-buffers.
      The stop itself can't be produced on demand; the lines are read from the next runs' driver logs
      (`tools/latency/restartcheck.sh`, `make validate`).
    - `tools/stoplog.sh` reads them, for `make validate`'s driver-log check and `tools/latency/restartcheck.sh`
      alike. It fails a failed abort with the box attached, a "still" line, a count after the second abort with
      no completion line before the next stream starts, and a completion later than 30 ms (the top of the stall
      range). A count that drained within 30 ms passes, as a note ("N stop(s) delivered a completion late (max
      X ms), none failed"). A stop with the box gone is exempt from the count rules: with the device gone its
      completions may never arrive, so a count proves nothing. A log without the completion lines fails any
      count, as before. The SL 3's first run with the lines had one such stop: a count of 1,
      completed 0.0 ms after the release, and no failed abort [measured: the SL 3's driver log, 2026-12-09].
    - `269d7c4`.
87. **The audio slipped by one sample, once, when a second box streamed on the same USB bus.**
    - Symptom: at 48 kHz, with another Rane box streaming on the same bus, hwtest's glitch test has 1 glitch and no level drop. A
      stream has one at most, 1.1 to 3.2 s after it starts.
    - Measured, 15 runs of 7 s each [2026-12-17, debug builds but where it says, firmware 2.00]:

      | The SL 2 | Runs with a slip |
      |---|---|
      | by itself, before and after the rest | 0 of 30 |
      | beside the SL 4's `stopstress.sh` | 10 of 15 |
      | beside the SL 4, streaming without a break | 10 of 15 |
      | beside the SL 3's `stopstress.sh` | 1 of 15 |
      | at 44.1 kHz, beside the SL 4's `stopstress.sh` | 0 of 15 |
      | on the released 1.4.6, beside the SL 4's `stopstress.sh` | 11 of 15 |
      | on another USB bus, beside the SL 4's `stopstress.sh` | 0 of 15 |

      So it takes another box on the same bus, and neither stress nor a debug build. In 30 s runs on 2026-12-16 it was 8 of 10
      beside the SL 4's stress, and 0 of 10 without.
    - What it is: one sample of silence put into the box's output; the sine carries on one sample later at the same level [measured:
      32 of 32 recordings]. It is on the playback side: streams with a slip captured no more samples than those without (one
      more would be +2.6 ppm in a run; they are 0.8 ppm lower).
    - Ruled out as a trace of it: the driver's counters. 0 playback packets failed on USB, late 0, resyncs 0, sent − captured within 2
      frames. Note `0x00` isn't one either: no burst comes near a slip, though one sample may be too short for the box to notice.
    - Cause, the one that fits [inferred]: the box's playback runs dry by one sample. With the other box's packets on the bus
      first, the SL 2's arrive later in each microframe: by about 0.4 of a sample for the SL 4's, and 0.2 for the SL 3's
      [calculated]. The driver's balancing (`dp_packet_frames`) lets what the box has in reserve sink by about one sample
      in the first seconds, lowest at about 2 s at 48 kHz [simulated from the driver's own rule], which is when the slips come. The
      added silence then stays as reserve, so it happens once. At 44.1 kHz the same rule reaches its low point in the first half
      second, which `sinetest` doesn't check: a slip there would go unseen.
    - Diagnostics, debug builds only, no change to behaviour: the playback completion counts the packets whose status
      isn't success (`dbg_dp_count`). The result line at stream stop ends "playback packets failed on USB N of M", and
      the first 8 in a stream are logged with their status and time. A count of 0 means the Mac sent every packet. It
      can't show one damaged on the way: isochronous packets aren't acknowledged.
    - Test: `make plugin` before and after the diagnostics gives the same file, byte for byte. A clean stream counts 0.
    - `506b4f3` (the count), `ed8a54c` (the glitch's time and samples).
    - Shown: with one sample fewer in reserve the SL 2 slipped by itself, at 48 kHz: 1 of 10, and with two fewer 3 of 3. With 0, 2,
      4 or 6 more, by itself, none of 36; at 44.1 kHz none at any setting, the first second included [measured: `sl2dbg reserve`,
      2026-12-17].
    - Fix: the box gets two samples more in reserve (`DP_RESERVE`), carried as silence by a stream's first packets; `dp_packet_frames`
      steers sent − captured to it. Each sample plays two samples (0.04 ms) later, and the output latency reported says so.
    - Test: beside the SL 4 streaming at 48 kHz, with `sl2dbg reserve` in turn: 13 of 15 streams slipped as before, 0 of 30 with
      two more [2026-12-17]. `make faulttest` checks a stream's first packets and the latency reported. `sl2dbg reserve <n>`
      still sets n more or fewer than `DP_RESERVE`.

88. **A message from the box that the driver doesn't know left no trace.**
    - Symptom: none seen, which is the fault. Firmware 2.00 can send note `0x00` [read], and nothing would have shown it:
      no log line, and no failed test.
    - Cause: `hid_read` passed over a note it has no use for, and dropped a report that isn't `0x40` as if it were a late
      reply.
    - Fix: each is logged once a connection, in every build: a report of an unknown type that carries the box's own USB
      IDs where a reply has its tag, and an unknown note in a `0x40` report. What clients receive is unchanged. The code
      runs only when the box sends a report, so the audio path is as it was: in the release build only `hid_read`'s
      completion and `usb_open_hid` have different instructions [measured: both slices' disassembly, before and after].
    - Note `0x00` has since been understood: the box's input overran (`input_overrun_note`). The driver logs it in mid-stream
      only, beside its own "ms not captured" for the same gap.
    - Test: hwtest's "no unknown reports from the box" fails on any since the driver started; `make
      kittest` has its parsing. `make reporttest` runs the driver's own code on made-up reports.
89. **On macOS 12 to 15 no stream started.**
    - Symptom: the SL 2 opened, and the first app to play or record through it got nothing (issue #59, macOS 12.7.6, Intel). The
      log, under CoreFoundation and not the driver's own name: "-[IOUSBHostDevice currentMicroframeWithTime:error:]:
      unrecognized selector".
    - Cause: the USB frame clock came from that call alone. Apple's headers for 12.3, 13.3, 14.5 and 15.5 don't have it
      [read]; the newer ones don't say which macOS it is for, so the compiler gives no warning.
    - Fix: the driver asks whether the call is there. Where it isn't, the clock comes from `frameNumberWithTime:`, which gives
      the 1 ms frame's number and the time of the call, anywhere in the frame [measured on macOS 27: 3,900 stream starts]. Used
      as it is, that would be up to 1 ms out; so the driver asks until the number changes, which is the frame's start
      (`fn_edge`). Everything that uses the clock is as it was, and so is the latency it reports. `make plugin` and the tools'
      builds fail on a call that isn't known to be on macOS 12 (`tools/check-macos-calls.sh`).
    - Measured on macOS 12.7.6, on a 2010 MacBook Air (Core 2 Duo), on the USB controller of its keyboard: a call takes 0.008 ms
      (median; 0.011 ms at 99%), and 3,300 frame starts in a row lie within 0.005 ms (99%) of a straight line, with every core
      busy too. The early capture read waits 0.125 ms. A controller that is asleep gives time 0 and a number that doesn't
      change: then there is no clock, and the stream doesn't start.
    - Test: `make faulttest` measures the clock against a stand-in's own frames: at most 0.003 ms out on that Mac. `sl2dbg
      oldclock 1` *(hook)* uses it on any macOS, and the log at the stream's stop says how far it was from
      `currentMicroframeWithTime:`. With a box: `docs/TO-TEST.md`.
90. **An exception from a USB call left the driver locked.**
    - Symptom: after entry 89's exception the driver answered nothing: an unplug went unnoticed, and `sl2panel` hung, until the
      audio system was restarted.
    - Cause: the exception left `StartIO` with `g_mutex` locked, and every other way into the driver waits for it.
    - Fix: every USB call made under `g_mutex` is in `usb_open_hid`, `usb_open_all`, `usb_stop_streaming`, `usb_close_all` or
      `hid_cmd`, and an exception ends there (`usb_guard`): it is logged and the caller gets an error. In the first four the box is
      also closed, and the next use opens it again; in `hid_cmd`, which holds the HID locks, only that command fails. The driver is built with `-fobjc-arc-exceptions`, so the interrupted function's interfaces are
      released too.
    - Not covered: USB calls made in blocks on the USB queue, the completions' re-queues and the clock's frame calls.
      libdispatch ends the process on an exception that leaves a block, so one there would stop the driver's host
      process; every method called there is one `check-macos-calls` finds on macOS 12 (1.5.0 review).
    - Test: `make faulttest`: each of those calls throws in turn, at a stream's start and stop, an unplug, a connect, a rate change
      and a command; the locks are free afterwards and the next stream starts.
91. **On Intel Macs the driver couldn't open the box.**
    - Symptom: "Failed to open IOUSBHostDevice", 0xE00002C7, at every connect (issues #59 and #60).
    - Cause: the box was looked for as an `IOUSBDevice`. On Apple silicon one registry entry answers to that name and to
      `IOUSBHostDevice`; on Intel they are two objects, and IOUSBHost opens only the second [read in the tester's report].
    - Fix: the driver, `sl2flash`, `sl2panel` and SL2Api all look for `IOUSBHostDevice`, and the driver opens only
      `IOUSBHostInterface` children. `scan_attached` too: while it asked for the older entry, it could count a box that had just gone.
    - Test: #59's tester confirmed that a build with the driver's part opens the SL 2 on macOS 12.7.6.
92. **On macOS 12 the audio was full of gaps: an IO cycle skipped about every 46 ms.**
    - Symptom: on macOS 12.7.6 (Intel), once a stream could start (entry 89), an 8 s glitch test had about 600 glitches and 165
      gaps in the input's timestamps. The same Mac's built-in output had none.
    - Cause: `GetZeroTimeStamp` worked the latest period boundary's host time out again at each call, from the line as it was
      by then. `clk_track` changes the line's rate every 2048 captured frames, so the same boundary came back with a host
      time some microseconds off, and macOS 12's HAL then skipped an IO cycle [measured: at each correction]. macOS 27's
      doesn't show it.
    - Fix: a boundary once given keeps its host time (`clk_zero`, `g_zts_*`); the next one is on the corrected line. The line
      and its corrections are unchanged, so what they are there for stays: the timeline doesn't jump (entry 2), follows the
      box's clock (entry 4), and its period is 16384 (entry 30).
    - What it changes for the HAL: a correction reaches it at the next boundary, up to 0.37 s later. Until then its timeline is at
      most 2.3 samples (0.05 ms) from the driver's for a box 105 ppm off, and 5.8 (0.13 ms) for one 300 ppm off, the
      first second included [simulated with `clk_track` itself, against a HAL that holds the nominal rate]. The margins
      are 1.5 ms (input) and 1.0 ms (the write guard).
    - Measured on macOS 12.7.6, the two answers in turn in one build: 101 skipped cycles in 5 s and none, twice each.
    - Test: `make faulttest` asks while the rate is being corrected: each boundary has one host time. It fails on the code
      before. Over 15 min at 44.1 kHz on macOS 12.7.6: no skipped cycle, and a phase error of at most 1.1 samples. On
      macOS 27 hwtest gives the same round trips with either answer, and in 15 min at each rate the phase error is at most
      2.2 samples as the stream starts and 0.7 once settled, with no sample sent late.
93. **After a long USB stall, playback could stay silent.**
    - Symptom: every sample from the apps was counted late, with sent − captured back at 0, and the stream went on. Seen twice on
      macOS 12.7.6: for 33 s, during a minute and a half of stalls of 10 to 200 ms; and from the moment Serato DJ Pro
      2.5.5 opened, after one of 245 ms as its stream started. Another restart of the schedule, or a new stream, ends it.
    - Cause: a stall that runs the 128 ms schedule dry restarts it (`dp_anchor`), and capture restarts too (`cap_submit`), each 8 ms
      ahead. If capture's first frame is the schedule's first or later, its completion brings the silence filled in for the
      whole gap, and `dp_track_capture` counted all of it as captured since the restart. So `dp_packet_frames` sent up to 7
      samples a packet to catch up on audio the box had never been short of. The schedule's positions ran ahead by as
      much, and every write came too late. If capture's first frame comes before the schedule's, nothing is
      counted and nothing happens: so it was on an SL 3 on macOS 27, through 12 restarts with gaps of up to 1.3 s
      [measured: logs of 2026-12-11].
    - Fix: of the filled frames, only those from the restart on count.
    - Not specific to macOS 12: the code is the same everywhere, and in every release since 1.3.0 [read]. On macOS 27 a stall
      aimed at the stream's start (below) silenced 5 of 51 streams with the code before the fix, all 5 whose two restarts
      it fell between; with the fix it fell so in 5 of 51, and none went silent.
    - Checked against the second failure's own numbers: capture came back 8 ms after the schedule's restart, after a gap of 245 ms.
      Counted in full, that is 10,849 samples captured against 397 sent, so 10,452 out; the log has 10,452. Counted from
      the restart it is 397 against 397.
    - And against the first's: the count was 3,792 samples out after a gap of 129 ms, which puts capture's restart 44 ms
      after the schedule's; and the error then shrank at 1/s as the steering has it, 1,621 samples after 0.85 s by
      calculation, 1,638 in the log.
    - Shown on a box: an SL 2 on a Mac with macOS 12.7.6, a 200 ms stall (`sl2dbg stall`'s command) sent 20 to 70 ms after a stream's
      start, 1 ms apart, with the code before the fix and after it in turn in one build, 102 streams each. The stall fell between
      the two restarts in 7 streams with the old code, and all 7 went silent, each as far out as calculated (6,394 to
      6,571 samples); and in 6 with the new, none silent and at most 3 samples out. No other stream went silent.
    - Stalls in mid-stream don't show it: the old code recovered from all 87 restarts forced that way.
    - Test: `make faulttest`, on the driver's own code: after a 124 ms gap, sent and captured stay within 10 samples; without
      the fix they end 5,762 apart.
94. **Serato DJ Pro 2.5.5 opened each deck as the opposite of how it had been left** (issue #56).
    - Symptom: a deck left on INT or REL opened on THRU, and one left on THRU opened on INT or REL, each deck by itself. It looked
      random to somebody who changed the decks between openings.
    - Cause: Serato counts on the box to keep each deck's thru. Rane's driver sends the thru command only when an app asks for it
      [read: its kext], so what Serato set is what it finds when it opens and asks. This driver puts the decks on thru when
      nothing streams and on USB audio when a stream starts. So Serato was told thru for both decks, and about 100 to 180 ms
      later, as its audio started, that they were off it [measured: SL2Api's trace]. Why that turns each deck round is inside
      Serato and not known. It does so when the second message comes before its audio is ready: 10 of the 11 openings
      with both logs, 3 to 21 ms before; the one with it 12 ms after came up right.
    - Fix: SL2Api, inside Serato, first asks the driver for the decks as Serato left them (`kSL2PropAppDecks`, `ask_for_decks`). The
      driver puts them back (`app_decks`), leaves them alone when the stream starts, and notes them when it stops, in the
      plug-in's storage, so over a restart of the Mac too (`app_thru_note`). They go on thru after that, as for any app,
      or if no stream starts within 5 s. SL2Api knows Serato by its identifier, `com.serato.seratodj`: Rane's control
      panel asks the same question, and opening one must not take the turntables off thru. With another app streaming
      already, the decks are in use and stay as they are.
    - Known limit: the decks are noted as the stream stops. A Mac that loses power or crashes in mid-stream opens them as
      they were at the stop before.
    - Test: `make faulttest`, "The decks". With Serato 2.5.5 on macOS 27, the old behaviour and the new in turn, every way of leaving two
      decks: all 5 openings with the new as left, all 4 with the old the opposite.
95. **A short stop of an app's audio took a deck off thru.**
    - Symptom: with a deck put on thru by hand while an app streams, the app stopping and starting again within a second put
      the deck on USB audio, and what played through it went silent.
    - Cause: every stream's start sent both decks to USB audio, also while the thru of the last stop was still waiting, with
      the decks as the DJ had them.
    - Fix: the decks are on thru or in use (`g_decks_set`), and only a start that finds them on thru sets them.
    - Found by: reading (the SL 3's and SL 4's port plans).
    - Test: `make faulttest`, "The decks": a brief stop, a second app, a rate change and a replug each leave a deck on thru.
96. **On a USB 2 controller, every stream's start counted as late input.**
    - Symptom: on a Mac whose USB controller is EHCI (USB 2 only), the status's count of late input grew by one with every stream, however long, with no
      gap in the audio: 20 streams of 1 s and 10 s on macOS 12.7.6, one each [measured: 2026-12-17]. hwtest's "early capture read working"
      failed there on it, and the Control Panel would have told the owner to raise the input safety offset, which doesn't help.
    - Cause: what counted was any read capture couldn't fill, from the stream's first capture on. On such a controller nothing is read
      early, and the stream's first read comes before its input has caught up with it: that read isn't late input, the stream is
      starting.
    - Fix: a read capture can't fill counts only once capture has filled one in this stream (`g_rd_served`). That alone isn't
      enough: entry 141.
    - Test: `make faulttest`, "damaged, missed, late": nothing before capture has caught up, one for a short read after; both fail on
      the code before.
97. **The settle check could undo decks the driver had just set.**
    - Symptom: none seen; found by the code review for 1.5.0 [read]. Serato opening 2 s after the SL 2 is plugged in, or 4 s after the
      Mac wakes, would get every deck on thru for the session: #56 again.
    - Cause: the settle check (entry 50) notes the decks, asks the box for a state dump, and 200 ms later puts the noted decks back if the
      box reports others. It didn't see that the driver had set them itself in between: Serato's decks put back (entry 94), or the thru
      after a stop.
    - Fix: the driver counts its own settings of the decks (`g_thru_sets`, in `set_thru`), and the put-back does nothing if the count has
      moved since the check began.
    - Test: `make faulttest`: Serato asks during the settle check's dump, and its decks stay; it fails on the code before.
98. **On a USB 2 controller, the HAL could keep the 1.5 ms input offset after coreaudiod started with the box attached.**
    - Symptom: none seen on the SL 2: its round trip at 64 frames on the Monterey Mac was 13.3 to 13.7 ms, the 6 ms figure, in every run,
      the one after an install with nothing set up again included. The SL 4 saw it after an install: 8.8 to 9.1 ms, the 1.5 ms figure,
      while its driver logged and reported 6 ms; at 1.5 ms that Mac's input comes too late [measured, 2026-12-17].
    - Cause: the HAL reads the input offset as it sets the device up. When coreaudiod starts with the box attached, that can be before
      the box is open, so before the driver knows it is on a USB 2 controller (`g_late_input`), and it reads 1.5 ms. The driver set the
      device up again only for an open on a later attempt, and compared its own two values, not what the HAL had read.
    - Fix: the driver notes the input offset the HAL last read (`g_hal_safety_us`), and after every open of the box sets the device up
      again if that isn't its choice (`relist_if_hal_stale`). A stream running then puts that off (a device can't be set up again under
      it), so it is tried again once nothing has streamed for a second, where the decks go back on thru: not at the stop itself, as an
      app's brief stop would lose the device. The driver logs when a stream puts it off, as that stream's input has the HAL's offset.
    - Why setting it up again, not a configuration change: a no-op one doesn't have the HAL read the offsets again
      (`docs/PLATFORM.md`, "Platform facts worth knowing"). Whether one that changes the offset does was never measured; testing
      it is for 1.5.1.
    - Test: `make faulttest`: the HAL reads 1.5 ms, the box opens on USB 2, and the HAL then reads 6 ms; with a stream running at the
      open, it reads 6 ms a second after the stream stops. Each fails on the code before.
99. **On a USB 3 controller, a busy Mac missed the SL 2's input for moments: "N ms not captured".**
    - Symptom: #59, a MacBookPro13,2 (Intel, macOS 12.7.6, a USB 3 controller, 1.5 ms offset): over about 20 minutes, input missed 26
      times, gaps of 5 to 108 ms each with note 0x00, in bursts that came with load (`log show`, a video in a browser), audible in REL.
    - Cause: a gap is USB frames with no capture request queued. The driver kept 64 requests of 1 ms queued, each re-queued from its
      own completion, so a completion stall of more than about 60 ms left the next frame passed [inferred: the gaps put the stalls at
      about 60 to 170 ms]. The input safety offset can't cover it: the input was never collected.
    - Fix: 256 requests on a USB 3 (XHCI) controller (`CAP_NXF`), well inside what the xHCI specification allows (isochronous
      transfers up to 895 ms ahead, its section 4.11.2.5, as Linux's `xhci_get_isoc_frame_id()` has it; Apple's driver may take
      less); 64 on an EHCI one (`CAP_NXF_EHCI`), taken then to refuse a request 63 frames ahead (it doesn't: entry 101). A request refused for a
      frame more than 64 ahead (`CAP_FAR`) waits until it is 64 ahead and asks for that frame again, logged once a stream, so a
      controller that takes less keeps what it takes.
    - Test: `make faulttest`: 256 requests queued, those a stand-in refuses as too far ahead asked for once more and taken; 64 on
      EHCI; it fails on the code before. On a box: `sl2dbg stall 100` and `150` during a stream, a gap before, none after.
      Run on an SL 2 on a USB 3 controller, 2026-12-18: 48 and 99 ms lost before, none after.
100. **On a USB 3 controller, a stall over about 110 ms still broke the output, and left Serato's REL playing late for good.**
    - Symptom: #59's Serato DVS test (run B), with capture already 256 deep (entry 99):
      stalls of 130, 150 and 165 ms gave output dropouts of 30, 49 and 65 ms, and Serato's track in REL then played 20, 40 and 57 ms
      late for the rest of the run [measured, 2026-12-18, recorded on a second box].
    - Cause: the playback schedule held 128 ms, so a longer stall emptied it and it restarted (`dp_anchor`), passing over the
      positions of the frames that got nothing. The driver keeps time through that: with a plain player instead of Serato, stalls of
      150, 165 and 130 ms passed over 41, 53 and 15 ms and the output came back on time (offsets within 0.1 ms) [measured]. The
      lasting delay is Serato's own response to the output's gap, so the cure is not to have the gap.
    - Fix: 256 transfers on a USB 3 (XHCI) controller (`DP_SLOTS`), the depth capture has there, and 128 on EHCI (`DP_SLOTS_EHCI`),
      what is known to work there. A slot whose request is refused for a frame more than 128 ahead (`DP_FAR`) gives the frame back,
      with its packet sizing as it was, and stays out for the stream, logged once: the schedule keeps within what the controller
      takes, with no frame left without a transfer.
    - Test: `make faulttest`: 256 slots; with a stand-in refusing playback more than 150 frames ahead, 143 taken and 113 left out
      once, the frames and their positions in a row; 128 on EHCI; it fails on the code before.
    - Shown on a box (2026-12-18, this Mac, the SL 2 through 1 hub): a plain player through the stalls of 150, 165 and 130 ms, no
      dropout and no restart; the DVS test's run B under Serato in REL, no dropout at any of its 8 stalls and every offset within
      0.5 ms, where the 128 ms schedule gave the dropouts and delays above.
101. **On a USB 2 controller, a stream's stop could log "Capture enqueue refused … 63 ahead", and hwtest's restarts failed on it.**
    - Symptom: on the 2010 MacBook Air (EHCI, macOS 12.7.6), 7 such lines in 143 streams; hwtest's "restarts" failed when one fell
      in its streams.
    - Cause: the stop turns the stream off (`g_io_running`), then aborts the pipes; a capture completion already running re-queued
      its request into that window, and the abort refused it. Every refusal came in the last 0.06 to 0.11 s of its stream; "63
      ahead" was just a steady-state request's distance [measured]. Not a limit of the controller: with debug hooks it took capture
      96 and 256 deep and playback 256 deep, refusing nothing, and refused frames fell evenly over the frame counter's cycles.
    - Fix: a request refused once the stream has stopped is the stop's own: capture and playback return without a word.
    - Test: on the Air, hwtest's restarts with no such line: so it was on 2026-12-18, at both rates. The debug hooks 0xF0,
      0xF1 and 0xFC (d84bb04) set the next stream's depths and lead for experiments like this.
102. **On a USB 2 controller, a stall over about 120 ms still broke the output.**
    - Symptom: on the 2010 MacBook Air (EHCI), playback held 128 ms there (entry 100), so a longer stall emptied it.
    - Cause: 128 and capture's 64 were kept for EHCI as all that was known to work, and for refusals later explained as the stop's
      own (entry 101).
    - Fix: 256 for both on every controller (`DP_SLOTS`, `CAP_NXF`); the far-ahead guards (`DP_FAR`, `CAP_FAR`) stay for a
      controller that takes less. Shown first on the Air with debug hooks: 6 streams at 256 and 256, no refusal and no glitch;
      3 with a 150 ms stall, no playback restart and nothing unscheduled, the input late as silence (no early read on EHCI).
    - Test: `make faulttest`: 256 for both on EHCI too; on the Air, the short check. With a debug build there,
      2026-12-18, all 83 streams started with 256 queued.
103. **A period boundary could still get two host times, when `GetZeroTimeStamp` ran as the clock's line changed.**
    - Symptom: none seen; found by reading (1.5.0 review). The condition entry 92 fixes, which on macOS 12 skips an IO
      cycle.
    - Cause: `clk_zero` checked the sequence lock, then read the time. A `clk_set` in between took its own, later time, stored
      the boundary at that time on the old line as given (N), and changed the line; the reader's time could then be past
      boundary N+1, which it returned with the old line's host time, and every later call worked N+1 out on the new line.
      It needs a boundary (every 16384 frames) to fall in those few instructions, so it is very rare [inferred].
    - Fix: the time is read inside the checked section, before the sequence is read again: a `clk_set` that takes its time
      after the reader's changes the sequence first, so the reader tries again.
    - Test: both builds, `make faulttest` (its zero-timestamp checks run from one thread, so they can't make the race).
104. **On a USB 2 controller, the status said the early read was "not judged yet" until a stream had captured for a second.**
    - Symptom: `sl2panel status` and the diagnostic showed "Early Read: not judged yet" on an EHCI controller after
      every connect and every change of the input safety offset, and for good with an app that only plays (1.5.0
      review).
    - Cause: the driver knows at open that the early read isn't possible there (`g_late_input`), but only `early_read_judge`,
      after a second of capture, stored that (`EARLY_NONE`); a connect and a new offset setting stored "not judged".
    - Fix: the open stores `EARLY_NONE` when it finds an EHCI controller, and a new offset setting keeps it there.
    - Test: `make faulttest`: on EHCI, a new setting leaves the state "not possible"; on another controller, "not judged" until
      the next stream.
105. **A HID read that completed after its pipe's abort threw could read through a released buffer.**
    - Symptom: none seen; found by reading (1.5.0 review). The driver's host process would crash.
    - Cause: `hid_read`'s completion read `g_hbuf_in` first and checked that its pipe was still the open one after. When
      `abortWithError:` throws, `usb_fault` releases the HID side with the read still queued, and a report from the box then
      completes it: a NULL buffer, or the next connection's.
    - Fix: the completion returns first if it was aborted or its pipe is no longer the open one, before it reads anything.
    - Test: `make faulttest`: the stand-in completes the HID read queued before an unplug whose abort or destroy throws, with a
      report; on the code before, a segmentation fault.
106. **A failed store of Serato's decks was silent and never tried again.**
    - Symptom: none seen; found by reading (1.5.0 review). After a restart, Serato's decks would come up from
      an older stored value with no trace why.
    - Cause: `app_thru_note` noted the decks in memory, then ignored `WriteToStorage`'s result; the next stop saw no change and
      wrote nothing.
    - Fix: a failed write is logged once and tried again at the next stop, the decks changed or not (`g_app_thru_unsaved`).
    - Test: `make faulttest`: a stand-in store that fails, then works: the value is stored at the next stop.
107. **On a USB 2 controller, an input safety offset kept from an older version went unremarked, and the status said it allowed for the missing early read.**
    - Symptom: none seen; found by reading (1.5.0 review). 1.4.x stored its
      offset whether or not anyone chose it (hwtest's offset test put 1.5 ms back), and a stored offset comes before the
      driver's own. On a USB 2 Mac that means 1.5 ms, not 6, with no early read, while `sl2panel status` said "the input safety
      offset allows for it" and the Control Panel said nothing.
    - Fix: the Control Panel warns when the early read isn't possible and the offset is under the driver's own, naming it;
      `sl2panel status` marks an offset that is a setting, with the driver's own beside it, and says "use an input safety
      offset of N ms" instead of "allows for it" when it is under it.
    - Test: `make controlpaneltest`: the warning on USB 2 at 1.5 ms, none at 6 ms, and the one for an early read that doesn't
      work. On a box (the Air): `sl2panel safety 1.5`, then the status.
108. **On macOS 12 to 15, a frame start overdue and not found was looked for again at every completion, each look holding the USB queue up to a frame.**
    - Symptom: none seen; found by reading (1.5.0 review). On a loaded Mac, where the looks are interrupted, the USB
      queue would spend much of its time looking, while it also delivers the audio completions.
    - Cause: after 500 ms with none found (`FN_OVERDUE_MS`), `dp_ref_from_frames` waits up to 1.3 ms for the next; one not found,
      or too wide to use, left nothing to say it had just been tried, and the next completion, often in the same millisecond,
      looked again.
    - Fix: after an overdue look that finds none it can use, the next waits `FN_RETRY_MS` (2 ms).
    - Not changed: the stream's first reference isn't held to `FN_WIDTH_MS` if none is found as tight (entry 145); whether the
      Air's frame starts are ever all that wide is entry 89's open measurement (`sl2dbg oldclock`'s counts there).
    - Test: `make faulttest`: with the frame number stuck after an overdue look, the next 5 completions ask for it 0 times, one
      after 2 ms does.
109. **Each time the device was added to the HAL's list, the driver told the HAL its DeviceIsAlive had changed, before the HAL knew the device.**
    - Symptom: [inferred for the SL 2] one "PropertiesChanged: the object is not valid" line in coreaudiod's log at each
      connect and each set-up-again, an error-looking line in every diagnostic. No audio effect. [measured on the
      Sixty-series driver, which has the same code: macOS 27.0.1.]
    - Cause: `notify_device_list_changed` sent `kAudioDevicePropertyDeviceIsAlive` on the device whichever way the list
      changed; while the device is being added the HAL hasn't set it up, so it has no such object.
    - Fix: DeviceIsAlive only when the device leaves the list (`device_published()` false); the plug-in's device list
      and owned objects change both ways, as before. The Sixty-series driver's fix, carried over.
    - Test: `make faulttest`: the stand-in HAL counts DeviceIsAlive by whether the device was listed; after the device is set
      up again, once while unlisted and never while listed (on the code before, FAIL). On a box: replug with coreaudiod's log
      open, no "the object is not valid".
110. **A removal waited for the driver's lock just to learn which device the driver had open.**
    - Symptom: [inferred] a USB removal on the hot-plug queue waits while a HAL thread holds `g_mutex`, up to about a
      second when a box being opened doesn't answer its commands (9 commands of up to 150 ms each). The close and the
      HAL's notification wait with it. No case seen on a box.
    - Cause: `on_usb_removed` took `g_mutex` to read `g_dev`'s service, retained it, and compared each terminated service
      with it.
    - Fix: the open device's registry entry ID is stored when it is opened (`g_dev_regid`) and cleared when it closes,
      before the connection is marked closed; a removal compares each terminated service's ID with it, with no lock
      (`open_device_removed`, shared). The SL 3 driver's form, carried over to the four.
    - Test: `make faulttest`: the stand-in's services have a registry ID; the open device's removal is known by it, another
      device's isn't, and none is when nothing is open; the close clears it (on the code before, the first FAIL). On a box:
      unplug while streaming and while idle, the log says "disconnected" and the box reopens on replug.
111. **An open that failed after its HID pipes left the box looking open, and mute to commands.**
    - Symptom: [read; no case seen on a box] after a HID buffer allocation failed, every later open returned at once, so
      no buffer was allocated, no read queued and no status read: every command failed until an unplug.
    - Cause: `usb_open_hid_do` took the box for open when the device, the HID interface and both pipes were there; the
      buffers come after the pipes.
    - Fix: the box is open only once the open has got to the end (`g_hw_connected`). An open that failed part way is
      undone, and the next starts from scratch (entry 138). Found by the four drivers' lifecycle comparison (the same code
      in all four).
    - Test: `make faulttest`: each of the stand-in's two buffer allocations fails in turn (nil); the open fails, and the
      next allocates both, queues the read and marks the box connected.
112. **Retries and settle checks ran against whichever box was attached by then, and a settle check could open one.**
    - Symptom: [read; no case seen on a box] after an unplug and a replug within 2 s, the first connection's settle check
      ran against the second, and its retries, if it was still retrying, ran beside the second's. A settle check on a box
      that wasn't open (after a fault, say) opened it, without the routing an open at connect sends, and without a relist
      check.
    - Cause: `connect_box`'s retries and `settle_check` checked only that a box was present; `settle_box` opened the box
      with `usb_ensure_hid`.
    - Fix: each connection has a number (`g_conn_gen`), counted up by each arrival and by the reopen of a restarted
      box; the retries, the settle check after connecting, its state dump's follow-up and the one after a wake carry
      the number of the connection they are for, and do nothing for another. The settle check runs only on a box that
      is open. Found by the four drivers' lifecycle comparison (the same code in all four).
    - Test: `make faulttest`: with a newer connection started, a settle check for the older sends nothing and its retry
      opens nothing; for the current one it runs; on a box attached and not open it opens nothing (on the code before, the
      settle check opened it).
113. **A stream could start on a box being unplugged.**
    - Symptom: [read; no case seen on a box] a client's StartIO between an unplug's notification and its close opened the
      departing box's interfaces and queued transfers on it; the close then stopped that stream and recorded it for a
      resume.
    - Cause: `on_usb_removed` cleared `g_box_present` before taking `g_mutex`, and `StartIO` never checked it: it opened
      whatever box was still open, or could be found.
    - Fix: the unplug clears `g_box_present` under `g_mutex`, and `StartIO` refuses (`kAudioHardwareNotRunningError`)
      when it is false, so a stream either starts before the unplug, which stops it, or not at all. Found by the four
      drivers' lifecycle comparison (the same code in all four).
    - Test: `make faulttest`: with a stand-in box open but `g_box_present` false, StartIO is refused and opens nothing; with
      it true again a stream starts (on the code before, the stream started).
114. **The device was listed before the box was open, and after a refused first open, with the last connection's input safety offset.**
    - Symptom: [read; no case seen on a box] the HAL could read the device in its list from the moment a box arrived,
      before it was open; when the first open was refused (about 1 connect in 30), the HAL was told the device was there
      and set it up with the input safety offset of the previous connection's controller, then had to be set up again
      after the retry opened the box.
    - Cause: `on_usb_added` set `g_box_present`, which lists the device, before `connect_box`, and told the HAL after the
      first try whatever its result.
    - Fix: a box running its firmware is listed once its first open has settled (`g_box_settled`): when `connect_box`
      opened it, or after its last try. `hal_sync` tells the HAL whenever the listing differs from what it was last
      told (`g_hal_listed`, noted in `notify_device_list_changed` before the HAL is told; it was the SL 4's alone, for
      its rate following, and is now the four drivers'). A box in its bootloader is listed at arrival, as before.
    - Test: `make faulttest`: a try that fails with one left tells the HAL nothing and lists nothing; the next, which
      opens the box, lists it and tells the HAL once; a last try that fails lists it once too (on the code before, no
      notification: the arrival sent it).
115. **A box that restarted while streaming left its clients on a dead stream, and its new device's arrival sent commands to the old one.**
    - Symptom: [read; no case seen on a box] when a box restarts, its new USB device can arrive before the old one is
      removed. The arrival then routed the decks and set the rate through the old device's pipes (each command timing
      out), and the removal closed the old device and opened the new one without telling the HAL: the device stayed
      listed, its clients' stream had ended with the old device, and nothing told them to start again.
    - Cause: `on_usb_added` ran `connect_box` for any arrival, and `connect_box` found the old device still open; the
      removal's reopen kept the device listed throughout, so no notification was sent.
    - Fix: an arrival while a device is open (`g_dev_regid`) sends nothing and waits; the old device's removal opens
      the new one as a new connection (`connection_begin`, which the arrival uses too) and, if clients were streaming,
      sets the device up again (`relist_device`), so the HAL tells them and they start again.
    - Test: `make faulttest`: with a stand-in box open, a new device's arrival sends no command and starts no
      connection (on the code before, the routing went to the open box). The removal's half needs a device still
      attached, which the stand-in can't report: on a box, restart it while streaming (`docs/TO-TEST.md`).
116. **After a replug, the offset the HAL had read for the previous setup was compared with the new one's.**
    - Symptom: [inferred; no case seen on a box] after the box moved between a USB 2 and a USB 3 port, the relist check after
      its open could find the HAL's last read (for the old setup) different from the driver's choice, and set the device
      up again for nothing, or skip one it needed until the next idle second.
    - Cause: `g_hal_safety_us`, the offset the HAL last read, was kept across the device leaving the list.
    - Fix: `notify_device_list_changed` forgets it (-1: not read) when it tells the HAL the device has left the list;
      the HAL reads it again when it sets the device up. Found by the four drivers' lifecycle comparison (the same
      code in all four).
    - Test: `make faulttest`: after an unplug the offset read is forgotten, and the relist check after it does nothing (on
      the code before, the old read was kept).
117. **A box arriving with its firmware cleared boot mode while another, in its bootloader, was still attached.**
    - Symptom: [read; no case seen on a box] with a box in its bootloader attached, a second box running its firmware
      arriving set the status's `boot_mode` to 0 until the next removal, so the firmware tools couldn't see the box
      needing its firmware.
    - Cause: `on_usb_added` set `g_boot_mode` false for every arrival with firmware.
    - Fix: the arrival leaves boot mode as it is; each removal works it out again from what is still attached
      (`scan_attached`), which covers every way out of boot mode (the bootloader's device going, or Rane's
      bootstrap's). Found by the four drivers' lifecycle comparison (the same code in all four).
    - Test: `make faulttest`: with boot mode on, a box with firmware arriving leaves it on (on the code before, FAIL).
118. **A device with the box's IDs and an unexpected bcdDevice was listed as a box that never opened.**
    - Symptom: [read; no case seen on a box] a device with the SL 2's vendor and product IDs and a bcdDevice other than
      0x0100 or 0x0000 (or none readable) was taken for the box running its firmware: listed, then ten failed opens, as
      the open takes only 0x0100.
    - Cause: the arrival and the scan of what is attached counted anything that wasn't the bootloader as the firmware;
      the open had its own, narrower, test.
    - Fix: one classifier, `svc_kind`: 0x0100 the firmware, 0x0000 the bootloader, anything else neither
      (`SVC_UNKNOWN`, a kind of its own, so a driver that matches other devices too never logs those as the box), left
      alone and logged at its arrival (one that can't be read, as 0xffff). It isn't read again: macOS publishes it before
      it announces the box (`docs/PLATFORM.md`). The arrival, the scan and the open (`find_box_service`, now shared) all
      use it. Found by the four drivers' lifecycle comparison (the SL 2's, the SL 4's and the Sixty-series').
    - Test: `make faulttest`: the stand-in's bcdDevice is set: 0x0100 is the firmware, 0x0000 the bootloader, 0x1234 and
      none are neither, and an arrival of one is left alone (on the code before, it was listed).

119. **SL2Api gave every client one handle, and told no client the box's port when it opened.**
    - Symptom: [read; no case seen] with two clients of SL2Api in one process (each process loads its own copy, so
      not Serato and a control panel), a callback one set replaced the other's (one static handle and one set of
      callbacks), and closing one handle counted for both. A client that opened with the box attached got no port-status callback until the box
      went or came, where Rane's SL2Api calls it at connect with the box's answer to 0x45.
    - Cause: SL2Api was written apart from the SL 4's and Sixty's, which follow Rane's design (a client per open, its
      callbacks its own, 0x45 at connect); the SL 2's took the one-handle shortcut and a port status of its own,
      `{1, 0}` without asking.
    - Fix: SL2Api on the shared Api core (`tools/RaneApiCore.inc.m`): a handle per open (a counter from 1), callbacks
      per handle, `0x45` at connect and in `RH_get_usb_port_status`, mapped as Rane's (`[5]` 0 is port 1, `[6]` set is
      a computer on the other). The core asks `0x13` only for a framework whose Rane original does (the SL 4's and the
      Sixty's), as Rane's does there; SL2Api never sends it, as Rane's SL2Api never did, so the SL 2's refusal of
      `0x13` can't turn into `{0, 0}`, which Serato reads as no box. SL2Api's exported symbols are unchanged. Found by
      the four drivers' commonality review and Rane's SL2Api disassembly.
    - Test: `make apicoretest`: two handles get their callbacks apart; `{1, 0}` at connect after `0x45`, with no
      `0x13`; `{1, 2}` with a computer on the other port; a report reaches each handle once; the box going and coming;
      closing. Built with `CMD_BOOT_DEVICE`, as the frameworks that ask it: `0x13` answered gives `0x45`'s `{1, 0}`, a
      boot device port 1, and a refusal `{0, 0}`, as Rane's. Serato DJ Pro 2.5.5 on the box: still to run
      (`docs/TO-TEST.md`).
120. **SL2Api exported seven functions no Rane SL2Api has.**
    - Symptom: none seen. SL2Api exported `RH_open_private` and `RH_private_last_connection_error` by C names (Rane's
      exports them only by their C++ names), `SL2_is_boot_device`, `SL2_send_bridge_packet`,
      `SL2_set_bridgepacket_callback`, `SL2_set_samplerate_callback` (a sample-rate callback of its own) and
      `SL2_set_samplerate(int)` by its C++ name, all beside Rane's 63. A name Rane's doesn't export can also be exported
      by another framework in the same process.
    - Cause: SL2Api had them from its first version, and nothing called them: no Rane SL2Api, 1.0.1f4
      to 2.0.1f2, exports them [read: `nm -gU`], Serato DJ Pro 2.5.5 looks up seven others, and none of this
      driver's tools uses them.
    - Fix: they and the sample-rate callback are gone. `make api` checks every slice's exports against Rane's 2.0.1f2
      (`tools/api-exports/SL2Api.txt`, `tools/check-api-exports.sh`, the Sixty's check, now shared): each of Rane's
      names, and no other. The driver's `0x4F` rate event stays: `sl2panel` reads it.
    - Test: `make api` ends "SL2Api exports Rane's 63 names (x86_64,arm64)"; with a name left out of the list, it
      fails on that name. `make apicoretest` PASS.
121. **The samples were converted by code of each driver's own, in four forms.**
    - Symptom: none: the same conversions, written four times over (the SL 2's and SL 4's word for word, the SL 3's
      and the Sixty's by their formats), so a fix to one reached the others only by hand.
    - Fix: `plugin/engine/samples.h`, shared, replaces the conversions in each driver and its mix header: the box's
      `<BOX>Mix.h` sets `SAMPLE_FORMAT` (S32: the SL 2 and SL 4; S24: the SL 3; F32: the Sixty), and the header gives
      `sample_out`, `cap_frame_to_float` and `cap_frame_to_float_live`, chosen when the driver is built. Every
      conversion keeps its arithmetic. check-package's check 19 covers `plugin/engine/*.h` too. Found by
      comparing the four drivers' sources.
    - Test: `make mixtest`: each format's clipping and known samples, and -1 to 1 out and back within two 24-bit
      steps, the early reader's conversion the same; built in the SL 3's and the Sixty's formats too, PASS. The
      driver's code before and after (`otool -tV`, both slices): the same arithmetic instructions; registers, order
      and address loads differ.
122. **A firmware that answered the bootstrap's version would have been taken for the bootstrap.**
    - Symptom: none seen. The driver took any box answering `0x01` with 1.02 (the SL 2) or 2.25 (the SL 3) for Rane's
      RAM-loaded bootstrap: boot mode, and no audio.
    - Cause: `version_is_loader` compared the version only. The bootstrap also answers its own build stamp (`0x01`'s
      `[7..10]`: the SL 2's `0x4D252003`, the SL 3's `0x4AD8F353`; docs/SL2-COMMANDS.md, "`0x01` version"), which no
      firmware shares. Found by the bug review of the shared model code (12-24).
    - Fix: each row's `bootstrap_stamp`; `hw_read_version` reads the stamp, and a box is the bootstrap only if version
      and stamp both match. It makes the update path's own recognition exact.
    - Test: `make faulttest`, the SL 2's row: 1.02 with the stamp is the bootstrap; 1.02 with the firmware's stamp, or
      none, isn't; 1.10 and 2.00 aren't.
123. **A box opened by a HAL thread before its arrival ran was never connected, nor any box after it.**
    - Symptom: none seen; the window is narrow. With a box's arrival held up on the hot-plug queue, a client's
      passthrough command (Serato, the panel, the flasher's version poll), a rate change or a configuration change opened
      the box from a HAL thread. Its arrival then waited for that device's removal as for an old one's: the device was
      never listed, and after the unplug every later arrival waited the same way, until coreaudiod restarted.
    - Cause: the open searched for a box whenever none was open, whether or not the hot-plug queue had begun a
      connection; and `on_usb_added` deferred on any open device, without comparing its registry entry ID with the
      arriving one's. Found by the lifecycle bug review (12-24), with a probe.
    - Fix: `find_box_service` returns nothing until the hot-plug queue has begun a connection (`g_box_present`), so only
      it starts one; `on_usb_added` defers only for another device than the open one, and leaves the open one alone when
      it is already connected (the old one's removal came first and opened it).
    - Test: `make faulttest`: a box asked for before its arrival is neither searched for nor opened; the arrival of the
      device that is open connects it if it wasn't, and does nothing if it was. Both fail before. The "new device while
      the old one is open" case now tests the comparison (its two IDs differ).
124. **A box unplugged during a relist: the HAL was told the device left a second time.**
    - Symptom: none heard. Unplugged within the half second a relist takes (after a connect on USB 2, a safety-offset
      change, or a restart while streaming), the HAL got a second DeviceList change, and an IsAlive change for a device it
      had already dropped (the "object is not valid" case `notify_device_list_changed` avoids); the log said "Device set
      up again" for a device that wasn't.
    - Cause: the relist's delayed block told the HAL unconditionally. Found by the lifecycle bug review (12-24), with
      a probe.
    - Fix: the block ends with `hal_sync()`, which tells the HAL only if the listing changed (and applies the offset when
      it lists the device), and logs "set up again" only if the device is listed.
    - Test: `make faulttest`: a box unplugged during a relist, the HAL told once (fails before); and a box that restarts
      while streaming, the device out at once and back half a second later, its clients counted from zero.
125. **While a restarted box's new device waited, the old connection's settle check still talked to the old device.**
    - Symptom: none seen. With the new device's arrival first and the old one's removal later, a settle check queued at
      the old connect (+2 s) or at a wake (+4 s) falling between them sent HID commands to the dead device, each waiting
      out its timeout under `g_mutex` on the hot-plug queue, which delayed the removal and with it the new device's open.
    - Cause: the arrival that defers didn't end the old connection, so its queued work still passed the connection
      number check. Found by the lifecycle bug review (12-24), with a probe.
    - Fix: the deferral moves `g_conn_gen` on, which ends the old connection's queued work; the removal starts the next
      connection as before. Commands from HAL threads (the passthrough) can still reach the old device until its removal;
      they are bounded by their timeouts.
    - Test: `make faulttest`: the old connection's settle check sends nothing once the new device waits (fails before).
126. **A restarted box's waiting device was never connected if something else closed the old one first.**
    - Symptom: none seen. With a restarted box's new device waiting for the old one's removal, a USB error that closed
      the old device first (`usb_fault`) left that removal not "ours": nothing was reopened. The box stayed listed but
      closed, with no connect-time setup (idle routing, rate) and no settle check, until a StartIO or a passthrough command
      opened it.
    - Cause: only the removal of the device that was open opened the waiting one. Found by the lifecycle bug review
      (12-24), with a probe.
    - Fix: the deferral keeps the connection number it ended and the old device's registry entry ID
      (`g_waiting_gen`, `g_waiting_old`); while no connection has started since, a removal that finds the old device no
      longer open opens the new one. Not keyed on "present and nothing open" alone, which any USB removal on the Mac
      would meet after a box that failed all its tries.
    - Test: `make faulttest`: the old device closed by a USB error, its removal still opens the new one (fails before).
127. **A client's deck change the box didn't report was undone at Serato's next launch, or after a replug (seen on the SL 3).**
    - Symptom: on a box that doesn't report a client's deck command (the SL 3 on firmware 2.31: no `0x39` for a
      `0x33`), the DJ's deck choice in Serato was put back as it had been at Serato's next launch, or when the cable
      was knocked mid-stream and the box came back. An SL 2 reports every deck change while its reports are on, so it
      would take a lost report.
    - Cause: `app_thru_note` (how Serato left its decks) and `box_leaving` (the routing to put back after a replug)
      read the status's `thru`, which follows the box's reports only. Found by the decks review (12-24).
    - Fix: both read `g_routing_known`: what the driver set, what a client set through it (`deck_catch`), and the box's
      reports where those are the routing. The status still shows only what the box reported. One path for every box: the
      driver's own knowledge, not a branch for old firmware.
    - Test: `make faulttest`: a client's deck change the box doesn't report is kept as Serato's and put back after a
      replug (fails before, on the SL 2 and the SL 3). The deck cases' "the DJ sets the decks" step is now a client's
      command through the driver, then the box's report.
128. **The driver noted decks as set that the box hadn't taken.**
    - Symptom: none seen; it could happen on an SL 2. A deck command that timed out or was refused (the SL 4's `0xFE`
      with its Hidi queue full, a box still starting up) was noted as done: the status showed a routing the box never
      confirmed, the log said "Analogue thru restored" or "Serato's decks put back", and Serato's kept decks and a
      replug's resume copied it.
    - Cause: `deck_write` ignored `hid_cmd`'s result, and `set_thru` returned true whatever happened. Found by the
      decks review (12-24).
    - Fix: `deck_write` returns whether the box took the deck; `set_thru` notes only the decks it took, and if any wasn't,
      returns false and marks the decks owed. Owed decks, the two-port box's unanswered `0x45` until now, are kept on every
      box, and the settle check sets them.
    - Test: `make faulttest`: deck commands the box doesn't take leave the known routing and the status as they were, are
      owed, and are set by the settle check (fails before). The fault harness's stand-in now takes deck commands as the box
      does (their tag back), and refuses them on request (`decks_refused`).
129. **Decks owed to Serato while idle were dropped by the settle check, and its stream then got every deck on USB.**
    - Symptom: none seen; on an SL 2 it would take deck commands that fail. Serato asked for its decks and the box
      didn't take them (on the SL 4, `0x45` unanswered just after connecting); the settle check that followed, before
      Serato's stream started, put every deck on thru and dropped Serato's claim; its stream then put every deck on
      USB: the Serato 2.5.5 inversion `app_decks` exists to prevent.
    - Cause: with nothing streaming, the settle check paid owed decks by running the idle routing again, whatever they
      had been owed for. Found by the decks review (12-24).
    - Fix: the settle check sets the owed decks as they were asked for, streaming or not; a later setting replaces them, so
      they are always the latest.
    - Test: `make faulttest`: Serato's decks owed while idle are set by the settle check as Serato's, and its stream keeps
      them (fails before).
130. **Owed decks were tried again only by the settle check, so decks owed after it were never set.**
    - Symptom: none seen; on an SL 2 it would take deck commands that fail. Decks the box didn't take (or, on the
      SL 4, `0x45` unanswered) at a stream's start long after the connect stayed on thru for the whole stream, with
      timecode to the mixer; at a stop, they stayed on USB with nothing streaming. Decks owed to Serato as it asked
      waited for the settle check even once its stream had started.
    - Cause: the settle check runs 2 s after a connect and 4 s after a wake, and nothing else tried owed decks again.
      Found by the decks review (12-24).
    - Fix: owed decks are tried again 500 ms later, up to four times, for as long as no other setting has been made and the
      box is the same connection (`owed_retry_later`); and a stream's start sets decks owed to it (Serato's). The settle
      check stays as a backstop.
    - Test: `make faulttest`: Serato's owed decks are set as its stream starts, and a stream's owed decks within a second
      (fails before). The SL 4's case for an unanswered `0x45` as Serato asks now expects its stream's start to set them.
131. **A box with two ports: a computer that left the other port unannounced was never noticed (SL 4 only).**
    - Symptom: none seen; the SL 4 only. If the box's `0x46` (the other computer gone) reached this Mac while its reports
      were off (asleep, or before the settle check turned them on again), `port_b` kept saying a computer was there: the
      decks stayed on USB with no DJ, the status showed a phantom second computer, and Serato's decks weren't noted.
    - Cause: only the `0x46` report led to `other_computer_left`, and nothing asked `0x45` again. Found by the decks
      review (12-24).
    - Fix: the settle check asks who is on the ports (`ports_ask`, which `set_thru` uses too); a computer gone from the
      other port is handled as if the `0x46` had come. Asked after the check has counted the reports, so a report it
      triggers counts for the decks' read-back.
    - Test: `make faulttest` (the SL 4's build): a computer gone from the other port unannounced is noticed by the settle
      check, and the decks go back on thru (fails before). The SL 2's code is unchanged (no second port).
132. **Serato's stream starting more than 5 s after it asked for its decks got every deck on USB.**
    - Symptom: none seen; the gap between Serato's asking and its stream isn't measured (a slow launch or library load).
      The decks went back on thru after 5 s, Serato's claim was dropped, and its stream then put every deck on USB, the
      Serato 2.5.5 inversion `app_decks` exists to prevent, for any deck Serato had left on thru.
    - Cause: the claim lasted only the 5 s wait; the stream's start didn't know whose stream it was. Found by the
      decks review (12-24).
    - Fix: the right hold is Serato's own stream. The driver keeps the device's clients with their processes
      (AddDeviceClient, RemoveDeviceClient; `deck_client_added`), and the process that asked (`app_decks`, from the
      property write's process ID). The decks still go back on thru after 5 s, so turntables reach the mixer while Serato
      loads; when that process's stream starts, it gets its own decks, however late; another app's stream gets USB audio;
      the claim ends with the process's last client.
    - Test: `make faulttest`: Serato's stream starting long after it asked gets its own decks; another app's stream after the
      same wait gets USB audio; once Serato's process has gone, nothing is kept (fails before).
133. **A closed Api handle's callback could still run after its close returned.**
    - Symptom: none seen. The Api core calls each handle's callbacks on its poll queue from a copy of the open handles; a
      handle closed meanwhile, on the client's own thread, still had its callback called after `RH_close` returned. A
      client that freed what its callback reaches on close (on quitting, or switching device) would crash.
    - Cause: `close_handle` didn't wait for the poll queue. Rane's library has the same window, wider (it walks its
      client map with no lock while its close erases from it): not a regression, but it breaks "no handle used after
      close". Found by the Api core review (12-24), with a harness.
    - Fix: `close_handle` waits for the poll queue (`dispatch_sync`), unless called from it (a callback closing a handle):
      every block on the queue is a `POLL_Q_BLOCK`, which notes its thread. Written with calls known on macOS 12
      (`pthread_self`), and as a macro, not a function returning a block (that would need `objc_retainBlock`).
    - Test: `make apicoretest`: a handle closed while another's callback runs gets none of its callbacks once its close has
      returned (fails before).
134. **SL2Api's return codes for a refused reply, `RH_is_boot_device` and `RH_close` differed from Rane's.**
    - Symptom: none seen; Serato DJ Pro 2.5.5 checks `SL2_driver_timer` only for non-zero and imports none of the others.
      The docs said every export matched Rane's in its return codes, which wasn't true.
    - Cause: `RH_driver_timer`, `RH_get_port_speed`, `RH_get_firmware_version` and `SL2_get_sample_rate` checked the
      reply's command themselves and returned 4 on a mismatch, where Rane's `SendHidRequestInternal` gives 11;
      `RH_is_boot_device` answered 0 with "not a boot device", where Rane's asks 0x13, which the SL 2 refuses (11);
      and `RH_close` returned 8 for an unknown handle, where Rane's returns nothing. Found by the Api core review
      (12-24), from Rane's disassembly.
    - Fix: the four go through `hid_command` (11 for a reply of another command); `RH_is_boot_device` returns 11 without
      sending 0x13; `RH_close` and `SL2_close` are void. `RH_send_hidimsg` keeps 4: Rane's sends it to its kernel extension
      and never compares the reply's command.
    - Test: `make apicoretest`: a refused reply is 11 for the four, and `RH_is_boot_device` is 11 with nothing sent (fails
      before); closing is checked by the handle's calls being refused after it. `sl2apitest` (with a box) checks
      `SL2_close` the same way.
135. **With a box attached that the driver never opened, every Api call waited 2 s.**
    - Symptom: none seen. If the driver can't open an attached box (macOS refuses the open, or something else holds it),
      every command, `is_connected` (SL 4, Sixty) and Serato's deck request waited the full 2 s for it before returning 12:
      a client calling on its main thread would stall 2 s a call.
    - Cause: `ready_hal_device` waits up to `READY_WAIT_MS` for the driver to open a box that has just arrived, and
      nothing remembered that the wait for this same arrival had timed out. Found by the Api core review (12-24).
    - Fix: the registry entry ID of the box whose wait timed out is kept (`g_ready_timed_out`); calls for the same
      arrival don't wait again, and a new arrival (a new entry ID) is waited for again.
    - Test: `make apicoretest`: a box the driver doesn't open is waited for once, not again for the same arrival, and again
      for a new one (fails before).
136. **One failed status read told the Api's clients the box had gone; a reply a little late gave them no port.**
    - Symptom: none seen on a box. The Api core polled the driver every 15 ms and took any poll that didn't find the box
      open (the status read failing once, the device list changing, coreaudiod restarting, the driver closing and
      opening the box again) for the box gone: every client got `{0, 0}`, then a fresh connect, as if it had been
      unplugged. And a `0x45` unanswered at connect gave `{0, 0}` for good.
    - Cause: "gone" came from the driver's status, not from the USB device; Rane's libraries say it only when IOKit
      says the device has gone. Found by the Api core review (12-24); Ben: "gone should really mean gone", by the
      right mechanism, not a debounce of the wrong one.
    - Fix: no polling. IOKit's notifications for the box's USB device (arrival, removal: the only "gone", and only for
      the device the clients were told of, by its registry entry ID, which the status now carries); the driver tells
      the HAL when its queue or status changes (`prop_notify`), and the core listens to both and to the device list,
      moving its listeners to the device as the list changes and reading the queue as it does. Every event is handled
      on the core's queue (`EVENT_Q_BLOCK`). The connect sequence runs once for each device the driver opens, asked
      again for a command without a reply, up to 10 times; a different device open first says "gone" for the old one.
    - Test: `make apicoretest` (both builds): a failed status read and a reopen of the same device tell nothing; only
      the told device's removal is "gone"; a restart's new device first gives `{0, 0}` then its port; the listeners
      follow a list change and read what was queued meanwhile; `0x45` asked again, and `{0, 0}` after 10; a handle
      closed in the `{0, 0}` callback from IOKit doesn't deadlock; nothing asked with no handle open. Mutations of the
      core (any removal "gone", no retry, no queue read at a list change, no "gone" before another device, blocks that
      don't note their thread) each fail a case or the run. On a box: `tools/lifecycle.sh` (its listen step) and
      Serato DJ Pro 2.5.5, still to run (`docs/TO-TEST.md`).
137. **A deck switched by hand could be switched back by the driver's own paths.**
    - Symptom: none seen on a box; each window is short. A deck the DJ switched through a client (Serato, `sl2panel thru`
      or `usb`) went back to how the driver had it:
      - when switched in the settle check's wait for the box's state, 200 ms, 2 s after a connect and 4 s after a wake;
      - when switched before an owed retry, up to 2 s after the box refused a setting;
      - when switched between a replug mid-stream and its stream's restart, up to 5 s.
    - Cause: a client's command updated only the routing the driver knows (`deck_catch`), and three automatic paths keep
      their own copy of the decks and write it back. The settle check compares the status with its copy from before its
      wait, and a setting by hand didn't count as one made meanwhile (`g_thru_sets`). The owed retries put back
      `g_owed_thru`. A replug's restart puts back `g_resume_thru`. Ben's rule: "First onto the stream and last dj off the
      stream are the only times modes are set or reset automatically. All other settings are manual." Found by the
      fresh-eyes probe of the thru property's plan (12-25), as the property would have the same gaps.
    - Fix: one place for a setting by hand, `deck_manual`, which `deck_catch` calls. It updates every copy: the routing
      the driver knows, the owed decks, a replug's decks and the settle check's count of settings.
    - Test: `make reporttest` (shared `tools/test-reports.inc.m`, every SL), each through `deck_catch`: a deck set by hand
      during the settle check's wait, before the owed retry, and before a replug's stream restarts is kept (each fails
      before, on the SL 2, SL 3 and SL 4). Release driver: only `deck_catch` changes (otool, both slices).
138. **A USB call refused as the box was opened was ignored, and the box taken for open.**
    - Symptom: [read; no case seen on a box] a refused halt clear or first read was passed over: the open went on, no reply
      could arrive, and the box counted as connected with no version, serial or status. A refused configuration or pipe
      ended the open with no line in the log. And after a refused try at taking the HID interface back from another driver,
      the driver didn't try again until a replug.
    - Cause: the results of `configureWithValue:` and `clearStallWithError:` weren't read; a refused first read was left to
      the retry that serves an open box (entry 66), 100 ms later; and `g_hid_reconfigured` was set before the
      configuration was. An open that failed kept its HID interface for the next try, which can't work on an interface
      that has gone (setting the configuration again ends the interfaces open on it).
    - Fix: a refused step ends the open, with a line in the log saying which. Once the HID interface is open,
      `usb_open_hid` then undoes it all (`usb_release_hid`), and the next try, 100 ms later at connect, starts from scratch.
      While that interface is still to come, the device is kept, as before. The box's firmware accepts a halt clear on
      any endpoint [read: its disassembly], so checking the result refuses no working box. A read refused later, on an
      open box, is still tried again. Found by DJTTN, in a patch for the SL 4 driver; the same code in all four.
    - Test: `make faulttest`, where the stand-in now refuses calls as well as throwing: each pipe, halt clear and buffer and
      the first read refused in turn; a refused configuration, then a HID interface that appears late; and an interface
      held by another driver with the configuration refused (each fails on the code before).
139. **A refused streaming setting was logged as "Failed to open Isoch pipes".**
    - Symptom: [read; no case seen on a box] when macOS or the box refused an audio interface's alternate setting 1, which
      has the isochronous endpoint, the stream didn't start and the log said only that. Which interface it was, and that
      the setting was refused rather than the endpoint missing, was lost.
    - Cause: the results of `selectAlternateSetting:` weren't read; the pipe asked for next wasn't there.
    - Fix: `open_isoch_pipe` selects the setting and opens the pipe, and logs which of the two failed, on which interface.
      As before, the audio interfaces are let go and the box stays open. Found by DJTTN, in the same patch as entry
      138's.
    - Test: `make faulttest`: the playback and the capture setting refused in turn: StartIO fails, the log names the
      interface, and the next stream starts on the same open box (fails before).
140. **Input damaged on the way was counted as late, and missed input as both.**
    - Symptom: [read; not seen on a box] with a poor cable, plug, port or hub, some of the input's packets arrive damaged.
      The driver put silence in their place, as it should, and said nothing of them: a release build logged nothing. If
      ReadInput had wanted the frames by then, the status counted late input, and the Control Panel advised a longer input
      safety offset, which can't help. Missed input counted as late too, many times over, as each IO cycle counted.
    - Cause: the count was of ReadInput's symptom, a read it couldn't fill, not of what caused it.
    - Fix: each fault is counted by its cause, late, missed or damaged, at most once a second each
      (`plugin/engine/capture-faults.inc.m`; "Input that goes wrong is counted by its cause", above). The Mac's own
      controller errors count as missed. A stream with failed packets logs one line at its stop, with their statuses.
    - Test: `make faulttest`, "damaged, missed, late": each cause alone counts only itself, a mix counts each, constant faults
      count once a second, and an unplug, a stream's start and another stream's short read count nothing (fails before). On a
      box: `sl2dbg errpkts 20` *(hook)* makes packets damaged, `sl2dbg lose 50` *(hook)* missed ones.
141. **On a USB 2 controller, a stream's start still counted as late input.**
    - Symptom: on the 2010 MacBook Air (EHCI, macOS 12.7.6), hwtest's "early capture read working" failed with input
      late once in its 3 s. In 47 streams there, every one of the 26 with IO buffers of 32 to 128 frames counted one at its start,
      and 12 of the 21 with larger ones, at both rates [measured, 2027-01-01]. The Control Panel would have told the owner to
      raise the input safety offset, which doesn't help.
    - Cause: once about 9 ms of input has come, `dp_start` queues playback's 256 slots on the queue that handles capture's
      completions. That took about 25 ms there, with the count of captured frames standing still. Nothing is read early on such
      a controller, so a read in that time comes up short. Entry 96's guard had opened on a read just before it, which capture
      could fill. What the HAL gets is silence, next to the silence each stream starts with.
    - Fix: the guard (`g_rd_served`) opens only on a read capture can fill once playback has started (`g_dp_started`). The start
      still takes as long: only the count changes.
    - On a USB 3 controller, filling the slots took 5 to 16 ms, and the early read covered it: of 288 streams, only the 6 in the
      tests that hold input up or turn the early read off had any late [measured, 2027-01-01, a debug build].
    - Test: `make faulttest`, "late input: a stream whose playback hasn't started yet": a short read before playback has started,
      and one just after, count nothing (both fail on the code before); one after capture has caught up counts. On a box: hwtest's
      "early capture read working" on a Mac with a USB 2 controller.
142. **On a USB 2 controller, input had gaps about every 5.5 s while the Control Panel was open.**
    - Symptom: on the 2010 MacBook Air (EHCI, macOS 12.7.6), 12 of 13 runs of 30 s with the SL 2 Control Panel open
      had 3 to 16 gaps, and none of 8 with it closed had any [measured, 2027-01-01]; 1.5.0 the same. Input Late went up with them,
      and each new count had the panel draw its window again, which made the next gap.
    - Cause: ReadInput waited for the completion handler there, and the handler was started up to about 30 ms late while the
      panel drew its window. The USB side was on time: in all 488 late reads traced, the kernel had already finished every
      packet wanted. The early read was off there because the marks gave wrong lengths: the rest of a packet's last 64-byte
      block is written with it, and where its bytes could be traced they were audio of earlier packets.
    - Fix: on such a controller ReadInput reads the packets the kernel has finished, by the kernel's count (`cap_frames_ready`). A
      packet with no count yet, an error, or a sample that still has its mark is left to the completion. The 6 ms offset and the
      latency are as they were. If over 5% of the transfers read early turn out different at their completion, in a stream's
      first second or so, the driver logs it and reads nothing early until the box is connected again (`g_er_off`).
    - On every controller: a request's packets start with the status `kIOReturnInvalid`, which Apple's header says the kernel
      sets anyway, so a count seen before its status is left to the completion; and a packet whose count isn't whole frames is
      too, as the completion fills it with silence.
    - Test: `make faulttest`, "on a USB 2 controller, the packets the kernel has finished are read before their completion, by its
      count" (it fails on the code before), and the checks after it, and "the early read judged there". On a box: hwtest's "early capture read" *(debug)* on a Mac with
      a USB 2 controller, and `sinetest` with the Control Panel open.
143. **On a USB 2 controller, a stream's second capture transfer could be counted wrong, and too much audio was sent.**
    - Symptom: on the SL 4, at 96 kHz on the 2010 MacBook Air (EHCI, macOS 12.7.6), one stream was silent from 0.56 to 1.97 s
      after it began, in 45 that were checked [measured, 2027-01-01]. On the SL 2, one stream there in 453 that day logged the same
      sign of it, "assumption broken: 168 of 94840 samples had a non-zero pad byte", at 48 kHz: six full packets that were
      never written. Nothing recorded its output, so whether it went silent isn't known. It has been heard on the SL 4 alone;
      for the other drivers it comes from the code, and from the stand-in in `make faulttest`.
    - Cause: macOS finished the stream's second transfer about 0.05 ms into its 1 ms, by its own time stamp, where the earliest
      otherwise was 0.84 ms. Its first packet had failed (`kIOReturnOverrun`), and the seven still to come were given as good and
      full, though six still held only the driver's mark [measured on the SL 4]. Why isn't known. Two faults in what the driver
      did with them:
      - the failed packet was filled and counted, though the timeline starts at the first good one after it: 6 samples too many at 48 kHz;
      - the full packets were counted as audio: a sample too many each (at 44.1 kHz a full packet isn't live audio, so
        they weren't).

      With both, the clock read up to 900 ppm fast and 13 samples too many were sent, about the two packets that the box's
      playback buffer holds [measured in `make faulttest`].
    - Fix: `plugin/engine/capture-start.inc.m`, shared: a stream starts from the first transfer, after the one always discarded,
      that is whole, and packets before the timeline's start aren't counted ("A stream's first capture transfer", above). Such a
      stream's input and output start 1 ms later; a normal one's don't change.
    - The drivers' own check, `cap_packet_written`, is the early read's: every pad byte 0 on the SL 2 and SL 4, no sample
      still its template on the SL 3, no top byte `0xFF` on the Sixty-series.
    - Later in a stream such a transfer would still be counted as before. None has been seen there. That would need another
      check on the SL 3, where a loud sample can match its template by chance: at a start that costs 1 ms, later it would silence a packet.
    - Test: `make faulttest`, "a stream's start" and the six cases after it, at both rates.
144. **Unplugging the box could crash the driver, on macOS 12 to 14.**
    - Symptom: on the SL 3, on the 2010 MacBook Air (macOS 12.7.6), the driver's process ended by SIGSEGV as the box lost
      contact, in `hid_cmd`'s copy into the command buffer: once as a stream started, and once, in a test that unplugs the box,
      in a client's command [both 2027-01-02]. macOS starts the driver again. The code was the same in the four drivers.
    - Cause: the memory of an `ioDataWithCapacity:` buffer is the kernel's, mapped into the process. On macOS 12 to 14 the
      kernel's side of IOUSBHost keeps that mapping itself and removes it as the box's entry stops, whoever still holds the
      object [read in Apple's kernel, 12.6 to 14.6.1]. From then until the driver has closed the box, `bytes` points at nothing. A
      check beforehand can't help: the box can go between the check and the use. From macOS 15 the mapping is the
      process's, and stays until the connection is closed [read in 15.0 to 27.2].
    - Every use was open to it, each shown in the stand-in: a command, a report's completion, capture's completion, early
      read and next request, and playback's write and next request.
    - Fix: `plugin/engine/io-buffer.inc.m`, shared: the driver maps each buffer's pages a second time (`mach_vm_remap`) and reads
      and writes only through that. That mapping holds the memory, so after the box has gone a write goes to memory nobody
      reads, and the request after it is refused. On that MacBook Air, with the SL 3, the box's answer to a USB request was read
      through such a mapping, which kept its contents once the buffer was let go of; mapping as many buffers as a stream
      has took 4.8 ms [measured, 2027-01-02].
    - With it: `usb_fault` waits for WriteMix again (`dp_stop`) before it lets go of the playback buffers. Without that, a stop
      whose aborts throw just as playback starts let go of them under it.
    - Not covered: the moment between a buffer being given and its second mapping being made. macOS normally refuses the mapping
      then, and the open fails with a line in the log.
    - Test: `make faulttest`: "the box goes …" at a buffer, a command and in mid-stream (on the code before, each access
      ends the test by a signal), "a stream maps each of its USB buffers once", and "a stop whose aborts throw, as playback
      starts". And the box gone at each USB call in turn, before it and after it, in eight things the driver does, and back or not: nothing
      crashes, hangs or stays locked, and the box that is back opens and streams. On a box: unplug it while streaming and while idle, with a client sending commands, on macOS 12 to 14.
145. **On macOS 12 to 15, a stream could fail to start on a very busy Mac.**
    - Symptom: none seen on a box. In `make faulttest` on an overloaded Mac, StartIO now and then failed, with "macOS's USB frame
      number didn't change within 4 ms" in the log. It had changed: the driver had missed it.
    - Cause: the stream's first clock reference took three looks for a frame's start, of 1.3 ms each (`dp_ref_from_frames`). Where the
      thread loses its turn in all three, for about 1 ms or more each time, it sees the number go up by two or more and can't say when,
      and the stream was refused.
    - Fix: it looks on while the number changes between looks, for 500 ms at most (`FN_FIRST_MS`), until three frame starts are
      found within `FN_WIDTH_MS`, and else takes the tightest it has. A number that stays the same for 50 ms (`FN_STILL_MS`) is refused.
      Each refusal has its own line in the log. With nothing in the way a start takes as long as before: three frames.
    - `g_mutex` is held meanwhile, as through the whole of a stream's start: another app's start or stop, a command, a status
      read and the hot-plug queue (an unplug, a wake) wait for it. Audio doesn't: no stream runs, and it isn't on the USB queue.
    - Test: `make faulttest`: a start whose first looks each miss the change (refused on the code before), with every call held up by
      1.4 ms, and with one held up by 80 ms; the clock with every call held up by 0.3 ms; and both refusals.

## Testing

`make hwtest` runs the hardware tests in one go, in the order that needs the fewest physical steps, and
ends with a PASS / FAIL / SKIP summary (`ARGS="--loopback"` with the loopback cable in). It covers the
status, SL2Api as Serato calls it, rate switching, the input safety offset setting, the early capture
read working (no cable needed); at each rate, set in turn: restarts, no stale audio at stream start,
glitches (idle and loaded), IO buffer sizes from 32 to 512 frames, the capture packet sizes, the early
capture read and the fault hooks; then the output volume and mute (and that they survive a replug), the
level meters, the LINE/PHONO report, thru and the box's rate after the Mac sleeps, and unplug and replug while
idle and mid-stream.

The tools are in `tools/latency/` (build them with `make latency`). Its README covers the loopback setup,
what each tool does and the expected results. The main ones:

| Tool | What it does |
|---|---|
| `rtlat` | Round-trip latency through a loopback cable: hidden latency and estimated DVS round trip |
| `sinetest` | Plays a continuous 997 Hz sine through the loopback for N seconds. Flags any break in the sine recurrence (dropout, repeat, skip) and any drop in level |
| `dptest.sh` | `sinetest` for N s idle, then under `memload` (one thread per core, copying over buffers far larger than the cache), with the driver's counters (debug build) and the load applied in GB/s; PASS/FAIL |
| `restartcheck.sh` | Three streams in a row; each must start cleanly and find its clicks; PASS/FAIL |
| `sl2dbg` | Debug build only: stall the USB queue, error capture packets |

`tools/install-sl2.sh` (run by `make install`) installs a build into the installed driver bundle (the
release package must be installed first) and restarts coreaudiod and the processes that go stale.
`--api` also installs a built SL2Api into `SL2Api.framework`, saving the previous one, which
`--restore-api` puts back.

**Debug build.** `make plugin DEBUG=1` defines `SL2_DEBUG`, which the driver passes on as `ENGINE_DEBUG`, the switch its code tests, and which compiles in the streaming diagnostics
(counters, the capture timing histogram, the WriteMix calling-pattern check) and the debug commands
(`sl2dbg`). A plain `make plugin` builds none of it, refuses every debug command, and logs only: driver
start, connect and disconnect, bootloader mode, opens that needed a retry, stream start and stop, sample-rate
changes, capture gaps, refusals and errors. Both builds play through the deep schedule.

**Superseded code, kept in history.** The shallow-queue playback path is in the history up to `c30df0d`,
selectable there with `sl2h` 0xF4 in a debug build, along with its queue-size command (0xF0) and sweep
scripts. The late-write experiment is in `d470c7e`, and the workloop / real-time attempts are in `10c1d87`.
Each was removed from the tip in its own commit.

**Driver counters.** The debug build logs `DBG dp` every ~2 s and a result line at stream stop. They should read:
- `late 0`;
- `unscheduled` flat after start-up;
- `enqueue refused 0`;
- `resyncs 0`;
- `playback packets failed on USB 0` of those completed (the result line only);
- sent − captured within ±2 of the reserve, 2;
- `rewritten samples 0`;
- `capture packet errors` rarely above 0;
- `DBG capture packet sizes` (at stream stop): 5 and 6 frames at 44.1 kHz, 6 at 48 kHz, `not live: 0`, and
  `pad byte not 0: 0` of the samples captured;
- `DBG early read`: `completion found 0 different`, `SILENCE (not captured yet) 0`, and a least margin
  above 0.5 ms (at the 1.5 ms input safety offset).

**Debug commands** (`tools/latency/bin/sl2dbg`, handled by the driver, never sent to the box):
- `stall <ms>`: hold the USB queue once, as a completion-delivery stall would. A stall shorter than the
  capture queue (about 250 ms) loses nothing; a longer one leaves
  a gap and a "not captured" line.
- `errpkts <n>`: treat the next n capture packets as damaged on the way (silence, and at the stream's stop the line with the
  packets that failed).
- `capdepth <n>`, `caplead <n>`, `playdepth <n>`: the next streams' capture requests in flight, how far ahead the first is,
  and the playback transfers queued (0: the driver's own), for finding a controller's limits (bug catalogue entry 101). The debug build
  logs each capture refusal with how far ahead it was, the requests in flight and how late the completion before it was handled.
- `lose <ms>`: the next capture request skips that many USB frames, so that much input is missed as after a long stall (the
  "not captured" line, silence, Input Missed), with playback and the USB queue untouched. The gap comes where the capture
  queue ends, its depth later.
- `noearly 1|0`: switch the early capture read off (on), as on a Mac where it can't work: the next
  stream judges it not working.

## Still open

- **A new input safety offset without the device leaving the list.** Today the driver takes the device out of the
  device list for half a second (`relist_device`), which an app holding it idle sees as the device going away. A debug
  build can use a configuration change instead (`sl2dbg cfgsafety 1`: `RequestDeviceConfigurationChange` with its own
  action, the offset applied in `PerformDeviceConfigurationChange`). The test, on a box: with a debug build and
  `cfgsafety 1`, `sl2panel safety 4` with an app holding the device idle; the log must say "the HAL read the input
  safety offset: 4.0 ms" with no device list change, the app must keep the device, and in a stream after it the `DBG early read` lines' least margin must be
  about 3.6 ms, not about 1.1 ms (the margin is the offset the HAL uses less about 0.35 ms idle; `rtlat`'s estimate
  can't tell, as it adds the offset the driver reports). If it passes, the release build changes over to it.
- The output side (2 ms safety offset + 1.5 ms output latency) is set by the 1 ms write guard and 1 ms
  transfers; shorter transfers or a smaller guard might save up to ~1 ms [untested].

[early-read]: early-read.html
