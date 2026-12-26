// SL2Panel.swift — the Rane SL 2's part of its Control Panel: what the box is, and its own rows. The rest of the app,
// the same in every Rane driver, is tools/controlpanel/RanePanel.swift.

import SwiftUI

/// From the driver's model row (plugin/SL2Models.h, through SL2Panel-Bridging.h), with the driver's own names, which
/// tools/device.sh (APP_NAME, DRIVER_PATH, REPO) and the plug-in's Info.plist (its bundle ID) also hold, and the panel's wording.
/// controlpaneltest compares the result with what the driver serves (driver-facts.m).
let boxModels = (0..<rane_model_count()).map { i in
    BoxModel(
        rane_model_at(i).pointee, family: "SL 2",
        driverID: String(cString: kDriverID), pluginBundleID: "io.github.pepeleedj.sl2device",
        driverBundlePath: "/Library/Audio/Plug-Ins/HAL/SL2Device.driver", propertyPrefix: "sl2",
        projectPage: URL(string: "https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver")!, vendorID: Int(SL2_VID),
        // Its bootloader has no firmware: a box there passes no audio until its firmware is written again.
        loaderTitle: "The SL 2's firmware isn't running", loaderText: "It passes no audio until its firmware is restored.",
        reportNotice: nil)
}

extension PanelView {
    /// The SL 2's own section: its Decks, with its CD/PHONO switch after the thru switches.
    func boxSections(_ box: BoxState) -> some View {
        decksSection(box, footer: "CD / Phono is the switch on the box, for both decks.") {
            LabeledRow("Input", value: box.phono[0] ? "Phono" : "CD (line)")
        }
    }
}
