# Studying

## Watching

| Key | What it does |
| --- | --- |
| Alt+T | Hide the translation and show only the original, to test yourself. Press again to bring the translation back. |
| Alt+L | Latin letters under lines in another script, or not. See below. |
| Alt+P | Pause after every line, so you can read it at your own pace. |
| Alt+R | Replay the current line. |
| Ctrl+Left / Ctrl+Right | Jump to the previous or next line. |
| + / - | Play faster or slower. |

### Latin letters

A line in another script gets the same line in Latin letters right under it, so you can read it aloud and hear how it is said: pinyin with tone marks for Chinese, romaji for Japanese, *Privet, kak dela?* for *Привет, как дела?*.

- Cyrillic (Russian, Ukrainian, Serbian and more), Greek and Korean are written out on your computer, straight away and for free.
- Chinese, Japanese, Arabic, Hebrew, Hindi, Thai and other scripts need someone who knows the words, so the AI writes them. When you translate into one of these, it comes with the translation in the same request. For a video in one of them, the lines are asked for in batches from where you are watching, and kept with the subtitles.

Alt+L or Alt+G ▸ *Settings* ▸ *Look* switches them off and on. With `romanize=no` nothing is asked for at all.

Alt+G ▸ *This video* has more:

- **Jump to a line** shows the whole transcript in both languages. Type to search, then pick a line to go there.
- **Keep these subtitles.** Saved subtitles are deleted after a while (see below). Kept ones stay until you delete them.
- **Save the subtitles as files** writes an `.srt` that any player can show and an `.ass` that looks exactly like it does on screen. They go into `Documents/lingua-subs` (`export_dir`).
- **Delete this video's subtitles** removes its transcript, translations and speaker names straight away.

**How long subtitles stay** is up to you: Alt+G ▸ *Settings* ▸ *Keep saved subtitles for*. The choices run from 1 day to 3 months, or until you delete them, and the default is 5 days after you last watched. The same menu shows how much space they take and can delete them all at once. Kept videos and the one that is open are spared.

## Answering what was said

Someone in the video asks a question or makes a remark. Press **Alt+A** to answer it.

The video pauses and a box shows what was just said, who said it, and its translation. You answer in the language you are learning. With English as your own language and a Spanish translation on, that is Spanish. **Tab** switches between the two.

- **Type** your answer and press **Enter**.
- **Or say it**: press **Ctrl+R**, speak, and press **Ctrl+R** again. Whisper, the same program that writes the subtitles, turns your voice into text on your own computer. You can correct the text before sending.

The AI service you use for translating then marks the answer from 1 to 10 for:

- **Grammar**
- **Vocabulary**: word choice and range
- **Sounds native**: how a native speaker would hear it
- **Fits the moment**: whether it makes sense as an answer

Below the marks are the clear mistakes, and how a native speaker would have said what you meant. Explanations are in your own language (`native_language`). Each mark is a bar with its number beside it, so colour is never the only clue.

Underneath are three buttons. Click one, or press its key:

| Key | Button |
| --- | --- |
| C | Make a flashcard of the better version |
| R | Try again, with your text still there |
| Enter | Back to the video |

Each answer is one AI request.

Speaking needs ffmpeg. The installers offer to install it (on Windows through winget), and typing works without it. If Windows picks the wrong microphone, set `microphone=` to its name as Windows shows it.

## Word lookup

This is off by default. The first time you press **Alt+W**, lookup offers to switch itself on. You can also switch it on under Alt+G ▸ *Settings* ▸ *Word lookup & flashcards*.

Press **Alt+W** on any line. The video pauses and the words of the line appear as a list. Pick one, and a box explains it in clearly separate parts:

- the word, with what it means in this sentence
- **Dictionary form**: the form you would look up, with its word class
- **Example**: a new sentence using the word, with its translation

Underneath are buttons. Click one, or press its key:

| Key | Button |
| --- | --- |
| F | Make a flashcard of this word |
| S | Make a flashcard of the whole sentence |
| E | Show an example sentence |
| B | Back to the list of words |

**Esc** closes the box, and **Space** closes it and plays on.

Each new word is one AI request, and the example comes with it. Words you already looked up are free.

Words come from the line in the language you are learning, which is the same one you answer in. They are picked from a list instead of clicked in the subtitle, because mpv does not tell scripts where on screen each word is. For languages written without spaces, such as Japanese, the list offers to split the line into words first.

The box follows your accessibility modes:

| Mode | What changes in the box |
| --- | --- |
| Dyslexia friendly | The dyslexia font, wider spacing, and no italics |
| High contrast | Black, white and yellow, with nothing dimmed |
| Large text | Everything bigger |

The box shrinks its text to fit on the screen. Where it sits, its colours and its size can all be changed, see [looks.md](looks.md).

## Flashcards

Make a card from the word lookup box, or from the feedback on an answer. A word card keeps each part separate:

- the word itself on the front, with the sentence it came from as a hint
- on the back: its dictionary form and meaning, then the line in the video with its translation, then an example with its translation
- a picture of the scene, if you like
- sound, if you like

### How the cards look

The cards read like an entry in a printed dictionary:

- the word in large type, with its dictionary form under it in italics
- the meaning
- the line from the video in quotes, and an example in italics, each with its translation below and a small note saying which is which
- the scene from the video as a captioned still

They are set in a book typeface, dark ink on warm paper, and turn warm dark in Anki's night mode. The design works on a computer and on a phone.

The cards follow your accessibility modes too:

| Mode | What changes on the cards |
| --- | --- |
| Dyslexia friendly | The cards use OpenDyslexic, with wider spacing and no italics. The font travels with your Anki collection, so it works on your phone as well. |
| High contrast | The cards turn white on black with yellow notes. |
| Large text | The text on the cards is bigger. |

The design changes once, when you next make a card, and applies to every lingua-subs card, old ones too.

### Anki

Cards go into a deck per video, with a deck per language pair inside it:

```
lingua-subs
    Three friends argue about names
        English - Spanish
        English - Romanian
```

The decks and the card type are made for you. Alt+G ▸ *Settings* ▸ *Word lookup & flashcards* lets you:

- put everything straight into one deck instead (*A subdeck per video and language*)
- choose another deck than *lingua-subs* to hold it all

**Connecting Anki.** Anki talks to other programs through the free AnkiConnect add-on. The first time a card can't reach Anki, lingua-subs shows what to do:

- **Open Anki** starts it and sends the card once it is ready.
- **Copy the AnkiConnect code** puts `2055492159` on your clipboard. In Anki, choose Tools ▸ Add-ons ▸ Get Add-ons, paste the code, and restart Anki.
- **Check again** tries once more.

Nothing is lost meanwhile. Cards wait and go into Anki as soon as it answers, even after mpv was closed and opened again.

**Sound on cards.** Under *Word lookup & flashcards* ▸ *Sound on flashcards* there are three choices:

| Choice | What you hear |
| --- | --- |
| Off | Nothing (the default) |
| A computer voice | Anki reads the word or sentence aloud with your computer's own voices: press the speaker icon on the card. Nothing extra to install on Windows, macOS, iPhone or Android. On Linux, Anki needs a text-to-speech add-on. |
| The line from the video | The speaker's own voice, cut from the video with ffmpeg. This only fits cards in the video's own language. Cards in the translation get the computer voice instead. For streams it works for videos transcribed after you switch it on. |

### Any other app

Choose *Where flashcards go* ▸ *A file*. Cards are added to `Documents/lingua-subs cards.tsv`, one per line, as tab-separated columns:

1. Front
2. Back
3. Context: the dictionary form, the sentence and the example
4. Source

Anki, Quizlet, Mochi, RemNote, Memrise and spreadsheets can all import that. *Show the cards file* opens its folder.

Choosing the file also moves any cards that were waiting for Anki into it.
