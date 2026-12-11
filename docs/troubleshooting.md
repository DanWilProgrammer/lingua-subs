# Troubleshooting

**Start with Alt+G ▸ Help ▸ Check my setup.** In a few seconds it checks each part lingua-subs depends on:

- mpv and its menu
- the transcription program
- curl, yt-dlp and ffmpeg
- every translation service and its key
- Anki
- the folder for saved subtitles

It says what to do about anything that is wrong. It also runs by itself, quietly, the first time after mpv or lingua-subs was updated, and only speaks up when something broke.

For more detail, open mpv's console with the **`** key (the key above Tab). Every message from lingua-subs starts with `[lingua_subs]`.

## What fixes itself

Some problems lingua-subs handles on its own, so nothing should break the next time a program or service updates:

- An error in one feature doesn't stop the rest. You see *Something went wrong*, the error shows up in *Check my setup*, and everything else keeps working.
- When a transcription program stops accepting one of the options, it is run again with only the basic ones.
- When yt-dlp can't download a video, it updates itself and the download is tried once more. This only works where yt-dlp is the standalone program.
- The audio of a YouTube video comes from the links mpv got when it opened the video (mpv 0.38 and newer), so YouTube is asked once per video, not twice. Only when those links have run out is it asked again.
- A withdrawn AI model is replaced by its newest relative from the same service, see [services.md](services.md).
- A lingua-subs card type in Anki from an older version gets its missing fields and the current design.
- If mpv fails to write a settings file, lingua-subs writes it itself.
- mpv.net sometimes takes a click in a menu for a window drag, so window dragging is off while a menu or the box is open, and put back afterwards.

## Messages and what to do

**"Could not start ... run the installer"**
The transcription program was not found. Run the installer again, or set `whisper_path` in `lingua_subs.conf` to the full path of `faster-whisper-xxl` or `whisper-ctranslate2`.

**"No translation service is set up yet"**
Run the installer again and add a service, or write `lingua_subs_providers.conf` by hand. See [services.md](services.md). Subtitles in the original language work without one.

**"Translation paused: all your translation models have reached their free limit"**
Free services allow a certain number of requests a day. The message says how long until the first one is back; Gemini's comes back at 09:00 in central Europe (midnight in California). Translation carries on by itself then if the video is still open, or pick the language again later and it continues where it stopped. To keep going now, run the installer again and add another free service. Alt+I shows each model and when it is back.

**"Translation paused: no translation model can answer right now"**
Some models are at their free limit and others are overloaded or not working. It tries again by itself, and the message says when. Alt+I shows which model is which.

**"The translation service is busy - trying again"**
Free services only take so many requests a minute. lingua-subs waits as long as the service asks and tries again by itself. If it happens a lot, lower `api_rate` in `lingua_subs.conf`.

**"The menu needs uosc, or mpv 0.38 or newer"**
Install [uosc](https://github.com/tomasklaen/uosc), or update mpv. The Linux and macOS installer can install uosc for you.

**Nothing happens when I press Alt+G**
On a Mac, Alt is the Option key, so press Option+G. Otherwise another script may use the same key: change `key_menu` in `lingua_subs.conf`. Caps Lock does not matter.

**The menu scrolls along with the mouse without a click** (mpv.net)
mpv.net moves the window when the mouse moves even a pixel while the button is down. Windows then keeps the release, so the menu thinks the button is still held. lingua-subs switches window dragging off while a menu is open, so menus only scroll while you hold the button and drag, or with the wheel. If it still happens, update mpv.net, or add `window-dragging=no` to `mpv.conf`; a click anywhere in the menu also lets go of it.

**Speaker names are wrong, or everyone is "Speaker 1, 2..."**
See [speakers.md](speakers.md). Names are only used when the conversation proves them, and you can rename anyone in two clicks.

**"Speaker detection failed - retrying without it"**
- With whisper-ctranslate2, check two things: that you accepted the terms at [huggingface.co/pyannote/speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1), and that `pipx inject whisper-ctranslate2 pyannote.audio` worked.
- With Faster-Whisper-XXL, the first run may need to download the speaker model, so make sure you are online.

**"Could not read the key for ..."** (Linux)
Your keyring is locked or not running. It normally unlocks when you log in. Without a desktop keyring, run the installer again: it keeps the key in the settings file instead.

**YouTube videos stop working**
yt-dlp needs updating often. Run `yt-dlp -U`, or `pipx upgrade yt-dlp`, or update it with your package manager. If your yt-dlp is the standalone download (as with mpv.net), `ytdl_auto_update=yes` updates it once a week.

**"YouTube is refusing this connection for now"**
YouTube sometimes takes a whole internet connection for a bot, usually after a lot of videos in a short time, and then asks yt-dlp to sign in. mpv can't play YouTube videos then either, and before long FreeTube can't, so no update helps. It usually lifts within a day. Restarting your router helps straight away if your provider gives you a new address. To make it less likely:
- In FreeTube, switch on *Fetch Feeds from RSS* under Subscription Settings. Refreshing the subscription feed the normal way asks YouTube about every channel; RSS doesn't count against your connection.
- Add `--sleep-requests 0.75` to yt-dlp's settings file (`%APPDATA%\yt-dlp\config.txt` on Windows, `~/.config/yt-dlp/config` elsewhere). Videos take a few seconds longer to start, and yt-dlp asks YouTube at a more human pace.

**"Anki isn't answering"**
A short guide opens with *Open Anki* and *Copy the AnkiConnect code*. The card waits meanwhile and goes in once Anki answers.

**The microphone is not used, or the wrong one**
*Check my setup* says whether ffmpeg is there. On Windows, set `microphone=` to the name Windows shows for it, for example `Microphone (USB Audio)`. On Linux it records from PulseAudio or PipeWire's default input; on macOS from the first input, and `microphone=1` picks the second. macOS asks once whether mpv may use the microphone.

**Anki does not receive cards**
- Choose *Settings* ▸ *Word lookup & flashcards* ▸ *Check the Anki connection*.
- Anki must be open, with AnkiConnect installed and Anki restarted after installing it.
- Cards made while Anki was closed are in the cards file. Anki can import that.

**Subtitles are slow to appear**
On a computer without an NVIDIA graphics card, use a smaller model: `model=small` or `model=base` in `lingua_subs.conf`.

**Still stuck?**
Open an issue with the `[lingua_subs]` lines from the console. Remove anything private first. Keys never show up there, but file names and video titles do.
