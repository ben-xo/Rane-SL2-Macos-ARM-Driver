// test-panel-core.swift — the control panel (RanePanel.swift) on a stand-in driver, the same in every Rane driver
// (tools/shared.txt; make controlpaneltest): the firmware update view, the simulator's banner, another model attached, a
// deck that doesn't switch, what it says about the input (damaged, missed, late, the offset against the early read), a
// warning's explanation opened and kept open, the window's refreshes, the meters (their cost, their scale, their picture),
// the input safety offsets offered, a two-port box's USB ports, the Outputs footer, macOS 12's Sound pane, the menus (where
// their text and edges are, and a choice made in one), whether the meters line up, whether the window fits a small screen,
// and why it has no box (the driver, the USB registry). No box and no CoreAudio: test-control-panel.sh builds it with the
// app's own source and the box's test file (test-control-panel.swift), where the functions below take the place of
// CoreAudio's, as a module's own do over an imported one's.
// The box's test file gives BoxStandin (its box: its part of the driver's status, its driver's
// own properties, read and written, whether its driver has a volume, its power supply, its older firmware) and BoxTest (its
// own checks, its meters' CPU limit).
//   (no arguments)         the checks; PASS or FAIL for each, exit 1 if any failed
//   --picture yes|no <png> the window as it looks with the supply in or out
//   --picture update|nobox|simulated <png> the firmware update view (a box on older firmware), the notice with no box, or
//                          the window with the driver's simulator in place of the box
//   --picture warning|warnings <png> the window with one warning, or with more at once
//   --facts                the box's BoxModel, one fact a line, as driver-facts.m prints the driver's and device.sh has
//                          the rest (test-control-panel.sh compares them)

import AppKit
import CoreAudio
import SwiftUI

/// The stand-in driver, with what every box's has; the box's own part is BoxStandin.
enum Standin {
    static var attached = true   // the box on USB: the driver lists its device only then
    static var loaded = true   // the driver's plug-in loaded in coreaudiod
    static var onUSB: Bool?   // the box in the USB registry; nil: as attached (a box the driver lists is on USB)
    // The box answers: it takes a deck set through the driver's thru property; and what else that means is the box's
    // (BoxStandin: its own properties, and what its status says of what it has reported).
    static var answers = true
    static var thru: [UInt8] = [1, 1, 1, 1]   // each deck's thru, as the status gives it (1 analogue thru)
    static var thruSet: [(deck: Int, on: Bool)] = []   // the decks the app set through the driver's thru property
    static var commands = 0   // the commands the app sent the box: none (the HID passthrough)
    static var firmware = (major: 0, minor: 0)   // the box's firmware: thisBox.latestFirmware until set
    static var deviceID = AudioObjectID(77)
    static var late: UInt64 = 0, lost: UInt32 = 0, damaged: UInt64 = 0   // the input counts the status gives
    static var safety: UInt32 = 1500   // the input safety offset in use
    static var takesSafety = true   // the driver takes a new one; false: it says so, and keeps its own
    static var debug = false   // the driver is a debug build
    static var early: UInt32 = 1   // whether the early read works: 1 yes, 2 no, 3 finished packets only (USB 2)
    static var simulated: UInt32 = 0   // the status's simulated: a stand-in for the box (RANE_SIMULATED_*)
    static var ports: (mac: UInt8, other: UInt8)?   // the status's port_a and port_b: 1 A, 2 B, 0 none; nil: as BoxStandin has them
    static var model = 0   // which of Boxes.all is attached: the driver lists its UID only
    // The app's listeners, by property, for a box's check to call one as the HAL would.
    static var listeners: [AudioObjectPropertySelector: AudioObjectPropertyListenerBlock] = [:]
    static var listenedOn: [AudioObjectPropertySelector: AudioObjectID] = [:]   // the device each of those is on

    static func unplug() { attached = false }
    /// Back on USB: the driver's device is a new one.
    static func plugged() { attached = true; deviceID += 1 }
    /// Everything as at the start, for the shared checks after the box's own: the first model attached and answering,
    /// on its newest firmware, nothing simulated, no input counts; then the box's own connect, with its
    /// supply out.
    @MainActor static func reset() {
        Boxes.all = boxModels; Boxes.current = 0; model = 0
        loaded = true; onUSB = nil; answers = true; simulated = 0; late = 0; lost = 0; damaged = 0; early = 1; safety = 1500
        thru = [1, 1, 1, 1]; thruSet = []; commands = 0
        PanelModel.countsEveryForTest = nil
        firmware = thisBox.latestFirmware
        BoxStandin.plug(power: false)
    }

    static func give<T>(_ value: T, _ size: UnsafeMutablePointer<UInt32>, _ out: UnsafeMutableRawPointer) -> OSStatus {
        out.storeBytes(of: value, as: T.self); size.pointee = UInt32(MemoryLayout<T>.size); return noErr
    }
    static func data(_ bytes: [UInt8]) -> Unmanaged<CFData> { Unmanaged.passRetained(Data(bytes) as CFData) }
    static func get(
        _ s: AudioObjectPropertySelector, _ q: UnsafeRawPointer?, _ size: UnsafeMutablePointer<UInt32>,
        _ out: UnsafeMutableRawPointer
    ) -> OSStatus {
        switch s {
        case kAudioHardwarePropertyTranslateUIDToDevice:
            let uid = q.map { $0.load(as: CFString.self) as String }
            return give(attached && loaded && uid == Boxes.all[model].deviceUID ? deviceID : 0, size, out)
        case kAudioHardwarePropertyTranslateBundleIDToPlugIn: return give(AudioObjectID(loaded ? 5 : 0), size, out)
        // The output's main volume and mute, where the box's driver has them (BoxStandin.volume).
        case kAudioDevicePropertyVolumeScalar where BoxStandin.volume: return give(Float32(1), size, out)
        case kAudioDevicePropertyVolumeDecibels where BoxStandin.volume: return give(Float32(0), size, out)
        case kAudioDevicePropertyMute where BoxStandin.volume: return give(UInt32(0), size, out)
        // The latency: the device's and each stream's are both 'ltnc' (kAudioDevicePropertyLatency and
        // kAudioStreamPropertyLatency), so one answer, 0, for both.
        case kAudioDevicePropertyLatency: return give(UInt32(0), size, out)
        case kAudioDevicePropertySafetyOffset: return give(UInt32(72), size, out)
        case kAudioDevicePropertyStreams: return give(AudioObjectID(6), size, out)
        case Driver.propStatus:
            // What every driver's status has, the decks' thru included; then the box's own part (power supply, serial...).
            var p = RaneStatusPacket()
            p.connected = 1; p.sample_rate = 48000; p.usb_link = 2; p.simulated = simulated; p.debug_build = debug ? 1 : 0
            if firmware == (0, 0) { firmware = thisBox.latestFirmware }
            p.version_maj = UInt32(firmware.major); p.version_min = UInt32(firmware.minor)
            p.in_safety_us = safety; p.early_read = early; p.hub_depth = 1; p.in_late = late; p.in_lost = lost
            p.in_lost_at = lost > 0 ? 1797500000 : 0; p.in_damaged = damaged; p.in_damaged_at = damaged > 0 ? 1797503600 : 0
            p.thru = (thru[0], thru[1], thru[2], thru[3])
            BoxStandin.status(&p)
            if let ports { (p.port_a, p.port_b) = (ports.mac, ports.other) }
            return give(data(withUnsafeBytes(of: &p) { [UInt8]($0) }), size, out)
        // The box's reports the driver has queued for the app (read for a box with two USB ports): none.
        case Driver.propQueue: return give(data([]), size, out)
        // A property the box's driver has of its own (BoxStandin.property).
        default:
            guard let bytes = BoxStandin.property(s) else { return kAudioHardwareUnknownPropertyError }
            return give(data(bytes), size, out)
        }
    }
    /// A property the app writes: a deck set through the driver's thru property ([deck, 1 thru or 0 USB audio], taken
    /// while the box answers, and then in the status, as the box's report puts it there); one the box's driver has of its
    /// own (BoxStandin.set); a command to the box through the driver's passthrough ('<prefix>h'), which the app never
    /// sends: counted and refused; any other (the volume, the input safety offset), taken.
    static func set(_ s: AudioObjectPropertySelector, _ value: UnsafeRawPointer) -> OSStatus {
        if s == Driver.propThru {
            let v = [UInt8](value.load(as: Unmanaged<CFData>.self).takeUnretainedValue() as Data)
            guard answers else { return kAudioHardwareUnspecifiedError }
            thruSet.append((deck: Int(v[0]), on: v[1] == 1))
            thru[Int(v[0])] = v[1]
            return noErr
        }
        if s == Driver.propInSafety {
            if takesSafety { safety = (value.load(as: Unmanaged<CFNumber>.self).takeUnretainedValue() as NSNumber).uint32Value }
            return noErr
        }
        if s == Driver.fourCC(thisBox.propertyPrefix + "h") { commands += 1; return kAudioHardwareUnknownPropertyError }
        return BoxStandin.set(s, value) ?? noErr
    }
}

func AudioObjectGetPropertyData(
    _ o: AudioObjectID, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ qs: UInt32, _ q: UnsafeRawPointer?,
    _ size: UnsafeMutablePointer<UInt32>, _ out: UnsafeMutableRawPointer
) -> OSStatus { Standin.get(a.pointee.mSelector, q, size, out) }
@discardableResult
func AudioObjectSetPropertyData(
    _ o: AudioObjectID, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ qs: UInt32, _ q: UnsafeRawPointer?,
    _ size: UInt32, _ value: UnsafeRawPointer
) -> OSStatus { Standin.set(a.pointee.mSelector, value) }
@discardableResult
func AudioObjectAddPropertyListenerBlock(
    _ o: AudioObjectID, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ q: DispatchQueue?,
    _ b: @escaping AudioObjectPropertyListenerBlock
) -> OSStatus {
    Standin.listeners[a.pointee.mSelector] = b; Standin.listenedOn[a.pointee.mSelector] = o; return noErr
}
@discardableResult
func AudioObjectRemovePropertyListenerBlock(
    _ o: AudioObjectID, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ q: DispatchQueue?,
    _ b: @escaping AudioObjectPropertyListenerBlock
) -> OSStatus {
    Standin.listeners[a.pointee.mSelector] = nil; Standin.listenedOn[a.pointee.mSelector] = nil; return noErr
}

/// A check's result: PASS or FAIL, what it got, and what it wanted.
typealias Check = (_ what: String, _ got: String, _ want: String) -> Void

@main
enum ControlPanelTest {
    @MainActor static func wait(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    /// What the power supply row says: Yes, No or —; "no box" while the panel shows no box.
    @MainActor static func row(_ m: PanelModel) -> String {
        guard case .connected(let box) = m.state else { return "no box" }
        return box.externalPower.map { $0 ? "Yes" : "No" } ?? "—"
    }
    @MainActor static func main() {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited)   // the app's meters look for its windows
        setvbuf(stdout, nil, _IOLBF, 0)
        let args = CommandLine.arguments
        if args.count == 2, args[1] == "--facts" { facts(); return }
        Driver.boxOnUSB = { Standin.onUSB ?? Standin.attached }   // the stand-in box, never this Mac's own USB devices
        if args.count >= 4, args[1] == "--picture", ["update", "nobox", "simulated", "warning", "warnings"].contains(args[2]) {
            switch args[2] {
            case "update":
                Standin.firmware = BoxStandin.oldFirmware
                Driver.firmwareScript = URL(fileURLWithPath: "/dev/null")   // as in the app, which has the script
            case "nobox": Standin.attached = false
            case "warning": Standin.lost = 3
            case "warnings": Standin.damaged = 3; Standin.lost = 3; Standin.early = 2
            default: Standin.simulated = UInt32(RANE_SIMULATED)
            }
            picture(power: true, to: args[3]); return
        }
        if args.count >= 4, args[1] == "--picture" { picture(power: args[2] == "yes", to: args[3]); return }
        var failed = 0
        func check(_ what: String, _ got: String, _ want: String) {
            print("\(got == want ? "PASS" : "FAIL")  \(what): \(got)\(got == want ? "" : ", wanted \(want)")"); if got != want { failed += 1 }
        }
        // The box's own checks first (its power supply row, its own values...), each with its own panel.
        BoxTest.checks(check)
        // From here, one panel, everything as at the start (Standin.reset).
        Standin.reset()
        let m = PanelModel(); wait(0.3)
        // The firmware update view: for a box on older firmware, until "Not Now", where the driver's tools can write its
        // firmware (flasherProven); not for one on the newest.
        func updates() -> String {
            guard case .connected(let b) = m.state else { return "no box" }
            return PanelView.showsFirmwareUpdate(b, later: m.updateLater) ? "update view" : "panel"
        }
        func named(_ f: (major: Int, minor: Int)) -> String { String(format: "%d.%02d", f.major, f.minor) }
        let new = thisBox.latestFirmware, old = BoxStandin.oldFirmware
        check("a box on \(named(new))", updates(), "panel")
        Standin.firmware = old; wait(0.8)
        check("a box on \(named(old))", updates(), thisBox.flasherProven ? "update view" : "panel")
        m.updateLater = true; check("  after Not Now", updates(), "panel")
        m.updateLater = false; Standin.firmware = new; wait(0.8); check("  updated to \(named(new))", updates(), "panel")
        // The simulator's banner: the status's simulated, as the driver sets it.
        func simulated() -> String {
            guard case .connected(let b) = m.state else { return "no box" }
            return b.simulated == 0 ? "a box" : b.simulated == UInt32(RANE_SIMULATED_REPLAY) ? "replay" : "simulated"
        }
        check("a box", simulated(), "a box")
        Standin.simulated = UInt32(RANE_SIMULATED); wait(0.8); check("the driver's simulator", simulated(), "simulated")
        Standin.simulated = UInt32(RANE_SIMULATED_REPLAY); wait(0.8); check("  replaying", simulated(), "replay")
        Standin.simulated = 0; wait(0.8)
        // A deck switched: through the driver's thru property, as [deck, on], with no command of the app's own; and a deck
        // changed elsewhere (Serato, another app) shown when the driver says so, on the device the window shows.
        if !thisBox.decks.isEmpty {
            let sent = Standin.commands
            m.setThru(deck: 0, on: false); check("a deck switched", m.notice ?? "no notice", "no notice")
            check(
                "  through the driver's thru property, no command", "\(Standin.thruSet.map { [$0.deck, $0.on ? 1 : 0] }), \(Standin.commands - sent) commands",
                "[[0, 0]], 0 commands")
            check(
                "  the thru property heard on the device shown", "\(Standin.listenedOn[Driver.propThru].map { "\($0)" } ?? "none")",
                "\(Standin.deviceID)")
            func firstDeck() -> String { guard case .connected(let b) = m.state else { return "no box" }; return b.thru[0] ? "thru" : "USB" }
            wait(0.1)
            Standin.thru[0] = 1
            var addr = Driver.address(Driver.propThru)
            Standin.listeners[Driver.propThru]?(1, &addr); wait(0.05)
            check("  a deck changed elsewhere, told by the driver: shown at once", firstDeck(), "thru")
        }
        // Another model of the driver attached, with more channels, then the first again, the window laid out each time:
        // the meters sized for the model shown (a meter past the end of its levels traps). The window goes at the end of
        // the pool: kept (as an autoreleased object is, until this function returns), it would draw every meter again in
        // the checks after, and the meters' CPU check would count both windows.
        autoreleasepool {
            Boxes.all = [boxModels[0], biggerModel()]
            let window = NSHostingView(rootView: PanelView(model: m))
            @MainActor func swapTo(_ i: Int) -> String {
                Standin.model = i; Standin.deviceID += 1; wait(0.8)
                window.frame = NSRect(origin: .zero, size: window.fittingSize); window.layoutSubtreeIfNeeded()
                return "\(thisBox.name), \(m.meters.levels.count) levels"
            }
            check("a bigger model attached", swapTo(1), "\(Boxes.all[1].name), \(Boxes.all[1].meterChannels) levels")
            check("  then the first again", swapTo(0), "\(Boxes.all[0].name), \(Boxes.all[0].meterChannels) levels")
            Boxes.all = boxModels
        }
        // After another model and back, the thru property heard on the new device.
        if !thisBox.decks.isEmpty {
            check(
                "  the thru property heard on the new device", "\(Standin.listenedOn[Driver.propThru].map { "\($0)" } ?? "none")",
                "\(Standin.deviceID)")
        }
        // A deck the box doesn't switch: each says so, by its name, for 5 s.
        Standin.answers = false
        for deck in thisBox.decks.indices {
            m.setThru(deck: deck, on: true)
            check("deck \(deck + 1) not switched", m.notice ?? "no notice", "\(thisBox.decks[deck]) wasn't switched: the \(thisBox.name) didn't take the command.")
        }
        // A newer notice keeps its own 5 s; then it goes.
        if !thisBox.decks.isEmpty {
            wait(3); m.setThru(deck: 0, on: true); wait(2.5); check("a newer notice keeps its own 5 s", m.notice == nil ? "gone" : "shown", "shown")
            wait(3); check("  then goes", m.notice == nil ? "gone" : "shown", "gone")
        }
        // The box answering again, and the panel having read the status that follows (a box's power supply row can depend
        // on it), before the checks of what the window is told.
        Standin.answers = true; wait(0.8)
        // What it says about the input: damaged, missed, late, or nothing; no warning hides another. Each warning is a line, with its
        // explanation hidden until asked for.
        func warned(_ lost: Int, _ late: UInt64, at: Date? = nil, safety: Int = 1500, auto: Int = 1500, early: UInt32 = 1, full: Bool = false, damaged: Int = 0) -> [Warning] {
            guard case .connected(var b) = m.state else { return [] }
            b.fullSpeed = full
            b.input = BoxState.InputHealth(safetyUs: safety, safetyAutoUs: auto, earlyRead: early, hubs: 1, late: late, lost: lost, lostAt: at, damaged: damaged, damagedAt: at)
            return PanelView.warnings(b)
        }
        func lines(_ w: [Warning]) -> String { w.map(\.line).joined(separator: " | ") }
        func explained(_ w: [Warning]) -> String { w.map(\.explanation).joined(separator: " | ") }
        let now = Date(), name = thisBox.name
        check("input missed 3 times and late 40 times", lines(warned(3, 40)), "Input missed 3 times | Input late 40 times")
        check("input missed once, with its time", lines(warned(1, 0, at: now)), "Input missed once, last at " + now.formatted(date: .omitted, time: .shortened))
        check(
            "  explained", explained(warned(1, 0, at: now)),
            "The Mac was too busy to collect the \(name)'s input, and it was silent for a moment each time. If it keeps happening, quit other apps, then try another USB port. The count starts again when the \(name) is connected.")
        check("input late twice", lines(warned(0, 2)), "Input late 2 times")
        check("  and once", lines(warned(0, 1)), "Input late once")
        check(
            "  explained", explained(warned(0, 2)),
            "Some of the \(name)'s input reached the driver too late to use. If you hear gaps in the input, raise the input safety offset. The count starts again when the \(name) is connected or the offset changes.")
        check("input damaged 3 times, with its time", lines(warned(0, 0, at: now, damaged: 3)), "Input damaged 3 times, last at " + now.formatted(date: .omitted, time: .shortened))
        check(
            "  explained", explained(warned(0, 0, damaged: 1)),
            "Data from the \(name) was damaged or lost on the way, and its input was silent for a moment each time. Make sure the USB cable is well seated at both ends. If it keeps happening, try another USB port, then another cable. The count starts again when the \(name) is connected.")
        check("none of them", lines(warned(0, 0)), "")
        // Every combination of the five: each that applies shows, and nothing else, always in this order.
        let five = ["Connected at USB full speed: no audio", "Input can drop out at 1.5 ms", "Input damaged once", "Input missed once", "Input late once"]
        var wrong: [String] = []
        for set in 0..<32 {
            func on(_ i: Int) -> Bool { set >> i & 1 == 1 }
            let got = lines(warned(on(3) ? 1 : 0, on(4) ? 1 : 0, early: on(1) ? 2 : 1, full: on(0), damaged: on(2) ? 1 : 0))
            let want = five.indices.filter(on).map { five[$0] }.joined(separator: " | ")
            if got != want { wrong.append("\(want): \(got)") }
        }
        check("each combination of the five warnings: all that apply, in order", wrong.joined(separator: "; "), "")
        check("at USB full speed", lines(warned(0, 0, full: true)), "Connected at USB full speed: no audio")
        check(
            "  explained", explained(warned(0, 0, full: true)),
            "The \(name) needs a faster USB connection to carry audio. Connect it to a USB 2.0 (high-speed) port.")
        check(
            "an explanation is the same however often it happened",
            explained(warned(1, 1, damaged: 1)) == explained(warned(7, 900, at: now, damaged: 40)) ? "yes" : "no", "yes")
        // The input safety offset against the early read: where it doesn't work, under 8 ms; where only finished packets are (USB 2),
        // under the driver's own offset, a setting kept from an older version, say; at the driver's own, nothing.
        check("the early read not working, at 1.5 ms", lines(warned(0, 0, early: 2)), "Input can drop out at 1.5 ms")
        check(
            "  explained", explained(warned(0, 0, early: 2)),
            "On this Mac, input reaches the driver too late for this setting. Set the input safety offset to 8 ms.")
        check("on USB 2, a setting of 1.5 ms", lines(warned(0, 0, safety: 1500, auto: 6000, early: 3)), "Input can drop out at 1.5 ms")
        check(
            "  explained", explained(warned(0, 0, safety: 1500, auto: 6000, early: 3)),
            "On this Mac, input reaches the driver too late for this setting. Set the input safety offset to 6 ms (default).")
        check("  and at the driver's 6 ms", lines(warned(0, 0, safety: 6000, auto: 6000, early: 3)), "")
        // The window is told only of a change: refreshing a box that hasn't changed tells it nothing.
        var told = 0
        let watcher = m.objectWillChange.sink { _ in told += 1 }
        m.refresh(); m.refresh(); m.refresh()
        check("three refreshes of a box that hasn't changed: the window told", "\(told)", "0")
        BoxStandin.change(); wait(0.8)
        check("  and of one that has", told > 0 ? "told" : "not told", "told")
        // A debug build of the driver, whose version on the window is its bundle's with a note: a bundle of the test's own.
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("panel-test-\(getpid()).driver")
        try? FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try? (["CFBundleShortVersionString": "1.2.3"] as NSDictionary).write(to: bundle.appendingPathComponent("Info.plist"))
        let models = Boxes.all
        Boxes.all[0] = model(0, driver: bundle.path); Standin.debug = true
        m.refresh()
        check("a debug build of the driver, in its version", m.driverVersion ?? "none", "1.2.3 (debug build)")
        told = 0
        m.refresh(); m.refresh(); m.refresh()
        check("  three refreshes of it: the window told", "\(told)", "0")
        Boxes.all = models; Standin.debug = false; m.refresh()
        try? FileManager.default.removeItem(at: bundle)
        watcher.cancel()
        // What a meter tick costs: the window on screen, transparent and out of sight, as the app hosts it; 100 new levels, each
        // drawn; the CPU time they took, printed (an old Mac's top and sample give the real figure). The least of three rounds:
        // on an Apple silicon Mac a round on the efficiency cores takes about twice the CPU time of one on the performance cores,
        // which says nothing about the drawing.
        let host = NSHostingView(rootView: PanelView(model: m))
        let shown = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: host.fittingSize.width, height: host.fittingSize.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        shown.alphaValue = 0; shown.contentView = host; shown.orderFrontRegardless(); wait(0.5)
        func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        var rounds: [Double] = []
        for _ in 0..<3 {
            let t0 = cpu()
            for i in 0..<100 {
                m.meters.levels = (0..<thisBox.meterChannels).map { Float(-50 + (i * 7 + $0 * 5) % 50) }
                RunLoop.main.run(until: Date()); shown.displayIfNeeded()
            }
            rounds.append((cpu() - t0) * 1000)
        }
        let spent = rounds.min()!
        print(String(format: "      100 meter ticks drawn: %.0f ms of CPU (the least of %@)", spent, rounds.map { String(format: "%.0f", $0) }.joined(separator: ", ")))
        // A meter shows its channel's level as a share of its width, and SwiftUI isn't told of a tick, which costs about a
        // fifth of drawing each tick through SwiftUI. The limit is the box's (BoxTest.cpuLimitMs), as the cost grows with
        // its meters.
        let bar = MeterBar(frame: NSRect(x: 0, y: 0, width: 200, height: 6))
        m.meters.attach(bar, channel: 3)
        m.meters.levels[3] = -18.75
        check("a meter at -18.75 dB (the volume slider's half-way) covers half its width", String(format: "%.2f", bar.fraction), "0.50")
        // A level that stays within a pixel (-18.8 dB is 99.76 of 200 pixels and -18.7 dB 100.2, which round to 100, as -18.75
        // does) changes no layer; one that moves more, does.
        let before = bar.commits
        for d: Float in [-18.8, -18.7, -18.8, -18.75] { m.meters.levels[3] = d }
        check("a meter that moves under a pixel: its layers changed", "\(bar.commits - before)", "0")
        m.meters.levels[3] = -20
        check("  and one that moves more: changed", "\(bar.commits - before)", "1")
        check("100 meter ticks cost under \(Int(BoxTest.cpuLimitMs)) ms of CPU here", spent < BoxTest.cpuLimitMs ? "yes" : String(format: "no, %.0f ms", spent), "yes")
        shown.orderOut(nil)
        // Climbing counts: the window is told when a warning first shows, then not again for 5 s, however often they change.
        Standin.late = 0; Standin.lost = 0; m.refresh()
        told = 0
        let counted = m.objectWillChange.sink { _ in told += 1 }
        for _ in 0..<10 { Standin.late += 7; m.refresh() }
        check("ten refreshes with late input climbing: the window told", "\(told)", "1")
        Standin.lost = 3; m.refresh()
        check("  input missed too, within 5 s of that: not yet", "\(told)", "1")
        PanelModel.countsEveryForTest = 0; m.refresh()
        counted.cancel()
        // A warning's button opens its explanation over the window, which keeps its size; it stays open, saying the same, as the
        // count in the line climbs and as another warning comes above it.
        Standin.late = 0; m.refresh()
        shown.setContentSize(host.fittingSize); shown.orderFrontRegardless(); assistive(true); wait(1)
        let size = host.fittingSize, about = "About this warning"
        check("a warning's button, named for VoiceOver", "\(buttons(about, in: host).count)", "1")
        check("  no explanation until asked for", popover().map(text) ?? "none", "none")
        press(buttons(about, in: host).first); popover()?.alphaValue = 0; wait(1)   // unseen, as the window is
        let first = popover().map(text) ?? "none"
        check("  pressed: the explanation", first, explained(warned(3, 0)))
        check("  unseen", popover().map { "\($0.alphaValue)" } ?? "none", "0.0")
        check("  the window's size", "\(host.fittingSize)", "\(size)")
        let open = popover()
        for _ in 0..<5 { Standin.lost += 1; m.refresh(); wait(0.2) }
        func inWindow() -> String { texts(host).filter { $0.hasPrefix("Input missed") || $0.hasPrefix("Input can drop") }.joined(separator: " | ") }
        let line = "Input missed 8 times, last at " + Date(timeIntervalSince1970: 1_797_500_000).formatted(date: .omitted, time: .shortened)
        check("  the count climbing: the line in the window", inWindow(), line)
        check("  the explanation still open", popover() != nil && popover() === open ? "yes" : "no", "yes")
        Standin.early = 2; m.refresh(); wait(0.5)
        check("  another warning above it: the lines", inWindow(), "Input can drop out at 1.5 ms | " + line)
        check("  the explanation still open, and still its own", popover() === open ? popover().map(text) ?? "none" : "closed", first)
        // The offset in that warning is the one in use, as the box's status gives it, and it goes at 8 ms.
        func atOffset(_ us: UInt32) -> String {
            Standin.safety = us; m.refresh(); wait(0.5)
            return texts(host).first { $0.hasPrefix("Input can drop") } ?? "none"
        }
        check("  the offset set to 3 ms: the line", atOffset(3000), "Input can drop out at 3 ms")
        check("  to 4 ms", atOffset(4000), "Input can drop out at 4 ms")
        check("  to 8 ms", atOffset(8000), "none")
        press(buttons(about, in: host).last); wait(1)
        check("  pressed again", popover() == nil ? "closed" : "open", "closed")
        assistive(false); shown.orderOut(nil); Standin.early = 1; Standin.safety = 1500
        Standin.late = 0; Standin.lost = 0; PanelModel.countsEveryForTest = nil; m.refresh()
        // The meters: 20 times a second, falling 180 dB a second.
        check("meter updates a second, and their fall", "\(MeterModel.ticksPerSecond) \(Float(MeterModel.ticksPerSecond) * MeterModel.fallDbPerTick)", "20.0 180.0")
        // The picture of a meter, read along its middle: green up to -12 dB, yellow up to -3 dB, red above, and the track beyond
        // the level. On 200 pixels, -12 dB is at 132 and -3 dB at 182; -1 dB reaches 194 and -20 dB 95.
        func meterPicture(_ db: Float, at xs: [Int]) -> String {
            let v = MeterBar(frame: NSRect(x: 0, y: 0, width: 200, height: 6))
            v.layout(); v.show(db)
            guard
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 6, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext, let root = v.layer
            else { return "no picture" }
            root.render(in: ctx)
            return xs.map { x -> String in
                guard let c = rep.colorAt(x: x, y: 3)?.usingColorSpace(.deviceRGB) else { return "?" }
                let (r, g, b) = (c.redComponent, c.greenComponent, c.blueComponent)
                if r > 0.7 && g > 0.6 && b < 0.4 { return "yellow" }
                if r > 0.7 && g < 0.5 { return "red" }
                if g > 0.6 && r < 0.5 { return "green" }
                return "track"
            }.joined(separator: " ")
        }
        check(
            "a meter at -1 dB, at 30, 120, 150, 188 and 199 pixels", meterPicture(-1, at: [30, 120, 150, 188, 199]),
            "green green yellow red track")
        check("  and at -20 dB, at 30, 80, 110 and 150", meterPicture(-20, at: [30, 80, 110, 150]), "green green track track")
        check("  and silent (the floor), at 0, 1 and 100", meterPicture(MeterModel.meterFloorDb, at: [0, 1, 100]), "track track track")
        check(
            "meter widths at -64, -40, -32, -18.75, -12, -3 and 0 dB (the volume slider's curve)",
            ([-64, -40, -32, -18.75, -12, -3, 0] as [Float]).map { String(format: "%.2f", MeterBar.fraction($0)) }.joined(separator: " "),
            "0.00 0.14 0.25 0.50 0.66 0.91 1.00")
        // A full-scale signal through the volume at a slider position (the driver's vol_scalar_to_db) fills that much of a meter.
        check(
            "a full-scale signal with the slider at 5%, 20% and 50%: the meter's share",
            ([0.05, 0.2, 0.5] as [Float]).map { s in String(format: "%.2f", MeterBar.fraction(MeterModel.meterFloorDb * (1 - s.squareRoot()))) }
                .joined(separator: " "), "0.05 0.20 0.50")
        // The input safety offset menu on a USB 2 controller, where the driver chooses 6 ms: the same before a stream has judged
        // the early read (0) as after (3), and after a setting of 2 ms.
        func menu(_ setting: Int, _ early: UInt32) -> String {
            let i = BoxState.InputHealth(safetyUs: setting, safetyAutoUs: 6000, earlyRead: early, hubs: 0, late: 0, lost: 0, lostAt: nil, damaged: 0, damagedAt: nil)
            return PanelView.safetyChoices(i).map { PanelView.ms($0) + PanelView.safetyNote($0, i) }.joined(separator: ", ")
        }
        let ehci = "0.5 ms (not recommended), 1 ms (not recommended), 1.5 ms (not recommended), 2 ms (not recommended), 3 ms (not recommended), 4 ms (not recommended), 6 ms (default), 8 ms"
        check("the offsets offered on a USB 2 controller, not judged yet", menu(6000, 0), ehci)
        check("  once a stream has judged it", menu(6000, 3), ehci)
        check("  after a setting of 2 ms", menu(2000, 0), ehci)
        let older = BoxState.InputHealth(safetyUs: 1500, safetyAutoUs: 0, earlyRead: 1, hubs: 1, late: 0, lost: 0, lostAt: nil, damaged: 0, damagedAt: nil)
        check("from a driver too old to say: 1.5 ms is the default", PanelView.safetyNote(1500, older), " (default)")
        // A two-port box's USB ports, as the window's rows show them: this Mac on either, with another computer or none on the
        // other, and before the box has said. A box with one port has no such rows.
        assistive(true)
        for i in Boxes.all.indices {
            let states: [(String, (UInt8, UInt8), String)] = [
                ("not said yet", (0, 0), "Port A —, Port B —"),
                ("this Mac on A, alone", (1, 0), "Port A This Mac, Port B Disconnected"),
                ("this Mac on A, a computer on B", (1, 2), "Port A This Mac, Port B Connected"),
                ("this Mac on B, alone", (2, 0), "Port A Disconnected, Port B This Mac"),
                ("this Mac on B, a computer on A", (2, 1), "Port A Connected, Port B This Mac"),
            ]
            for (what, ports, want) in states {
                Standin.model = i; Standin.plugged(); Standin.ports = ports
                let shown = texts(laidOut(power: true))
                let rows = ["Port A", "Port B"].compactMap { row in shown.firstIndex(of: row).map { "\(row) \(shown[$0 + 1])" } }
                check("the \(Boxes.all[i].name)'s USB ports, \(what)", rows.isEmpty ? "no rows" : rows.joined(separator: ", "), Boxes.all[i].usbPorts > 1 ? want : "no rows")
            }
        }
        Standin.model = 0; Standin.plugged(); Standin.ports = nil
        // The Outputs footer, with the driver's volume and without, its link to Audio MIDI Setup in both; and in the window.
        func footer(_ volume: Bool) -> String {
            let text = PanelView.outputsFooter(volume: volume)
            let links = text.runs.compactMap { run in run.link.map { "[\(String(text[run.range].characters)): \($0.lastPathComponent)]" } }
            return String(text.characters) + " " + links.joined()
        }
        check("under Outputs, with a volume", footer(true), "Set each output channel's own volume in Audio MIDI Setup. [Audio MIDI Setup: Audio MIDI Setup.app]")
        check("  and without", footer(false), "See more in Audio MIDI Setup. [Audio MIDI Setup: Audio MIDI Setup.app]")
        let under = String(PanelView.outputsFooter(volume: BoxStandin.volume).characters)
        check("  and in the \(Boxes.all[0].name)'s window", texts(laidOut(power: true)).contains(under) ? "shown" : "not shown", "shown")
        assistive(false)
        // System Preferences' Sound pane, which a newer Mac's panel doesn't otherwise open.
        Legacy.views = true
        check("macOS 12: the Sound pane's link", Driver.soundSettings?.absoluteString ?? "none", "x-apple.systempreferences:com.apple.preference.sound")
        Legacy.views = false
        // The menus: each one's text ends beside its arrows and its edge is the column's, VoiceOver has its name, and a choice
        // reaches the driver; one the driver didn't take doesn't stay chosen.
        for i in Boxes.all.indices {
            Standin.model = i; Standin.plugged()
            let found = menus(laidOut(power: true))
            let edges = Set(found.map { Int($0.convert($0.alignmentRect(forFrame: $0.bounds), to: nil).maxX.rounded()) })
            check(
                "the \(Boxes.all[i].name)'s menus: the text at the arrows, and one right edge",
                found.isEmpty ? "no menus" : found.allSatisfy { $0.alignment == .right } && edges.count == 1 ? "yes" : "no, edges at \(edges.sorted())", "yes")
        }
        Standin.model = 0; Standin.plugged()
        let names = menus(laidOut(power: true)).map { $0.cell?.accessibilityLabel() ?? "" }
        check("the menus' names for VoiceOver", names.contains("") || !names.contains("Input safety offset") ? "missing: \(names)" : "yes", "yes")
        for takes in [true, false] {
            Standin.safety = 1500; Standin.takesSafety = takes
            let window = laidOut(power: true)
            let offsets = menus(window).first { $0.itemTitles.contains("3 ms") }
            offsets?.selectItem(withTitle: "3 ms")
            offsets.map { _ = $0.sendAction($0.action, to: $0.target) }
            wait(1.5)
            check(
                "3 ms chosen in the input safety offset's menu, \(takes ? "taken" : "not taken") by the driver: the driver's, and the menu's",
                "\(Standin.safety), \(offsets?.titleOfSelectedItem ?? "no menu")", takes ? "3000, 3 ms" : "1500, 1.5 ms (default)")
        }
        Standin.safety = 1500; Standin.takesSafety = true
        // The meters line up in one column: every pair's meter starts at the same x, inputs and outputs, however long its name.
        let starts = meterStarts()
        check(
            "every meter starts at the same x",
            starts.isEmpty ? "no meters" : Set(starts).count == 1 ? "yes" : "no, at \(Array(Set(starts)).sorted().map { Int($0) })", "yes")
        // The window fits the smallest screen it is for, whichever model is attached: as it is, and with every warning that can
        // show at once.
        for i in Boxes.all.indices {
            for warned in [false, true] {
                Standin.model = i; Standin.plugged()
                Standin.damaged = warned ? 3 : 0; Standin.lost = warned ? 3 : 0; Standin.late = warned ? 3 : 0; Standin.early = warned ? 2 : 1
                let height = laidOut(power: true).fittingSize.height
                check(
                    "the \(Boxes.all[i].name)'s window\(warned ? " with every warning" : "") fits a 1440 x 900 screen",
                    height <= room ? "yes" : "no, \(Int(height)) points tall, \(Int(height - room)) too many", "yes")
            }
        }
        Standin.model = 0; Standin.plugged(); Standin.damaged = 0; Standin.lost = 0; Standin.late = 0; Standin.early = 1
        // With no device from the driver: why not, from whether its plug-in is loaded and whether a box is on USB.
        Standin.answers = true
        let states: [(String, Bool, Bool?, Bool, PanelState)] = [
            ("the driver not loaded, no box on USB", false, false, false, .driverMissing(onUSB: false)),
            ("the driver not loaded, a box on USB", false, true, true, .driverMissing(onUSB: true)),
            ("the driver loaded, a box on USB it doesn't list", true, true, false, .unlisted),
            ("the driver loaded, no box", true, false, false, .noBox),
        ]
        for (what, loaded, usb, attached, want) in states {
            Standin.loaded = loaded; Standin.onUSB = usb; Standin.attached = attached
            let p = PanelModel(); wait(0.3)
            check(what, "\(p.state)", "\(want)")
        }
        Standin.loaded = true; Standin.onUSB = nil; Standin.attached = true
        print("controlpaneltest: \(failed == 0 ? "PASS" : "FAIL")"); exit(failed == 0 ? 0 : 1)
    }
    /// The BoxModel's facts that the driver and tools/device.sh also hold, in driver-facts.m's form, then device.sh's and the
    /// plug-in's.
    static func facts() {
        let b = thisBox
        print("name \(b.name)")
        print("full name \(b.fullName)")
        print("device uid \(b.deviceUID)")
        print("property prefix \(b.propertyPrefix)")
        print(String(format: "vendor 0x%04x", b.vendorID))
        print("products" + b.productIDs.map { String(format: " 0x%04x", $0) }.joined())
        print("alt products" + b.altProductIDs.map { String(format: " 0x%04x", $0) }.joined())
        print("decks \(b.decks.count)")
        print("meter channels \(b.meterChannels)")
        print("rates" + b.rates.map { " \($0)" }.joined())
        print("app name \(b.appName)")
        print("driver path \(b.driverBundlePath)")
        print("plugin bundle \(b.pluginBundleID)")
        // The About box, from what it is opened with: its version (the test's Info.plist has VERSION's, as the app's has) and its link.
        let credits = About.options[.credits] as? NSAttributedString
        print("about version \(About.options[.applicationVersion] ?? "none")\(About.options[.version] ?? " and a build number")")
        print("about link \(credits?.attribute(.link, at: 0, effectiveRange: nil) ?? "none")")
    }
    /// The driver's model i, its driver at another path.
    static func model(_ i: Int, driver path: String) -> BoxModel {
        let b = Boxes.all[i]
        return BoxModel(
            rane_model_at(i).pointee, family: b.family, driverID: String(cString: kDriverID), pluginBundleID: b.pluginBundleID,
            driverBundlePath: path, propertyPrefix: b.propertyPrefix, projectPage: b.projectPage, vendorID: b.vendorID,
            loaderTitle: b.loaderTitle, loaderText: b.loaderText, reportNotice: b.reportNotice)
    }
    /// A stand-in second model of the driver: the first's row with twice its channels each way, in pairs, and its own UID.
    static func biggerModel() -> BoxModel {
        var row = rane_model_at(0).pointee
        let count = 2 * Int(max(row.nch_in, row.nch_out))
        let names = (0..<count).map { c in "Pair \(c / 2 + 1) In \(c % 2 == 0 ? "L" : "R")" }
        let list = UnsafeMutablePointer<UnsafePointer<CChar>?>.allocate(capacity: names.count)
        for (i, n) in names.enumerated() { list[i] = UnsafePointer(strdup(n)) }
        row.nch_in = UInt8(count); row.nch_out = UInt8(count); row.in_names = UnsafePointer(list); row.out_names = UnsafePointer(list)
        row.title = UnsafePointer(strdup("SL Big")); row.uid = UnsafePointer(strdup("big"))
        let b = thisBox
        return BoxModel(
            row, family: b.family, driverID: String(cString: kDriverID), pluginBundleID: b.pluginBundleID,
            driverBundlePath: b.driverBundlePath, propertyPrefix: b.propertyPrefix, projectPage: b.projectPage, vendorID: b.vendorID,
            loaderTitle: b.loaderTitle, loaderText: b.loaderText, reportNotice: nil)
    }
    /// The window's content, drawn into a PNG without showing it.
    @MainActor static func picture(power: Bool, to path: String) {
        guard let rep = render(power: power), let png = rep.representation(using: .png, properties: [:]),
            (try? png.write(to: URL(fileURLWithPath: path))) != nil
        else { exit(1) }
        print("wrote \(path)")
    }
    /// The height, in points, that a window's content has on a MacBook Air's 1440 x 900 screen with macOS 12 and the Dock
    /// hidden: the 875 the menu bar leaves, less the window's title bar (28).
    static let room: CGFloat = 875 - 28
    /// The window's content, laid out in a window that isn't shown.
    @MainActor static func laidOut(power: Bool) -> NSView {
        BoxStandin.supply(power)
        let model = PanelModel(); wait(0.3)
        let silent = MeterModel.meterFloorDb
        // The meters, as with a track playing through the first pair: its input and its output, the rest silent.
        var levels = Array(repeating: silent, count: thisBox.meterChannels)
        let outputs = 2 * thisBox.inPairs.count
        (levels[0], levels[1], levels[outputs], levels[outputs + 1]) = (-6, -9, -2, -14)
        model.meters.levels = levels
        let view = NSHostingView(rootView: PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = thisBox.appName; window.contentView = view; window.setContentSize(view.fittingSize); view.layoutSubtreeIfNeeded(); wait(1)
        return view
    }
    /// The window's menus.
    @MainActor static func menus(_ view: NSView) -> [NSPopUpButton] {
        (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap { menus($0) }
    }
    /// Where each meter starts in the window: its bar's left edge, rounded to a point.
    @MainActor static func meterStarts() -> [CGFloat] {
        var starts: [CGFloat] = []
        func walk(_ v: NSView) {
            if v is MeterBar { starts.append(v.convert(v.bounds, to: nil).minX.rounded()) }
            v.subviews.forEach(walk)
        }
        walk(laidOut(power: false))
        return starts
    }
    /// SwiftUI makes what VoiceOver reads only while an assistive app asks for it, as this does.
    static func assistive(_ on: Bool) {
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface")
    }
    /// What VoiceOver finds in a view, at any depth. (SwiftUI's elements answer NSAccessibility's methods without declaring
    /// the protocol, so they are asked by name.)
    @MainActor static func elements(_ view: NSView, role: NSAccessibility.Role) -> [NSObject] {
        var found: [NSObject] = []
        func walk(_ e: NSObject) {
            if ask(e, "accessibilityRole") as? String == role.rawValue { found.append(e) }
            (ask(e, "accessibilityChildren") as? [NSObject] ?? []).forEach(walk)
        }
        walk(view)
        return found
    }
    static func ask(_ e: NSObject, _ what: String) -> Any? { e.responds(to: NSSelectorFromString(what)) ? e.value(forKey: what) : nil }
    /// The buttons with this name in a view.
    @MainActor static func buttons(_ name: String, in view: NSView) -> [NSObject] {
        elements(view, role: .button).filter { ask($0, "accessibilityLabel") as? String == name }
    }
    static func press(_ button: NSObject?) { _ = button?.perform(NSSelectorFromString("accessibilityPerformPress")) }
    /// The popover that is open, if one is, and the text in it.
    @MainActor static func popover() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.className.contains("Popover") } }
    @MainActor static func text(_ window: NSWindow) -> String {
        window.contentView.map(texts)?.first ?? ""
    }
    /// The texts in a view, each once (a text that can be selected is two elements).
    @MainActor static func texts(_ view: NSView) -> [String] {
        elements(view, role: .staticText).compactMap { ask($0, "accessibilityValue") as? String }.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }
    /// The window's content, drawn.
    @MainActor static func render(power: Bool) -> NSBitmapImageRep? {
        let view = laidOut(power: power)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}
