// SL2Panel.swift — the Rane SL 2's part of its Control Panel: what the box is, and its own rows. The rest of the app,
// the same in every Rane driver, is tools/controlpanel/RanePanel.swift.

import SwiftUI

let thisBox = BoxModel(
    name: "SL 2", fullName: "Rane SL 2",
    deviceUID: "com.rane.sl2.hal.device", pluginBundleID: "io.github.pepeleedj.sl2device",
    driverBundlePath: "/Library/Audio/Plug-Ins/HAL/SL2Device.driver", propertyPrefix: "sl2",
    // One product ID, running its firmware and in its bootloader alike.
    vendorID: 0x1cc5, productIDs: [0x0013],
    // 2.00, the image in Rane's last driver (SL2Api 2.0.1f2); sl2flash installs it (tools/firmware/README.md). Rane's
    // earlier drivers carry 1.10.
    latestFirmware: (major: 2, minor: 0),
    // Its bootloader has no firmware: a box there passes no audio until its firmware is written again.
    loaderTitle: "The SL 2's firmware isn't running", loaderText: "It passes no audio until its firmware is restored.",
    // The decks as the box marks them: the left deck is channels 1/2 (the firmware's deck 1, thru note 0x5C), the right
    // deck channels 3/4 (deck 2, 0x5D), for inputs and outputs alike (docs/SL2-COMMANDS.md).
    decks: [BoxModel.Deck(name: "Left deck (1/2)", called: "the left deck", thruNote: 0x5C),
            BoxModel.Deck(name: "Right deck (3/4)", called: "the right deck", thruNote: 0x5D)],
    // One CD/PHONO switch, for both decks (the box's note 0x61).
    phonoSwitches: 1,
    rates: [44100, 48000])

extension PanelView {
    /// The SL 2's own row in the Decks section, after the thru switches: its CD/PHONO switch.
    static func boxDeckRows(_ box: BoxState) -> some View {
        LabeledRow("Input", value: box.phono[0] ? "Phono" : "CD (line)")
    }
    /// The end of the Decks section's footer.
    static let decksFooterNote = "CD / Phono is the switch on the box, for both decks."
}
