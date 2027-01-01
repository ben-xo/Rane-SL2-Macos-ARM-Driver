# What macOS does with any box: CoreAudio's HAL and IOUSBHost

What the four Rane drivers learned about macOS itself, whichever box is attached. What is true of one box is in its
driver's own docs. It all came from the work on the SL 2's driver; a figure measured only on an SL 2 says so. A new
fact goes here if the Mac decides it, and in the engine doc if the box does.

## The HAL timeline

- A HAL plug-in does not push audio on its own schedule. The HAL drives IO and keeps a sample timeline.
- The plug-in's `GetZeroTimeStamp` tells the HAL which host time corresponds to which sample, in periods
  (16384 samples here; `AudioServerPlugIn.h` requires at least 10923).
- The HAL expects successive answers to lie on a straight line. If one falls off it, the HAL logs
  `clockResetReason: TimeStampOutOfLine` and resets its clock, which is an audible gap.
- WriteMix gives the driver output audio for timeline positions; ReadInput asks for input at timeline positions.

## Completion latency

- USB completions are delivered on a dispatch queue in the driver's process. The kernel can hold them before
  any thread is woken: stalls of 5–11 ms about once a minute were measured on an SL 2, and other
  projects report up to 30 ms under load.
- Real-time scheduling cannot be obtained for those threads from user space. `thread_policy_set` is refused
  on GCD threads with `KERN_POLICY_STATIC`, and joining a CoreAudio workgroup is refused for non-real-time
  threads. Even real-time threads see the same delays, because the delay comes before wake-up.
- Any design that must react to a completion within a few ms will drop out under some conditions.

## What a failed input packet's status means

Each packet of an isochronous transfer has a status of its own. The transfer's status stays `kIOReturnSuccess` whatever
its packets had, so only the packets tell [read: macOS 27.2.1's USB controller drivers, `AppleUSBXHCI` and `AppleUSBEHCI`.
Other versions weren't checked, and no damaged packet has been seen on a box].

| Status | USB 3 controller (xHCI) | USB 2 controller (EHCI) |
|---|---|---|
| `kIOReturnNotResponding` `0xe00002ed` | **damaged on the way**: a transaction error | not used for a packet |
| `kIOReturnUnderrun` `0xe00002e7` | not used for a packet | **damaged on the way**: a transaction error |
| `kIOReturnOverrun` `0xe00002e8` | more data than was asked for | the same |
| `kIOReturnIOError` `0xe00002ca` | the Mac's own: its memory couldn't keep up | the same |
| `kIOReturnNoResources` `0xe00002be` | the Mac's own: the packet's time passed before the controller got to it | not used for a packet |
| `kIOReturnIsoTooOld` `0xe00002ee` | not used for a packet | the Mac's own: the packet was never run |
| `kIOReturnAborted` `0xe00002eb` | the request was taken back | not checked |
| `kIOReturnInternalError` `0xe00002c9` | anything else | not checked |

A transaction error is data that failed its check, or an answer that never came [from memory of the xHCI and EHCI
specifications; not looked up]. USB doesn't send an isochronous packet again, so it is gone. An unplug can
fail the requests still queued with the same status as damage, as the box no longer answers [inferred; not measured]:
only a good packet after it tells the two apart.

## Platform facts worth knowing

- Real-time priority for USB completion threads is not available from user space, and would not help anyway.
- Completion delivery stalls happen about once a minute, of 5–11 ms, and they are worst when the Mac is idle
  [measured on an SL 2].
- `ioDataWithCapacity:` buffers keep their interface claimed. Release them before the next stream claims it.
- The HAL reads safety offsets at device setup. Neither `PropertiesChanged` nor a no-op configuration change
  refreshes them; taking the device out of the device list and putting it back does. Whether a configuration change
  that does change the offset has the HAL read it is not known: Apple's `AudioServerPlugIn.h` names "changing the safety
  offset" among the changes that must go through `RequestDeviceConfigurationChange`, and libASPL's `SetSafetyOffsetAsync`
  relies on it [read].
  A debug build tries it (`sl2dbg cfgsafety 1`; `docs/SL2-AUDIO-ENGINE.md`, "Still open"); the box test is in `docs/TO-TEST.md`. <!-- per-device: the trial -->
- A HAL plug-in can keep settings across restarts in the storage the HAL keeps for it (`WriteToStorage`,
  `CopyFromStorage`).
- An isochronous transfer scheduled 4 frames ahead was refused (`0xe00002ee`) on an M-series Mac [measured on an SL 2].
  Start 8 ahead.
- Capture completions are stamped about 0.9 ms into their frame (the last packet is microframe 7, at
  0.875 ms), so the stack stamps at the bus. Only delivery to the handler is delayed
  [measured on an SL 2].
- Isochronous IN data is in the transfer's buffer before its microframe ends, long before the completion,
  with plain heap buffers too: the controller writes straight into them. The kernel also updates the
  transaction list in our own array (`completeCount`, `timeStamp`) before the completion, 0–2 ms after
  the microframe; the completion handler is passed that same array [measured on an SL 2; that the data is
  there before the completion, on an SL 3 and an SL 4 too].
- On a USB 2 (EHCI) controller a packet is written in whole 64-byte blocks, and the rest of its last block comes with it:
  where it could be traced, audio of earlier packets, input and output. So a mark left in the buffer can't show where a
  packet ends, unless it ends on a block's edge. The kernel's `completeCount` can: for the eight packets of a 1 ms transfer
  it came together, about 0.9 ms after the USB frame began, long before a completion handler held up by other work
  [measured on an SL 2, on a 2010 MacBook Air with macOS 12.7.6, whose USB 2 controllers are NVIDIA's (PCI 10de:0d9d);
  that the controller itself writes the blocks is inferred; no other USB 2 controller measured].
- Under a load that makes the Mac swap (six 4K x264 encodes, 48 GB RAM), the HAL reports IO overloads
  at a 64-frame buffer whatever the driver's safety offsets; the driver had every frame ready
  [measured on an SL 2].
- macOS takes every audio input for a microphone, so an app's first stream on a box with inputs raises its question
  about the microphone. The answer is kept for the app a command-line tool was started from (Terminal), and
  `AVCaptureDevice`'s `authorizationStatusForMediaType:` reads it without asking [measured on macOS 27: a test app read
  "allowed" run from Terminal, and "undecided" opened by itself]. With nobody to answer, the log said the question was up
  and gave no result, and `AudioDeviceStart` failed with `0x10004003` [measured with a Sixty-series mixer]. A tester's
  first start failed with the same error after 180 s; that it was held for the question is [inferred]. An app that was
  refused gets silence for input [inferred: no refused run has been measured].
  `tools/mic.sh` reads the answer for the tests.
- When a device disappears while a client streams, the HAL sends that client's StopIO afterwards.
- A HAL client's property query can be answered by the HAL from its own model of the device without reaching
  the plug-in (e.g. `OwnedObjects` with a class qualifier).
- A USB device's IDs and `bcdDevice` are in its registry entry by the time a program hears of it (`kIOFirstMatchNotification`),
  so none needs reading again a little later. That notification comes once every matching kernel driver has been
  probed and started (`IOKitLib.h`), and some of macOS's own drivers are matched by `bcdDevice` (AppleUSBHub's and
  AppleUSBTDM's `Info.plist`) [read; that it always holds is inferred].
- A userspace reboot re-runs driver matching on every registered service while coreaudiod is down. A
  device's interfaces are registered for matching only if it was configured with `matchInterfaces:YES`;
  configured with `NO`, they can still be opened by the client that configured it, and stream as usual.
- `IOUSBHostObjectInitOptionsDeviceSeize` only asks the holder to close: macOS's HID driver
  (`AppleUserUSBHostHIDDevice`) refuses. `DeviceCapture` needs root or Apple's `com.apple.vm.device-access`
  entitlement, which coreaudiod doesn't have.
- A new `IOUSBHostPipe` starts at DATA0. If another client left the device's endpoint at DATA1, the device
  takes each packet for a repeat, acknowledges it and drops it; `clearStallWithError:` resets both ends.
  Interrupt pipes refuse a completion timeout (`kIOReturnBadArgument`); pass 0.
- After `killall coreaudiod`, some long-running processes keep stale state:
  - QuickLookUIService and AirPlayXPCHelper ignore SIGTERM and need `kill -9`.
  - Control Center drops the device from its menu until it is restarted.

  `tools/install-sl2.sh` handles this. <!-- per-device: the install script -->
