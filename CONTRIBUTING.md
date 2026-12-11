# Working on lingua-subs

This page is for anyone changing the code, including future you. It covers how the pieces fit together, where to make common changes, and how to check that nothing broke. Please keep to the [code of conduct](CODE_OF_CONDUCT.md) in issues and pull requests.

## What is where

```
lingua-subs/               the plugin; this folder goes into mpv's scripts folder
  main.lua                 loads the modules, binds keys, reacts to videos opening and closing
  lib/                     one module per job (map below)
  themes/                  the built-in themes, one small .conf each
lingua_subs.conf.example   every setting with an explanation; the installers copy it
install/
  install.ps1, uninstall.ps1   Windows
  install.sh, uninstall.sh     Linux and macOS (bash 3.2, as macOS ships it)
  services.txt                 the translation services both installers offer
docs/                      the user guide, linked from the README
tests/                     runs the plugin in a fake mpv, in a real mpv, and the installers
tools/check_secrets.py     looks for keys and personal data before anything is published
tools/preview_box.py       draws the on-screen box in every accessibility mode, to pictures
tools/make_pictures.py     makes the pictures in the README from the plugin itself
```

## How the plugin is built

mpv loads `main.lua`. It requires the modules in `lib/`, binds the keys, and that is all it does. The core modules are required normally; features (`panel`, `study`, `video`, `answer`, `doctor`, `menu`) go through `S.load`, so one that fails to load only switches off itself.

The modules share one table, `S`, from `lib/shared.lua`. A module puts on `S` what the others need, and reaches the others through it. For example, `transcription.lua` defines `function S.start()` and calls `S.translate()`. Because `S.translate` is looked up when the call happens, not when the file loads, the order of the files and the order of functions inside a file never matter.

Five modules stand on their own and are used with `require`: `api.lua`, `srt.lua`, `style.lua`, `languages.lua` and `json.lua`. They know nothing about `S`, which keeps them easy to test and reuse.

| Module | Job |
| --- | --- |
| `guard.lua` | Loaded first. Wraps everything handed to mpv so one error never stops the script; see *Staying up* below. |
| `settings.lua` | Every setting and its default. Read once at start into `S.o`. |
| `platform.lua` | Everything that differs between Windows, macOS and Linux: folders, finding programs, opening a file manager. Also turns window dragging off while a menu or the box is open, because mpv.net takes clicks for drags. No other module checks the operating system. |
| `storage.lua` | Where files live (`S.paths`), the per-video cache files, remembered choices (`S.state`), and cleaning the cache. |
| `messages.lua` | Messages on screen: where, how big, and quiet mode. |
| `looks.lua` | Themes and the look in use, built in layers. |
| `style.lua` | Look defaults, accessibility modes, and drawing a subtitle line in ASS. |
| `subtitles.lua` | Turns a transcript and its translation into the subtitle track. |
| `translation.lua` | Sends batches of lines to the AI and checks every answer. |
| `api.lua` | Talks to the AI services: the service list, unlocking keys, quotas, retries. |
| `speakers.lua` | Names for voices, with proof from the transcript; fixing and renaming. |
| `transcription.lua` | Runs Faster-Whisper-XXL or whisper-ctranslate2; downloads stream audio; live lines. |
| `panel.lua` | The box on screen: rows, headings, score bars, buttons you can click, and a line to type in. |
| `study.lua` | Word lookup and flashcards: decks per video, the card design, cards that wait for Anki, sound. |
| `answer.lua` | Answering a line: the box, the microphone, and the marks from the AI. |
| `doctor.lua` | *Check my setup*, and the quiet check after updates. |
| `video.lua` | The *This video* tools: jump to a line, hide the translation, keep, export, delete. |
| `menu.lua` | The Alt+G menu and the actions behind it. |
| `srt.lua` | Reading, tidying and writing SRT files. |
| `languages.lua` | The language list, most popular first, plus ancient languages, Whisper's codes and Anki's voices. |
| `json.lua` | Writing JSON, with a fallback for the rare times mpv's own writer gives up. |

### The life of a video

1. **Start.** You pick a language, and `S.start()` in transcription.lua runs. A stream's audio is downloaded first.
2. **Transcription.** Whisper prints each line as soon as it has it. mpv passes that output to the plugin as log messages, and the lines go into `<key>.live.srt`. Every 20 lines the subtitles are redrawn, and the translation keeps up.
3. **Translation.** `S.translate()` sends batches of 80 lines, starting where you are watching, and saves every answer to `<key>.<language>.tr` as it arrives. Lines that come back wrong are asked for again.
4. **Done.** The final `<key>.srt` replaces the live file. The leftover lines are translated, `<key>.<language>.done` marks the translation complete, and `S.identify()` asks once for speaker names.
5. **Display.** `S.display()` draws `<key>.<language>.ass` from those files and loads it into mpv. Any change (a name, a colour, a theme) just draws it again.

The files a video leaves in the cache are listed at the top of `storage.lua`.

### Staying up

Programs and services lingua-subs relies on change without warning. Four habits keep an update elsewhere from breaking it here:

1. **Nothing reaches mpv unguarded.** `guard.lua` replaces `mp.register_event`, `mp.add_key_binding`, timers, `command_native_async` and the rest with versions that catch errors. A failure is logged, shown once, listed in *Check my setup*, and the script keeps running. Code needs no `pcall` of its own for this.
2. **Expect a program to change its mind.** When Whisper refuses an option, it is run again with only the basic ones. When yt-dlp fails, it updates itself and tries once more. Add the same kind of fallback when relying on something new.
3. **Expect a service to withdraw things.** A model that no longer exists is replaced by its closest relative (`api.successor`). An older Anki card type gets the fields it lacks.
4. **Check after updates.** `doctor.lua` runs quietly the first time mpv or lingua-subs has a new version. A new dependency gets a check there.

## Common changes

**A new setting**
1. Add it with its default to `settings.lua`. A look setting goes in `style.lua` instead.
2. Explain it in `lingua_subs.conf.example`.

The tests fail if these two disagree.

**A new language.** Add it to `lib/languages.lua` where its popularity puts it. The name goes straight to the AI, so write it the way a person would.

**A new translation service for the installers.** Add one line to `install/services.txt`.

**A new theme.** Add `lingua-subs/themes/<name>.conf` with only look settings, and a comment line on top that describes it.

**A new check in *Check my setup*.** Add a function to `CHECKS` in `doctor.lua`. It calls `done({ { "ok" | "warn" | "bad", "what", "what to do" } })`. Skip anything that sends data when it is called with `quiet`.

**A new tip.** Add a line to `TIPS` in `messages.lua`, and call `S.tip("name")` at the moment it helps. Each tip shows once.

**Something in the box.** Build a view for `S.panel` (the kinds of rows are listed at the top of `panel.lua`), then look at it with `python3 tools/preview_box.py`. It follows the accessibility modes by itself, as long as colours and sizes come from the look and not from the code.

**A new menu entry**
1. Add `S.item("Title", "hint", "action-name", args...)` where it belongs in `menu.lua`, `video.lua` or `study.lua`.
2. Handle it with `S.actions["action-name"] = function(args...) ... end`.

The tests open every menu and fail if an entry has no action behind it.

**A new key**
1. Add `key_<name>` to `settings.lua` and to the example.
2. Bind it in `main.lua` with `bind()`.
3. Add it to the key table in the README.

The tests check that the README lists every default key.

**Something that differs per system.** Put it in `platform.lua` and call it from where it is needed.

**Another transcription program**
1. Teach `program()` and `arguments()` in `transcription.lua` how to find it and run it.
2. Make it print `[mm:ss.xxx --> mm:ss.xxx] text` lines while it works.
3. Make it write `<output_dir>/<file name>.srt`, with `[SPEAKER_00]: ` in front of each line when it can tell speakers apart.

## Style

- Comments say why, in plain sentences, and sit above the code they are about. A module starts with a short block saying what it is for.
- Plain names (`transcribe`, `speaker_lines`), no abbreviations.
- Messages on screen are short and say what to do next.
- Nothing personal in the repository: no keys, real file paths or real names from videos. `tools/check_secrets.py --install-hook` checks every commit.
- Your email address goes into every commit and becomes public with the repository. To keep it private, tick *Keep my email addresses private* under GitHub > Settings > Emails, then use the address GitHub shows there: `git config --global user.email "ID+name@users.noreply.github.com"`. The privacy check lists the addresses in the history.
- No TODO notes in shipped files. A test checks this.

## Tests

```
pip install lupa
python3 tests/run.py             # everything, a few seconds
python3 tests/run.py speakers    # only tests/test_speakers.py
```

| File | What it checks |
| --- | --- |
| `fake_mpv.py`, `fake_mpv.lua` | A pretend mpv. Lua runs through lupa, and every program the plugin starts (Whisper, curl, yt-dlp, Anki, keyrings) is answered in Python and recorded. |
| `sample_video.py` | The made-up video every test watches: two people, three speaker labels, easy-to-spot fake translations. |
| `test_subtitles.py`, `test_speakers.py`, `test_look.py`, `test_study.py`, `test_services.py`, `test_answer.py`, `test_choices.py` | The plugin's behaviour, by topic. |
| `test_self_healing.py` | Errors that must not stop anything, updated programs, withdrawn models, *Check my setup*. |
| `test_units.py` | One module at a time: SRT, styles, languages, JSON and the small helpers. When a scenario fails, these usually say which piece is to blame. |
| `test_repo.py` | The repository is consistent: settings and docs, menus and actions, version numbers. |
| `test_installers.py` | Runs `install.sh` and `uninstall.sh` for real, as Linux and as macOS, in a throwaway home folder with stand-in programs. |
| `test_real_mpv.py` | Starts a real mpv with the plugin, a fake Whisper and a fake AI service, and watches a short clip. Skipped when mpv or ffmpeg is missing. With `LINGUA_UOSC` set to an unpacked uosc release, every menu also goes through the real uosc. |

A test is a function named `test_something()` that calls `check("what should be true", condition, detail)`. A failing check prints its file and line, and the detail, which is usually what the plugin did instead.

The fake mpv answers every program in its own small method, listed in `Player.programs`. A test can swap one out, for example `p.programs["ffmpeg"] = my_fake`. `p.press(key)` and `p.type(text)` act like a person at the keyboard, and `p.panel()` returns the text in the box on screen.

GitHub runs every test on Linux and macOS for each push. It also runs shellcheck on the shell scripts, a syntax check on the PowerShell scripts, and the privacy check.

## Releasing

1. `python3 tests/run.py` passes.
2. `python3 tools/check_secrets.py` finds nothing.
3. Raise `S.VERSION` in `lib/settings.lua`, and add a section with the same number at the top of `CHANGELOG.md`. A test checks that they match.
4. If something on screen changed, run `python3 tools/make_pictures.py` so the README shows it.
5. Commit and push, then press *Run workflow* under Actions > release. That makes the tag and the release, with a zip and the notes from the changelog. Pushing a tag yourself (`git tag v1.1.0`, then `git push --tags`) does the same.
