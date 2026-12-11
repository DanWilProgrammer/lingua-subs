# lingua-subs

[![checks](https://github.com/DanWilProgrammer/lingua-subs/actions/workflows/checks.yml/badge.svg)](https://github.com/DanWilProgrammer/lingua-subs/actions/workflows/checks.yml)

AI subtitles for mpv, in two languages at once, for learning a language from the videos you already watch.

![A scene with Marco's line in English, in his colour, and the Spanish he actually said underneath](docs/images/subtitles.jpg)

Open a video, press Alt+G and pick a language. Whisper writes the subtitles on your own computer while the video plays, an AI service of your choice translates them, and you see both: the translation on top and what was actually said underneath. Each person gets their own colour, and their name once the video makes it clear who they are.

It works with anything mpv can play: files on your computer, YouTube, and the many other sites [yt-dlp](https://github.com/yt-dlp/yt-dlp) knows. If you've used Language Reactor in a browser, it's the same idea for everything you watch in mpv. Windows ([mpv](https://mpv.io) or [mpv.net](https://github.com/mpvnet-player/mpv.net)), Linux and macOS.

## What you can do with it

Watch with dual subtitles, or the original only, and hide the translation with one key when you want to test yourself. Go back a line, hear it again, slow down, or have the video pause after every line.

Switch on word lookup in the menu and you can pick any word in the line on screen to get its meaning, the dictionary form and an example sentence, and one more key turns it into a flashcard. Cards go to Anki with the line from the video, a still of the scene and, if you want, the audio, sorted into a deck per video. Other flashcard apps can import them from a file instead.

Press Alt+A to answer what someone just said, typing or speaking. It marks your answer for grammar, vocabulary and how natural it sounds, points out the mistakes, and shows how a native speaker would say it.

There are modes for colour blindness, dyslexia, low vision and slow reading, right in the main menu.

<p>
<img src="docs/images/lookup.jpg" width="49%" alt="Looking up the word barrio: its meaning, dictionary form, an example, and buttons to make a flashcard">
<img src="docs/images/answer.jpg" width="49%" alt="An answer marked out of 10 for grammar, vocabulary, sounding native and fitting the moment, with the mistakes and a better version">
</p>

## Install

On Windows, open PowerShell (press the Windows key, type *PowerShell*, press Enter) and paste this line:

```powershell
irm https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.ps1 | iex
```

On Linux and macOS, paste this into a terminal:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.sh)"
```

The installer finds mpv, downloads the speech-to-text program and helps you add a translation service, free ones first. It asks a few questions on the way, and most of the time goes into downloading. Run it again whenever you want to update; your settings stay as they are.

Prefer to read the script before running it, or install by hand? See [docs/install.md](docs/install.md).

## Using it

Press Alt+G while a video is open and pick a language. The first lines show up within seconds and the rest follow while you watch. *Original language only* gives you subtitles without a translation.

| Key | What it does |
| --- | --- |
| Alt+G | The menu: languages, this video, speakers, accessibility, settings, help |
| Alt+T | Hide the translation to test yourself, and show it again |
| Alt+A | Answer what was just said, and get it marked |
| Alt+W | Look up a word in the line on screen (switch it on in the menu first) |
| Alt+R | Hear the line again |
| Ctrl+Left / Ctrl+Right | Previous / next line |
| Alt+P | Pause after every line |
| - / + | Slower / faster |
| Alt+N | Show or hide speaker names |
| Ctrl+Alt+N | Ask for the speaker names again |
| Alt+M | Progress messages on or off (problems always show) |
| Alt+I | Status: what is running and which translation models are free |

On a Mac, Alt is the Option key. Every key can be changed in `lingua_subs.conf`, and Alt+G > Help > Keys lists them.

You don't have to set anything up before you start. Accessibility is right in the main menu. Settings has the look, word lookup and flashcards, messages, and how long subtitles are kept. Help has the keys, a status screen and *Check my setup*, which looks for anything missing or broken and tells you how to fix it.

## Questions

**Does it cost anything?**
lingua-subs is free. Speech-to-text runs on your own computer, so that is free too. Translation needs an AI service: Google Gemini, Groq, Cerebras, Mistral and OpenRouter all have free tiers. Add a few and when one reaches its limit the next takes over. You can also run a model on your own computer with Ollama or LM Studio and not use any online service. See [docs/services.md](docs/services.md).

**Do I need a powerful computer?**
No. With an NVIDIA graphics card it uses the largest, most accurate speech model. Without one it uses a smaller model on the processor, which is less accurate and usually still keeps up with the video.

**Which languages?**
Speech is recognised in the 99 languages Whisper knows. Translation goes into 120 languages, plus Latin, Ancient Greek and 20 more ancient languages if you switch them on.

**Does it work with Netflix or Disney+?**
No. lingua-subs works inside mpv, and mpv cannot play services with copy protection.

**What leaves my computer?**
Never the audio or video. Only the text of the subtitles goes to the translation service you picked, and nothing at all if you use a local model. Details in [docs/privacy.md](docs/privacy.md).

**Something doesn't work.**
Try Alt+G > Help > Check my setup first, then [docs/troubleshooting.md](docs/troubleshooting.md). If you are still stuck, [open an issue](https://github.com/DanWilProgrammer/lingua-subs/issues) and paste the report from Check my setup.

## More

- [Installing](docs/install.md) on each system, by hand, updating and removing
- [Translation services](docs/services.md): free, paid and local, and how keys are kept safe
- [Speakers](docs/speakers.md): colours, names, and fixing lines given to the wrong person
- [Studying](docs/studying.md): testing yourself, answering, word lookup, Anki and other flashcard apps
- [Looks and accessibility](docs/looks.md): themes you can share, and the accessibility modes
- [Privacy](docs/privacy.md): what stays on your computer
- [Troubleshooting](docs/troubleshooting.md)
- [Every setting](lingua_subs.conf.example), each one explained
- [Working on lingua-subs](CONTRIBUTING.md)

## Credits

lingua-subs started as a fork of [mpv-sub-fastwhisper](https://github.com/dyphire/mpv-sub-fastwhisper) by dyphire. Speech-to-text is done by [Faster-Whisper-XXL](https://github.com/Purfview/whisper-standalone-win) or [whisper-ctranslate2](https://github.com/Softcatala/whisper-ctranslate2). The menu looks best with [uosc](https://github.com/tomasklaen/uosc). The dyslexia mode uses [OpenDyslexic](https://opendyslexic.org).

MIT licensed. See [LICENSE](LICENSE).
