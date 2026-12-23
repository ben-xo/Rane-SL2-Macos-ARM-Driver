# Shared phrases

The SL 2, SL 3, SL 4 and Sixty-series drivers word the same things the same way. This file is identical in all
four (`docs/PHRASES.md`). To change a phrase, change it here and mention it in the pull request (`CONTRIBUTING.md`,
section 10). `make package` fails (check 15, `docs/LOCALISATION.md` section 6) if a text uses a retired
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
| Timed on some models only | about `<N>` min on a `<model>` | unos `<N>` min en `<un model>` |

| A run's own summary of its time (the test kit) | Time: `<N>` min in all; `<M>` min of it with `<the model>`. | Tiempo: `<N>` min en total; `<M>` min de ellos con `<la SL n>`. |

Minutes are rounded to the nearest; under 2 minutes, give seconds ("about `<N>` s" / "unos `<N>` s"). With no
measured time, a text says nothing about how long it takes (a progress line shows no time), and `docs/TO-TEST.md`
lists the timing; the maintainers add the time in the same round as the run that measured it.

## 3. Prompts at the box

A prompt is two lines: the instruction, then a hint in brackets, indented four spaces, that says what completes
the step and gives its id.

```text
>>> <instruction>.
    (<what completes it>; <id>)
```

| What completes it | Hint |
|---|---|
| The person confirms the setup (validate's one Return) | press Return when it's set up; `<id>` |
| The tool sees the change | waits up to `<N>` s for the change; `<id>` |

The instruction names controls and sockets as they are printed on the box. It says only what to do, never what
isn't needed.

## 4. Names

| What | English | Spanish |
|---|---|---|
| The key that confirms (Apple's name for it on a Mac) | Return ("press Return") | Retorno ("pulsa Retorno") |
| An SL box, with its article (decided 2026-12-04) | the SL 2 | la SL 2 / una SL 2 |
| A Sixty-series mixer, with its article (as Rane's own Spanish guides: "el Seventy", "del mezclador") | the Sixty-Four | el Sixty-Four / un Sixty-Four |
| A macOS version: its name and number, never a bare number (for one newer than you know, ask) | macOS Golden Gate (27) | macOS Golden Gate (27) |
| Where a setting is, the same on every macOS (Ben, 2026-12-23; never a case for older macOS: "Preferences" and "Settings" mean the same) | System Settings → Sound | Ajustes del Sistema → Sonido |
| The Control Panel's link to the Sound settings (the panel is in English) | Sound Settings | — |

`<un model>` in a Spanish phrase means the model with its article from this table.

## 5. Shared sentences

The same fact in every text that states it. `<model>` is the box's name, with its article from section 4 in
Spanish. `<how many>` is the number of boxes this repo's driver has been tested on, as a word with the model's
name: "one SL 2", "two SL 3s"; in Spanish the name has no plural: "una SL 2", "dos SL 3".

| What | English | Spanish |
|---|---|---|
| Serato | Serato DJ Pro 2.5.5 is the last official version to support the `<model>`. | Serato DJ Pro 2.5.5 es la última versión oficial compatible con `<la SL n>`. |
| What is still to be tested (Ben, 2026-12-23) | an item in `docs/TO-TEST.md`, the project's list; never a remark in a README, the installer, the kit, a panel, a test's output or a source comment | — |
| A tester's thanks (forms, kit) | Thank you for testing: your results help. | Gracias por probarlo: tus resultados ayudan. |
| Gigs | Never test before a gig. | Nunca pruebes antes de una actuación. |
| Levels | Keep the mixer's master, booth and headphone levels low. | Mantén bajos el master, la cabina y los auriculares del mezclador. |
| Restart, in the files and commands | No restart needed, except on an Intel Mac that had Rane's original driver loaded. | No hace falta reiniciar el Mac, salvo en un Mac Intel que tuviera cargado el driver original de Rane. |
| Restart, where a command has just checked for Rane's driver | Restart the Mac now: Rane's original driver is still loaded. Or: No restart needed. | Reinicia el Mac ahora: el driver original de Rane sigue cargado. O: No hace falta reiniciar el Mac. |
| Restart, on the installer's pages | No restart needed, unless Rane's old driver is still loaded on an Intel Mac. | No hace falta reiniciar el Mac, salvo que el driver antiguo de Rane siga cargado en un Mac Intel. |
| The audio engine | The audio engine (coreaudiod) restarts by itself. | El motor de audio (coreaudiod) se reinicia solo. |
| The audio engine, in a command's report of what it has just done | The audio engine (coreaudiod) has been restarted. | Se ha reiniciado el motor de audio (coreaudiod). |
| Rane's driver | If Rane's original driver is installed, the installer removes it: this driver replaces it. | Si el driver original de Rane está instalado, el instalador lo quita: este driver lo sustituye. |
| The diagnostic | For when something's wrong: about `<N>` s, no questions, one text file on your Desktop to attach to a Bug report. | Para cuando algo falla: unos `<N>` s, sin preguntas, un archivo de texto en el Escritorio para adjuntar a un "Bug report". |
| The diagnostic, with no measured time | For when something's wrong: no questions, one text file on your Desktop to attach to a Bug report. | Para cuando algo falla: sin preguntas, un archivo de texto en el Escritorio para adjuntar a un "Bug report". |
| Which to run, the test kit or the diagnostic | Run one of the two, not both: the test kit's zip has the diagnostic in it. | Ejecuta uno de los dos, no ambos: el zip del kit de pruebas ya incluye el diagnóstico. |
| Skipping a question | Press Return without typing anything to skip a question. | Pulsa Retorno sin escribir nada para saltar una pregunta. |
| Attaching (issue forms) | I have read what I attach, and it holds nothing I don't want public. | — |
| Naming controls (issue forms) | Name a control by the text printed on the `<model>`. | — |
| The command-line tools | Terminal tools | utilidades de Terminal |
| Install done | INSTALLATION COMPLETE | INSTALACIÓN COMPLETADA |
| Uninstalling | To uninstall, double-click "Uninstall.command", in this folder. | Para desinstalar, haz doble clic en "Desinstalar.command", en esta carpeta. |
| Gatekeeper's quarantine help | open the Terminal app and type: | abre la app Terminal y escribe: |
| The testing page's link | How to test, and what each step finds out | Cómo probarlo, y qué averigua cada paso |
| Apple silicon | On a Mac with an M1, M2, M3 or M4 processor | En un Mac con procesador M1, M2, M3 o M4 |
| Plugging in while running | hot plugging | conexión en caliente |

An owner's credit line (the SL installers' "by pepelee") stays where its owner put it, after the shared
sentence. A text may add a model-specific sentence after a shared one (the Sixty's mixer-channel rule after
"Name a control").

## Retired

`make package` fails if a tracked text holds one of these (case ignored), except this file, `CHANGELOG.md` and
`UPSTREAM.md`, which quote history. Remarks on how far something is tested are retired too: that list is
`docs/TO-TEST.md`.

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
- "press ENTER"
- "press Enter"
- "pulsa ENTER"
- "pulsa Enter"
- "pulsa Intro"
- "a few seconds"
- "the only model timed so far"
- "una Sixty"
- "la Sixty-"
- "the last Serato version that supports"
- "later versions dropped support"
- "versions after 2.5.5 don't support"
- "posteriores a la 2.5.5 no"
- "has been tested on one"
- "has run on one"
- "Probado con un solo"
- "probado con una sola"
- "NEITHER needs"
- "no reboot needed"
- "doesn't need restarting"
- "does not need a restart"
- "Command-line tools"
- "Utilidades CLI"
- "Hot-plugging"
- "INSTALACION COMPLETADA"
- "INSTALACIÓN COMPLETADA CON ÉXITO"
- "from the first step for you to the last"
- "what each step proves"
- "not yet timed"
- "sin cronometrar"
- "aún no se ha cronometrado"
- "Tested on one"
- "so far: your results help"
- "De momento, probado"
- "only been tested"
- "never run on a real"
- "has never run on"
- "not yet tested"
- "nobody has tried"
