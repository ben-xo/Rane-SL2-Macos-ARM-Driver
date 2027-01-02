// RanePanel.swift — a Rane box's Control Panel, the same in every Rane driver (tools/shared.txt): a small app to see and set
// the box's state: connection, firmware and driver versions, sample rate, latency, each deck's analogue thru, the decks'
// input and output levels, and the output volume. The box's own file, tools/controlpanel/<Box>Panel.swift, says what the
// box is (boxModels, a BoxModel for each of the driver's models) and adds its own rows. It talks to the driver's HAL
// plug-in through CoreAudio by its custom properties, each named by the box's prefix, and sends the box no command of its
// own:
//   '<prefix>s'  the driver's status (RaneStatusPacket, plugin/RaneStatus.h)
//   '<prefix>t'  each deck's thru; written [deck, 1 or 0], that deck set as by hand; announced when one changes
//   '<prefix>q'  the box's reports the driver has queued for the app (a box with two USB ports)
//   '<prefix>m'  the peak level of each input and output channel since the last read
//   '<prefix>i'  the input safety offset setting, in microseconds (set with nothing streaming)
//   and the box's own values, where its driver has a property for them (BoxModel.ownProperty)
// and the device's standard output volume and mute.
// Built by tools/controlpanel/build-app.sh (make controlpanel).

import AppKit
import CoreAudio
import IOKit
import SwiftUI

// MARK: - The box, as its own file describes it

/// What the panel needs to know of a box. Its file (<Box>Panel.swift) sets `let boxModels`, one for each of the driver's
/// model rows (BoxModel(_:...), below: the box's facts, read through its bridging header) with what the rows don't hold
/// (the driver's own names, the panel's wording), and draws its own sections at the end of the left column (PanelView's
/// boxSections, an instance method, so they can use the model): the Decks section (decksSection) for a box with thru,
/// and any others. Each such section holds at least one row: an empty section is drawn as an empty box.
/// The shared sections always have rows (Audio and Inputs their own, Outputs its meters, Decks a thru switch for each
/// deck); a box's own section with nothing to show says what isn't known, as the Sixty's MIDI section's "Settings —" does
/// where the driver has no settings. The window shows one model at a time: thisBox, the one attached (Boxes).
struct BoxModel {
    /// Its name as printed on it ("SL 2"), in the window's text; with the maker's ("Rane SL 2"), the first section's title.
    let name: String, fullName: String
    /// What the driver's models are called together ("SL 2", "Sixty"): the app's name, and the window's text before a
    /// model is known.
    let family: String
    /// The driver: the model's device's UID, the plug-in's bundle ID, where its bundle is installed, and the prefix of its
    /// custom properties ("sl2").
    let deviceUID: String, pluginBundleID: String, driverBundlePath: String, propertyPrefix: String
    /// The project's page, which the About box links to.
    let projectPage: URL
    /// Its USB IDs: the vendor's, and every product ID it has, running its firmware or in its loader.
    let vendorID: Int, productIDs: [Int]
    /// The product IDs it reconnects with after HID command 0x1a, until it is power-cycled, which the driver doesn't open:
    /// the box is on USB, but not for the driver.
    var altProductIDs: [Int] = []
    /// The newest firmware known for it: the one its firmware update installs.
    let latestFirmware: (major: Int, minor: Int)
    /// What the window says while the box is in its loader, with no firmware running.
    let loaderTitle: String, loaderText: String
    /// Its decks, in the firmware's order, each named as its input pair ("Left Deck (1/2)"): the driver switches their thru
    /// ('<prefix>t').
    let decks: [String]
    /// Its stereo pairs from the computer's side, inputs and outputs apart, the decks' first: each named as the driver
    /// names its channels, less the side and " In" or " Out", and marked with its channels as on the box ("Left Deck (1/2)").
    let inPairs: [String], outPairs: [String]
    /// How many PHONO/CD switches it reports, in the status's phono[0...].
    let phonoSwitches: Int
    /// Its sample rates, the first until the driver reports one; and whether the computer sets the rate, through CoreAudio
    /// (a menu), or the window only shows it, as the box sets it or has one (the row's rate_owner).
    let rates: [Int]
    let setsRate: Bool
    /// Its USB ports, for a computer each: with two, the window shows which this Mac is on and whether another computer is
    /// on the other, and tells of a computer coming to it or going (the box's reports 0x49 and 0x46).
    let usbPorts: Int
    /// It reports whether its power supply is plugged in (the status's ext_power).
    let reportsPower: Bool
    /// Its firmware has been written by the driver's tools on a box of its kind, so the panel offers the update.
    let flasherProven: Bool
    /// What the window says of a report of the box's own, read from the driver's queue with the other port's (only for a box
    /// with two ports): a notice, or nil for none.
    let reportNotice: (([UInt8]) -> String?)?
    /// The overload flags it reports (the status's overload[]), shown as lights under the input meters; 0: none.
    var overloadFlags = 0
    /// Values of the box's own that the box's file reads through its driver (the SL 3's phono sensitivities), into
    /// BoxState.own: nil until the driver has them. PanelModel reads them once a connection, when the driver's status first says the box is connected,
    /// after the box's file sets one (readOwnAgain), and when the driver says they changed (ownProperty); nil: none.
    var readOwn: ((AudioObjectID) -> [Int]?)? = nil
    /// The driver's custom property that holds them, by the letter after its prefix ("c": '<prefix>c'), whose change
    /// the driver announces: the panel reads them again then. nil: the driver has none, so a change made elsewhere shows
    /// at the next connection.
    var ownProperty: String? = nil
    /// The channels the driver meters: each input, then each output.
    var meterChannels: Int { 2 * (inPairs.count + outPairs.count) }
    /// The app's name, and its window's title.
    var appName: String { "\(family) Control Panel" }
}

/// The driver's models (all: boxModels, from its file; a variable only so that controlpaneltest can add a stand-in
/// model), and which of them the window shows: the one whose device the driver lists, or else the one on USB; the first
/// until one is found.
enum Boxes {
    static var all = boxModels
    static var current = 0
    /// The box before a model is known, in a sentence: "the SL 2" for a driver with one model; "a Sixty-One, Sixty-Two
    /// or Sixty-Four" for several.
    static var anyOne: String {
        let names = all.map(\.name)
        return names.count == 1 ? "the \(names[0])" : "a " + names.dropLast().joined(separator: ", ") + " or " + names.last!
    }
}
/// The model the window shows.
var thisBox: BoxModel { Boxes.all[Boxes.current] }

extension BoxModel {
    /// A box from its driver's model row (plugin/RaneModel.h), with what the row doesn't hold: the driver's own names and
    /// IDs (its device UIDs are driverID's, rane_device_uid) and the loader's text.
    init(
        _ m: RaneModel, family: String, driverID: String, pluginBundleID: String, driverBundlePath: String, propertyPrefix: String,
        projectPage: URL, vendorID: Int, loaderTitle: String, loaderText: String,
        reportNotice: (([UInt8]) -> String?)?, readOwn: ((AudioObjectID) -> [Int]?)? = nil, ownProperty: String? = nil
    ) {
        // Each stereo pair's name: its left channel's, less " L" and then " In" or " Out", marked with its channels as on
        // the box ("Left Deck In L" -> "Left Deck (1/2)").
        func pairs(_ names: UnsafePointer<UnsafePointer<CChar>?>, _ count: UInt8) -> [String] {
            (0..<Int(count) / 2).map { p in
                var name = String(cString: names[2 * p]!)
                for suffix in [" L", " In", " Out"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
                return "\(name) (\(2 * p + 1)/\(2 * p + 2))"
            }
        }
        let inPairs = pairs(m.in_names, m.nch_in), outPairs = pairs(m.out_names, m.nch_out)
        let thru = Int(m.thru_pairs)
        var uid = [CChar](repeating: 0, count: 256)
        var row = m
        _ = rane_device_uid(&uid, uid.count, driverID, &row)
        self.init(
            name: String(cString: m.title), fullName: "Rane " + String(cString: m.title), family: family,
            deviceUID: String(cString: uid), pluginBundleID: pluginBundleID, driverBundlePath: driverBundlePath,
            propertyPrefix: propertyPrefix, projectPage: projectPage, vendorID: vendorID, productIDs: [Int(m.pid)],
            altProductIDs: m.alt_pid == 0 ? [] : [Int(m.alt_pid)],
            latestFirmware: (major: Int(m.fw_maj), minor: Int(m.fw_min)),
            loaderTitle: loaderTitle, loaderText: loaderText,
            decks: Array(inPairs.prefix(thru)),
            inPairs: inPairs, outPairs: outPairs, phonoSwitches: Int(m.phono_switches),
            rates: (0..<Int(m.nrates)).map { Int(m.rates[$0]) }, setsRate: m.rate_owner == RANE_RATE_HOST,
            usbPorts: Int(m.usb_ports), reportsPower: m.reports_power, flasherProven: m.flasher_proven,
            reportNotice: reportNotice, overloadFlags: Int(m.overload_flags),
            readOwn: readOwn, ownProperty: ownProperty)
    }
}

// MARK: - The driver, through CoreAudio

/// What differs on macOS 12, on any macOS: set only by controlpaneltest, which runs on a newer Mac, so that it checks it too.
enum Legacy { static var views = false }

enum Driver {
    // The box's reports, as the driver queues them: 64 bytes each.
    static let reportLength = 64

    static func fourCC(_ s: String) -> AudioObjectPropertySelector {
        s.utf8.reduce(0) { $0 << 8 | AudioObjectPropertySelector($1) }
    }
    static let propStatus = fourCC(thisBox.propertyPrefix + "s")
    static let propInSafety = fourCC(thisBox.propertyPrefix + "i")
    static let propQueue = fourCC(thisBox.propertyPrefix + "q")
    static let propThru = fourCC(thisBox.propertyPrefix + "t")
    // The box's reports of the other USB port, on a box with two: [5] the port's index.
    static let reportOtherGone: UInt8 = 0x46   // its computer disconnected
    static let reportOtherCame: UInt8 = 0x49   // a computer connected there

    static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// The box's CoreAudio device, listed by the driver while a box is attached: the first model's the driver lists, which
    /// the window then shows (Boxes.current).
    static func device() -> AudioObjectID? {
        for (i, model) in Boxes.all.enumerated() {
            var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
            var uid = model.deviceUID as CFString
            var dev = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            let err = withUnsafePointer(to: &uid) {
                AudioObjectGetPropertyData(
                    AudioObjectID(kAudioObjectSystemObject), &addr,
                    UInt32(MemoryLayout<CFString>.size), $0, &size, &dev)
            }
            if err == noErr && dev != kAudioObjectUnknown { Boxes.current = i; return dev }
        }
        return nil
    }

    /// The driver's plug-in is loaded in coreaudiod.
    static func pluginLoaded() -> Bool {
        var addr = address(kAudioHardwarePropertyTranslateBundleIDToPlugIn)
        var bundle = thisBox.pluginBundleID as CFString
        var plugin = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = withUnsafePointer(to: &bundle) {
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &addr,
                UInt32(MemoryLayout<CFString>.size), $0, &size, &plugin)
        }
        return err == noErr && plugin != kAudioObjectUnknown
    }

    /// A box in the USB registry, by any of a model's product IDs, with or without the driver: the first model found, which
    /// the window then shows (Boxes.current). Only the registry is read: nothing is opened. A variable only so that
    /// controlpaneltest can put a stand-in box in its place.
    static var boxOnUSB: () -> Bool = {
        for (i, model) in Boxes.all.enumerated() {
            let found = (model.productIDs + model.altProductIDs).contains { pid in
                guard let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return false }
                match["idVendor"] = model.vendorID
                match["idProduct"] = pid
                let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
                guard service != 0 else { return false }
                IOObjectRelease(service)
                return true
            }
            if found { Boxes.current = i; return true }
        }
        return false
    }

    /// The installed driver's version, from its bundle.
    static func driverVersion() -> String? {
        Bundle(path: thisBox.driverBundlePath)?.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// The driver's status packet; a shorter packet (an older driver) is zero-filled.
    static func status(_ dev: AudioObjectID) -> RaneStatusPacket? {
        var addr = address(propStatus)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
            let cf = data?.takeRetainedValue()
        else { return nil }
        var packet = RaneStatusPacket()
        let bytes = cf as Data
        _ = withUnsafeMutableBytes(of: &packet) { dst in
            bytes.copyBytes(to: dst.bindMemory(to: UInt8.self), count: min(bytes.count, dst.count))
        }
        return packet
    }

    /// The box's reports queued for this app since its last read, oldest first. Reading registers the app as a reader with
    /// the driver, which then keeps its reports for it.
    static func reports(_ dev: AudioObjectID) -> [[UInt8]] {
        var addr = address(propQueue)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
            let bytes = data?.takeRetainedValue() as Data?
        else { return [] }
        return stride(from: 0, to: bytes.count - reportLength + 1, by: reportLength).map {
            [UInt8](bytes[bytes.startIndex + $0..<bytes.startIndex + $0 + reportLength])
        }
    }

    /// Switch a deck's thru through the driver ('<prefix>t': [deck, 1 thru or 0 USB audio]), which sets it as by hand,
    /// whatever the box's own command is. True if the box took it.
    static func setThru(_ dev: AudioObjectID, deck: Int, on: Bool) -> Bool {
        var addr = address(propThru)
        let cfIn = Data([UInt8(deck), on ? 1 : 0]) as CFData
        var ref = Unmanaged.passUnretained(cfIn)   // the property's value is the CFDataRef itself
        return withExtendedLifetime(cfIn) {
            AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFData>>.size), &ref)
        } == noErr
    }

    static let propMeters = fourCC(thisBox.propertyPrefix + "m")

    /// The peak level (0...1) of each stereo pair's inputs, left then right, then each pair's outputs, since the last read. Reading
    /// keeps the driver measuring for another second; nil if the driver has no meters.
    static func meters(_ dev: AudioObjectID) -> [Float]? {
        var addr = address(propMeters)
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &data) == noErr,
            let cf = data?.takeRetainedValue()
        else { return nil }
        let bytes = cf as Data
        guard bytes.count == thisBox.meterChannels * MemoryLayout<Float32>.size else { return nil }
        var peaks = [Float32](repeating: 0, count: thisBox.meterChannels)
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
            AudioObjectGetPropertyData(dev, &dbAddr, 0, nil, &size, &db) == noErr
        else { return nil }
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

    /// System Settings' Sound pane, where the box can be chosen as the input device. On macOS 12 it is System
    /// Preferences' Sound pane, which has another identifier.
    static var soundSettings: URL? {
        if #available(macOS 13, *), !Legacy.views { return URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") }
        return URL(string: "x-apple.systempreferences:com.apple.preference.sound")
    }

    /// Audio MIDI Setup, where each output channel's volume is set.
    static let audioMIDISetup = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.audio.AudioMIDISetup")

    /// Update-Firmware.command, in the app's resources with the tools it runs: it gets Rane's newest
    /// firmware, installs it for the box's flasher and writes it to the box, asking before it writes.
    static var firmwareScript = Bundle.main.url(
        forResource: "Update-Firmware", withExtension: "command",
        subdirectory: "Firmware")   // var: the panel's test stands one in

    /// Run the firmware script in Terminal, where it asks for administrator approval and for
    /// confirmation before writing.
    static func updateFirmware() {
        guard let script = firmwareScript,
            let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        else { return }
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
    var boxRate: Int   // the box's own rate, where it reports one; 0 if not known
    var firmware: String
    var firmwareOutdated: Bool   // older than thisBox.latestFirmware
    var serial: String
    var phono: [Bool]   // each PHONO/CD switch: on PHONO
    var thru: [Bool]   // each deck: on thru
    var overload: [Bool] = []   // each overload flag the box reports: set
    var own: [Int]? = nil   // what the box's file read from the box itself (BoxModel.readOwn); nil until it answers
    var simulated: UInt32 = 0   // the driver runs a stand-in for the box (the status's simulated: RANE_SIMULATED_*); 0: a box
    var port: Int   // this Mac's USB port on the box: 1 = A, 2 = B, 0 = not known
    var otherPort: Int   // the other port: 1 = A, 2 = B, 0 = no computer there
    var fullSpeed: Bool   // connected at USB full speed, which carries no audio
    var externalPower: Bool?   // its power supply is plugged in; nil until the box has said
    var outputLatencyMs: Double
    var inputLatencyMs: Double
    var volume: Volume?   // the main output volume; nil if none
    struct Volume: Equatable {
        let scalar: Float   // as a slider position, 0...1
        let db: Float
    }
    var muted: Bool?   // the output mute; nil if none
    var input: InputHealth?   // nil from a driver too old to report it
    struct InputHealth: Equatable {
        let safetyUs: Int   // the input safety offset (the setting, as CoreAudio is using it)
        let safetyAutoUs: Int   // what the driver chooses with no setting, for this USB controller; 0 from an older driver
        let earlyRead: UInt32   // 0 not judged yet, 1 working, 2 not working, 3 finished packets only, on this Mac's USB controller
        let hubs: Int   // USB hubs between the box and the Mac
        let late: UInt64   // times input came too late to use, since the box connected or the input safety offset changed
        let lost: Int   // times the Mac missed input from the box altogether, since it connected
        let lostAt: Date?   // the last of them
        let damaged: Int   // times input was damaged or lost on the way, since the box connected
        let damagedAt: Date?   // the last of them
        /// These, with the counts of another.
        func withCounts(of o: InputHealth) -> InputHealth {
            InputHealth(
                safetyUs: safetyUs, safetyAutoUs: safetyAutoUs, earlyRead: earlyRead, hubs: hubs,
                late: o.late, lost: o.lost, lostAt: o.lostAt, damaged: o.damaged, damagedAt: o.damagedAt)
        }
    }
}

enum PanelState: Equatable {
    case driverMissing(onUSB: Bool)   // the plug-in isn't loaded: nothing can reach the box (which may be on USB)
    case noBox   // no box attached
    case unlisted   // on USB, but the driver lists no device for it
    case bootloader   // attached, but in its USB bootloader: no firmware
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

/// A USB port's name, as printed on the box.
func portName(_ port: Int) -> String {
    port == 1 ? "A" : port == 2 ? "B" : "?"
}

/// A sample rate as the window shows it: "44.1 kHz", "48 kHz"; "—" if not known.
func rateName(_ hz: Int) -> String {
    hz == 0 ? "—" : hz % 1000 == 0 ? "\(hz / 1000) kHz" : String(format: "%.1f kHz", Double(hz) / 1000)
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
    /// "Not Now" in the firmware update view: the full panel, until the app quits.
    var updateLater = false { willSet { if newValue != updateLater { objectWillChange.send() } } }
    var driverVersion: String? { willSet { if newValue != driverVersion { objectWillChange.send() } } }
    /// A short-lived message about something the user just tried (shown with the warnings).
    @Published var notice: String?
    private var noticeGeneration = 0
    /// The level meters, which read the device this model finds (not published: they redraw alone).
    let meters = MeterModel()
    private var timer: Timer?
    private(set) var device: AudioObjectID?
    /// What BoxModel.readOwn last read, and whether it has been asked this connection.
    private var own: [Int]?
    private var ownRead = false
    /// Whether a window can be seen (controlpaneltest sets its own).
    var visible: () -> Bool = windowVisible
    /// The device whose changes we are told of, and each property heard on it with its listener (watch).
    private var watched: AudioObjectID?
    private var heard: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    /// Show the status again; or read the box's own values again, then show them.
    private lazy var refreshListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.refresh() }
    }
    private lazy var ownListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.readOwnAgain() }
    }

    init() {
        meters.device = { [weak self] in self?.device }
        refresh()
        // The status changes from outside the app (the box's switch, other apps, plugging in):
        // read it twice a second. The volume and mute are followed as they change (watch).
        timer = repeatingTimer(every: 0.5) { [weak self] in self?.refresh() }
    }

    /// Be told, so the window follows at once rather than at the next status read, when the device's main volume or mute
    /// changes (the menu bar, the volume keys, Audio MIDI Setup), when a deck's thru changes (Serato or another app:
    /// '<prefix>t'), and when the box's own values change (Serato, another app), where the driver has a property for them. Moved to each new device, as the old one's properties go with it.
    private func watch(_ dev: AudioObjectID?) {
        guard dev != watched else { return }
        if let old = watched {
            for (address, listener) in heard {
                var addr = address
                AudioObjectRemovePropertyListenerBlock(old, &addr, DispatchQueue.main, listener)
            }
        }
        heard = []
        if let new = dev {
            heard = [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute].map {
                (Driver.address($0, kAudioObjectPropertyScopeOutput), refreshListener)
            }
            if !thisBox.decks.isEmpty { heard.append((Driver.address(Driver.propThru), refreshListener)) }
            if let letter = thisBox.ownProperty {
                heard.append((Driver.address(Driver.fourCC(thisBox.propertyPrefix + letter)), ownListener))
            }
            for (address, listener) in heard {
                var addr = address
                AudioObjectAddPropertyListenerBlock(new, &addr, DispatchQueue.main, listener)
            }
        }
        watched = dev
    }

    /// Forget what BoxModel.readOwn read, so it is read again at the next connection.
    private func forgetOwn() {
        own = nil
        ownRead = false
    }

    /// Read the box's own values (BoxModel.readOwn). The box has settled (the driver's status says connected only once
    /// it has its version, its routing and its status), so a box that doesn't answer is a fault to show, not one to wait
    /// out.
    private func readOwnNow(_ dev: AudioObjectID) {
        guard let read = thisBox.readOwn else { return }
        ownRead = true
        own = read(dev)
        if own == nil { show("The \(thisBox.name) didn't answer when its settings were read. Unplug it and plug it in again.") }
    }

    /// After the box's file has set one of its own values: read them again now, and show them.
    func readOwnAgain() {
        guard let dev = device else { return }
        readOwnNow(dev)
        refresh()
    }

    func refresh() {
        let version = Driver.driverVersion()
        // No driver device: no box, a box the driver doesn't list, or no driver to list one.
        guard let dev = Driver.device(), let s = Driver.status(dev) else {
            driverVersion = version
            device = nil
            watch(nil)
            forgetOwn()
            let usb = Driver.boxOnUSB()
            if !Driver.pluginLoaded() { state = .driverMissing(onUSB: usb); return }
            state = usb ? .unlisted : .noBox
            return
        }
        if dev != device { forgetOwn() }
        device = dev
        // The model Driver.device() picked: its meters, before the window draws them.
        meters.fit()
        watch(dev)
        // The bundle's version can't tell a debug build (make install DEBUG=1 replaces only the
        // binary in it); the running driver says so in its status. Set once: each new value draws the window again.
        driverVersion = s.debug_build != 0 ? version.map { $0 + " (debug build)" } : version
        if s.boot_mode != 0 { forgetOwn(); state = .bootloader; return }
        if s.connected == 0 { forgetOwn(); state = .noBox; return }
        if thisBox.usbPorts > 1 { readReports(dev) }
        // Newly connected and settled: read what the box's file reads from the box itself, if it reads anything.
        if !ownRead { readOwnNow(dev) }
        // Connected: collect what the panel shows.
        let rate = Double(s.sample_rate > 0 ? Int(s.sample_rate) : thisBox.rates[0])
        let volume = Driver.volume(dev)
        let serial = withUnsafeBytes(of: s.serial) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        state = holdingCounts(
            .connected(
                BoxState(
                    streaming: s.streaming != 0,
                    sampleRate: Int(s.sample_rate),
                    boxRate: Int(s.box_rate),
                    firmware: s.version_maj == 0 && s.version_min == 0 ? "—" : String(format: "%u.%02u", s.version_maj, s.version_min),
                    firmwareOutdated: (s.version_maj != 0 || s.version_min != 0)
                        && (Int(s.version_maj), Int(s.version_min)) < thisBox.latestFirmware,
                    serial: serial.isEmpty ? "—" : serial,
                    phono: withUnsafeBytes(of: s.phono) { $0.prefix(thisBox.phonoSwitches).map { $0 != 0 } },
                    thru: withUnsafeBytes(of: s.thru) { $0.prefix(thisBox.decks.count).map { $0 != 0 } },
                    overload: withUnsafeBytes(of: s.overload) { $0.prefix(thisBox.overloadFlags).map { $0 != 0 } },
                    own: own,
                    simulated: s.simulated,
                    port: Int(s.port_a),
                    otherPort: Int(s.port_b),
                    fullSpeed: s.usb_link == 1,
                    // The power supply as the box last reported it (the status's ext_power: 2 in, 1 out, 0 not known).
                    externalPower: s.ext_power == 0 ? nil : s.ext_power == 2,
                    outputLatencyMs: Double(Driver.latencyFrames(dev, kAudioObjectPropertyScopeOutput)) * 1000 / rate,
                    inputLatencyMs: Double(Driver.latencyFrames(dev, kAudioObjectPropertyScopeInput)) * 1000 / rate,
                    volume: volume.map { BoxState.Volume(scalar: $0.scalar, db: $0.db) },
                    muted: Driver.muted(dev),
                    input: s.in_safety_us == 0
                        ? nil
                        : BoxState.InputHealth(
                            safetyUs: Int(s.in_safety_us), safetyAutoUs: Int(s.in_safety_auto_us), earlyRead: s.early_read,
                            hubs: Int(s.hub_depth), late: s.in_late, lost: Int(s.in_lost),
                            lostAt: s.in_lost_at == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(s.in_lost_at)),
                            damaged: Int(s.in_damaged),
                            damagedAt: s.in_damaged_at == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(s.in_damaged_at))))))
    }

    /// Read the box's reports queued for this app and tell the user of those that change what the panel shows from outside
    /// it: a computer coming to the other USB port or going, and any the box's own file names (reportNotice). (Thru
    /// changes are in the status already.)
    private func readReports(_ dev: AudioObjectID) {
        for report in Driver.reports(dev) {
            switch report[0] {
            case Driver.reportOtherCame:
                show("A computer connected to the \(thisBox.name)'s other USB port (\(portName(Int(report[5]) + 1))).")
            case Driver.reportOtherGone:
                show("The computer on the \(thisBox.name)'s other USB port (\(portName(Int(report[5]) + 1))) disconnected.")
            default:
                if let text = thisBox.reportNotice?(report) { show(text) }
            }
        }
    }

    /// Each input count can climb once a second while its fault lasts. Each change would redraw the whole
    /// window, its volume slider costly on macOS 12 [inferred from a sample: about 25 ms of CPU a time on a 2010 MacBook Air,
    /// 2026-12-17]. So a state whose counts alone changed keeps the counts shown before, unless a warning's line would change,
    /// and then only countsEvery after the last time they were shown. With no warning shown yet, the first shows at once.
    static let countsEvery: TimeInterval = 5
    static var countsEveryForTest: TimeInterval?   // the test's own wait, in place of countsEvery
    private var countsShown = Date.distantPast
    func holdingCounts(_ next: PanelState) -> PanelState {
        guard case .connected(var box) = next, case .connected(let shown) = state,
            let fresh = box.input, let before = shown.input
        else { return next }
        let held = fresh.withCounts(of: before)
        if held != before { return next }   // more than the counts changed
        let was = PanelView.warnings(shown).map(\.line), now = PanelView.warnings(box).map(\.line)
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
        Driver.setVolume(dev, scalar)
        if scalar > 0, muted { Driver.setMuted(dev, false) }
    }

    func setMuted(_ muted: Bool) {
        guard let dev = device else { return }
        Driver.setMuted(dev, muted)
    }

    /// Show a notice for 5 s, or until the next one. (This and the refreshes below hold the panel weakly, as its timer and
    /// listeners do: a panel let go of stops listening then, not when its last notice or refresh is due.)
    func show(_ text: String) {
        notice = text
        noticeGeneration += 1
        let generation = noticeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if let self, self.noticeGeneration == generation { self.notice = nil }
        }
    }

    /// Switch a deck's analogue thru, then show what the box reports. Say so if it didn't take it, as the switch then only
    /// goes back.
    func setThru(deck: Int, on: Bool) {
        guard let dev = device else { return }
        if !Driver.setThru(dev, deck: deck, on: on) {
            show("\(thisBox.decks[deck]) wasn't switched: the \(thisBox.name) didn't take the command.")
        }
        // The box reports the change within a few milliseconds; the driver keeps it in its status.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.refresh() }
    }

    /// Change the input safety offset. CoreAudio sets the device up again with it (the window shows the
    /// box as gone for a moment).
    func setInputSafety(_ us: Int) {
        guard let dev = device else { return }
        // Refused if an app started using the box since the window last looked: say so, for a while.
        if !Driver.setInputSafety(dev, us) {
            show("The input safety offset wasn't changed: an app is using the \(thisBox.name).")
            refresh()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.refresh() }
    }

    /// Change the rate through CoreAudio: the driver changes the box's rate with the HAL's.
    func setSampleRate(_ rate: Int) {
        guard let dev = device else { return }
        Driver.setSampleRate(dev, Double(rate))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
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
    /// Peak level in dB (meterFloorDb...0) of each channel: the stereo pairs' inputs (the first pair's L, R, the next's L,
    /// R, ...), then their outputs, as many as the model shown has (fit). Setting it shows it.
    var levels: [Float] = Array(repeating: MeterModel.meterFloorDb, count: thisBox.meterChannels) {
        didSet { for b in bars { b.bar.value?.show(levels[b.channel]) } }
    }
    /// The bottom of the meters: the bottom of the output volume's range (the driver's VOL_MIN_DB), so a meter and the volume slider
    /// share one scale.
    static let meterFloorDb: Float = -64
    /// Each tick reads the driver: a round trip into coreaudiod and the driver's host. 20 a second follows the music.
    static let ticksPerSecond = 20.0
    static let fallDbPerTick: Float = 9   // 180 dB a second
    private var timer: Timer?
    /// The meters on screen, each with its channel; a closed window's are gone.
    private var bars: [(bar: Weak<MeterBar>, channel: Int)] = []
    /// The device to read, from PanelModel.
    var device: () -> AudioObjectID? = { nil }

    init() {
        timer = repeatingTimer(every: 1.0 / Self.ticksPerSecond) { [weak self] in self?.tick() }
    }

    /// As many levels as the model shown has channels: called where the model is picked (PanelModel.refresh), before the
    /// window draws that model's meters, and at each tick. Another model's start from the floor, and the meters of the
    /// model it replaces, still on screen until the window is drawn again, no longer follow them.
    func fit() {
        guard levels.count != thisBox.meterChannels else { return }
        bars.removeAll { $0.channel >= thisBox.meterChannels }
        levels = Array(repeating: Self.meterFloorDb, count: thisBox.meterChannels)
    }

    /// A meter on screen shows channel's level from now on. Not one the model shown doesn't have: when another model
    /// replaces one with more channels, SwiftUI updates the replaced model's meter views (LevelMeter.updateNSView) once
    /// more, inside the transaction that removes them, after fit() has sized levels for the new model. That is the
    /// framework's order, not a sizing error: controlpaneltest's "then the first again" swaps a bigger model out with the
    /// window laid out, and traps here without this guard.
    func attach(_ bar: MeterBar, channel: Int) {
        bars.removeAll { $0.bar.value == nil || $0.bar.value === bar }
        guard channel < levels.count else { return }
        bars.append((Weak(bar), channel))
        bar.show(levels[channel])
    }

    private func tick() {
        // Read the driver only while the window can be seen: once nothing reads them, the driver stops
        // measuring (after a second), so a hidden or minimised panel costs nothing.
        guard windowVisible() else { return }
        fit()
        let peaks = device().flatMap { Driver.meters($0) } ?? Array(repeating: 0, count: thisBox.meterChannels)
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
    static let barStart: CGFloat = 14   // from its edge to its bars: the "L" and "R", and the gap after them
    let meters: MeterModel
    let left: Int, right: Int   // indexes into meters.levels
    var body: some View {
        VStack(spacing: 3) {
            ForEach([("L", left), ("R", right)], id: \.0) { side, channel in
                HStack(spacing: 0) {
                    Text(side).font(.caption2).foregroundStyle(.secondary).frame(width: Self.barStart, alignment: .leading)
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

    /// The widest pair name, or "Volume" with its value, in the window's text: each of those rows' labels takes this width,
    /// so every meter starts at the same x, and the volume's slider with them.
    static var labelWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        let volume = width("Volume") + 10 + max(width("Muted"), width("-00 dB"))
        return ceil((thisBox.inPairs + thisBox.outPairs).map(width).reduce(volume, max)) + 1
    }
}

/// The box's overload flags, as a row of small lights numbered from 1: red while a flag is set.
struct OverloadFlags: View {
    let flags: [Bool]
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(flags.enumerated()), id: \.offset) { i, on in
                HStack(spacing: 3) {
                    Text("\(i + 1)").font(.caption2).foregroundStyle(.secondary)
                    Circle().fill(on ? AnyShapeStyle(.red) : AnyShapeStyle(.quaternary)).frame(width: 7, height: 7)
                }
                .accessibilityElement()
                .accessibilityLabel("Overload flag \(i + 1)")
                .accessibilityValue(on ? "set" : "clear")
            }
        }
    }
}

// MARK: - The window

/// Where a section's rows are, for the lines between them.
struct RowBounds: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}

/// A section of the window: the header, the rows in a box with a line between each two, and the footer. The header's, the
/// rows' and the footer's text all start at one x. Drawn by hand, as macOS 12's form has no grouped style, and a grouped
/// form's rows are too tall for the SL 4's to fit a 1440 x 900 screen.
struct PanelSection<Content: View, Header: View, Footer: View>: View {
    let content: Content, header: Header, footer: Footer
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content(); self.header = header(); self.footer = footer()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header.font(.headline).padding(.horizontal, 10)
            VStack(spacing: 0) { content }
                .backgroundPreferenceValue(RowBounds.self) { rows in
                    GeometryReader { box in
                        // A line along the top of each row but the first.
                        let tops = rows.map { box[$0].minY }.sorted().dropFirst()
                        ForEach(Array(tops.enumerated()), id: \.offset) { _, y in Divider().offset(y: y) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            footer.font(.subheadline).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10)
        }
    }
}
extension View {
    /// A row of a PanelSection: the box's whole width, no lower than a line of text needs, with a line between it and the
    /// row above it.
    func panelRow() -> some View {
        padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .anchorPreference(key: RowBounds.self, value: .bounds) { [$0] }
    }
}
extension PanelSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}
extension PanelSection where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(content: content, header: { Text(title) }, footer: { EmptyView() }) }
}

/// A row with a switch at the trailing edge.
struct SwitchRow: View {
    let title: String
    let isOn: Binding<Bool>
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; self.isOn = isOn }
    var body: some View {
        LabeledRow(title) { Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }
}

/// A menu of these choices, the chosen one's text ending beside the arrows, where a column of values ends. It is as wide as
/// its widest choice, so it stays as it is when the choice changes. AppKit's own pop-up button: SwiftUI's Picker keeps its
/// text at the other end.
struct ChoiceMenu<Value: Hashable>: NSViewRepresentable {
    let title: String, choices: [Value]   // the title is for VoiceOver
    let selection: Binding<Value>
    let name: (Value) -> String
    @Environment(\.isEnabled) private var enabled

    final class Chooser: NSObject {
        var menu: ChoiceMenu   // as the window last drew it
        init(_ menu: ChoiceMenu) { self.menu = menu }
        @objc func choose(_ button: NSPopUpButton) {
            menu.selection.wrappedValue = menu.choices[button.indexOfSelectedItem]
            // The window is drawn again only if something changed: a choice the driver didn't take is put back here.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.menu.show(in: button) }
        }
    }
    func makeCoordinator() -> Chooser { Chooser(self) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.alignment = .right
        button.target = context.coordinator
        button.action = #selector(Chooser.choose)
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.menu = self
        let names = choices.map(name)
        if button.itemTitles != names {
            button.removeAllItems()
            for name in names { button.menu?.addItem(withTitle: name, action: nil, keyEquivalent: "") }   // addItems drops a repeated name
        }
        show(in: button)
        button.isEnabled = enabled
        button.cell?.setAccessibilityLabel(title)   // VoiceOver reads the cell, not the button
    }
    private func show(in button: NSPopUpButton) {
        let index = choices.firstIndex(of: selection.wrappedValue) ?? -1
        if button.indexOfSelectedItem != index { button.selectItem(at: index) }
    }
}

/// A row with a menu at the trailing edge, of these choices.
struct MenuRow<Value: Hashable>: View {
    let title: String, choices: [Value]
    let selection: Binding<Value>
    let name: (Value) -> String
    init(_ title: String, _ choices: [Value], selection: Binding<Value>, name: @escaping (Value) -> String) {
        self.title = title; self.choices = choices; self.selection = selection; self.name = name
    }
    var body: some View {
        LabeledRow(title) { ChoiceMenu(title: title, choices: choices, selection: selection, name: name).fixedSize() }
    }
}

/// A row: a label, and its value or control at the trailing edge.
struct LabeledRow<Content: View>: View {
    let title: String
    let labelWidth: CGFloat?   // the label this wide and the content in the rest; nil: the content at the end
    let content: Content
    init(_ title: String, labelWidth: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.labelWidth = labelWidth
        self.content = content()
    }
    var body: some View {
        HStack {
            Text(title).frame(width: labelWidth, alignment: .leading)
            if labelWidth == nil { Spacer() }
            content.foregroundStyle(.secondary)
        }
        .panelRow()
    }
}

extension LabeledRow where Content == Text {
    /// A row whose value is text.
    init(_ title: String, value: String) {
        self.init(title) { Text(value) }
    }
}

/// Across the top of the window while the driver runs a stand-in for the box (a debug build's simulator, or one replaying a
/// tester's results): nothing shown was measured on a box.
struct SimulatedBanner: View {
    let replay: Bool
    var body: some View {
        VStack(spacing: 2) {
            Text("SIMULATED \(thisBox.name.uppercased())" + (replay ? ": REPLAY" : "")).font(.title2.bold())
            Text("No \(thisBox.name) is attached: the driver " + (replay ? "replays a tester's results" : "stands in for one") + ". Nothing here was measured.")
                .font(.callout)
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(Color.red)
    }
}

/// One of the panel's warnings (PanelView.warnings): a short line saying what happened, and what it means and what to do,
/// shown when asked for. Its identity is its fault, so a count that changes in the line leaves the explanation open.
struct Warning: Identifiable, Equatable {
    enum Fault { case fullSpeed, notReadEarly, damaged, missed, late }
    let fault: Fault, line: String, explanation: String
    var id: Fault { fault }
}

/// A warning's triangle and text; the brief notice (PanelModel.notice) is one too.
struct WarningLabel: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A warning's line, and a button that opens its explanation in a popover, over the window, which keeps its size.
struct WarningRow: View {
    let warning: Warning
    @State private var explained = false
    var body: some View {
        HStack(spacing: 6) {
            WarningLabel(text: warning.line)
            Spacer()
            Button {
                explained.toggle()
            } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("About this warning")
            .help("About this warning")
            .popover(isPresented: $explained, arrowEdge: .bottom) {
                Text(warning.explanation)
                    .textSelection(.enabled)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
            }
        }
        .panelRow()
    }
}

struct PanelView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Group {
            switch model.state {
            case .driverMissing(let onUSB):
                Message(
                    symbol: "exclamationmark.triangle", title: "\(thisBox.family) driver not loaded",
                    text: (onUSB ? "The \(thisBox.name) is connected, but the driver isn't loaded. " : "")
                        + "Install the Rane \(thisBox.family) driver package, then open this app again.")
            case .noBox:
                Message(
                    symbol: "cable.connector", title: "No \(thisBox.family) connected",
                    text: "Connect \(Boxes.anyOne) by USB.")
            case .unlisted:
                Message(
                    symbol: "exclamationmark.triangle", title: "The \(thisBox.name) isn't ready",
                    text: "The \(thisBox.name) is connected, but the driver has no device for it. Unplug it and plug it in again.")
            case .bootloader:
                Message(symbol: "exclamationmark.triangle", title: thisBox.loaderTitle, text: thisBox.loaderText) {
                    if thisBox.flasherProven && Driver.firmwareScript != nil {
                        Button("Restore Firmware…") { Driver.updateFirmware() }
                    }
                }
            case .connected(let box):
                // A box on older firmware: first the update, in a view the size of the notices above, so it is what the
                // owner sees. Audio keeps working meanwhile; "Not Now" shows the panel, whose firmware row keeps the button.
                if Self.showsFirmwareUpdate(box, later: model.updateLater) {
                    firmwareUpdate(box)
                } else {
                    connected(box)
                }
            }
        }
        // Every piece of text can be selected and copied (a serial number, a warning to paste into a
        // report); controls' own labels stay controls.
        .textSelection(.enabled)
    }

    /// One column of the connected view, its sections down it, which VoiceOver reads before the next column's.
    private func column<Content: View>(@ViewBuilder _ sections: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) { sections() }
            .padding()
            .frame(width: Self.columnWidth)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
    }
    static let columnWidth: CGFloat = 440

    /// The update view takes the window while the box's firmware is older than the newest known, until "Not Now": where the
    /// update has been proven on a box of its kind.
    static func showsFirmwareUpdate(_ box: BoxState, later: Bool) -> Bool { thisBox.flasherProven && box.firmwareOutdated && !later }

    /// The firmware update view: the box's firmware, the one recommended, and the update, its one button. "Not Now", a
    /// small link in the corner, shows the panel. The text is narrower than the column, so its three lines come out
    /// even, with no word or two left on the last (the versions are always four characters).
    private func firmwareUpdate(_ box: BoxState) -> some View {
        let latest = String(format: "%d.%02d", thisBox.latestFirmware.major, thisBox.latestFirmware.minor)
        return Message(
            symbol: "arrow.down.circle", title: "Update the \(thisBox.name)'s firmware",
            text: "This device runs firmware \(box.firmware) but \(latest) is recommended for this driver. "
                + "Firmware updates are extracted from the official Rane drivers.",
            textWidth: 330
        ) {
            Button("Update Firmware…") { Driver.updateFirmware() }
                .keyboardShortcut(.defaultAction)
                .disabled(Driver.firmwareScript == nil)
                .padding(.top, 4)
        }
        .overlay(alignment: .bottomTrailing) {
            Button("Not Now") { model.updateLater = true }
                .buttonStyle(.link)
                .font(.caption)
                .padding(12)
        }
    }

    @ViewBuilder
    private func connected(_ box: BoxState) -> some View {
        VStack(spacing: 0) {
            if box.simulated != 0 { SimulatedBanner(replay: box.simulated == UInt32(RANE_SIMULATED_REPLAY)) }
            HStack(alignment: .top, spacing: 0) {
                column { leftSections(box) }
                column { levelSections(box) }
            }
        }
    }

    /// The left column: the box, its audio settings, then the box's own sections (its file's boxSections: the decks, and
    /// any others).
    @ViewBuilder
    private func leftSections(_ box: BoxState) -> some View {
        PanelSection(thisBox.fullName) {
            LabeledRow("Status", value: box.streaming ? "Connected, streaming audio" : "Connected")
            // The firmware in red if it's older than the newest known, with a button that runs the
            // update (or, where the update isn't offered, the newest version beside it).
            LabeledRow("Firmware") {
                if box.firmwareOutdated {
                    HStack {
                        Text(box.firmware).foregroundColor(.red)
                        if thisBox.flasherProven && Driver.firmwareScript != nil {
                            Button("Update Firmware…") { Driver.updateFirmware() }
                        } else {
                            Text(String(format: "(latest: %d.%02d)", thisBox.latestFirmware.major, thisBox.latestFirmware.minor))
                        }
                    }
                } else {
                    Text(box.firmware)
                }
            }
            LabeledRow("Serial number", value: box.serial)
            LabeledRow("Driver", value: model.driverVersion ?? "—")
            if let input = box.input {
                LabeledRow(
                    "USB",
                    value: input.hubs == 0
                        ? "Connected directly"
                        : input.hubs == 1 ? "Through 1 hub" : "Through \(input.hubs) hubs")
            }
            if thisBox.reportsPower {
                LabeledRow("On External Power", value: box.externalPower.map { $0 ? "Yes" : "No" } ?? "—")
            }
            if thisBox.usbPorts > 1 {
                LabeledRow("Port A", value: Self.portState(1, box))
                LabeledRow("Port B", value: Self.portState(2, box))
            }
        }
        PanelSection {
            // The rate: set here; or set on the box or fixed, shown (with the box's own while the computer follows it).
            if thisBox.setsRate {
                MenuRow(
                    "Sample rate", thisBox.rates,
                    selection: Binding(
                        get: { box.sampleRate },
                        set: { model.setSampleRate($0) }), name: rateName)
            } else {
                LabeledRow("Sample rate") {
                    if box.boxRate != 0 && box.boxRate != box.sampleRate {
                        Text("\(rateName(box.sampleRate)), changing to \(rateName(box.boxRate))")
                    } else {
                        Text(rateName(box.sampleRate))
                    }
                }
            }
            LabeledRow("Output latency", value: String(format: "%.1f ms", box.outputLatencyMs))
            LabeledRow("Input latency", value: String(format: "%.1f ms", box.inputLatencyMs))
            LabeledRow("Channels", value: "\(2 * thisBox.inPairs.count) in, \(2 * thisBox.outPairs.count) out")
            if let input = box.input {
                MenuRow(
                    "Input safety offset", Self.safetyChoices(input),
                    selection: Binding(
                        get: { input.safetyUs },
                        set: { model.setInputSafety($0) })
                ) { Self.ms($0) + Self.safetyNote($0, input) }
                .disabled(box.streaming)
            }
        } header: {
            Text("Audio")
        } footer: {
            Text("Latency does not include app buffer (in Serato DJ: USB Buffer Size). Raise the input safety offset if you hear gaps in the input.")
                .foregroundStyle(.secondary)
        }
        boxSections(box)
    }

    /// Who is on one of a two-port box's USB ports (1 = A, 2 = B): this Mac, another computer or none; "—" until the box has
    /// said which port this Mac is on.
    static func portState(_ port: Int, _ box: BoxState) -> String {
        if box.port == 0 { return "—" }
        return port == box.port ? "This Mac" : box.otherPort == 0 ? "Disconnected" : "Connected"
    }

    /// The Decks section, which a box with thru draws in its boxSections: a thru switch for each deck (unless its rows
    /// hold them), then its rows; its footer says what thru does, then the box's own note.
    @ViewBuilder
    func decksSection<Rows: View>(
        _ box: BoxState, switches: Bool = true, footer: String = "",
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        PanelSection {
            if switches {
                ForEach(thisBox.decks.indices, id: \.self) { deck in
                    SwitchRow(
                        "\(thisBox.decks[deck]) analogue thru",
                        isOn: Binding(
                            get: { box.thru[deck] },
                            set: { model.setThru(deck: deck, on: $0) }))
                }
            }
            rows()
        } header: {
            Text("Decks")
        } footer: {
            Text("Thru sends a deck's input straight to its outputs. The first app to play through the \(thisBox.name) switches the decks to USB, or Serato to how you left them, and they go back to thru when the last one stops." + (footer.isEmpty ? "" : " " + footer))
                .foregroundStyle(.secondary)
        }
    }

    /// What the driver chooses with nothing set, as its status says: more on a USB 2 controller, whose input can be read only later.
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
    /// and input that was damaged, was missed or came late. Each is counted by its own cause, so none hides another. Only a line holds a count or a time: its explanation is the same however
    /// often it happens.
    static func warnings(_ box: BoxState) -> [Warning] {
        let name = thisBox.name
        func times(_ n: UInt64) -> String { n == 1 ? "once" : "\(n) times" }
        func last(_ at: Date?) -> String { at.map { ", last at " + $0.formatted(date: .omitted, time: .shortened) } ?? "" }
        var w: [Warning] = []
        // At full speed the box enumerates without its audio interfaces.
        if box.fullSpeed {
            w.append(
                Warning(
                    fault: .fullSpeed, line: "Connected at USB full speed: no audio",
                    explanation: "The \(name) needs a faster USB connection to carry audio. Connect it to a USB 2.0 (high-speed) port."))
        }
        guard let input = box.input else { return w }
        // Where the early read doesn't work, input can drop out below 8 ms (completion delivery).
        if input.earlyRead == 2 && input.safetyUs < 8000 {
            w.append(
                Warning(
                    fault: .notReadEarly, line: "Input can drop out at \(ms(input.safetyUs))",
                    explanation: "On this Mac, input reaches the driver too late for this setting. Set the input safety offset to 8 ms."))
        }
        // Where only finished packets can be read (a USB 2 controller), the driver's own offset allows for that; a setting under it (one kept
        // from an older version, say) doesn't.
        if input.earlyRead == 3 && input.safetyAutoUs > 0 && input.safetyUs < input.safetyAutoUs {
            w.append(
                Warning(
                    fault: .notReadEarly, line: "Input can drop out at \(ms(input.safetyUs))",
                    explanation:
                        "On this Mac, input reaches the driver too late for this setting. Set the input safety offset to \(ms(input.safetyAutoUs)) (default)."
                ))
        }
        // Input whose packets failed on the USB connection (plugin/engine/capture-faults.inc.m).
        if input.damaged > 0 {
            w.append(
                Warning(
                    fault: .damaged, line: "Input damaged \(times(UInt64(input.damaged)))\(last(input.damagedAt))",
                    explanation:
                        "Data from the \(name) was damaged or lost on the way, and its input was silent for a moment each time. Make sure the USB cable is well seated at both ends. If it keeps happening, try another USB port, then another cable. The count starts again when the \(name) is connected."
                ))
        }
        // Input the Mac didn't collect: a longer offset can't help. That the Mac was too busy is inferred, from the gaps of a
        // Mac under load (issue 59): the driver knows only that no request was there for the input, or that one failed.
        if input.lost > 0 {
            w.append(
                Warning(
                    fault: .missed, line: "Input missed \(times(UInt64(input.lost)))\(last(input.lostAt))",
                    explanation:
                        "The Mac was too busy to collect the \(name)'s input, and it was silent for a moment each time. If it keeps happening, quit other apps, then try another USB port. The count starts again when the \(name) is connected."
                ))
        }
        if input.late > 0 {
            w.append(
                Warning(
                    fault: .late, line: "Input late \(times(input.late))",
                    explanation:
                        "Some of the \(name)'s input reached the driver too late to use. If you hear gaps in the input, raise the input safety offset. The count starts again when the \(name) is connected or the offset changes."
                ))
        }
        return w
    }

    /// The Outputs footer: where the channels' own volumes are, or, where the driver has no volume, where there is more to
    /// see. "Audio MIDI Setup" is a link that opens it (plain text if it can't be found).
    static func outputsFooter(volume: Bool) -> AttributedString {
        var text = AttributedString(volume ? "Set each output channel's own volume in " : "See more in ")
        var app = AttributedString("Audio MIDI Setup")
        if let url = Driver.audioMIDISetup { app.link = url }
        text.append(app)
        text.append(AttributedString("."))
        return text
    }

    /// Over the input meters while no app is using the box: there is nothing to measure then (the decks are
    /// on thru and the box sends no audio), so say how to make them move, with "Sound Settings" a link to it.
    private var inputsIdleNote: AttributedString {
        var text = AttributedString("Choose the \(thisBox.name) as your input device in ")
        var pane = AttributedString("Sound Settings")
        if let url = Driver.soundSettings { pane.link = url }
        text.append(pane)
        return text
    }

    /// The right column: any warnings, the input and output levels, and the output volume.
    @ViewBuilder
    private func levelSections(_ box: BoxState) -> some View {
        let warnings = Self.warnings(box)
        if model.notice != nil || !warnings.isEmpty {
            PanelSection {
                if let notice = model.notice { WarningLabel(text: notice).panelRow() }
                ForEach(warnings) { WarningRow(warning: $0) }
            }
        }
        PanelSection("Inputs") {
            // The meters as one block (a VStack, or the overlay would collapse the rows into one),
            // greyed out with a note over them while nothing streams.
            VStack(spacing: 0) {
                ForEach(thisBox.inPairs.indices, id: \.self) { pair in
                    DeckMeterRow(meters: model.meters, name: thisBox.inPairs[pair], left: 2 * pair, right: 2 * pair + 1)
                }
            }
            .opacity(box.streaming ? 1 : 0.3)
            .overlay {
                if !box.streaming {
                    Text(inputsIdleNote)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .padding(.vertical, 6)
                }
            }
            if thisBox.overloadFlags > 0 { LabeledRow("Overload flags") { OverloadFlags(flags: box.overload) } }
        }
        PanelSection {
            if let volume = box.volume {
                // Its value beside its name, so that the slider starts and ends with the meters under it.
                HStack {
                    HStack {
                        Text("Volume")
                        Spacer(minLength: 0)
                        Text(box.muted == true ? "Muted" : volume.scalar <= 0 ? "Off" : String(format: "%.0f dB", volume.db))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: DeckMeterRow.labelWidth)
                    Slider(
                        value: Binding(
                            get: { volume.scalar },
                            set: { model.setVolume($0, unmuting: box.muted == true) }), in: 0...1
                    ) { Text("Volume") }
                    .labelsHidden()
                    .padding(.leading, StereoMeter.barStart)
                }
                .panelRow()
            }
            if let muted = box.muted {
                SwitchRow("Mute", isOn: Binding(get: { muted }, set: { model.setMuted($0) }))
            }
            // The outputs' meters after the inputs'.
            let outputs = 2 * thisBox.inPairs.count
            ForEach(thisBox.outPairs.indices, id: \.self) { pair in
                DeckMeterRow(meters: model.meters, name: thisBox.outPairs[pair], left: outputs + 2 * pair, right: outputs + 2 * pair + 1)
            }
        } header: {
            Text("Outputs")
        } footer: {
            Text(Self.outputsFooter(volume: box.volume != nil))
                .foregroundStyle(.secondary)
                // The link is the app's bundle: launch it (the default handler does nothing with an .app).
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        guard url.pathExtension == "app" else { return .systemAction }
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                        return .handled
                    })
        }
    }
}

struct Message<Actions: View>: View {
    let symbol: String, title: String, text: String
    /// The text's width, where a view sets one to balance its lines; otherwise the column's.
    var textWidth: CGFloat? = nil
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title).font(.title3).bold()
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .frame(maxWidth: textWidth)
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

/// The About box: macOS's own, with the app's icon and name, its version and a link to the project's page.
enum About {
    /// The app's version, which build-app.sh stamps from VERSION.
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    /// What it shows beside the icon and the name. `.version` is the build number macOS adds in brackets: the app has none
    /// of its own, so it is empty.
    static var options: [NSApplication.AboutPanelOptionKey: Any] {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        let link = NSAttributedString(
            string: "Project page on GitHub",
            attributes: [.link: thisBox.projectPage, .paragraphStyle: centred, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)])
        return [.applicationVersion: version, .version: "", .credits: link]
    }
}

/// The app menu's About item, which opens it.
struct AboutCommand: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(thisBox.appName)") { NSApp.orderFrontStandardAboutPanel(options: About.options) }
        }
    }
}

/// Starts the app for the macOS it runs on. A scene can't be chosen by `#available` inside an app's body
/// on macOS 12, so there is one app for each.
@main
enum ControlPanelMain {
    static func main() {
        // Window, a single window, sized to its content (windowResizability): macOS 13 and later.
        if #available(macOS 13, *) {
            ControlPanelApp.main()
        } else {
            ControlPanelApp12.main()
        }
    }
}

@available(macOS 13, *)
struct ControlPanelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = PanelModel()

    var body: some Scene {
        Window(thisBox.appName, id: "main") {
            PanelView(model: model)
        }
        .windowResizability(.contentSize)
        .commands { AboutCommand() }
    }
}

/// On macOS 12: a window group with no New Window command, so the panel stays one window. Its window can
/// be made larger than the panel.
struct ControlPanelApp12: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = PanelModel()

    var body: some Scene {
        WindowGroup(thisBox.appName) {
            PanelView(model: model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            AboutCommand()
        }
    }
}
