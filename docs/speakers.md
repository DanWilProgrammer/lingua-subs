# Speakers

The transcription program listens for different voices and gives each one a label. lingua-subs gives every label a colour and then tries to find out who is talking.

## Names

After transcribing, one AI request reads the transcript and suggests a name for each voice. lingua-subs does not take the AI's word for it. A name is only shown when the transcript backs it up:

- Someone is called by that name and that same voice answers. For example, *"Maya, what do you think?"* followed by an answer from that voice.
- The voice introduces itself. For example, *"I'm Theo"*.
- The voice does almost all of the talking and the name is in the video's title, channel or description. This covers the presenter of a one-person channel.
- The title, channel or description names someone, and this voice clearly speaks as them. The presenter of a reaction channel welcoming its viewers, or the person a video is about telling their own story. The line the AI points to has to be one this voice really says, and the name has to be in the title, channel or description.
- In a well-known film, series or game, the AI can recognise a character by what they say, like the Heavy going on about his sandvich. The line it points to has to be one this voice really says. This is never used for real people.

Names count as said when Whisper splits a sentence over two or three lines, and the AI may shorten a quote with "...". Without a name, a voice can get a role that says what it does in the video, like *Host*, *Narrator* or *Interviewer*. Numbered guesses like *Man 1, Man 2, Man 3* tell nobody apart, so they aren't used. Anything weaker is shown as *Speaker 1*, *Speaker 2* and so on. That is better than a confident wrong name. A name the AI made up, or one that only looks a little like a word in the transcript, does not count as proof.

When you correct a name, or one is proven, it is remembered for that channel. The next video of the same show starts out knowing its people. That memory is kept in `script-opts/lingua_subs_people.json` on your computer.

**Alt+N** shows or hides the names without asking the AI again. **Ctrl+Alt+N** asks again if you want a second opinion.

## When a name or a line is wrong

Everything is under Alt+G ▸ *Speakers*:

| Problem | Fix |
| --- | --- |
| A name is wrong or missing | *Rename a speaker*. It offers names from the video and the channel, or type one. |
| One line is given to the wrong person | *The line on screen was said by...* Two clicks, no AI involved. |
| Many lines are mixed up | *Let the AI review who said what*. One request rereads the conversation and moves lines that are very likely wrong. It leaves things alone when unsure. |
| Two people share a colour, or one person has two | *Tell the voices apart again* and say how many people talk. This redoes the transcript, and it helps a lot when the number was guessed wrong. |

People talking over each other is the hardest case for any speaker detection. With Faster-Whisper-XXL, `diarize_model=reverb_v2` is slower but often better at it. It is for personal, non-commercial use only.

## Colours

Alt+G ▸ *Settings* ▸ *Look* ▸ *Speaker colours* lets you pick each speaker's colour, or switch colours off. Colour is never the only clue: names or numbers can always be shown next to the line, and the colour-blind mode uses colours that stay distinct for every kind of colour blindness.
