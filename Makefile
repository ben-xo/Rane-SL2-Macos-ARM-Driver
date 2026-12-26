CC = clang
# CC_BOTH: clang for both architectures in one command. Apple's clang leaves four empty folders in TMPDIR each time it
# does that (none for one architecture), so here TMPDIR is build/tmp, which make clean removes with build/.
CC_BOTH = mkdir -p build/tmp && TMPDIR=build/tmp $(CC) -arch arm64 -arch x86_64
VERSION ?= $(shell tr -d '[:space:]' < VERSION)
ifeq ($(VERSION),)
$(error no version: VERSION is missing or empty)
endif
# -Werror=unguarded-availability: a call that Apple's headers mark as newer than macOS 12 stops the build. What they
# don't mark, check-macos-calls looks for in the built binaries. OLDEST: for everything built to run on a Mac
OLDEST = -mmacosx-version-min=12.0 -Werror=unguarded-availability
# -Wall -Wextra -Werror: every warning stops the build, so one can't pass unread behind a PASS line (and the build is the
# same everywhere it is made). WARN is for what is built without CFLAGS; the test scripts that compile give the same.
# -Wno-unused-parameter: every parameter -Wextra finds unused is one a fixed signature gives: the HAL's plug-in
# interface, CoreAudio's listeners and IO procs, IOKit's notifications, Rane's Api functions, the engine's hooks, and the
# tests' stand-ins for system calls.
WARN = -Wall -Wextra -Wno-unused-parameter -Werror
CFLAGS = -fobjc-arc -O2 $(WARN) $(OLDEST) -DSL2_VERSION=\"$(VERSION)\"
# make plugin DEBUG=1 builds the driver with its streaming diagnostics and its debug commands
# (tools/latency/bin/sl2dbg: test hooks); make install DEBUG=1 also installs it
PLUGIN_DEFS = $(if $(DEBUG),-DSL2_DEBUG=1)
# the device's slug (its file names, as tools/kit/<SLUG>kit.sh: make kittest) and its package's file, from
# tools/device.sh
SLUG := $(shell . tools/device.sh && echo "$$SLUG")
PKG_FILE := $(shell . tools/device.sh && echo "$$PKG_FILE")
ifeq ($(SLUG),)
$(error no slug: tools/device.sh is missing or sets no SLUG)
endif

all: plugin api panel dump flash controlpanel

# -fobjc-arc-exceptions: the driver catches exceptions from USB calls and carries on (usb_guard), so what the
# interrupted function held has to be released too, or a leaked interface would keep the box busy
plugin:
	$(CC_BOTH) -bundle $(CFLAGS) -fobjc-arc-exceptions $(PLUGIN_DEFS) -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost plugin/SL2Device.m -o SL2Device
	tools/check-kernel-buffers.sh SL2Device
	tools/check-macos-calls.sh SL2Device

# every buffer the driver and sl2flash hand to the kernel is page-safe: the transaction lists aligned in
# the built driver (check-txlists, docs/SL2-AUDIO-ENGINE.md bug catalogue entry 82), and no IO buffer
# made on the heap (AGENTS.md, "Platform lessons"); make plugin runs it too
check-kernel-buffers:
	tools/check-kernel-buffers.sh SL2Device

# analyze: the Clang static analyzer over everything built from C and Objective-C, each with its own build's flags, in
# each slice: the driver (release and debug), SL2Api, the tools, sl2apitest, the latency tools, and the host tests that
# build the driver's or SL2Api's own source with stand-ins. A finding stops it (-analyzer-werror); a proven false alarm is told so
# in the code, with its reason. A stand-in's leak must be found first, so a run that checks nothing can't pass.
# check-package runs it (check 21).
ANALYZE = $(CC) --analyze --analyzer-output text -Xanalyzer -analyzer-werror
analyze1 = for a in arm64 x86_64; do $(ANALYZE) -arch $$a $(1) -o /dev/null || exit 1; done
analyze:
	@mkdir -p build && printf '#include <stdlib.h>\nint main(void) { char *p = malloc(8); return p != 0; }\n' > build/analyze-standin.c
	@if $(ANALYZE) build/analyze-standin.c -o /dev/null 2>/dev/null; then echo "analyze: FAIL: a stand-in's leak isn't found"; exit 1; fi
	@$(call analyze1,$(CFLAGS) -fobjc-arc-exceptions plugin/SL2Device.m)
	@$(call analyze1,$(CFLAGS) -fobjc-arc-exceptions -DSL2_DEBUG=1 plugin/SL2Device.m)
	@$(call analyze1,$(CFLAGS) -Iplugin tools/SL2Api.m)
	@$(call analyze1,$(CFLAGS) -Iplugin tools/sl2panel.m)
	@$(call analyze1,$(CFLAGS) tools/SL2Passthrough.m)
	@$(call analyze1,$(CFLAGS) tools/sl2dump.m)
	@$(call analyze1,$(CFLAGS) -Itools tools/firmware/sl2flash.m)
	@$(call analyze1,-fobjc-arc -O2 $(WARN) -mmacosx-version-min=12.0 tools/macos-calls.m)
	@$(call analyze1,-O2 $(WARN) $(OLDEST) tools/sl2apitest.c)
	@for t in $(LATENCY_TOOLS); do $(call analyze1,-O2 $(WARN) $(OLDEST) tools/latency/$$t.c); done
	@$(call analyze1,$(CFLAGS) -fobjc-arc-exceptions -Iplugin tools/test-usb-faults.m)
	@$(call analyze1,$(CFLAGS) -DSL2_DEBUG=1 -fobjc-arc-exceptions -Iplugin tools/test-usb-faults.m)
	@$(call analyze1,$(CFLAGS) -Iplugin tools/test-reports.m)
	@$(call analyze1,$(CFLAGS) -Iplugin -Itools tools/test-api-core.m)
	@$(call analyze1,$(CFLAGS) -Iplugin -Itools tools/test-panel-peaks.m)
	@$(call analyze1,$(CFLAGS) -Iplugin -Itools tools/test-panel-commands.m)
	@echo "analyze: PASS"

# the transaction lists' alignment alone (part of check-kernel-buffers)
check-txlists:
	tools/check-txlists.sh SL2Device

# macos-calls: the program that looks the calls up on a Mac with macOS 12, for tools/macos12-calls.txt; it builds for
# that Mac, and runs there (tools/macos-calls.m)
macos-calls:
	@mkdir -p build
	$(CC_BOTH) -fobjc-arc -O2 $(WARN) -mmacosx-version-min=12.0 -framework Foundation tools/macos-calls.m -o build/macos-calls

# build the driver and install it into the installed driver bundle, then restart coreaudiod
# (tools/install-sl2.sh; asks for administrator approval). The release package must be installed first.
# make install DEBUG=1 installs a debug build; make install puts a release build back.
install: plugin
	sudo tools/install-sl2.sh

api:
	$(CC_BOTH) -dynamiclib $(CFLAGS) -install_name /Library/Frameworks/SL2Api.framework/Versions/A/SL2Api -current_version $(VERSION) -compatibility_version 1.0.0 -framework Foundation -framework CoreAudio -framework IOKit -Iplugin tools/SL2Api.m -o SL2Api
	tools/check-api-exports.sh SL2Api tools/api-exports/SL2Api.txt
	tools/check-macos-calls.sh SL2Api

panel:
	$(CC_BOTH) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Iplugin tools/sl2panel.m tools/SL2Passthrough.m -o sl2panel
	tools/check-macos-calls.sh sl2panel

dump:
	$(CC_BOTH) $(CFLAGS) -framework Foundation -framework CoreAudio tools/sl2dump.m tools/SL2Passthrough.m -o sl2dump
	tools/check-macos-calls.sh sl2dump

# SL 2 Control Panel.app (SwiftUI, universal), in the repository root
controlpanel:
	tools/controlpanel/build-app.sh

# the installer package and download zip, built into build/ (VERSION=x.y.z, default from VERSION)
# hosttests: every test that needs no box and is safe with one attached (the driver's code on stand-ins, the panels, the kit, the
# flasher's arguments), each ending PASS or FAIL; factstest first, as the scripts the others test read tools/facts.sh. make
# package runs them first, so no package is built from a tree that fails one.
# flashstandintest refuses while a Rane device is attached: then it says so, and check-package's last line names it
# ("PASS (not run: ...)"), from build/hosttests-not-run.txt, which hosttests empties first.
hosttests: hosttests-begin factstest flashstandintest mixtest flashargstest dumpargstest kittest reporttest faulttest apicoretest paneltest controlpaneltest pitest uidtest lifecycletest hwtesttest

hosttests-begin:
	@rm -f build/hosttests-not-run.txt

package: hosttests
	Installer/build-pkg.sh $(VERSION)
	tools/check-package.sh build/$(PKG_FILE) $(VERSION)

# format: lays out the Swift as .swift-format says, layout only (tools/format.sh); check-package's check 23 checks it.
format:
	tools/format.sh

# sl2apitest: checks SL2Api as Serato DJ Pro 2.5.5 uses it (run the x86_64 slice with arch -x86_64)
apitest:
	$(CC_BOTH) -O2 $(WARN) $(OLDEST) tools/sl2apitest.c -o sl2apitest
	tools/check-macos-calls.sh sl2apitest

flash:
	$(CC_BOTH) $(CFLAGS) -Itools -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost tools/firmware/sl2flash.m tools/SL2Passthrough.m -o sl2flash
	tools/check-macos-calls.sh sl2flash

# flashargstest: sl2flash's argument rules (exactly one action, and the options that go with it), on a
# build that stops after parsing them: reads no image and touches no device (tools/firmware/test-sl2flash-args.sh);
# and the guard against an attached Rane device, against a stand-in ioreg (tools/firmware/test-rane-attached.sh)
flashargstest:
	tools/firmware/test-sl2flash-args.sh
	tools/firmware/test-rane-attached.sh

# uidtest: each model's device and model UIDs, built by the shared rule from plugin/SL2Models.h, against the last
# release's: users' settings are kept under them (tools/test-model-uids.c)
uidtest:
	@mkdir -p build
	$(CC) $(CFLAGS) -Iplugin -Itools tools/test-model-uids.c -o build/test-model-uids
	build/test-model-uids

# facts: tools/facts.sh, the box's facts for the shell tools, written from the model table (plugin/SL2Models.h, through
# tools/facts.c). Run it after changing the table, and commit the file with it: factstest fails until then.
facts:
	@mkdir -p build
	$(CC) $(CFLAGS) -Iplugin -Itools tools/facts.c -o build/facts
	build/facts > tools/facts.sh

# factstest: tools/facts.inc.c on stand-in tables (tools/test-facts.c), and the committed tools/facts.sh what make facts
# writes from the table now
factstest:
	@mkdir -p build
	$(CC) $(CFLAGS) -Iplugin -Itools tools/test-facts.c -o build/test-facts
	build/test-facts 2> /dev/null
	$(CC) $(CFLAGS) -Iplugin -Itools tools/facts.c -o build/facts
	@build/facts > build/facts.sh && cmp -s build/facts.sh tools/facts.sh && echo "PASS  tools/facts.sh is what make facts writes from the table" || \
	  { echo "FAIL  tools/facts.sh isn't what make facts writes from plugin/SL2Models.h: run make facts, and commit tools/facts.sh"; exit 1; }

# pitest: the EEPROM recovery's Pi script (tools/firmware/pi/pi-eeprom.py): read, verify, write and its refusals, against
# a simulated 24-series chip: no Pi, no box (tools/firmware/pi/test-pi-eeprom.py)
pitest:
	python3 tools/firmware/pi/test-pi-eeprom.py

# dumpargstest: sl2dump's argument rules, --help and --version, on a build that stops after parsing them: looks for no
# device (tools/test-sl2dump-args.sh)
dumpargstest:
	tools/test-sl2dump-args.sh

# flashstandintest: every way out of sl2flash, its last line and what it would send, on a build whose box is a
# stand-in. It runs the writing paths, so it isn't run while a Rane device is attached, and says so
# (tools/firmware/test-sl2flash-standin.sh). In hosttests.
flashstandintest:
	tools/firmware/test-sl2flash-standin.sh

# kittest: the shared test-kit code (the Serato step, the diagnostic's Serato list) and validate's Serato step and
# driver-log check, with stand-ins: no box, no app opened, nothing installed (tools/kit/kittest.sh)
kittest:
	tools/kit/kittest.sh

# mixtest: plugin/engine/samples.h in the SL 2's format (plugin/SL2Mix.h): data that isn't audio silenced, the
# samples both ways, on the host: no box needed (tools/test-mix.c)
mixtest:
	@T=$$(mktemp -d) && $(CC) -O2 $(WARN) -Iplugin tools/test-mix.c -o $$T/test-mix && $$T/test-mix; rc=$$?; rm -rf $$T; exit $$rc

# controlpaneltest: the control panel on a stand-in driver (its rows and notices, the warnings, the meters, the menu), and its BoxModel against the driver, device.sh and the plug-in (tools/controlpanel/test-control-panel.sh)
controlpaneltest:
	tools/controlpanel/test-control-panel.sh

# reporttest: what the driver does with the reports the box sends, on a stand-in for its HID interface: a note or a type it
# doesn't know is logged once a connection, and a late reply isn't taken for one (tools/test-reports.m)
# apicoretest: SL2Api on the shared Api core (tools/RaneApiCore.inc.m), against a stand-in driver and box: the shared cases
# (tools/test-api-core.inc.m: handles, the port status at connect and asked, reports to each handle, Rane's return codes,
# closing, the wait for a box the driver hasn't opened) and SL2Api's own (tools/test-api-core.m). Built again with
# CMD_BOOT_DEVICE, as the frameworks that ask the box 0x13 at connect: answered, on to 0x45; refused, {0, 0} and no 0x45;
# a boot device, port 1.
apicoretest:
	@mkdir -p build
	$(CC) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Iplugin -Itools tools/test-api-core.m -o build/test-api-core
	build/test-api-core
	$(CC) $(CFLAGS) -DCMD_BOOT_DEVICE=0x13 -framework Foundation -framework CoreAudio -framework IOKit -Iplugin -Itools tools/test-api-core.m -o build/test-api-core-0x13
	build/test-api-core-0x13

reporttest:
	@mkdir -p build
	$(CC) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost -Iplugin tools/test-reports.m -o build/test-reports
	build/test-reports

# faulttest: the driver against a stand-in box whose USB calls throw or are refused: no lock stays held, and the next stream starts; and its
# USB clock on macOS 12 to 15, from frame numbers (tools/test-usb-faults.m). Built twice, release and debug: the debug build also
# runs the cases for its test hooks.
faulttest:
	@mkdir -p build
	$(CC) $(CFLAGS) -fobjc-arc-exceptions -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost -Iplugin tools/test-usb-faults.m -o build/test-usb-faults
	build/test-usb-faults
	$(CC) $(CFLAGS) -DSL2_DEBUG=1 -fobjc-arc-exceptions -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost -Iplugin tools/test-usb-faults.m -o build/test-usb-faults-debug
	build/test-usb-faults-debug

# paneltest: on the panel's own code with CoreAudio's calls replaced, so no box is needed: `sl2panel stream` shows a NaN
# at an input wherever it is in a buffer (hwtest's "input peaks" relies on it; tools/test-panel-peaks.m), and each
# command's output and exit status (tools/test-panel-commands.m)
paneltest:
	@mkdir -p build
	$(CC) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Iplugin -Itools tools/test-panel-peaks.m tools/SL2Passthrough.m -o build/test-panel-peaks
	build/test-panel-peaks
	$(CC) $(CFLAGS) -framework Foundation -framework CoreAudio -framework IOKit -Iplugin -Itools tools/test-panel-commands.m -o build/test-panel-commands
	build/test-panel-commands

# latency and glitch test tools (tools/latency/README.md), built into tools/latency/bin
LATENCY_TOOLS = rtlat sinetest chancheck chtone chrec devprobe setrate sl2dbg volctl meters startcheck memload listencheck devlist
latency: $(addprefix tools/latency/bin/,$(LATENCY_TOOLS))
	tools/check-macos-calls.sh $^

tools/latency/bin/%: tools/latency/%.c tools/latency/common.h tools/latency/run.h
	@mkdir -p tools/latency/bin
	$(CC_BOTH) -O2 $(WARN) $(OLDEST) -framework CoreAudio -framework CoreFoundation -framework AudioToolbox $< -o $@

# a whole validation pass in one window (tools/validate.sh, docs/TEST-DESIGN.md goal 1a): it installs the
# debug build and then the release package itself (it asks for administrator approval once), captures the
# driver's log, runs every automatic check, the steps at the box last, and prints one summary. It opens with
# the setup and when you're needed (measured times), and checks the setup before the long automatic part; the
# package installed once before. ARGS="--package <pkg>" tests a given package. "--only-<section>" or
# "--no-<section>" runs a part of it, which then isn't a full validation; "--help" lists the sections.
validate: panel apitest latency
	tools/validate.sh $(ARGS)

# several boxes' validation passes at the same time, for the maintainers (docs/MAINTAINING.md, "Box runs"): this
# checkout's box, then each of WITH's, all attached to this Mac:
#   make validate-together WITH="<SL 3 checkout> <SL 4 checkout>"
validate-together:
	tools/validate-together.sh "$(CURDIR)" $(WITH) $(ARGS)

# the box's life on USB that needs someone at the box (tools/lifecycle.sh): a cold plug with Audio MIDI Setup open, a
# restart idle and while streaming, a replug within 2 s, StartIO during an unplug; this checkout's box and each of
# WITH's, all attached to this Mac at once, on their installed drivers (the debug builds, for every check):
#   make lifecycle WITH="<SL 3 checkout> <SL 4 checkout>"   ARGS="--only <step>..." for some steps
lifecycle: latency
	tools/lifecycle.sh $(WITH) $(ARGS)

# lifecycletest: tools/lifecycle.sh's whole run, every step, on stand-ins for the boxes, their drivers and the person at
# them, about 2 minutes (tools/test-lifecycle.sh); with WITH, for this checkout's box and each of WITH's at once:
#   make lifecycletest WITH="<SL 3 checkout> <SL 4 checkout>"
lifecycletest:
	tools/test-lifecycle.sh $(WITH)

# hwtesttest: tools/hwtest.sh's runs on stand-ins for the box, its driver, the latency tools and the person at it, case
# by case (a whole run, a release build's, nobody at the box, faults each test must catch), about 2 minutes, the cases
# side by side (tools/test-hwtest.sh); CASES="<case>..." for only those.
hwtesttest:
	tools/test-hwtest.sh $(CASES)

# togethertest: tools/validate-together.sh's whole run, for this checkout's box and each of WITH's, on stand-ins for the
# boxes, their drivers, the Mac and the person at them, case by case (a whole run, nobody there, a failing box, a stuck
# install, ^C...), about 20 minutes, up to five cases side by side (tools/test-together.sh); not in hosttests:
#   make togethertest WITH="<SL 3 checkout> <SL 4 checkout>"   CASES="<case>..." for only those
togethertest:
	tools/test-together.sh $(WITH) -- $(CASES)

# the hardware tests in one run (tools/hwtest.sh), on the installed driver with a box attached
# (install a debug build first, make install DEBUG=1, to also run the debug-only tests):
#   make hwtest ARGS="--loopback"   with the loopback cable in; add --no-physical to leave out the steps
#                                   that need someone at the box (switch, unplug and replug)
hwtest: panel apitest latency flash
	tools/hwtest.sh $(ARGS)

clean:
	rm -f SL2Device SL2Api sl2panel sl2dump sl2flash sl2apitest
	rm -rf tools/latency/bin "SL 2 Control Panel.app" build

.PHONY: format facts factstest hosttests-begin analyze hwtesttest togethertest lifecycletest uidtest pitest dumpargstest hosttests all plugin check-kernel-buffers check-txlists macos-calls install api panel dump flash controlpanel package apitest latency hwtest validate validate-together lifecycle clean flashargstest flashstandintest mixtest reporttest faulttest apicoretest paneltest controlpaneltest kittest
