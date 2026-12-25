// test-control-panel.swift — the SL 2's part of controlpaneltest: its stand-in box, and its own checks (its power supply
// row). The checks every box shares, and the stand-in driver, are in test-panel-core.swift, which test-control-panel.sh
// builds with this and the app's own source.

import CoreAudio

/// The SL 2 behind the stand-in driver: it reports its power supply by itself (note 0x60), which the driver keeps in its
/// status; it takes Hidi messages (HID 0x41) and nothing else from the app.
enum BoxStandin {
    static var power = false
    static var asked = 0                    // requests for its state it was sent

    /// The box's part of the driver's status: the decks on thru, its power supply as its note 0x60 left it (where it
    /// answers), and its serial number.
    static func status(_ p: inout RaneStatusPacket) {
        p.thru = (1, 1, 0, 0)
        p.ext_power = Standin.attached && Standin.answers ? (power ? 2 : 1) : 0
        withUnsafeMutableBytes(of: &p.serial) { $0.copyBytes(from: Array("SL2.01.00".utf8)) }
    }
    /// A command from the app: its reply (the command echoed, as the box does), or nil where the box doesn't answer. The
    /// app may ask for the state and switch thru, nothing else: this box's other commands can write to it.
    static func command(_ c: [UInt8]) -> [UInt8]? {
        guard c[0] == 0x41 else { fatalError("sent the box command \(c[0])") }
        if c[5] == 4, Array(c[6..<10]) == [0xF0, 0x17, 0x04, 0xF7] { asked += 1 }
        return Standin.answers ? c : nil
    }
    /// Another of the driver's properties: the SL 2's has none the app reads beyond the shared ones.
    static func property(_ s: AudioObjectPropertySelector) -> [UInt8]? { nil }
    /// ... nor any the app writes.
    static func set(_ s: AudioObjectPropertySelector, _ value: UnsafeRawPointer) -> OSStatus? { nil }
    /// The driver has the box's output volume.
    static let volume = true
    /// Back on USB, with the supply in or out.
    static func plug(power on: Bool) { power = on; Standin.plugged() }
    /// The supply plugged in or out: the box reports it by itself, and the driver's status has it.
    static func supply(_ on: Bool) { power = on }
    /// Firmware older than the newest: 1.10, which Rane's earlier drivers carry.
    static let oldFirmware = (major: 1, minor: 10)
    /// A change in the status, for the window to be told of.
    static func change() { supply(!power) }
}

enum BoxTest {
    /// The CPU 100 meter ticks may take: the SL 2's 8 meters take 9 to 18 ms on an Apple silicon Mac.
    static let cpuLimitMs = 40.0
    /// The facts' thru line, as driver-facts.m prints it: each deck's thru note.
    static var thruFact: String { "thru notes" + thisBox.decks.map { String(format: " 0x%02x", $0.thruNote) }.joined() }

    /// The power supply row: the driver's status, which the app reads twice a second; the app never asks the box.
    @MainActor static func checks(_ check: Check) {
        let wait = ControlPanelTest.wait, row = ControlPanelTest.row
        for on in [true, false] {
            BoxStandin.plug(power: on)
            let m = PanelModel(); wait(0.3)
            check("opened with the supply \(on ? "in" : "out")", row(m), on ? "Yes" : "No")
        }
        BoxStandin.asked = 0
        let m = PanelModel(); wait(0.3)
        BoxStandin.supply(true); wait(0.8); check("plugged in while open", row(m), "Yes")
        BoxStandin.supply(false); wait(0.8); check("plugged out again", row(m), "No")
        check("never asks the box itself", "\(BoxStandin.asked)", "0")
        Standin.unplug(); wait(0.8); check("the box unplugged", row(m), "no box")
        BoxStandin.plug(power: false); wait(0.8); check("back, with the supply out", row(m), "No")
        Standin.answers = false; Standin.unplug(); wait(0.8); BoxStandin.plug(power: true); wait(0.8); check("back, the box not reporting it", row(m), "—")
        Standin.answers = true; wait(0.8); check("then reporting it", row(m), "Yes")
    }
}
