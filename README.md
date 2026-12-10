# lingua-subs

AI subtitles for [mpv](https://mpv.io) and [mpv.net](https://github.com/mpvnet-player/mpv.net), built for people learning languages.

Press **Alt+G** on any video, local or streamed, and pick a language. The video is transcribed on your own computer, translated by the AI service you choose, and shown with both languages together: the translation on top, the original underneath, and a colour and name for every speaker.

## What it does

- **Transcribes anything** with [Faster-Whisper-XXL](https://github.com/Purfview/whisper-standalone-win). The first lines show up within seconds while the rest is still being worked on.
- **Translates into 120 languages**, most popular first, and anything else you add yourself. The menu is searchable: just start typing.
- **Line-by-line bilingual subtitles.** Every translated line matches the original line under it, so you can compare them. The original gets proper punctuation along the way.
- **Speakers.** Each voice gets a colour. One AI request reads the transcript and works out names ("Maya", "Host", "Guest 2").
- **Free to run.** Add several AI services; they are tried in order, and one that runs out of free quota is skipped until it resets. Paid and fully local models work too.
- **Remembers its work.** Transcripts and translations are kept for a few days and come back by themselves when you reopen a video. Interrupted translations continue where they stopped.
- **Study keys.** Pause after every line, replay the current line, jump line by line, change speed.

## Install (Windows)

1. Download this repository (Code > Download ZIP) and unpack it.
2. Right-click `install.ps1` > Run with PowerShell, or in a terminal:

   ```powershell
   powershell -ExecutionPolicy Bypass -File install.ps1
   ```

The installer finds mpv or mpv.net, copies the script, offers to download Faster-Whisper-XXL, and walks you through adding translation services. For each service it lists the models your key can use, lets you pick, and tests them. Run it again any time to update or to add a service.

[uosc](https://github.com/tomasklaen/uosc) is recommended for the menu. Without it, mpv 0.38 or newer falls back to its built-in list.

### By hand (any system)

Copy the `lingua-subs` folder into mpv's `scripts` folder, copy `lingua_subs.conf.example` to `script-opts/lingua_subs.conf`, and set `whisper_path`. For translation, create `script-opts/lingua_subs_providers.conf`:

```
# name | base address | api key | models, best first
gemini | https://generativelanguage.googleapis.com/v1beta/openai | YOUR_KEY | model-one, model-two
ollama | http://localhost:11434/v1 |  | llama3.3
```

Any service with an OpenAI-style `/chat/completions` address works. `curl` and, for streams, `yt-dlp` must be installed. Linux and macOS are untested so far; reports are welcome.

## Keys

| Key | Does |
| --- | --- |
| Alt+G | Menu: languages, settings, speakers, status |
| Alt+N | Show or hide speaker names |
| Ctrl+Alt+N | Ask the AI for the names again |
| Alt+I | Status: which model is in use, which are used up |
| Alt+W | Look up a word in the current line and make flashcards (when switched on) |
| Alt+P | Pause after every subtitle |
| Alt+R | Replay the current line |
| Ctrl+Left / Ctrl+Right | Previous / next line |
| + / - | Faster / slower |

Every key can be changed or switched off in `lingua_subs.conf`.

## Word lookup and flashcards

Off by default. Switch it on under Settings & accessibility > Word lookup (or `word_lookup=yes`).

Press **Alt+W** on any line. The video pauses and the words of that line appear as a list. Pick one to see what it means in this sentence and its dictionary form; one more click shows a fresh example sentence. Each new word costs one AI request.

From the same menu, turn the word or the whole sentence into a flashcard:

- **Anki**: install the [AnkiConnect](https://ankiweb.net/shared/info/2055492159) add-on (Tools > Add-ons > Get Add-ons, code `2055492159`) and keep Anki open. Cards go to a deck called *lingua-subs* with their own note type, both created for you, with a screenshot of the scene. Pick another deck under Settings > Flashcards.
- **Any other app**: choose *Save cards to a file* under Settings > Flashcards. Cards are added to `Documents/lingua-subs cards.tsv`, one per line, with the columns Front, Back, Context, Source separated by tabs. Anki, Quizlet, Mochi, RemNote, Memrise and most spreadsheets import that directly.
- When Anki is the destination but closed, the card goes to the file instead, so nothing is lost.

Words are picked from a list rather than clicked in the subtitle itself, because mpv does not tell scripts where each word is drawn. For languages written without spaces the menu offers to split the line first.

## Accessibility

Menu > Settings & accessibility > Accessibility. The modes can be combined and are remembered.

- **Colour-blind friendly**: the Okabe-Ito palette, and speakers are always labelled with a name or number so colour is never the only cue.
- **Dyslexia friendly**: the [OpenDyslexic](https://opendyslexic.org) font (the installer offers to add it to mpv; any other font works through `dyslexia_font`), wider letter spacing, shorter lines, no italics, a calm box behind the text.
- **High contrast**: bold, bright text on a solid black box.
- **Large text**: everything 35% bigger. Text size can also be stepped up and down freely.
- **Extra reading time**: short lines stay up for at least two seconds.

## Make it yours

Everything about the look is a setting: font, size, colours, outline, box, position, margins, which language goes on top, how names are shown. See `lingua_subs.conf.example` for the full list.

A **theme** is a small text file with only those look settings. Five are included (`cinema`, `study`, `pastel`, `top`, `minimal`). Pick one under Settings > Theme.

To share your setup: Settings > **Save this look as a theme**. That writes a file to `script-opts/lingua-subs-themes/`. Send it to someone, they drop it in the same folder, and it appears in their menu. Theme files cannot contain keys or anything but the look.

## When the wrong person gets the line

Telling voices apart is the least reliable step, mostly when people talk over each other. Under Menu > Speakers:

- **The line on screen was said by...** fixes a single line with two clicks. No AI involved.
- **Let the AI review who said what** rereads the whole conversation and corrects lines that are very likely pinned on the wrong person (one request). It leaves things alone when unsure.
- **Detect voices again** redoes the transcript with the number of speakers you give it, which helps a lot when the count was guessed wrong.
- **Rename a speaker** if the AI's name is off.

For hard audio, `diarize_model=reverb_v2` is slower but often better (personal, non-commercial use only).

## Privacy and security

- **Audio never leaves your computer.** Transcription and speaker detection run locally.
- **Transcript text goes to the translation service you chose**, and only to it. Set `local_only=yes` to use only services on your own computer (Ollama, LM Studio): nothing is sent anywhere.
- **Keys are encrypted.** On Windows the installer stores them with DPAPI, so the providers file only works for your Windows account on that PC. Backing up or syncing your mpv folder does not leak them.
- **Keys never touch a command line.** They reach curl through a temporary file that is deleted when the request finishes, so they cannot end up in mpv's log or in the list of running programs. Request bodies are deleted the same way.
- **No telemetry, no accounts.** The plugin only talks to the services you configured, to AnkiConnect on your own computer, and to YouTube through yt-dlp for videos you open.
- **Cached transcripts** stay in the cache folder for `keep_days` days (5 by default) and are then deleted.
- Shared themes can only change the look: anything else in a theme file is ignored.

Before publishing a fork, run `tools/check-secrets.ps1`. It scans every file and the whole history for keys, personal files and personal email addresses. `-InstallHook` makes git run it before every commit.

## Tests

```
pip install lupa
python3 tests/run.py
```

This runs the plugin inside a fake mpv and checks the whole flow.

## Credits

Started as a fork of [mpv-sub-fastwhisper](https://github.com/dyphire/mpv-sub-fastwhisper) by dyphire. Transcription by [Faster-Whisper-XXL](https://github.com/Purfview/whisper-standalone-win). MIT licensed.
