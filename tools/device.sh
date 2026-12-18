# tools/device.sh: the device's facts, one name for each, for every script that needs one, which sources this
# file; it is never run. No shared script sets these names itself (check-package's check 16). Every Rane driver has this file, the same but for
# its device block (tools/shared.txt checks it).
#
# Only assignments and comments, so that sourcing it runs nothing: no command, no function, no array, no
# export. A value may use only names set above it. Bash 3.2 and sh both read it.
#
# The names the device block sets:
#   DEV            the CoreAudio device's name, as the latency tools find it; and the name in texts
#   UNIT           what texts call it: box or mixer
#   SLUG           the driver's slug: its file names (tools/kit/<SLUG>kit.sh) and tools/shared.txt's lists
#   SUBSYS         the driver's log subsystem
#   LOG_TAG        the tag in each of the driver's log lines, [<LOG_TAG>]
#   DRIVER         the driver's binary, in <DRIVER>.driver; it logs "<DRIVER> <version> (release) ..."
#   PANEL_NAME     the status tool (make panel), installed in /usr/local/bin
#   FLASHER        the firmware flasher, at the repository's top (make flash); "": none
#   USB_ID         the vendor and product IDs the driver opens, decimal, "<vendor> <product>"
#   USB_ID_ALL     every identity the device can show on USB, as USB_ID, for the kit's and the diagnostic's reports
#   USB_FIRMWARE   how its firmware shows: bcdDevice > 0, or "name" (a USB Product Name)
#   USB_BOOT_BCD   a bcdDevice meaning no firmware (an updater's), decimal, if not 0; "": none
#   SERIAL_ALL     the USB serial-number string every unit reports
#   REPO           the repository on GitHub, <owner>/<name>
#   PKG_ID         the installer package's receipt
#   PKG_FILE       the installer package (make package builds it into build/)
#   ZIP_TOP        the download zip's one folder
#   ZIP_FILE       the download zip (make package builds it into build/)

# ============================================================================================================
# The device: everything here is particular to the SL 2.
DEV="SL 2"
UNIT=box
SLUG=sl2
SUBSYS=com.rane.sl2
LOG_TAG=SL2
DRIVER=SL2Device
PANEL_NAME=sl2panel
FLASHER=sl2flash
USB_ID="7365 19"
USB_ID_ALL="$USB_ID"
USB_FIRMWARE=bcdDevice
USB_BOOT_BCD=""
SERIAL_ALL=SL2.01.00
REPO=pepeleedj/Rane-SL2-Macos-ARM-Driver
PKG_ID=com.pepelee.ranesl2.driver
PKG_FILE=RaneSL2-macOS-Universal.pkg
ZIP_TOP=Rane-SL2-Installer
ZIP_FILE=$ZIP_TOP-macOS-Universal.zip
# ============================================================================================================

# The names that follow from the block, the same for every driver.
DRIVER_BUNDLE=$DRIVER.driver                              # its host process is "Core Audio Driver (<DRIVER_BUNDLE>)"
DRIVER_PATH=/Library/Audio/Plug-Ins/HAL/$DRIVER_BUNDLE    # where the package installs it
DRIVER_PLIST=$DRIVER_PATH/Contents/Info.plist
HOST_BUNDLE="$DRIVER\\.driver"                            # the bundle as a pattern, for its host process's name
PANEL_INSTALLED=/usr/local/bin/$PANEL_NAME
