# Privacy

## What stays on your computer

- The audio. Transcription and speaker detection run on your own computer. For streams the audio is downloaded, transcribed and then deleted (when flashcards get the sound of the line, it is kept until you close the video).
- Your saved subtitles, in the cache folder (`cache_dir`). A video's subtitles are deleted once you haven't watched it for `keep_days` days (5 by default). Kept and exported ones stay until you delete them.
- The names of people in videos you watched, remembered per channel in `script-opts/lingua_subs_people.json`.
- Your voice. A spoken answer is recorded to a temporary file, turned into text by Whisper on your computer, and deleted straight away.
- Flashcards waiting for Anki, in `script-opts/lingua_subs_anki_queue.json` until Anki takes them, with their pictures and clips in the cache folder.

## What leaves it

The text of the subtitles goes to the translation service you chose, and nowhere else. So does the text of answers you have marked and of words you look up. That is the text of the lines, plus the video's title and, for speaker names, its description. With `local_only=yes` only services on your own computer are used (Ollama, LM Studio), and nothing leaves at all.

- For streams, yt-dlp talks to the site the video comes from, as mpv itself does.
- Flashcards go to AnkiConnect, which runs on your own computer.

There is no telemetry and no account. Two things go online only when you switch them on:

- `ytdl_auto_update` lets yt-dlp update itself once a week.
- *Tell me when there's a new version* (`update_check`) fetches a file from GitHub that holds nothing but the newest version number, at most once a day. *Check for a new version* and *Update* in Alt+G ▸ *Settings* ▸ *Updates* only reach GitHub when you pick them. GitHub sees your IP address, as with any download; nothing about you or your videos is sent.

## Keys

| System | Where the installer keeps API keys |
| --- | --- |
| Windows | Encrypted with DPAPI, so they only work for your Windows account on that PC. A backed-up or synced mpv folder does not leak them. |
| macOS | The Keychain |
| Linux | Your keyring (GNOME Keyring, KWallet) through `secret-tool`. Without one, the settings file, readable only by you. |

The files then only say `dpapi:...` or `keychain:<name>`. Keys are unlocked when they are first needed and kept in memory only.

**Keys never appear on a command line.** mpv writes every program it starts, with all its options, into its log. So keys reach curl through a temporary file that is deleted as soon as the request is done.

The same goes for the Hugging Face token. whisper-ctranslate2 only accepts it on its command line, so a small shell step reads it from a file that is deleted at once, and mpv's log never contains it. While whisper-ctranslate2 runs, its own command line does hold the token, which other programs on your computer could see. On Windows there is no such shell step, so the token is also in mpv's log there; Windows uses Faster-Whisper-XXL by default, which needs no token. Use a token with *Read* access only.

**Spending cap.** `max_requests_per_day` stops online requests once the number is reached. Alt+I shows today's count.

**Check my setup** never sends anything except a request for each service's list of models, the same one the installer makes. Its *Copy this report* button copies only what is on screen, which never holds keys. Before posting it anywhere, check it: an error message can include a folder path with your user name in it.

## Debug logs

mpv's `log-file` option records everything mpv does, including the names of everything you watch. The installers notice when it is switched on and offer to switch it off and delete the log.

## Before you share or publish

To publish your own fork, first run:

```
python3 tools/check_secrets.py
```

It searches every file and the whole git history for:

- API keys and tokens
- personal files, such as the services file, saved subtitles and flashcards
- folder paths that contain a user name
- commit email addresses that would become public

`--install-hook` makes git run it before every commit. GitHub also runs it on every push.
