<p align="center">
  <img src="docs/images/logo.svg" width="88" alt="">
</p>

<h1 align="center">lingua-subs</h1>

<p align="center">
  AI subtitles for mpv in two languages at once,<br>
  for learning a language from the videos you already watch.
</p>

<p align="center">
  <a href="https://github.com/DanWilProgrammer/lingua-subs/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/DanWilProgrammer/lingua-subs?style=flat-square&label=release&color=ffd56b&labelColor=1b1d2a"></a>
  <a href="https://github.com/DanWilProgrammer/lingua-subs/actions/workflows/checks.yml"><img alt="Checks" src="https://img.shields.io/github/actions/workflow/status/DanWilProgrammer/lingua-subs/checks.yml?branch=main&style=flat-square&label=checks&labelColor=1b1d2a"></a>
  <img alt="Runs on Windows, Linux and macOS" src="https://img.shields.io/badge/runs%20on-Windows%20%C2%B7%20Linux%20%C2%B7%20macOS-e9e6df?style=flat-square&labelColor=1b1d2a">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-e9e6df?style=flat-square&labelColor=1b1d2a"></a>
</p>

<p align="center">
  <a href="#install">Install</a> &nbsp;·&nbsp;
  <a href="#using-it">Using it</a> &nbsp;·&nbsp;
  <a href="#questions">Questions</a> &nbsp;·&nbsp;
  <a href="docs">Guides</a>
</p>

<p align="center">
  <img src="docs/images/conversation.webp" width="100%" alt="A short conversation in Spanish playing in mpv, each line in English above the Spanish that was said, every speaker in their own colour">
</p>

Open a video, press Alt+G and pick a language. Whisper writes the subtitles on your own computer while the video plays, an AI service of your choice translates them, and you see both: the translation on top and what was actually said underneath. Each person gets their own colour, and their name once the video makes it clear who they are.

It works with anything mpv can play: files on your computer, YouTube, and the many other sites [yt-dlp](https://github.com/yt-dlp/yt-dlp) knows. If you've used Language Reactor in a browser, it's the same idea for everything you watch in mpv, or [mpv.net](https://github.com/mpvnet-player/mpv.net) on Windows.

## What you can do with it

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/lookup.jpg" alt="Looking up the word barrio: its meaning, dictionary form, an example, and buttons to make a flashcard"><br>
      <b>Look up a word</b><br>
      Pick any word in the line on screen for its meaning, dictionary form and an example sentence.
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/flashcard.jpg" alt="An Anki card for barrio, laid out like a dictionary entry, with the line from the video and a still of the scene"><br>
      <b>Make it a flashcard</b><br>
      Cards go to Anki with the line from the video, a still of the scene and, if you like, the sound. A deck per video, sorted by language.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/answer.jpg" alt="A typed answer marked out of 10 for grammar, vocabulary, sounding native and fitting the moment, with the mistakes and a better version"><br>
      <b>Answer what was said</b><br>
      Type or speak a reply and get marked on grammar, vocabulary and how natural it sounds, with your mistakes and how a native speaker would put it.
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/accessibility.jpg" alt="Subtitles in the dyslexia-friendly and large text modes: OpenDyslexic, bigger letters, wider spacing and a dark box behind the text"><br>
      <b>Easy to read</b><br>
      Modes for colour blindness, dyslexia, low vision and slow reading, right in the main menu.
    </td>
  </tr>
</table>

Lines in another script get Latin letters underneath, so you can read them aloud: pinyin for Chinese, romaji for Japanese, *Privet* for *Привет*. You can also hide the translation with one key to test yourself, go back a line, hear it again, slow down, or have the video pause after every line.

## Install

On **Windows**, open PowerShell (press the Windows key, type *PowerShell*, press Enter) and paste:

```powershell
irm https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.ps1 | iex
```

On **Linux and macOS**, paste this into a terminal:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.sh)"
```

The installer finds mpv, downloads the speech-to-text program and helps you add a translation service, free ones first. It asks a few questions on the way, and most of the time goes into downloading. Run it again whenever you want to update; your settings stay as they are.

Prefer to read the script first, or install by hand? See [the install guide](docs/install.md).

## Using it

Press Alt+G while a video is open and pick a language. The first lines show up within seconds and the rest follow while you watch. *Original language only* gives you subtitles without a translation.

| Key | What it does |
| --- | --- |
| Alt+G | The menu: languages, this video, speakers, accessibility, settings, help |
| Alt+T | Hide the translation to test yourself, and show it again |
| Alt+L | Latin letters under other scripts: pinyin, romaji, Privet for Привет |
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

<details>
<summary><b>Does it cost anything?</b></summary>
<br>

lingua-subs is free. Speech-to-text runs on your own computer, so that is free too. Translation needs an AI service: Google Gemini, Groq, Cerebras, Mistral and OpenRouter all have free tiers. Add a few, and when one reaches its limit the next takes over. You can also run a model on your own computer with Ollama or LM Studio and not use any online service. See [translation services](docs/services.md).

</details>

<details>
<summary><b>Do I need a powerful computer?</b></summary>
<br>

No. With an NVIDIA graphics card it uses the largest, most accurate speech model. Without one it uses a smaller model on the processor, which is less accurate and usually still keeps up with the video.

</details>

<details>
<summary><b>Which languages?</b></summary>
<br>

Speech is recognised in the 99 languages Whisper knows. Translation goes into 120 languages, plus Latin, Ancient Greek and 20 more ancient languages if you switch them on.

</details>

<details>
<summary><b>Does it work with Netflix or Disney+?</b></summary>
<br>

No. lingua-subs works inside mpv, and mpv can't play services with copy protection.

</details>

<details>
<summary><b>What leaves my computer?</b></summary>
<br>

Never the audio or video. Only the text of the subtitles goes to the translation service you picked, and nothing at all if you use a local model. Details in [privacy](docs/privacy.md).

</details>

<details>
<summary><b>Something doesn't work</b></summary>
<br>

Try Alt+G > Help > Check my setup first, then [troubleshooting](docs/troubleshooting.md). If you're still stuck, [open an issue](https://github.com/DanWilProgrammer/lingua-subs/issues) and paste the report from Check my setup.

</details>

## Guides

| Guide | What's in it |
| --- | --- |
| [Installing](docs/install.md) | On each system, by hand, updating and removing |
| [Translation services](docs/services.md) | Free, paid and local, and how keys are kept safe |
| [Speakers](docs/speakers.md) | Colours, names, and fixing lines given to the wrong person |
| [Studying](docs/studying.md) | Testing yourself, answering, word lookup, Anki and other flashcard apps |
| [Looks and accessibility](docs/looks.md) | Themes you can share, and the accessibility modes |
| [Privacy](docs/privacy.md) | What stays on your computer |
| [Troubleshooting](docs/troubleshooting.md) | Messages and what to do about them |
| [Every setting](lingua_subs.conf.example) | Each one explained |
| [Working on lingua-subs](.github/CONTRIBUTING.md) | How it's built, and how to test a change |

## Credits

lingua-subs started as a fork of [mpv-sub-fastwhisper](https://github.com/dyphire/mpv-sub-fastwhisper) by dyphire. Speech-to-text is done by [Faster-Whisper-XXL](https://github.com/Purfview/whisper-standalone-win) or [whisper-ctranslate2](https://github.com/Softcatala/whisper-ctranslate2). The menu looks best with [uosc](https://github.com/tomasklaen/uosc), and the dyslexia mode uses [OpenDyslexic](https://opendyslexic.org).

Released under the [MIT licence](LICENSE).
