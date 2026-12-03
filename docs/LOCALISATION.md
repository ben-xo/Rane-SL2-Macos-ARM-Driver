# Localisation

How the installer and the end-user instructions choose English or Spanish. The rule (Ben, 2026-12-03):
they follow the OS language, in English and Spanish, the same way in the SL 2, SL 3, SL 4 and Sixty-series
drivers. This document is the same in all four repositories. `<X>` stands for the driver's name in file
names: `SL2`, `SL3`, `SL4` or `Sixty`.

**The rule:** Spanish when the first of the user's preferred languages (System Settings → General →
Language & Region) is Spanish (`es`, `es-ES`, `es-419`, …); English for any other language, or none.
English is the fallback, never the file name or the folder.

## 1. The package's pages and title

- `Installer/package/resources/en.lproj` and `es.lproj` hold the same files: `Welcome.html`,
  `Conclusion.html` and `Localizable.strings`. A ReadMe page, if one is added, goes in both.
- `Distribution.xml`'s `<title>` is the key `DISTRIBUTION_TITLE`; each `Localizable.strings` gives its
  value. Rane's own Sixty-Two package does the same [read: its `Distribution` and
  `Resources/en.lproj/Localizable.strings`].
- **How Installer picks:** it takes the pages and the title from the `.lproj` for the user's language,
  and from `en.lproj` when the first preferred language has none, even if Spanish comes second. Checked
  with `installer -pkginfo`, which reads the package without installing it, and the installer tool's
  `AppleLanguages` set for each run (`defaults write installer AppleLanguages -array …`, deleted
  afterwards): `es`, `es-419` and `es-ES` gave the Spanish title; `fr`, `pt-BR` and `de, es` the English
  one [measured: macOS 27, the Sixty-series package]. Installer.app uses the same lookup [inferred]; its
  window wasn't opened.
- `Localizable.strings` is UTF-8 text, which Installer reads (check 7 parses it, as `plutil -lint` does).

## 2. The end-user scripts

- Every `.command` in `Installer/` holds `tools/ui-lang.sh` **verbatim**, between its `# >>> ui-lang` and
  `# <<< ui-lang` lines, near the top, before the first message. It sets `UI_LANG` to `es` or `en`
  from the first entry of `defaults read -g AppleLanguages`, and defines `msg EN ES`, which prints the
  message in that language. It works under `bash` with `set -euo pipefail`, and falls back to English if
  `defaults` fails.
- **Run as the user, not as root:** `defaults read -g` reads the preferences of whoever runs it. A
  double-clicked `.command` runs as the user and calls `sudo` only for the commands that need it, so it
  speaks the user's language. A whole script run with `sudo` (for example `sudo bash
  Desinstalar-Rane-<X>.command`) reads root's preferences and speaks English. Keep `sudo` inside the
  scripts, on the commands that need it.
- **Copied, not sourced:** a `.command` is double-clicked from wherever the user put it, and the
  control-panel one is often copied out of the folder alone. A sourced file that's missing would stop a
  `set -e` script before it says anything. `tools/check-package.sh` compares each copy with
  `tools/ui-lang.sh`, so they can't drift.
- **Every message goes through `msg`, with the English first and the Spanish next to it:**
  ```bash
  msg "Press ENTER to close this window..." \
      "Pulsa ENTER para cerrar esta ventana..."
  read -p "$(msg "Press ENTER to quit..." "Pulsa ENTER para salir...")"
  ```
  `echo` prints only blank and ruled (`====`) lines. Text the same in both languages (a URL) is still
  given twice. A yes/no prompt accepts `y` and `s` in either language.
- **The file names stay Spanish** (`Instalar-Rane-<X>.command`, `Desinstalar-Rane-<X>.command`,
  `Panel-Control-<X>.command`, and the SL 2's and SL 3's `Firmware-<X>.command`): the SL READMEs' install
  steps, the release notes, the docs and the tools name them. English users find them through
  `README-INSTRUCTIONS.txt` (section 3), and English messages that name a command gloss it:
  "`Desinstalar-Rane-<X>.command` (uninstall)".

## 3. The instructions

- The zip ships both: `Installer/LEEME-INSTRUCCIONES.txt` (Spanish) and `Installer/README-INSTRUCTIONS.txt`
  (English, the same content). Not one chosen at install time: they are read in the unzipped folder,
  before anything is installed.
- `README-INSTRUCTIONS.txt` opens with each Spanish file name and its meaning in English (Install,
  Uninstall, Control panel, Firmware). `LEEME-INSTRUCCIONES.txt` opens, under its title, with
  "English: see README-INSTRUCTIONS.txt, in this folder." Each lists the other in its contents.
- The English pages call `Desinstalar-Rane-<X>.command` the uninstaller and say where it is.
- A change to one file is made to the other in the same commit.

## 4. The diagnostic and the test kit

The diagnostic and the one-click test kit follow the same rule with the same code:
- their `.command` and shell scripts hold `tools/ui-lang.sh` verbatim and print through `msg`, as in
  section 2;
- a compiled tool that prints to the user decides the same way, from
  `[NSLocale preferredLanguages].firstObject`: Spanish if it is `es` or starts `es-`, English otherwise;
- **results that come back to the maintainers stay English** whatever the user's language: the report's
  field names, values and log lines, so reports from every user can be read and parsed the same way. Only
  what the user is told and asked is localised;
- their commands are listed in both instruction files (check 9 fails otherwise), each with its meaning in
  English in `README-INSTRUCTIONS.txt` if its name is Spanish.

## 5. The control panel app

Not localised; it is English. Doing it would be small but not trivial [read: the Sixty Control Panel's
`SixtyControlPanel.swift`, 914 lines, ported from the SL 4's]:
- about 70 user-visible strings, in one Swift file;
- 16 are literals in `Text`, `Picker`, `Toggle` or `Button`, which SwiftUI looks up in the app's
  `Localizable.strings` with no code change (3 of them interpolate, so their keys take `%@`);
- 13 more are literal titles of the panel's own `LabeledRow`, which takes a `String`: typing its title
  `LocalizedStringKey` localises them all;
- the rest are built as `String` (status messages, channel and port names, notes, `String(format:)`
  values) and each needs `String(localized:)`;
- `build-app.sh` builds with `swiftc`, not Xcode, so a String Catalog (`.xcstrings`) isn't compiled: it
  would copy a hand-written `es.lproj/Localizable.strings` into `Contents/Resources`;
- a check that both `.lproj` folders give every key.

## 6. What `tools/check-package.sh` checks

- 7: `en.lproj` and `es.lproj` hold the same files; `Distribution`'s title is the key; each
  `Localizable.strings` gives it; `installer -pkginfo` shows a title, not the key.
- 8: `tools/ui-lang.sh`, run with a stub for `defaults`, gives `es` for `es-ES, en-GB`, `es` and `es-419`,
  and `en` for `en-GB, es-ES`, `fr` and a failing `defaults`; every `.command` in the zip holds it
  verbatim; outside it, no `echo` of text, no `printf`, `read -p` prompts from `msg`, and every `msg` has
  two non-empty strings.
- 9: the zip holds both instruction files, each naming the other and every command.
