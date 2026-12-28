# Changelog

## 1.3.0

- Latin letters under lines in other scripts, so you can read them aloud: pinyin with tone marks for Chinese, romaji for Japanese, Privet for Привет. Cyrillic, Greek and Korean are written out on your computer, instantly and for free. The AI writes the others, in the same request as a translation, or in a few batches for a video in that language. Alt+L or the Look menu switches them on and off.
- Saved .srt files carry the Latin letters too.
- Updating from inside mpv: Alt+G > Settings > Updates checks GitHub for a new version and puts it in place. *Tell me when there's a new version* does the check once a day; it is off unless you switch it on.

## 1.2.0

- The video's title, channel and description now guide speaker names. Someone they name can be recognised by how they speak: the presenter of a reaction channel welcoming its viewers, or the person a video is about telling their own story. The line the AI points to still has to be one that voice really says.
- The AI is told what kind of video it is reading first, so a reaction video's presenter, the voices in its clips, an interviewer and a narrator are told apart.
- Roles say what someone does in the video, like Host, Narrator or Interviewer. Numbered guesses like "Man 1, Man 2, Man 3" are no longer used: they tell nobody apart.

## 1.1.1

- YouTube is asked about a video once, not twice. The audio for the subtitles now comes from the links mpv got when it opened the video, so lingua-subs adds no traffic of its own. YouTube is only asked again when those links have run out, which takes hours.
- When YouTube asks yt-dlp to prove it is not a bot, the message says so in plain words and points to what helps. yt-dlp is no longer updated for nothing, which only meant asking YouTube again.

## 1.1.0

- Better at naming people in films, cartoons and games. In a well-known story, a character can be recognised by what they say, as long as that voice really says the line. This is never used for real people.
- A name now counts when the same voice keeps talking for another line or two before the other person answers, which happens all the time in a real conversation. A quote the AI shortens with "..." counts too.
- "Miss", "Mr", "Captain", "The" and other words in front of a name are no longer enough on their own: "I miss you" does not prove someone is Miss Holloway.
- The speakers message names who was found and counts the rest ("Rex, Vega and 3 more without a name") instead of listing "Speaker 4, Speaker 5, Speaker 6".
- Messages no longer sit on top of uosc's title bar. In full screen and borderless windows they move just below it, and uosc's own setting is respected.

## 1.0.0

First release.

- Works with mpv on Windows, Linux (Arch, Debian, Ubuntu, Fedora...) and macOS, and with mpv.net on Windows.
- Subtitles for any video, local or streamed, with Faster-Whisper-XXL or whisper-ctranslate2. The first lines appear while the rest is still being transcribed.
- Translation into 120 languages with any OpenAI-compatible service, free, paid or local. Models are tried in order and skipped until their free quota comes back; when all have run out, translation carries on by itself once the first is back. Overloaded models get a rest instead of being dropped, and a service that says how long to wait is waited for exactly that long. Latin, Ancient Greek and 20 more ancient languages when switched on.
- Bilingual, line-by-line subtitles with punctuation-corrected originals. A line the model gets wrong is asked for again, then once more in a later batch, before it is shown untranslated; an empty answer never takes a model out of use.
- Speaker colours and names. A name is only shown when the transcript proves it, names are remembered per channel, and lines given to the wrong person can be fixed in two clicks.
- Accessibility modes: colour-blind friendly, dyslexia friendly, high contrast, large text, extra reading time.
- Themes that can be shared, and a colour per speaker that can be chosen in the menu.
- Answer what someone in the video said, typed or spoken, and get marks for grammar, vocabulary, how native it sounds and whether it fits, with the mistakes and a native version.
- Word lookup in a box with the meaning, dictionary form and example clearly apart, with clickable buttons.
- Flashcards for Anki or any app that imports a tab-separated file. Anki gets a deck per video and per language pair, a card design like a printed dictionary entry that follows the accessibility modes, optional sound (a computer voice or the line from the video), and a short guide to connect it; cards wait while Anki is closed.
- Test yourself by hiding the translation, a searchable transcript to jump to any line, and pause or replay line by line.
- Subtitles kept for as long as you choose in the menu, counted from the last time you watched the video, from a day to for good. Two files with the same name, like Episode 1 of two series, each get their own. Export to .srt and .ass; delete a video's subtitles, or all of them, at any time.
- A short main menu with Accessibility one step away, settings in groups, and tips that each show once. In mpv.net, menus scroll only when you hold the button and drag, instead of following the pointer.
- Messages in plain words, in mpv's own corner or wherever you like, on screen long enough to read, and a key to show only the important ones. Times are given as "in 45 minutes", so they mean the same on any clock, and keys as they are printed on the keyboard (Option on a Mac).
- Keys and status in a clear box: every key with what it does, and which translation models are free right now.
- Keeps working when things around it change: an error in one feature never stops the rest, programs that changed their options or need updating are retried, withdrawn AI models are replaced, and Check my setup finds what is missing, also by itself after updates.
- API keys kept in Windows DPAPI, the macOS Keychain or the Linux keyring, and never on a command line; nothing secret ends up in mpv's log. Nothing is sent anywhere you did not set up; optional local-only mode and a daily request limit for paid keys.
- Installers for Windows, Linux and macOS with guided service setup, and uninstallers.
