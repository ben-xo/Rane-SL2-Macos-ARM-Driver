// SL2ControlPanel.swift — "SL 2 Control Panel", a small app to see and set the Rane SL 2's state:
// connection, firmware and driver versions, sample rate, latency, each deck's analogue thru and the
// CD/PHONO (line/phono) switch, the decks' input and output levels, and the output volume. It talks to the
// SL2Device HAL plug-in through CoreAudio, as sl2panel does:
//   'sl2s'  the driver's status (SL2StatusPacket, plugin/SL2Status.h)
//   'sl2h'  a 64-byte HID command to the box; reading it back returns the box's reply
//   'sl2q'  the box's own reports since this app's last read (its power supply: plugged in or out)
//   'sl2m'  the peak level of each input and output channel since the last read
//   'sl2i'  the input safety offset setting, in microseconds (set with nothing streaming)
// and the device's standard output volume.
// Built by tools/controlpanel/build-app.sh (make controlpanel).

import AppKit
import CoreAudio
import IOKit
import SwiftUI

// MARK: - The driver, through CoreAudio

/// The macOS 12 views on any macOS: set only by controlpaneltest, which runs on a newer Mac, so that it draws them too.
enum Legacy { static var views = false }

enum SL2Driver {
    static let deviceUID = "com.rane.sl2.hal.device"
    static let pluginBundleID = "io.github.pepeleedj.sl2device"
    static let driverBundlePath = "/Library/Audio/Plug-Ins/HAL/SL2Device.driver"
    static let vendorID = 0x1cc5
    static let productID = 0x0013   // running firmware and bootloader alike

    /// The newest SL 2 firmware known: 2.00, the image in Rane's last driver (SL2Api 2.0.1f2); sl2flash
    /// installs it (tools/firmware/README.md). Rane's earlier drivers carry 1.10.
    static let latestFirmware = (major: 2, minor: 0)

    // HID: command 0x41 carries MIDI-style messages; Note On / Note Off of these notes switch a
    // deck's thru on / off (docs/SL2-COMMANDS.md).
    static let cmdHidi: UInt8 = 0x41
    static let noteThru: [UInt8] = [0x5C, 0x5D]
    // The box's reports are the same messages, in report 0x40. This note is On while its power supply is
    // plugged in, reported as that changes and with the state the box is asked for.
    static let reportHidi: UInt8 = 0x40
    static let notePower: UInt8 = 0x60
    static let askState: [UInt8] = [0xF0, 0x17, 0x04, 0xF7]

    static func fourCC(_ s: String) -> AudioObjectPropertySelector {
        s.utf8.reduce(0) { $0 << 8 | AudioObjectPropertySelector($1) }
    }
    static let propStatus = fourCC("sl2s")
    static let propHID = fourCC("sl2h")
    static let propInSafety = fourCC("sl2i")
    static let propReports = fourCC("sl2q")

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// The SL 2's CoreAudio device, listed by the driver while a box is attached.
    static func device() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var uid = deviceUID as CFString
        var dev = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = withUnsafePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &dev)
        }
        return err == noErr && dev != kAudioObjectUnknown ? dev : nil
    }

    /// The SL2Device plug-in is loaded in coreaudiod.
    static func pluginLoaded() -> Bool {
        var addr = address(kAudioHardwarePropertyTranslateBundleIDToPlugIn)
        var bundle = pluginBundleID as CFString
        var plugin = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = withUnsafePointer(to: &bundle) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &plugin)
        }
        return err == noErr && plugin != kAudioObjectUnknown
    }

    /// An SL 2 in the USB registry, with or without the driver. Only the registry is read: nothing is opened.
    /// A variable only so that controlpaneltest can put a stand-in box in its place.
    static var boxOnUSB: () -> Bool = {
        guard let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return false }
        match["idVendor"] = vendorID
        match["idProduct"] = productID
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard service != 0 else { return false }
        IOObjectRelease(service)
        return true
    }

    /// The installed driver's version, from its bundle.
    static func driverVersion() -> String? {
        Bundle(path: driverBundlePath)?.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// The driver's status packet; a shorter packet (an older driver) is zero-filled.
    static func status(_ dev: AudioObjectID) -> SL2StatusPacket? {
        var addr = address(propStatus)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
              let cf = data?.takeRetainedValue() else { return nil }
        var packet = SL2StatusPacket()
        let bytes = cf as Data
        _ = withUnsafeMutableBytes(of: &packet) { dst in
            bytes.copyBytes(to: dst.bindMemory(to: UInt8.self), count: min(bytes.count, dst.count))
        }
        return packet
    }

    /// Send one MIDI-style message to the box (HID 0x41) and wait for its reply.
    @discardableResult
    static func sendHidi(_ dev: AudioObjectID, _ message: [UInt8]) -> Bool {
        // Build the command: [0] 0x41, [1..4] tag, [5] message length, [6...] the message.
        var request = [UInt8](repeating: 0, count: 64)
        request[0] = cmdHidi
        request[1] = 1
        request[5] = UInt8(message.count)
        request.replaceSubrange(6..<6 + message.count, with: message)
        // Writing 'sl2h' sends it.
        var addr = address(propHID)
        let cfIn = Data(request) as CFData
        var ref = Unmanaged.passUnretained(cfIn)   // the property's value is the CFDataRef itself
        let sent = withExtendedLifetime(cfIn) {
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFData>>.size), &ref)
        }
        guard sent == noErr else { return false }
        // Reading 'sl2h' returns the box's reply: 0x41 if it took the command.
        var reply: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &reply) == noErr,
              let out = reply?.takeRetainedValue() as Data? else { return false }
        return out.first == cmdHidi
    }

    /// Whether the box's power supply is plugged in, if the reports queued for this app since its last read say
    /// so: the newest one that does. The first read starts the queue, and returns none.
    static func reportedPower(_ dev: AudioObjectID) -> Bool? {
        var addr = address(propReports)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
              let bytes = data?.takeRetainedValue() as Data? else { return nil }
        var power: Bool?
        // 64 bytes a report: [0] its type, [5] the messages' length, [6...] messages of 3 bytes each.
        for start in stride(from: 0, through: bytes.count - 64, by: 64) {
            let report = [UInt8](bytes[start..<start + 64])
            guard report[0] == reportHidi else { continue }
            for at in stride(from: 6, through: 6 + min(Int(report[5]), 58) - 3, by: 3) where report[at + 1] == notePower {
                power = report[at] & 0xF0 == 0x90
            }
        }
        return power
    }

    static let propMeters = fourCC("sl2m")

    /// The peak level (0...1) of inputs 1-4 then outputs 1-4 since the last read. Reading keeps the
    /// driver measuring for another second; nil if the driver has no meters.
    static func meters(_ dev: AudioObjectID) -> [Float]? {
        var addr = address(propMeters)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
              let cf = data?.takeRetainedValue() else { return nil }
        let bytes = cf as Data
        guard bytes.count == 8 * MemoryLayout<Float32>.size else { return nil }
        var peaks = [Float32](repeating: 0, count: 8)
        _ = peaks.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
        return peaks
    }

    /// The output's main volume as a slider position (0...1) and in dB, or nil if there is none.
    static func volume(_ dev: AudioObjectID) -> (scalar: Float, db: Float)? {
        var scalarAddr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput)
        var dbAddr = address(kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeOutput)
        var scalar: Float32 = 0, db: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(dev, &scalarAddr, 0, nil, &size, &scalar) == noErr,
              AudioObjectGetPropertyData(dev, &dbAddr, 0, nil, &size, &db) == noErr else { return nil }
        return (scalar, db)
    }

    static func setVolume(_ dev: AudioObjectID, _ scalar: Float) {
        var addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput)
        var value = Float32(scalar)
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }

    /// The output mute, or nil if there is none.
    static func muted(_ dev: AudioObjectID) -> Bool? {
        var addr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    static func setMuted(_ dev: AudioObjectID, _ muted: Bool) {
        var addr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    /// System Settings' Sound pane, where the SL 2 can be chosen as the input device. On macOS 12 it is System
    /// Preferences' Sound pane, which has another identifier.
    static var soundSettings: URL? {
        if #available(macOS 13, *), !Legacy.views { return URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") }
        return URL(string: "x-apple.systempreferences:com.apple.preference.sound")
    }

    /// Audio MIDI Setup, where each output channel's volume is set.
    static let audioMIDISetup = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.audio.AudioMIDISetup")

    /// Update-Firmware.command, in the app's resources with the tools it runs: it gets Rane's newest
    /// firmware, installs it for sl2flash and writes it to the box, asking before it writes.
    static let firmwareScript = Bundle.main.url(forResource: "Update-Firmware", withExtension: "command",
                                                subdirectory: "Firmware")

    /// Run the firmware script in Terminal, where it asks for administrator approval and for
    /// confirmation before writing.
    static func updateFirmware() {
        guard let script = firmwareScript,
              let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Set the input safety offset (microseconds). The driver takes it only with nothing streaming,
    /// then has CoreAudio set the device up again with it, which takes about half a second.
    @discardableResult
    static func setInputSafety(_ dev: AudioObjectID, _ us: Int) -> Bool {
        var addr = address(propInSafety)
        let number = us as CFNumber
        var ref = Unmanaged.passUnretained(number)   // the property's value is the CFNumberRef itself
        return withExtendedLifetime(number) {
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFNumber>>.size), &ref)
        } == noErr
    }

    static func setSampleRate(_ dev: AudioObjectID, _ rate: Double) {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var value = rate
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &value)
    }

    static func uint32(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
        var addr = address(selector, scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : 0
    }

    /// The latency the driver reports in one direction, in frames: device latency, safety offset
    /// and the stream's latency (what an app adds to its own buffer).
    static func latencyFrames(_ dev: AudioObjectID, _ scope: AudioObjectPropertyScope) -> UInt32 {
        var total = uint32(dev, kAudioDevicePropertyLatency, scope) + uint32(dev, kAudioDevicePropertySafetyOffset, scope)
        var addr = address(kAudioDevicePropertyStreams, scope)
        var stream = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &stream) == noErr, stream != kAudioObjectUnknown {
            total += uint32(stream, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal)
        }
        return total
    }
}

// MARK: - What the panel shows

struct BoxState: Equatable {
    var streaming: Bool
    var sampleRate: Int
    var firmware: String
    var firmwareOutdated: Bool   // older than SL2Driver.latestFirmware
    var serial: String
    var phono: Bool
    var thru: [Bool]
    var fullSpeed: Bool      // connected at USB full speed, which carries no audio
    var externalPower: Bool? // its power supply is plugged in; nil until the box has said
    var outputLatencyMs: Double
    var inputLatencyMs: Double
    var volume: Volume?      // the main output volume; nil if none
    struct Volume: Equatable {
        let scalar: Float    // as a slider position, 0...1
        let db: Float
    }
    var muted: Bool?         // the output mute; nil if none
    var input: InputHealth?  // nil from a driver too old to report it
    struct InputHealth: Equatable {
        let safetyUs: Int        // the input safety offset (the setting, as CoreAudio is using it)
        let safetyAutoUs: Int    // what the driver chooses with no setting, for this USB controller; 0 from an older driver
        let earlyRead: UInt32    // 0 not judged yet, 1 working, 2 not working, 3 not possible on this Mac's USB controller
        let hubs: Int            // USB hubs between the box and the Mac
        let dropouts: UInt64     // IO cycles in which input wasn't captured in time, since the box connected
                                 // or the input safety offset changed
        let lost: Int            // times the Mac missed input from the box altogether, since it connected
        let lostAt: Date?        // the last of them
        /// These, with the counts of another.
        func withCounts(of o: InputHealth) -> InputHealth {
            InputHealth(safetyUs: safetyUs, safetyAutoUs: safetyAutoUs, earlyRead: earlyRead, hubs: hubs,
                        dropouts: o.dropouts, lost: o.lost, lostAt: o.lostAt)
        }
    }
}

enum PanelState: Equatable {
    case driverMissing(onUSB: Bool)  // the plug-in isn't loaded: nothing can reach the box (which may be on USB)
    case noBox              // no SL 2 attached
    case unlisted           // on USB, but the driver lists no device for it
    case bootloader         // attached, but in its USB bootloader: no firmware
    case connected(BoxState)
}

/// A repeating timer on the main run loop in its common modes, so it keeps firing while a control is
/// being dragged (event tracking), which a timer in the default mode does not.
@MainActor
func repeatingTimer(every interval: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
    let timer = Timer(timeInterval: interval, repeats: true) { _ in Task { @MainActor in body() } }
    RunLoop.main.add(timer, forMode: .common)
    return timer
}

/// A window of the app can be seen: not hidden, minimised or covered. What only a person looking needs waits for it.
@MainActor
func windowVisible() -> Bool {
    NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
}

@MainActor
final class PanelModel: ObservableObject {
    /// What the window shows. refresh() sets them every half second; only a different value tells the window, which otherwise
    /// renders itself again each time [measured: on a 2010 MacBook Air with macOS 12.7.6, the window's updates and layout took
    /// most of the panel's 39% of a core, 2026-12-17].
    var state: PanelState = .noBox { willSet { if newValue != state { objectWillChange.send() } } }
    var driverVersion: String? { willSet { if newValue != driverVersion { objectWillChange.send() } } }
    /// A short-lived message about something the user just tried (shown with the warnings).
    @Published var notice: String?
    private var noticeGeneration = 0
    /// The level meters, which read the device this model finds (not published: they redraw alone).
    let meters = MeterModel()
    private var timer: Timer?
    private(set) var device: AudioObjectID?
    /// What the box last said about its power supply, on this connection.
    private var externalPower: Bool?
    private var powerAsked: Date?
    var visible: () -> Bool = windowVisible
    /// The device whose volume and mute changes we are told of, and the listener that hears them.
    private var watched: AudioObjectID?
    private lazy var volumeListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.refresh() }
    }
    private static let watchedProperties = [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute].map {
        SL2Driver.address($0, kAudioObjectPropertyScopeOutput)
    }

    init() {
        meters.device = { [weak self] in self?.device }
        refresh()
        // The status changes from outside the app (the box's switch, other apps, plugging in):
        // read it twice a second. The volume and mute are followed as they change (watch).
        timer = repeatingTimer(every: 0.5) { [weak self] in self?.refresh() }
    }

    /// Be told when the device's main volume or mute changes (the menu bar, the volume keys, Audio
    /// MIDI Setup), so the slider follows at once rather than at the next status read.
    private func watch(_ dev: AudioObjectID?) {
        guard dev != watched else { return }
        if let old = watched {
            for var addr in Self.watchedProperties {
                AudioObjectRemovePropertyListenerBlock(old, &addr, DispatchQueue.main, volumeListener)
            }
        }
        if let new = dev {
            for var addr in Self.watchedProperties {
                AudioObjectAddPropertyListenerBlock(new, &addr, DispatchQueue.main, volumeListener)
            }
        }
        watched = dev
    }

    /// Follow the box's power supply: its reports, after asking once for its present state. Asked again every 2 s
    /// until it has answered, as it can be busy connecting, but only while the window can be seen.
    private func followPower(_ dev: AudioObjectID) {
        let reported = SL2Driver.reportedPower(dev)   // read first: it starts this app's queue
        if let reported { externalPower = reported }
        guard externalPower == nil, powerAsked.map({ visible() && Date().timeIntervalSince($0) >= 2 }) ?? true else { return }
        powerAsked = Date()
        SL2Driver.sendHidi(dev, SL2Driver.askState)
        // The box reports within a few milliseconds.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.refresh() }
    }
    private func forgetPower() { externalPower = nil; powerAsked = nil }

    func refresh() {
        driverVersion = SL2Driver.driverVersion()
        // No driver device: no box, a box the driver doesn't list, or no driver to list one.
        guard let dev = SL2Driver.device(), let s = SL2Driver.status(dev) else {
            device = nil
            watch(nil)
            forgetPower()
            let usb = SL2Driver.boxOnUSB()
            if !SL2Driver.pluginLoaded() { state = .driverMissing(onUSB: usb); return }
            state = usb ? .unlisted : .noBox
            return
        }
        device = dev
        watch(dev)
        // The bundle's version can't tell a debug build (make install DEBUG=1 replaces only the
        // binary in it); the running driver says so in its status.
        if s.debug_build != 0, let version = driverVersion { driverVersion = version + " (debug build)" }
        if s.boot_mode != 0 || s.connected == 0 { forgetPower() }
        if s.boot_mode != 0 { state = .bootloader; return }
        if s.connected == 0 { state = .noBox; return }
        followPower(dev)
        // Connected: collect what the panel shows.
        let rate = Double(s.sample_rate > 0 ? s.sample_rate : 44100)
        let volume = SL2Driver.volume(dev)
        let serial = withUnsafeBytes(of: s.serial) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        state = holdingCounts(.connected(BoxState(
            streaming: s.streaming != 0,
            sampleRate: Int(s.sample_rate),
            firmware: s.version_maj == 0 && s.version_min == 0 ? "—" : String(format: "%u.%02u", s.version_maj, s.version_min),
            firmwareOutdated: (s.version_maj != 0 || s.version_min != 0) &&
                (Int(s.version_maj), Int(s.version_min)) < SL2Driver.latestFirmware,
            serial: serial.isEmpty ? "—" : serial,
            phono: s.phono.0 != 0,
            thru: [s.thru.0 != 0, s.thru.1 != 0],
            fullSpeed: s.usb_link == 1,
            externalPower: externalPower,
            outputLatencyMs: Double(SL2Driver.latencyFrames(dev, kAudioObjectPropertyScopeOutput)) * 1000 / rate,
            inputLatencyMs: Double(SL2Driver.latencyFrames(dev, kAudioObjectPropertyScopeInput)) * 1000 / rate,
            volume: volume.map { BoxState.Volume(scalar: $0.scalar, db: $0.db) },
            muted: SL2Driver.muted(dev),
            input: s.in_safety_us == 0 ? nil : BoxState.InputHealth(
                safetyUs: Int(s.in_safety_us), safetyAutoUs: Int(s.in_safety_auto_us), earlyRead: s.early_read,
                hubs: Int(s.hub_depth), dropouts: s.in_dropouts, lost: Int(s.in_lost),
                lostAt: s.in_lost_at == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(s.in_lost_at))))))
    }

    /// The input counts climb with every IO cycle input is late, many times a second under load. Each change would redraw the whole
    /// window, its volume slider costly on macOS 12 [inferred from a sample: about 25 ms of CPU a time on a 2010 MacBook Air,
    /// 2026-12-17]. So a state whose counts alone changed keeps the counts shown before, unless a warning's text would change,
    /// and then only countsEvery after the last time they were shown. A warning that wasn't there before shows at once.
    static let countsEvery: TimeInterval = 5
    static var countsEveryForTest: TimeInterval?   // the test's own wait, in place of countsEvery
    private var countsShown = Date.distantPast
    func holdingCounts(_ next: PanelState) -> PanelState {
        guard case .connected(var box) = next, case .connected(let shown) = state,
              let fresh = box.input, let before = shown.input else { return next }
        let held = fresh.withCounts(of: before)
        if held != before { return next }   // more than the counts changed
        let was = PanelView.warnings(shown), now = PanelView.warnings(box)
        if was == now { box.input = held; return .connected(box) }   // nothing on screen changes
        if !was.isEmpty && Date().timeIntervalSince(countsShown) < (Self.countsEveryForTest ?? Self.countsEvery) { box.input = held; return .connected(box) }
        countsShown = Date()
        return next
    }

    /// Set the main output volume (a slider position, 0...1); the menu bar and Audio MIDI Setup follow.
    /// Any level above the minimum unmutes, as the macOS volume slider does. The window updates from
    /// the volume and mute listener (watch), so a slider drag costs one set per step, not a refresh.
    func setVolume(_ scalar: Float, unmuting muted: Bool) {
        guard let dev = device else { return }
        SL2Driver.setVolume(dev, scalar)
        if scalar > 0, muted { SL2Driver.setMuted(dev, false) }
    }

    func setMuted(_ muted: Bool) {
        guard let dev = device else { return }
        SL2Driver.setMuted(dev, muted)
    }

    /// Show a notice for 5 s, or until the next one.
    private func show(_ text: String) {
        notice = text
        noticeGeneration += 1
        let generation = noticeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if self.noticeGeneration == generation { self.notice = nil }
        }
    }

    /// Switch a deck's analogue thru (deck 0 or 1), then show what the box reports. Say so if it didn't take it, as the
    /// switch then only goes back.
    func setThru(deck: Int, on: Bool) {
        guard let dev = device else { return }
        if !SL2Driver.sendHidi(dev, [on ? 0x90 : 0x80, SL2Driver.noteThru[deck], 0]) {
            show("The \(deck == 0 ? "left" : "right") deck wasn't switched: the SL 2 didn't take the command.")
        }
        // The box reports the change within a few milliseconds; the driver keeps it in its status.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.refresh() }
    }

    /// Change the input safety offset. CoreAudio sets the device up again with it (the window shows the
    /// SL 2 as gone for a moment).
    func setInputSafety(_ us: Int) {
        guard let dev = device else { return }
        // Refused if an app started using the SL 2 since the window last looked: say so, for a while.
        if !SL2Driver.setInputSafety(dev, us) {
            show("The input safety offset wasn't changed: an app is using the SL 2.")
            refresh()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.refresh() }
    }

    /// Change the rate through CoreAudio: the driver changes the box's rate with the HAL's.
    func setSampleRate(_ rate: Int) {
        guard let dev = device else { return }
        SL2Driver.setSampleRate(dev, Double(rate))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refresh() }
    }
}

/// The level meters: each deck's input and output, read from the driver 20 times a second. They respond fast (a new peak at
/// once, falling the full range in a third of a second), so they show how promptly audio, a DVS record's timecode for one,
/// starts and stops.
///
/// Outside SwiftUI: a new level goes straight to the meters' layers (MeterBar), and the window is told nothing. Any change
/// SwiftUI is told of has it update and lay out the whole window, about 0.8 ms on an Apple silicon Mac, and on the 2010
/// MacBook Air with macOS 12.7.6 that, 20 times a second, was most of the panel's 39% of a core and WindowServer's 37%
/// [measured, 2026-12-17], CPU the box's input needs.
@MainActor
final class MeterModel {
    /// Peak level in dB (meterFloorDb...0) of each channel: inputs 1-4 (left deck L, R, right deck L, R),
    /// then outputs 1-4. Setting it shows it.
    var levels: [Float] = Array(repeating: MeterModel.meterFloorDb, count: 8) {
        didSet { for b in bars { b.bar.value?.show(levels[b.channel]) } }
    }
    /// The bottom of the meters: the bottom of the output volume's range (the driver's VOL_MIN_DB), so a meter and the volume slider
    /// share one scale.
    static let meterFloorDb: Float = -64
    /// Each tick reads the driver: a round trip into coreaudiod and the driver's host. 20 a second follows the music.
    static let ticksPerSecond = 20.0
    static let fallDbPerTick: Float = 9             // 180 dB a second
    private var timer: Timer?
    /// The meters on screen, each with its channel; a closed window's are gone.
    private var bars: [(bar: Weak<MeterBar>, channel: Int)] = []
    /// The device to read, from PanelModel.
    var device: () -> AudioObjectID? = { nil }

    init() {
        timer = repeatingTimer(every: 1.0 / Self.ticksPerSecond) { [weak self] in self?.tick() }
    }

    /// A meter on screen shows channel's level from now on.
    func attach(_ bar: MeterBar, channel: Int) {
        bars.removeAll { $0.bar.value == nil || $0.bar.value === bar }
        bars.append((Weak(bar), channel))
        bar.show(levels[channel])
    }

    private func tick() {
        // Read the driver only while the window can be seen: once nothing reads them, the driver stops
        // measuring (after a second), so a hidden or minimised panel costs nothing.
        guard windowVisible() else { return }
        let peaks = device().flatMap { SL2Driver.meters($0) } ?? Array(repeating: 0, count: 8)
        // A meter jumps up to a new peak and falls back fast, but not so fast that a short peak is gone
        // before it is drawn.
        let next = zip(levels, peaks).map { shown, peak in
            let db = peak > 0 ? max(20 * log10(peak), Self.meterFloorDb) : Self.meterFloorDb
            return max(db, shown - Self.fallDbPerTick)
        }
        // Only a change, so still meters aren't drawn again.
        if next != levels { levels = next }
    }
}

/// A reference that doesn't keep its object alive.
struct Weak<T: AnyObject> { weak var value: T?; init(_ v: T) { value = v } }

/// A horizontal level meter, from meterFloorDb to 0 dB on the volume slider's curve: green, then yellow from -12 dB, red from -3 dB,
/// as on a VU meter.
/// Core Animation layers: a track, and the bar, which clips three fixed segments laid out across the whole meter (one per
/// colour), so only the bar's width changes with the level (show), with no animation.
final class MeterBar: NSView {
    private let track = CALayer(), bar = CALayer()
    private let segments = MeterBar.zones.map { _ in CALayer() }
    private var db = MeterModel.meterFloorDb
    /// What the layers and the accessibility value last showed: a level that changes neither (under a pixel, the same whole
    /// dB) commits nothing, as each commit is drawn by the window [measured: the layer updates were most of the meter
    /// timer's time on a 2010 MacBook Air with macOS 12.7.6, 2026-12-17].
    private var drawnWidth: CGFloat = -1, spokenDb = Int.min
    private(set) var commits = 0   // times the layers were changed, for the test
    var label = "Level"

    /// Each segment's colour and the level it starts at.
    static let zones: [(from: Float, color: Color)] = [(MeterModel.meterFloorDb, .green), (-12, .yellow), (-3, .red)]
    /// How much of the meter a level covers, 0...1: the volume slider's position for that level (the driver's vol_db_to_scalar,
    /// CoreAudio's usual curve), so a full-scale signal with the slider at a quarter reaches a quarter of the meter.
    static func fraction(_ db: Float) -> CGFloat {
        let x = max(0, min(1, CGFloat((db - MeterModel.meterFloorDb) / -MeterModel.meterFloorDb)))
        return x * x
    }
    var fraction: CGFloat { Self.fraction(db) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        bar.masksToBounds = true
        segments.forEach { bar.addSublayer($0) }
        layer?.addSublayer(track); layer?.addSublayer(bar)
        paint()
        setAccessibilityElement(true); setAccessibilityRole(.levelIndicator)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ db: Float) {
        self.db = db
        let width = (bounds.width * fraction).rounded()
        if width != drawnWidth {
            drawnWidth = width; commits += 1
            CATransaction.begin(); CATransaction.setDisableActions(true)
            bar.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            bar.cornerRadius = min(bounds.height, width) / 2   // no rounding wider than the bar, nor a sliver for an empty one
            bar.isHidden = width < 1
            CATransaction.commit()
        }
        let whole = db <= MeterModel.meterFloorDb ? Int.min : Int(db.rounded())
        if whole != spokenDb {
            spokenDb = whole
            setAccessibilityLabel(label)
            setAccessibilityValue(whole == Int.min ? "silent" : "\(whole) dB")
        }
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.cornerRadius = bounds.height / 2
        track.frame = bounds
        // Each segment from its zone's level to the next zone's (the last to 0 dB), across the whole meter.
        for (i, segment) in segments.enumerated() {
            let to = i + 1 < Self.zones.count ? Self.fraction(Self.zones[i + 1].from) : 1
            let left = (bounds.width * Self.fraction(Self.zones[i].from)).rounded(), right = (bounds.width * to).rounded()
            segment.frame = CGRect(x: left, y: 0, width: right - left, height: bounds.height)   // edges rounded, so no gap between
        }
        CATransaction.commit()
        drawnWidth = -1   // a new size: draw the bar again
        show(db)
    }
    /// The colours follow light and dark mode.
    override func updateLayer() { paint() }
    private func paint() {
        track.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        for (segment, zone) in zip(segments, Self.zones) { segment.backgroundColor = NSColor(zone.color).cgColor }
    }
    override var wantsUpdateLayer: Bool { true }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

/// A meter in the window: a MeterBar showing one channel of the meters.
struct LevelMeter: NSViewRepresentable {
    let meters: MeterModel
    let channel: Int
    var label = "Level"
    func makeNSView(context: Context) -> MeterBar {
        let bar = MeterBar(frame: .zero)
        bar.label = label
        meters.attach(bar, channel: channel)
        return bar
    }
    func updateNSView(_ bar: MeterBar, context: Context) { meters.attach(bar, channel: channel) }
}

/// A deck's stereo meter: one bar for its left channel, one for its right.
struct StereoMeter: View {
    let meters: MeterModel
    let left: Int, right: Int   // indexes into meters.levels
    var body: some View {
        VStack(spacing: 3) {
            ForEach([("L", left), ("R", right)], id: \.0) { side, channel in
                HStack(spacing: 6) {
                    Text(side).font(.caption2).foregroundStyle(.secondary).frame(width: 8)
                    LevelMeter(meters: meters, channel: channel, label: side == "L" ? "Left" : "Right").frame(height: 6)
                }
            }
        }
    }
}

/// A labelled stereo meter row.
struct DeckMeterRow: View {
    let meters: MeterModel
    let name: String
    let left: Int, right: Int   // indexes into meters.levels
    var body: some View {
        LabeledRow(name, labelWidth: Self.labelWidth) { StereoMeter(meters: meters, left: left, right: right) }
    }

    /// The widest deck name, in the window's text: on macOS 12 each deck's name takes this width, so every meter starts at
    /// the same x, as the form lays them out from macOS 13.
    static let labelWidth: CGFloat = {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        return ceil(PanelView.deckNames.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0) + 1
    }()
}

// MARK: - The window

/// A section of the window. On macOS 13 and later, a form's own section. On macOS 12, whose form has no grouped style
/// (it puts each section's labels in a column of their own, and its headers against the rows), drawn by hand: the
/// header, the rows in a box, and the footer.
struct PanelSection<Content: View, Header: View, Footer: View>: View {
    let content: Content, header: Header, footer: Footer
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content(); self.header = header(); self.footer = footer()
    }
    var body: some View {
        if #available(macOS 13, *), !Legacy.views {
            Section { content } header: { header } footer: { footer }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                header.font(.headline)
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) { content }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                footer.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
extension PanelSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}
extension PanelSection where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(content: content, header: { Text(title) }, footer: { EmptyView() }) }
}

/// A row with a switch at the trailing edge, as a grouped form draws a toggle; macOS 12 would draw a checkbox.
struct SwitchRow: View {
    let title: String
    let isOn: Binding<Bool>
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; self.isOn = isOn }
    var body: some View {
        LabeledRow(title) { Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch) }
    }
}

/// A form row: a label, and its value or control at the trailing edge.
struct LabeledRow<Content: View>: View {
    let title: String
    let labelWidth: CGFloat?   // on macOS 12, the label this wide and the content in the rest; nil: the content at the end
    let content: Content
    init(_ title: String, labelWidth: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.labelWidth = labelWidth
        self.content = content()
    }
    var body: some View {
        // LabeledContent, which lays the row out in the form's style: macOS 13 and later. On macOS 12,
        // the label and the value in a row: the value at the end, or, with a label width, after a label that wide.
        if #available(macOS 13, *), !Legacy.views {
            LabeledContent { content } label: { Text(title) }
        } else if let labelWidth {
            HStack {
                Text(title).frame(width: labelWidth, alignment: .leading)
                content
            }
        } else {
            HStack {
                Text(title)
                Spacer()
                content
            }
        }
    }
}

extension LabeledRow where Content == Text {
    /// A row whose value is text.
    init(_ title: String, value: String) {
        self.init(title) { Text(value) }
    }
}

struct PanelView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Group {
            switch model.state {
            case .driverMissing(let onUSB):
                Message(symbol: "exclamationmark.triangle", title: "SL 2 driver not loaded",
                        text: (onUSB ? "The SL 2 is connected, but the driver isn't loaded. " : "") +
                              "Install the Rane SL 2 driver package, then open this app again.")
            case .noBox:
                Message(symbol: "cable.connector", title: "No SL 2 connected",
                        text: "Connect the SL 2 by USB.")
            case .unlisted:
                Message(symbol: "exclamationmark.triangle", title: "The SL 2 isn't ready",
                        text: "The SL 2 is connected, but the driver has no device for it. Unplug it and plug it in again.")
            case .bootloader:
                Message(symbol: "exclamationmark.triangle", title: "The SL 2's firmware isn't running",
                        text: "It passes no audio until its firmware is restored.") {
                    if SL2Driver.firmwareScript != nil {
                        Button("Restore Firmware…") { SL2Driver.updateFirmware() }
                    }
                }
            case .connected(let box):
                connected(box)
            }
        }
        // Every piece of text can be selected and copied (a serial number, a warning to paste into a
        // report); controls' own labels stay controls.
        .textSelection(.enabled)
    }

    /// One column of the connected view: a grouped form sized to its sections, so it never scrolls.
    private func column<Content: View>(@ViewBuilder _ sections: () -> Content) -> some View {
        Group {
            // The grouped form style, which puts the form in a scroll view, and turning that scrolling
            // off: macOS 13 and later. macOS 12's form has no grouped style, and lays sections out as
            // columns of labels: there the sections (PanelSection) are a plain stack.
            if #available(macOS 13, *), !Legacy.views {
                Form { sections() }
                    .formStyle(.grouped)
                    .scrollDisabled(true)
                    .scrollIndicators(.never)
            } else {
                VStack(alignment: .leading, spacing: 16) { sections() }
                    .padding()
            }
        }
        .frame(width: Self.columnWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
    static let columnWidth: CGFloat = 440
    /// The decks as the box marks them: the left deck is channels 1/2 (the firmware's deck 1, thru note
    /// 0x5C), the right deck channels 3/4 (deck 2, 0x5D), for inputs and outputs alike.
    static let deckNames = ["Left deck (1/2)", "Right deck (3/4)"]

    @ViewBuilder
    private func connected(_ box: BoxState) -> some View {
        HStack(alignment: .top, spacing: 0) {
            column { boxSections(box) }
            column { levelSections(box) }
        }
    }

    /// The left column: the box, its audio settings and the decks.
    @ViewBuilder
    private func boxSections(_ box: BoxState) -> some View {
        PanelSection("Rane SL 2") {
            LabeledRow("Status", value: box.streaming ? "Connected, streaming audio" : "Connected")
            // The firmware in red if it's older than the newest known, with a button that runs the
            // update (or, without the bundled script, the newest version beside it).
            LabeledRow("Firmware") {
                if box.firmwareOutdated {
                    HStack {
                        Text(box.firmware).foregroundColor(.red)
                        if SL2Driver.firmwareScript != nil {
                            Button("Update Firmware…") { SL2Driver.updateFirmware() }
                        } else {
                            Text(String(format: "(latest known: %d.%02d)", SL2Driver.latestFirmware.major, SL2Driver.latestFirmware.minor))
                        }
                    }
                } else {
                    Text(box.firmware)
                }
            }
            LabeledRow("Serial number", value: box.serial)
            LabeledRow("Driver", value: model.driverVersion ?? "—")
            if let input = box.input {
                LabeledRow("USB", value: input.hubs == 0 ? "Connected directly" :
                                             input.hubs == 1 ? "Through 1 hub" : "Through \(input.hubs) hubs")
            }
            LabeledRow("On External Power", value: box.externalPower.map { $0 ? "Yes" : "No" } ?? "—")
        }
        PanelSection {
            Picker("Sample rate", selection: Binding(get: { box.sampleRate },
                                                     set: { model.setSampleRate($0) })) {
                Text("44.1 kHz").tag(44100)
                Text("48 kHz").tag(48000)
            }
            LabeledRow("Output latency", value: String(format: "%.1f ms", box.outputLatencyMs))
            LabeledRow("Input latency", value: String(format: "%.1f ms", box.inputLatencyMs))
            if let input = box.input {
                Picker("Input safety offset", selection: Binding(get: { input.safetyUs },
                                                                 set: { model.setInputSafety($0) })) {
                    ForEach(Self.safetyChoices(input), id: \.self) { us in
                        Text(Self.ms(us) + Self.safetyNote(us, input)).tag(us)
                    }
                }
                .disabled(box.streaming)
            }
        } header: {
            Text("Audio")
        } footer: {
            Text("Latency as the driver reports it, not counting each app's own buffer (in Serato DJ: USB Buffer Size). Raise the input safety offset if you hear gaps in the input.")
                .foregroundStyle(.secondary)
        }
        PanelSection {
            ForEach(0..<2, id: \.self) { deck in
                SwitchRow("\(Self.deckNames[deck]) analogue thru", isOn: Binding(get: { box.thru[deck] },
                                                                         set: { model.setThru(deck: deck, on: $0) }))
            }
            LabeledRow("Input", value: box.phono ? "Phono" : "CD (line)")
        } header: {
            Text("Decks")
        } footer: {
            Text("Thru sends a deck's input straight to its outputs. The first app to play through the SL 2 switches the decks to USB, or Serato to how you left them, and they go back to thru when the last one stops. CD / Phono is the switch on the box, for both decks.")
                .foregroundStyle(.secondary)
        }
    }

    /// What the driver chooses with nothing set, as its status says: more on a USB controller whose input can't be read early.
    /// An older driver doesn't say, and chose 1.5 ms everywhere.
    static func safetyDefault(_ input: BoxState.InputHealth) -> Int { input.safetyAutoUs > 0 ? input.safetyAutoUs : 1500 }
    /// The input safety offsets to choose from, with the current setting and the driver's own choice among them.
    static func safetyChoices(_ input: BoxState.InputHealth) -> [Int] {
        Set([500, 1000, 1500, 2000, 3000, 4000, 8000, input.safetyUs, safetyDefault(input)]).sorted()
    }
    /// Below the default, input can drop out under load (measured: at 1 ms, 0.23 ms of margin left).
    static func safetyNote(_ us: Int, _ input: BoxState.InputHealth) -> String {
        us == safetyDefault(input) ? " (default)" : us < safetyDefault(input) ? " (not recommended)" : ""
    }
    static func ms(_ us: Int) -> String {
        us % 1000 == 0 ? "\(us / 1000) ms" : String(format: "%.1f ms", Double(us) / 1000)
    }

    /// What the panel warns about: a full-speed USB connection, input the driver couldn't read early,
    /// and input that was lost, or else came late.
    static func warnings(_ box: BoxState) -> [String] {
        var w: [String] = []
        // At full speed the box enumerates without its audio interfaces.
        if box.fullSpeed {
            w.append("The SL 2 is connected at USB full speed, which carries no audio. Connect it to a USB 2.0 (high-speed) port.")
        }
        guard let input = box.input else { return w }
        // Where the early read doesn't work, input can drop out below 8 ms (completion delivery).
        if input.earlyRead == 2 && input.safetyUs < 8000 {
            w.append("Input can't be read early on this Mac, so it can drop out at \(ms(input.safetyUs)). Set the input safety offset to 8 ms.")
        }
        // Where it isn't possible (a USB 2 controller), the driver's own offset allows for that; a setting under it (one kept
        // from an older version, say) doesn't.
        if input.earlyRead == 3 && input.safetyAutoUs > 0 && input.safetyUs < input.safetyAutoUs {
            w.append("Input can't be read early on this Mac's USB, so it can drop out at \(ms(input.safetyUs)). Set the input safety offset to \(ms(input.safetyAutoUs)) (default).")
        }
        // Input that never came: a longer offset can't help, and each loss also counts as many dropouts, so it is said
        // instead of them.
        if input.lost > 0 {
            let times = input.lost == 1 ? "once" : "\(input.lost) times"
            let at = input.lostAt.map { ", last at " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
            w.append("The Mac missed input from the SL 2 \(times) since it was connected\(at). Each time the decks' input was silent for a moment. If it keeps happening, quit other apps, then try another USB port.")
        } else if input.dropouts > 0 {
            let times = input.dropouts == 1 ? "once" : "\(input.dropouts) times"
            w.append("Input dropped out \(times) since the SL 2 was connected or the input safety offset changed. If you hear gaps in the input, raise the input safety offset.")
        }
        return w
    }

    /// The Outputs footer, with "Audio MIDI Setup" a link that opens it (plain text if it can't be found).
    private var outputsFooter: AttributedString {
        var text = AttributedString("The volume applies to everything the SL 2 plays, Serato's decks included, like the volume keys. Set each output channel's own volume in ")
        var app = AttributedString("Audio MIDI Setup")
        if let url = SL2Driver.audioMIDISetup { app.link = url }
        text.append(app)
        text.append(AttributedString("."))
        return text
    }

    /// Over the input meters while no app is using the SL 2: there is nothing to measure then (the decks are
    /// on thru and the box sends no audio), so say how to make them move, with "Sound Settings" a link to it.
    private var inputsIdleNote: AttributedString {
        var text = AttributedString("Choose the SL 2 as your input device in ")
        var pane = AttributedString("Sound Settings")
        if let url = SL2Driver.soundSettings { pane.link = url }
        text.append(pane)
        return text
    }

    /// The right column: any warnings, the input and output levels, and the output volume.
    @ViewBuilder
    private func levelSections(_ box: BoxState) -> some View {
        let warnings = (model.notice.map { [$0] } ?? []) + Self.warnings(box)
        if !warnings.isEmpty {
            PanelSection {
                ForEach(warnings, id: \.self) { text in
                    Label(text, systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        PanelSection {
            // The meters as one block (a VStack, or the overlay would collapse the rows into one),
            // greyed out with a note over them while nothing streams.
            VStack(spacing: 12) {
                DeckMeterRow(meters: model.meters, name: Self.deckNames[0], left: 0, right: 1)
                DeckMeterRow(meters: model.meters, name: Self.deckNames[1], left: 2, right: 3)
            }
            .padding(.vertical, 4)
            .opacity(box.streaming ? 1 : 0.3)
            .overlay {
                if !box.streaming {
                    Text(inputsIdleNote)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        } header: {
            Text("Inputs")
        } footer: {
            Text("The level of each deck's input, left and right, while an app is using the SL 2 (as its input or output device). With nothing using it the decks are on thru, and the box sends the computer no audio.")
                .foregroundStyle(.secondary)
        }
        PanelSection {
            if let volume = box.volume {
                LabeledRow("Volume") {
                    HStack {
                        Slider(value: Binding(get: { volume.scalar },
                                              set: { model.setVolume($0, unmuting: box.muted == true) }), in: 0...1)
                        Text(box.muted == true ? "Muted" : volume.scalar <= 0 ? "Off" : String(format: "%.0f dB", volume.db))
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
                    }
                }
            }
            if let muted = box.muted {
                SwitchRow("Mute", isOn: Binding(get: { muted }, set: { model.setMuted($0) }))
            }
            DeckMeterRow(meters: model.meters, name: Self.deckNames[0], left: 4, right: 5)
            DeckMeterRow(meters: model.meters, name: Self.deckNames[1], left: 6, right: 7)
        } header: {
            Text("Outputs")
        } footer: {
            Text(outputsFooter)
                .foregroundStyle(.secondary)
                // The link is the app's bundle: launch it (the default handler does nothing with an .app).
                .environment(\.openURL, OpenURLAction { url in
                    guard url.pathExtension == "app" else { return .systemAction }
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    return .handled
                })
        }
    }
}

struct Message<Actions: View>: View {
    let symbol: String, title: String, text: String
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title).font(.title3).bold()
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            actions()
        }
        .padding(32)
        .frame(width: PanelView.columnWidth)
    }
}

extension Message where Actions == EmptyView {
    init(symbol: String, title: String, text: String) {
        self.init(symbol: symbol, title: title, text: text) { EmptyView() }
    }
}

// MARK: - The app

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Starts the app for the macOS it runs on. A scene can't be chosen by `#available` inside an app's body
/// on macOS 12, so there is one app for each.
@main
enum SL2ControlPanelMain {
    static func main() {
        // Window, a single window, sized to its content (windowResizability): macOS 13 and later.
        if #available(macOS 13, *) {
            SL2ControlPanelApp.main()
        } else {
            SL2ControlPanelApp12.main()
        }
    }
}

@available(macOS 13, *)
struct SL2ControlPanelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = PanelModel()

    var body: some Scene {
        Window("SL 2 Control Panel", id: "main") {
            PanelView(model: model)
        }
        .windowResizability(.contentSize)
    }
}

/// On macOS 12: a window group with no New Window command, so the panel stays one window. Its window can
/// be made larger than the panel.
struct SL2ControlPanelApp12: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = PanelModel()

    var body: some Scene {
        WindowGroup("SL 2 Control Panel") {
            PanelView(model: model)
        }
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
