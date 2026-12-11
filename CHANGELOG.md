# Changelog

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
