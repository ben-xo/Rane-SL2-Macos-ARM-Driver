# Releasing

How a maintainer cuts a release of the SL 2 driver: the version, the installers, the tag and the GitHub <!-- per-device: the driver -->
release. Contributors don't need this: their pull requests leave the version and the committed installers
alone (CONTRIBUTING.md, section 9).

A release goes through a pull request like any other change. The PR carries the version bump and the
rebuilt installers, and is tested before it is merged; the tag and the GitHub release are made from the
merge commit afterwards.

## 1. Choose the version

`MAJOR.MINOR.PATCH`: the patch number for fixes only, the minor number when something is added (a tool,
an option, a status field), the major number for a change users must act on.

## 2. Bump it, and close the CHANGELOG section

`VERSION` is the one source of the version: every build reads it there, and nothing else sets it. Besides `VERSION`,
a release changes the CHANGELOG (here), the committed installers (step 3) and, the first time, the testing status
issue's number in `docs/TESTING-STATUS.md` (step 5).
The Makefile passes it to the driver and `sl2panel` (`-DSL2_VERSION`). `Installer/build-pkg.sh`, <!-- per-device: what gets the version -->
`tools/install-sl2.sh` (`make install`) and `tools/controlpanel/build-app.sh` stamp it into the <!-- per-device: the install script -->
Info.plists they install or package; the repo copies (`plugin/Device-Info.plist`,
`tools/controlpanel/Info.plist`) hold `0.0.0`. All of them stop if `VERSION` is missing.

```bash
echo X.Y.Z > VERSION
git grep -nF 'OLD' -- ':!CHANGELOG.md' ':!docs'
```

The search should find nothing that gives the version. What it may find, and leaves: a comment naming the version a
measurement was taken on, and a line a later step changes.

In `CHANGELOG.md`, turn `## [Unreleased]` into `## [X.Y.Z] — unreleased`, and put a new, empty
`## [Unreleased]` above it. The date goes in just before the merge (step 4). Commit this on its own
("Version X.Y.Z").

## 3. Build and check the installers

<!-- per-device { -->
```bash
make package STRICT=1   # build/RaneSL2-macOS-Universal.pkg and build/Rane-SL2-Installer-macOS-Universal.zip
```
<!-- } -->

For a test package with its own numeric version, pass it without changing `VERSION` (for example,
`make package VERSION=1.4.7`). The package, driver, tools, control panel and test kit all receive that version. <!-- per-device: the example version -->

`make package` first runs `make hosttests`, every test that needs no box (the driver's code on stand-ins, the
panels, the kit, the flasher's arguments), and stops at the first that fails. `build-pkg.sh` then builds everything
from source (the release driver, no debug code), fills the version and the names in `CREDITS.md` into the installer's pages, and draws the
installer's background. On macOS 27, `pkgbuild` prints "write: Permission denied" four times on every build, even
for a one-file payload; it exits 0 and the package checks out, so the lines are harmless.

`make package` then runs `tools/check-package.sh` (its header lists the checks, the same in the four drivers: the
payload being exactly `Installer/package/payload.txt`, check 1; every part having the package's version; the stub
kext's version passing Serato DJ Pro 2.5.5's check, check 4; every binary's architectures, macOS and signature in
every slice; every script parsing in macOS's own `/bin/bash`; the tools and the zip's contents; the language checks
of `docs/LOCALISATION.md`; hwtest's and the kit's prompts; the one-line CHANGELOG; the retired phrases; the
commands' screen clear; the download's layout; the files the four drivers share; line-number citations), and fails
if one does. Among the language checks: that the English commands' ui-lang snippet speaks Spanish only when an
`Español/` command runs it, that every copy is the same and prints each message in both languages, and that
`Diagnostic-Capture.command` is English only (check 8); that the zip's `README.md` is the repository's, and that
each half of it names every command in its language (check 9); and that the zip is the download layout exactly (one folder,
`Rane-SL2-Installer`), with each `Español/` command only setting the language and running its English twin (check <!-- per-device: the folder -->
14). If the payload changes on purpose, update `payload.txt` in the same commit.

`STRICT=1` makes the shared-file check fail on a difference, whatever this Mac's setting
(`docs/MAINTAINING.md`, section 1).

Go on only if the last line `make package` prints is `check-package: PASS`, with nothing after it, and its check 16 line says
`the shared files (strict)`. Never pipe `make package` through
`grep`, `tee` or `head`: the pipe hides its exit status (`docs/TEST-DESIGN.md`, goal 13).

The zip takes `tools/firmware` from the files git tracks, so no extracted firmware (Rane's) can get into it. <!-- per-device: the zip's firmware tools -->
Then copy the results over the committed installers and commit them on their own:

<!-- per-device { -->
```bash
cp build/RaneSL2-macOS-Universal.pkg Installer/
cp build/Rane-SL2-Installer-macOS-Universal.zip .
```
<!-- } -->

## 4. Test, and raise the pull request

<!-- per-device { -->
Test the package you committed in step 3 with one validation run (`tools/validate.sh`; `docs/TEST-DESIGN.md`,
goal 1a). Before it: the box attached and a released package installed once. It starts by listing the setup
(the stereo loopback cable, Left Deck Out to Left Deck In, with the CD/PHONO switch on CD), says when the steps at
the box come and how long the run takes, and waits for Return; it then asks for administrator approval once
and checks the setup.

    make validate ARGS="--package Installer/RaneSL2-macOS-Universal.pkg"

It installs the debug build and runs hwtest (which covers both rates by itself) and the extra checks, then
installs the package and runs hwtest again with the steps at the box last, asks for Serato DJ Pro 2.5.5, checks the
driver's log, and prints one summary.
<!-- } -->

A plain `PASS` means everything ran. Otherwise the last line names each section that was left out or wasn't
done, such as "PASS, but sleep wasn't done (not a full validation)": whether a missing one matters for this
release is for you to judge. Paste the summary into the PR description: it gives the test configuration and what
wasn't tested. The run's output and the driver's log stay in `build/validate-<date>-<time>/`.

Then run the test kit once from the zip, as a tester would:

<!-- per-device { -->
    D=$(mktemp -d) && ditto -x -k Rane-SL2-Installer-macOS-Universal.zip "$D" && open "$D/Rane-SL2-Installer/Test-Kit.command"
<!-- } -->

Just before merging, set the version's CHANGELOG date to the day of the merge. Merge it when it is ready.

## 5. Tag the merge commit and publish the release

After the merge, check the merge commit holds what was tested, then tag it. Tags are annotated and
signed, like the commits.

<!-- per-device { -->
```bash
git fetch upstream
C=$(gh pr view N -R pepeleedj/Rane-SL2-Macos-ARM-Driver --json mergeCommit -q .mergeCommit.oid)
git diff --stat $C origin/<release branch>          # nothing: the merge holds the tested tree
git tag -s vX.Y.Z $C -m "Release X.Y.Z ..."          # a few lines on what the release brings
git tag -v vX.Y.Z
git push upstream vX.Y.Z
git push origin vX.Y.Z
```
<!-- } -->

The release's files come from the merge commit, so they are exactly what is committed.
Its notes are an install line, what to do if macOS blocks it, the version's CHANGELOG section and the files' SHA-256: <!-- per-device: the notes -->

<!-- per-device { -->
```bash
D=$(mktemp -d)
git show $C:Installer/RaneSL2-macOS-Universal.pkg > $D/RaneSL2-macOS-Universal.pkg
git show $C:Rane-SL2-Installer-macOS-Universal.zip > $D/Rane-SL2-Installer-macOS-Universal.zip
{ echo '**Install:** download `Rane-SL2-Installer-macOS-Universal.zip`, unzip it and open the `Rane-SL2-Installer` folder: `README.md` says which command to run (`Install.command`, then `Test-Kit.command` to help test, or `Diagnostic-Capture.command` if something is wrong). En español: la segunda parte de `README.md`, y los comandos de la carpeta `Español`. Universal (Apple Silicon and Intel).'
  echo
  echo '**If macOS blocks it** (macOS 15 and later): click "Done", then open System Settings → Privacy & Security, scroll down to Security, and click "Open Anyway" beside the message about the command. If macOS asks for your password or Touch ID, give it. macOS asks once more, with three buttons: click "Open Anyway". macOS 12 to 14: right-click the command → Open, then Open.'
  echo
  git show $C:CHANGELOG.md | awk '/^## \[X\.Y\.Z\]/{f=1;next} /^## \[/{if(f)exit} f'
  echo; echo '**SHA-256**'; echo '```'
  (cd $D && shasum -a 256 RaneSL2-macOS-Universal.pkg Rane-SL2-Installer-macOS-Universal.zip)
  echo '```'; } > $D/notes.md
gh release create vX.Y.Z -R pepeleedj/Rane-SL2-Macos-ARM-Driver --verify-tag \
    --title "Rane SL 2 driver X.Y.Z" --notes-file $D/notes.md \
    $D/RaneSL2-macOS-Universal.pkg $D/Rane-SL2-Installer-macOS-Universal.zip
```
<!-- } -->

Check that what GitHub serves is what was committed:

<!-- per-device { -->
    gh release download vX.Y.Z -R pepeleedj/Rane-SL2-Macos-ARM-Driver -D $D/check
    (cd $D/check && shasum -a 256 *)        # the same two lines as the notes'
<!-- } -->

The README's download links use `releases/latest/download/<file>`, so they serve the new release as soon as it is published; the file names must stay the same. <!-- per-device: the README's links -->

Then mark every older release as out of date. Old comments and posts link to a release's own page
(`/releases/tag/vX`), so each older release's notes start with a banner saying there is a newer version and that
the latest is at the top of the Releases page. The script never touches the new release, skips any that already
have a banner, keeps the rest of each one's notes exactly, and reads each edit back:

```bash
tools/mark-old-releases.sh vX.Y.Z --dry-run    # which it would mark
tools/mark-old-releases.sh vX.Y.Z              # ends in mark-old-releases: PASS
```

Then the testing status issue that testers subscribe to (`docs/TESTING-STATUS.md`). The first release to ship that
file opens it from the file's post, pins and locks it, and writes its number into the file in a commit of its own;
every later release adds one comment to it, from the template at the file's end:

<!-- per-device { -->
```bash
awk '/^---$/ { n++; next } n == 1 && !/^\*\*Title:\*\*/' docs/TESTING-STATUS.md | sed -E 's/ *<!-- .* -->$//' \
    | grep -v '^<!-- ' > $D/post.md                      # the post: the text between the rules
gh issue create -R pepeleedj/Rane-SL2-Macos-ARM-Driver --title "SL 2 testing: status" --body-file $D/post.md
gh issue pin N -R pepeleedj/Rane-SL2-Macos-ARM-Driver
gh issue lock N -R pepeleedj/Rane-SL2-Macos-ARM-Driver
gh issue comment N -R pepeleedj/Rane-SL2-Macos-ARM-Driver --body-file $D/comment.md   # each later release
```
<!-- } -->

## 6. Install it

<!-- per-device { -->
Install the released package on a Mac with a box (`open Installer/RaneSL2-macOS-Universal.pkg`) and check
that it took: `pkgutil --pkg-info com.pepelee.ranesl2.driver` shows the version, the installed binaries are
the package's, and the log shows `SL2Device X.Y.Z (release) AudioServerPlugIn Initialized` with the box
connected.
<!-- } -->

Installing and uninstalling restart `coreaudiod`, with `AirPlayXPCHelper` (one left running can keep the new
`coreaudiod` busy: `sudo tools/restart-audio.sh`).
