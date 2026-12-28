# Installing

The installers are safe to run more than once. A second run updates the plugin and keeps your settings. It only asks about things that are not set up yet.

## Windows

You need [mpv](https://mpv.io/installation/) or [mpv.net](https://github.com/mpvnet-player/mpv.net). Open PowerShell (press the Windows key, type *PowerShell*, press Enter) and paste:

```powershell
irm https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.ps1 | iex
```

That downloads the installer and runs it. To read it first, download this repository instead (Code > Download ZIP), unzip it, open PowerShell in that folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File install\install.ps1
```

The installer does the following:

1. It finds mpv.net (`%APPDATA%\mpv.net`) or mpv (`%APPDATA%\mpv`), and asks which one if you have both.
2. It copies the plugin into the `scripts` folder.
3. It offers to download [Faster-Whisper-XXL](https://github.com/Purfview/whisper-standalone-win), about 1.5 GB. This program writes the subtitles and tells speakers apart. With an NVIDIA graphics card it uses the large, most accurate model. Without one it uses a smaller model that runs on the processor.
4. It walks you through adding translation services. For each one it lists the models your key can use and tests the models you pick. See [services.md](services.md).
5. It stores your API keys encrypted for your Windows account (DPAPI).
6. It offers ffmpeg (through winget), for answering out loud and sound clips on flashcards.
7. It offers the OpenDyslexic font for the dyslexia-friendly mode.
8. It asks three things, all with sensible defaults, and you can change them later in the menu:
   - which language you speak best
   - how many days to keep saved subtitles
   - whether to offer ancient languages

If you used the older *sub-fastwhisper* script, the installer moves it aside and brings over its settings and API keys.

## Linux

Works on Arch, Debian, Ubuntu, Fedora and their relatives. Run:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.sh)"
```

Or, from a downloaded copy, run `bash install/install.sh`.

If something is missing (mpv, curl, yt-dlp, pipx), the installer shows the command that installs it, for example `sudo pacman -S --needed yt-dlp` or `sudo apt-get install yt-dlp`, and runs it if you say yes.

There are two programs to choose from for writing the subtitles:

| | whisper-ctranslate2 | Faster-Whisper-XXL |
| --- | --- | --- |
| Install | `pipx install whisper-ctranslate2`, done for you | A 1.5 GB download, done for you |
| Best on | Any computer | Computers with an NVIDIA graphics card |
| Telling speakers apart | Needs a free Hugging Face token, see below | Built in |

The installer suggests Faster-Whisper-XXL when it finds an NVIDIA card, and whisper-ctranslate2 otherwise. Like the Windows installer, it also offers ffmpeg and the dyslexia font, and asks the same three questions: your language, how long to keep subtitles, and ancient languages.

**Telling speakers apart with whisper-ctranslate2** uses pyannote, which is about 2 GB more. It also needs a free Hugging Face account:

1. Accept the terms at [huggingface.co/pyannote/speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1).
2. Make a token with *Read* access at [huggingface.co/settings/tokens](https://huggingface.co/settings/tokens).

The installer asks for the token and keeps it in your keyring.

**Keys** go into your desktop's keyring (GNOME Keyring, or KWallet on Plasma 6) through `secret-tool`. If there is no keyring, they stay in the settings file, which only your user can read.

**Flatpak.** The Flatpak build of mpv runs in a sandbox and cannot start the transcription program, so use your distribution's own mpv package (`sudo pacman -S mpv`, `sudo apt install mpv`). The installer warns you if it only finds the Flatpak.

**Debian 12 and other older releases** ship an mpv older than 0.38, so the menu needs [uosc](https://github.com/tomasklaen/uosc). The installer offers to install it.

## macOS

You need [Homebrew](https://brew.sh). Everywhere these pages say Alt, use the Option key. Then run:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.sh)"
```

The installer offers `brew install` for anything missing (mpv, yt-dlp, pipx). It installs whisper-ctranslate2, because Faster-Whisper-XXL has no Mac version. Keys go into your Keychain.

IINA has not been tested. It handles scripts in its own way, so use mpv itself (`brew install mpv`).

## By hand

Use this if you would rather not run an installer:

1. Copy the `lingua-subs` folder into mpv's `scripts` folder.
2. Copy `lingua_subs.conf.example` to `script-opts/lingua_subs.conf`.
3. If the transcription program is not somewhere lingua-subs looks by itself, set `whisper_path` in that file. It looks in mpv's folder, on your PATH, in `~/.local/bin` and in Homebrew's folders.
4. For translation, create `script-opts/lingua_subs_providers.conf`. The format is in [services.md](services.md).

`curl` must be installed, and `yt-dlp` too for streams. Windows 10 and 11 come with curl.

mpv's folder is:

| System | Folder |
| --- | --- |
| Windows | `%APPDATA%\mpv` (mpv.net: `%APPDATA%\mpv.net`) |
| Linux | `~/.config/mpv` |
| macOS | `~/.config/mpv` |

## Updating

Alt+G ▸ *Settings* ▸ *Updates* ▸ *Check for a new version*, then *Update*. It replaces the plugin's own files and nothing else; restart mpv afterwards. *Tell me when there's a new version* checks by itself once a day.

Running the installer again works too, and also sets up anything new a version needs. Your settings, keys and saved subtitles stay either way.

## Removing

| System | Command |
| --- | --- |
| Windows | `powershell -ExecutionPolicy Bypass -File install\uninstall.ps1` |
| Linux, macOS | `bash install/uninstall.sh` |

The uninstaller removes the plugin. It asks before it deletes any of these:

- your settings, keys and themes
- your saved subtitles
- the font
- the transcription program

Flashcards and exported subtitles are never touched.
