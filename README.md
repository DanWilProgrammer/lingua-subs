# lingua-subs

[![checks](https://github.com/DanWilProgrammer/lingua-subs/actions/workflows/checks.yml/badge.svg)](https://github.com/DanWilProgrammer/lingua-subs/actions/workflows/checks.yml)

**AI subtitles for mpv, made for learning languages.**

Open any video, press **Alt+G** and pick a language. lingua-subs writes subtitles on your own computer, has an AI translate them, and shows both languages together: the translation on top, the original underneath. Every speaker gets a colour and, when the video makes it clear, a name.

It works with [mpv](https://mpv.io) on Windows, Linux and macOS, and with [mpv.net](https://github.com/mpvnet-player/mpv.net) on Windows. Local files and streams (YouTube and anything else yt-dlp can open) both work.

## Install

**Windows:** download this repository (Code ▸ Download ZIP) and unzip it. Then open PowerShell in that folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File install\install.ps1
```

**Linux and macOS:** run this in a terminal:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.sh)"
```

Or, from a downloaded copy, run `bash install/install.sh`.

The installer does the following:

- It finds mpv.
- It installs the program that writes the subtitles.
- It walks you through adding a translation service. Free ones are on the list.

Run it again any time to update. [docs/install.md](docs/install.md) has the details for each system and how to install by hand.

## Use it

Press **Alt+G** while a video is open and pick a language. The first lines appear within seconds and the rest follow while you watch. Pick *Original language only* to get subtitles without a translation.

| Key | What it does |
| --- | --- |
| Alt+G | The menu: languages, speakers, this video, settings |
| Alt+T | Hide the translation to test yourself, and show it again |
| Alt+N | Show or hide speaker names |
| Ctrl+Alt+N | Ask the AI for the names again |
| Alt+A | Answer what was just said, typed or spoken, and get it marked |
| Alt+W | Look up a word in the current line (once switched on) |
| Alt+P | Pause after every line |
| Alt+R | Replay the current line |
| Ctrl+Left / Ctrl+Right | Previous / next line |
| + / - | Faster / slower |
| Alt+M | Show only important messages, or all of them |
| Alt+I | Status: which AI model is in use and what is left today |

Everything else is one menu away, and nothing needs setting up first:

- **Accessibility** sits in the main menu: colour blindness, dyslexia, high contrast, large text and extra reading time.
- **Settings** groups the look, word lookup and flashcards, messages and how long subtitles are kept.
- **Help** lists the keys and has **Check my setup**, which finds anything missing or broken.

You can change or switch off any key in `lingua_subs.conf`.

## Learn more

- [Installing](docs/install.md): per system, by hand, updating and removing
- [Translation services](docs/services.md): free, paid and fully local, and how keys are kept
- [Speakers](docs/speakers.md): colours, names, and fixing lines given to the wrong person
- [Studying](docs/studying.md): test yourself, answer what was said and get marked, word lookup, Anki and other flashcard apps
- [Looks and accessibility](docs/looks.md): themes you can share, and modes for colour blindness, dyslexia, low vision and slower reading
- [Privacy](docs/privacy.md): what stays on your computer and what does not
- [Troubleshooting](docs/troubleshooting.md): what fixes itself, and what to do about the rest
- [Every setting](lingua_subs.conf.example), each one explained
- [Working on lingua-subs](CONTRIBUTING.md)

## Credits

lingua-subs started as a fork of [mpv-sub-fastwhisper](https://github.com/dyphire/mpv-sub-fastwhisper) by dyphire. Transcription is done by [Faster-Whisper-XXL](https://github.com/Purfview/whisper-standalone-win) or [whisper-ctranslate2](https://github.com/Softcatala/whisper-ctranslate2). The menu is best with [uosc](https://github.com/tomasklaen/uosc).

MIT licensed. See [LICENSE](LICENSE).
