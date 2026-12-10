#!/usr/bin/env python3
"""Draws the on-screen box (word lookup, answer feedback, setup check,
keys, status) to PNG files, in each accessibility mode, so a change to
its design can be looked at without starting mpv.

    pip install lupa          (and ffmpeg with libass)
    python3 tools/preview_box.py [output folder]

The box is drawn by the real plugin code inside the test suite's fake
mpv; ffmpeg then renders its ASS the way mpv would.
"""
import os, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "tests"))

from fake_mpv import Player  # noqa: E402
from sample_video import watched_video  # noqa: E402

HEADER = """[Script Info]
ScriptType: v4.00+
PlayResX: {w}
PlayResY: {h}
WrapStyle: 2
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,sans-serif,40,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
"""


def render(events, path, w=1920, h=1080):
    ass = path[:-4] + ".ass"
    with open(ass, "w", encoding="utf-8") as f:
        f.write(HEADER.format(w=w, h=h))
        for e in events.split("\n"):
            f.write(f"Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{e}\n")
    # a dim, video-like background so contrast is judged fairly
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i",
                    f"gradients=s={w}x{h}:c0=0x2b3a4a:c1=0x6a5040:x0=0:y0=0:x1={w}:y1={h}",
                    "-frames:v", "1", "-vf", f"ass={ass}", path], check=True)
    os.remove(ass)


def main(out):
    os.makedirs(out, exist_ok=True)
    for modes in ([], ["dyslexia"], ["high_contrast"], ["large_text"]):
        p = watched_video()
        for m in modes:
            p.action("mode", m)
        name = "-".join(modes) or "default"
        p.action("toggle", "lookup")
        p.lua("time_pos = 0.5")
        p.key("lookup")
        p.action("lookup", "xalpha")
        p.press("e")
        render(p.L.globals().panels["panel"], os.path.join(out, f"lookup-{name}.png"))
        p.press("ESC")
        p.lua("time_pos = 6.5")
        p.key("answer")
        p.type("ik denk dat het goed is")
        p.press("ENTER")
        render(p.L.globals().panels["panel"], os.path.join(out, f"answer-{name}.png"))
        p.press("ESC")
    p = Player(watched_video().home)
    p.action("doctor")
    render(p.L.globals().panels["panel"], os.path.join(out, "setup-check.png"))
    p.press("ESC")
    for name in ("keys", "status"):
        p.action(name)
        render(p.L.globals().panels["panel"], os.path.join(out, f"{name}.png"))
        p.press("ESC")
    print("Pictures written to", out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "box-previews")
