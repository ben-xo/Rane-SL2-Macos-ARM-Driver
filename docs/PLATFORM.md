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
  there before the completion, on an SL 3 and an SL 4 too]. A USB 2 (EHCI) controller is the exception: at 48 kHz about 70% of the
  frames read before the completion were wrong, waiting 2 to 8 microframes after a packet's own didn't get them right,
  and at 44.1 kHz under 1% could be read at all [measured on an SL 2, on a 2010 MacBook Air; the cause isn't known].
- Under a load that makes the Mac swap (six 4K x264 encodes, 48 GB RAM), the HAL reports IO overloads
  at a 64-frame buffer whatever the driver's safety offsets; the driver had every frame ready
  [measured on an SL 2].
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
