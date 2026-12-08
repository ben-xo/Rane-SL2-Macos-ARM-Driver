# Shared phrases

The SL 2, SL 3, SL 4 and Sixty-series drivers word the same things the same way. This file is identical in all
four (`docs/PHRASES.md`). To change a phrase, change it here in one repo, then copy the file to the other three in
the same round. `make package` fails (check 15, `docs/LOCALISATION.md` section 6) if a text uses a retired
phrase.

Each phrase is given in English and Spanish. A text may change its capital letter and add its own words before
and after it, but not change the phrase itself. Only a value shown in `<angle brackets>` changes from repo to
repo.

## 1. Administrator approval

Where an install, uninstall or update needs `sudo` or the installer's admin prompt. macOS asks with Touch ID or
a password, depending on the Mac, so our texts never say which.

| For | English | Spanish |
|---|---|---|
| End users: instructions, commands' messages, release notes | approve it when macOS asks (with your Mac's password or Touch ID) | apruébalo cuando macOS lo pida (con la contraseña de tu Mac o con Touch ID) |
| Developers: Makefile, AGENTS, CONTRIBUTING, RELEASING, validate, run-through | asks for administrator approval | — |
| Gatekeeper's "Open Anyway" step (unchanged) | If macOS asks for your password or Touch ID, | Si macOS te pide la contraseña o Touch ID, |

A command that asks straight away prints the end-user phrase as its own line: "(Approve it when macOS asks:
with your Mac's password or Touch ID.)" / "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con
Touch ID.)"

## 2. How long something takes

Times come only from real runs, never from estimates. The run they come from is named where the time is set (a
code comment, or `docs/COMMUNITY-TESTING.md`'s maintainer notes), not in the text a tester reads.

| Case | English | Spanish |
|---|---|---|
| Timed | about `<N>` min | unos `<N>` min |
| Timed on some models only | about `<N>` min on a `<model>`; not yet timed on the other models | unos `<N>` min en una `<model>`; aún sin cronometrar en los demás modelos |
| Not timed | not yet timed on this model | aún sin cronometrar en este modelo |
| One test in a tool's progress line | (not yet timed) | — |

Minutes are rounded to the nearest; under 2 minutes, give seconds ("about `<N>` s" / "unos `<N>` s"). A time
replaces "not yet timed" in the same round as the run that measured it.

## 3. Prompts at the box

A prompt is two lines: the instruction, then a hint in brackets, indented four spaces, that says what completes
the step and gives its id.

```
>>> <instruction>.
    (<what completes it>; <id>)
```

| What completes it | Hint |
|---|---|
| The person confirms the setup (validate's one ENTER) | press ENTER when it's set up; `<id>` |
| The tool sees the change | waits up to `<N>` s for the change; `<id>` |

The instruction names controls and sockets as they are printed on the box. It says only what to do, never what
isn't needed.

## Retired

`make package` fails if a tracked text holds one of these (case ignored), except this file, `CHANGELOG.md` and
`UPSTREAM.md`, which quote history.

<!-- retired: one per line, as `- "<text>"`; check 15 reads this list -->
- "type your Mac's password"
- "type your password"
- "password and ENTER"
- "password and press ENTER"
- "escribe la contraseña"
- "contraseña y ENTER"
- "contraseña de tu Mac y pulsa ENTER"
- "Approve as administrator"
- "Autoriza como administrador"
- "autorización de administrador"
- "Approve it when asked:"
- "Apruébalo cuando lo pida:"
- "macOS will ask you to approve it"
- "te pedirá que lo apruebes"
- "aún no se ha cronometrado"
- "not yet timed on an SL"
- "aún sin cronometrar en una SL"
- "this takes a few seconds"
- "then type your Mac"
- "login password"
- "contraseña de inicio de sesión"
- "administrator password"
- "contraseña de administrador"
- "Enter your Mac password"
- "enter your password"
- "introduce la contraseña"
- "asks for your password)"
