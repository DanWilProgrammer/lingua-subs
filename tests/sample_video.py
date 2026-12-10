"""The made-up video the tests watch.

Three labels from speaker detection, two real people: Maya talks on
SPEAKER_00, Theo on SPEAKER_01, and two of Theo's early lines were cut
off as SPEAKER_02. The words are NATO letters and numbers, so every
fake translation is easy to recognise ("alpha" -> "xalpha").
"""
from fake_mpv import Player, fresh_home


WORDS = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel"]


def sentence(i):
    return " ".join([WORDS[i % 8], str(i), WORDS[(i + 1) % 8], WORDS[(i + 3) % 8], WORDS[(i + 5) % 8]])


# People talk to each other by name: line 6 asks Theo, who answers on
# line 7; line 8 asks Maya, who answers on line 9.
SAID = {6: "theo are you ready for this", 8: "maya what do you think"}


def speaker_of(i, split=True):
    """Maya is SPEAKER_00, Theo SPEAKER_01. With split, speaker detection
    cut two of Theo's lines off as SPEAKER_02, like it does in real life."""
    if i % 3 != 2:
        return f"SPEAKER_0{i % 3}"
    return "SPEAKER_02" if (i < 6 or not split) else "SPEAKER_01"


def final_cues(n=45, labels=True, split=True):
    cues = []
    for i in range(n):
        lab = f"[{speaker_of(i, split)}]: " if labels else ""
        cues.append((i * 2, i * 2 + 2, lab + SAID.get(i, sentence(i)) + "."))
    return cues


def watched_video():
    """A session that streamed the video with a Dutch translation."""
    p = Player(fresh_home())
    p.action("start", "Dutch")
    for i in range(45):
        p.emit(i, sentence(i))
    p.run()
    p.finish_whisper(final_cues())
    return p

