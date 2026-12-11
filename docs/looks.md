# Looks and accessibility

## Accessibility

Alt+G ▸ *Accessibility*, right in the main menu. The modes can be combined, and your choice is remembered. They apply everywhere lingua-subs shows something: the subtitles, the word lookup and answer box, and your Anki cards.

| Mode | What it changes |
| --- | --- |
| Colour-blind friendly | Speaker colours from the Okabe-Ito palette, which stay distinct for every common kind of colour blindness. Speakers are always labelled, so colour is never the only clue. |
| Dyslexia friendly | The [OpenDyslexic](https://opendyslexic.org) font, wider letter spacing, shorter lines, no italics and a calm box behind the text. The installers offer to add the font to mpv. `dyslexia_font` picks another one. |
| High contrast | Bold, bright text on a solid black box. Nothing is dimmed, and highlights are yellow. |
| Large text | Everything about a third bigger. *Text size* also steps up and down freely. |
| Extra reading time | Short lines stay on screen for at least two seconds. |

## Messages

Messages such as *Translating to Spanish: 40%* appear in the top-left corner, in line with mpv's own messages. In full screen and borderless windows, where uosc shows its title bar, they sit just below it so the two never overlap.

- **Alt+M** switches between all messages and only the important ones: problems, and answers to keys you pressed.
- Alt+G ▸ *Settings* ▸ *Messages* moves them to the top right, or keeps them below the title bar all the time.
- Now and then a one-line tip points out a feature, each tip only once. *Help* ▸ *Tips while you watch* turns them off.

The settings for this are `message_position`, `messages` and `message_size`.

## Themes

A theme is a small text file of look settings: font, size, colours, outline, box, position and so on. Five come with lingua-subs:

| Theme | Look |
| --- | --- |
| `cinema` | Quiet and film-like: one colour, no names |
| `study` | Both languages at nearly the same size on a box, for reading closely |
| `pastel` | Softer speaker colours |
| `top` | Subtitles at the top, out of the way of subtitles burned into the video |
| `minimal` | Small and unobtrusive |

Pick one under *Settings* ▸ *Look* ▸ *Theme*. Changes you make in the menu go on top of the theme, and *Reset the look* clears them.

## Sharing your look

1. Set things up the way you like in the menu.
2. Choose *Settings* ▸ *Look* ▸ *Save this look as a theme* and give it a name.
3. The theme is saved as a file in `script-opts/lingua-subs-themes/`. Send that file to anyone.
4. They put it in the same folder, and it appears in their *Theme* menu.

Theme files can only change the look. Anything else in them, such as keys or paths, is ignored, so they are safe to share and download.

Every look setting is listed with an explanation in [lingua_subs.conf.example](../lingua_subs.conf.example), under *Look*.

## The box

Word lookup, answering and *Check my setup* use a box in the middle of the screen. Its look is part of the theme, so a shared theme brings its box along. The settings are:

| Setting | What it does |
| --- | --- |
| `panel_position` | `center`, `top` or `bottom`. The menu's *Look* ▸ *Where the answer box sits* changes it too. |
| `panel_size`, `panel_width` | Text size, and width in percent of the screen. The box shrinks its text by itself when it would not fit. |
| `panel_font` | Empty means the subtitle font, so the dyslexia font is used automatically. |
| `panel_color`, `panel_opacity` | The box itself |
| `panel_text_color`, `panel_accent_color` | The text, and the headings and buttons |
| `panel_dim` | How strongly translations and hints show, in percent |
| `panel_italics` | Translations in italics |
| `panel_corners` | How round the corners are |

Every button in the box can be clicked, or used through the key shown on it.

For designers changing it: `python3 tools/preview_box.py` draws the box in every accessibility mode to pictures, without starting mpv.
