#!/usr/bin/env python3
"""Makes the pictures in the README (docs/images) from the plugin itself.

    pip install lupa pillow playwright && playwright install chromium
    python3 tools/make_pictures.py

A short made-up conversation in Spanish runs through the real plugin code
inside the test suite's fake mpv, with an English translation. ffmpeg
draws the subtitles and the box the way mpv would, and a browser draws
the flashcard with the card design Anki gets. The background is drawn
here too (out-of-focus café lights), so no video is needed.
"""
import os, random, re, subprocess, sys, tempfile

from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "tests"))

from fake_mpv import VIDEO, Player, fresh_home  # noqa: E402

OUT = os.path.join(ROOT, "docs", "images")
W, H = 1920, 1080

# Lucía (SPEAKER_00) asks Marco, Marco asks Lucía: that is how the names
# are proved, the same way as in a real video.
LINES = [
    ("SPEAKER_00", "Marco, ¿has probado el café de la esquina?", "Marco, have you tried the café on the corner?"),
    ("SPEAKER_01", "Todavía no, pero dicen que es el mejor del barrio.", "Not yet, but they say it's the best in the neighbourhood."),
    ("SPEAKER_01", "¿Y tú, Lucía? ¿Vas mucho?", "What about you, Lucía? Do you go often?"),
    ("SPEAKER_00", "Casi todas las mañanas, antes del trabajo.", "Almost every morning, before work."),
    ("SPEAKER_01", "Pues mañana vamos juntos.", "Then let's go together tomorrow."),
    ("SPEAKER_00", "Vale, te espero allí a las ocho.", "OK, I'll wait for you there at eight."),
]
SECONDS = 3


def background(path):
    """Warm lights, far out of focus, like a café behind two people talking."""
    random.seed(7)
    img = Image.new("RGB", (W, H), (46, 34, 26))
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    colours = [(255, 176, 92), (255, 208, 140), (240, 140, 70), (255, 236, 200), (200, 120, 80)]
    for _ in range(80):
        r = random.randint(30, 130)
        x, y = random.randint(-100, W + 100), random.randint(-100, int(H * 0.8))
        c = random.choice(colours)
        draw.ellipse((x - r, y - r, x + r, y + r), fill=c + (random.randint(60, 140),))
    img.paste(layer, (0, 0), layer)
    img = img.filter(ImageFilter.GaussianBlur(18))
    # darker towards the edges and the bottom, where the subtitles go,
    # and a little grain, as a camera would have
    mask = Image.new("L", (W // 8, H // 8), 0)
    ImageDraw.Draw(mask).ellipse((-W // 40, -H // 12, W // 8 + W // 40, H // 8 - H // 40), fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(18)).resize((W, H), Image.BICUBIC)
    img = Image.composite(img, Image.new("RGB", (W, H), (10, 8, 6)), mask)
    grain = Image.effect_noise((W, H), 6).convert("RGB")
    img = Image.blend(img, grain, 0.04)
    img.save(path)


def draw(bg, ass_files, at, path, size=(1280, 720), fonts=None):
    """The frame at `at` seconds, with each .ass file drawn on top."""
    chain = ",".join(f"ass='{a}'" + (f":fontsdir='{fonts}'" if fonts else "") for a in ass_files)
    big = path + ".big.png"
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-loop", "1", "-framerate", "5", "-t", str(at + 1), "-i", bg,
                    "-vf", chain, "-ss", str(at), "-frames:v", "1", big], check=True)
    Image.open(big).convert("RGB").resize(size, Image.LANCZOS).save(path, quality=88, optimize=True)
    os.remove(big)


def clip(bg, subs, seconds, path):
    """The conversation playing, as a short looping animation."""
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-loop", "1", "-framerate", "10", "-t", str(seconds), "-i", bg,
                    "-vf", f"ass='{subs}',scale=960:-1:flags=lanczos", "-c:v", "libwebp_anim", "-lossless", "0",
                    "-quality", "80", "-loop", "0", path], check=True)


def dyslexia_font(folder):
    """OpenDyslexic, as the installer would add it, so that picture shows the real thing."""
    import urllib.request
    os.makedirs(folder, exist_ok=True)
    for name in ("OpenDyslexic-Regular.otf", "OpenDyslexic-Bold.otf"):
        urllib.request.urlretrieve("https://raw.githubusercontent.com/antijingoist/opendyslexic/main/compiled/" + name,
                                   os.path.join(folder, name))
    return folder


def box_ass(events, path):
    with open(path, "w", encoding="utf-8") as f:
        f.write(f"[Script Info]\nScriptType: v4.00+\nPlayResX: {W}\nPlayResY: {H}\nWrapStyle: 2\n"
                "ScaledBorderAndShadow: yes\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, "
                "SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, "
                "Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n"
                "Style: Default,sans-serif,40,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,1\n\n"
                "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n")
        for e in events.split("\n"):
            f.write(f"Dialogue: 5,0:00:00.00,9:00:00.00,Default,,0,0,0,,{e}\n")


def fill(template, fields):
    """Just enough of Anki's template language for our own card type."""
    def section(m):
        name, body = m.group(2), m.group(3)
        present = bool(fields.get(name, "").strip())
        return body if present == (m.group(1) == "#") else ""
    out = template
    for _ in range(3):
        out = re.sub(r"\{\{([#^])(\w+)\}\}(.*?)\{\{/\2\}\}", section, out, flags=re.S)
    out = re.sub(r"\{\{tts [^}]*\}\}", "", out)
    return re.sub(r"\{\{(?:text:)?(\w+)\}\}", lambda m: fields.get(m.group(1), ""), out)


def card(p, still, path):
    from playwright.sync_api import sync_playwright
    note = p.anki[-1]["fields"]
    fields = dict(note)
    fields["Picture"] = f'<img src="file://{still}">'
    kind = p.note_type
    back = kind["cardTemplates"][0]["Back"].replace("{{FrontSide}}", kind["cardTemplates"][0]["Front"])
    html = f"<html><head><style>{kind['css']}</style></head><body class='card'>{fill(back, fields)}</body></html>"
    page_file = path + ".html"
    with open(page_file, "w", encoding="utf-8") as f:
        f.write(html)
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        page = browser.new_page(viewport={"width": 720, "height": 400}, device_scale_factor=1)
        page.goto("file://" + page_file)
        page.screenshot(path=path, full_page=True)
        browser.close()
    os.remove(page_file)


def on_table(bg, card_png, path):
    """The card, with a soft shadow, on the darkened scene, 1280 by 720."""
    scene = Image.open(bg).convert("RGB").resize((1280, 720), Image.LANCZOS)
    scene = Image.blend(scene, Image.new("RGB", scene.size, (12, 10, 8)), 0.45)
    shot = Image.open(card_png).convert("RGB")
    h = 640
    shot = shot.resize((round(shot.width * h / shot.height), h), Image.LANCZOS)
    x, y = (1280 - shot.width) // 2, (720 - h) // 2
    shadow = Image.new("L", (1280, 720), 0)
    ImageDraw.Draw(shadow).rectangle((x + 6, y + 14, x + shot.width + 6, y + h + 14), fill=170)
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    scene = Image.composite(Image.new("RGB", scene.size, (0, 0, 0)), scene, shadow)
    scene.paste(shot, (x, y))
    scene.save(path, quality=90, optimize=True)


def social(bg, path):
    """The picture GitHub shows when the repository is linked somewhere."""
    from playwright.sync_api import sync_playwright
    html = f"""<html><head><style>
    body {{ margin: 0; width: 1280px; height: 640px; overflow: hidden; font-family: Inter, "Segoe UI", sans-serif;
           background: #120e0b url('file://{bg}') center / cover; color: #fff; }}
    .shade {{ position: absolute; inset: 0; background: linear-gradient(90deg, rgba(10,8,6,.88) 0%, rgba(10,8,6,.55) 60%, rgba(10,8,6,.2) 100%); }}
    .text {{ position: absolute; left: 80px; top: 92px; width: 900px; }}
    h1 {{ font-size: 88px; margin: 0; letter-spacing: -1px; }}
    p {{ font-size: 34px; line-height: 1.35; margin: 22px 0 0; color: #e9e2d8; }}
    .subs {{ position: absolute; left: 0; right: 0; bottom: 56px; text-align: center; text-shadow: 0 0 4px #000, 0 0 2px #000; }}
    .tr {{ font-size: 40px; color: #ffe08a; }} .tr b {{ font-weight: 700; }}
    .or {{ font-size: 28px; color: #e6e6e6; margin-top: 4px; }}
    </style></head><body><div class="shade"></div>
    <div class="text"><h1>lingua-subs</h1>
    <p>AI subtitles for mpv in two languages at once.<br>Learn a language from any video you watch.</p></div>
    <div class="subs"><div class="tr"><b>Marco:</b> Not yet, but they say it's the best in the neighbourhood.</div>
    <div class="or">Todavía no, pero dicen que es el mejor del barrio.</div></div></body></html>"""
    page_file = path + ".html"
    with open(page_file, "w", encoding="utf-8") as f:
        f.write(html)
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        page = browser.new_page(viewport={"width": 1280, "height": 640})
        page.goto("file://" + page_file)
        page.screenshot(path=path, type="jpeg", quality=88)
        browser.close()
    os.remove(page_file)


def main():
    os.makedirs(OUT, exist_ok=True)
    tmp = tempfile.mkdtemp()
    bg = os.path.join(tmp, "background.png")
    background(bg)

    p = Player(fresh_home())
    p.lua('props["media-title"] = "Un café en el barrio"')
    p.translations = {spanish: english for _, spanish, english in LINES}
    p.names_reply = "SPEAKER_00 = Lucía | ¿Y tú, Lucía? ¿Vas mucho?\nSPEAKER_01 = Marco | Marco, ¿has probado el café de la esquina?"
    p.action("start", "English")
    p.finish_whisper([(i * SECONDS, (i + 1) * SECONDS, f"[{who}]: {spanish}") for i, (who, spanish, _) in enumerate(LINES)])
    p.run()
    p.lua(f"require('lib.shared').find_language('{VIDEO}', \"Detected language 'spanish' with probability 0.98\")")
    subs = os.path.join(tmp, "subs.ass")
    with open(subs, "w", encoding="utf-8") as f:
        f.write(p.ass("English"))

    # 1. the subtitles: Marco's answer, in both languages, and the whole
    # conversation playing for the top of the README
    draw(bg, [subs], SECONDS * 1 + 1.5, os.path.join(OUT, "subtitles.jpg"))
    clip(bg, subs, SECONDS * len(LINES), os.path.join(OUT, "conversation.webp"))

    # 2. looking up a word in that line
    p.split_reply = "Todavía\nno\npero\ndicen\nque\nes\nel\nmejor\ndel\nbarrio"
    p.lookup_reply = ("MEANING: neighbourhood, district\nBASE: barrio (noun, masculine)\n"
                      "EXAMPLE: Vivo en un barrio muy tranquilo.\nTRANSLATION: I live in a very quiet neighbourhood.")
    p.action("toggle", "lookup")
    p.lua(f"time_pos = {SECONDS * 1 + 1.5}")
    p.key("lookup")
    p.action("lookup", "barrio")
    p.press("e")
    box = os.path.join(tmp, "box.ass")
    box_ass(p.L.globals().panels["panel"], box)
    draw(bg, [box], SECONDS * 1 + 1.5, os.path.join(OUT, "lookup.jpg"))

    # 3. ...which makes a flashcard, shown lying on the same scene so it
    # sits in the README grid next to the others
    p.press("f")
    still = os.path.join(tmp, "still.jpg")
    Image.open(bg).resize((640, 360), Image.LANCZOS).save(still, quality=88)
    shot = os.path.join(tmp, "card.png")
    card(p, still, shot)
    on_table(bg, shot, os.path.join(OUT, "flashcard.jpg"))
    p.press("ESC")

    # 4. answering Marco's question, and the marks for it
    p.answer_reply = ("GRAMMAR: 8\nVOCABULARY: 7\nNATURALNESS: 6\nRELEVANCE: 10\nOVERALL: 7\n"
                      "MISTAKES:\n- si -> sí: with the accent it means yes\n- dia -> día\n"
                      "- antes de trabajar -> antes del trabajo: how people usually say it\n"
                      "BETTER: Sí, casi todos los días antes del trabajo.\n"
                      "TIP: An accent can change the word: si is if, sí is yes.")
    p.lua(f"time_pos = {SECONDS * 2 + 2.5}")
    p.key("answer")
    p.type("si, voy cada dia antes de trabajar")
    p.press("ENTER")
    box_ass(p.L.globals().panels["panel"], box)
    draw(bg, [box], SECONDS * 2 + 2.5, os.path.join(OUT, "answer.jpg"))

    # 5. the same line in the dyslexia-friendly mode, with large text
    p.action("mode", "dyslexia")
    p.action("mode", "large_text")
    p.run()
    easy = os.path.join(tmp, "easy.ass")
    with open(easy, "w", encoding="utf-8") as f:
        f.write(p.ass("English"))
    draw(bg, [easy], SECONDS * 3 + 1.5, os.path.join(OUT, "accessibility.jpg"), fonts=dyslexia_font(os.path.join(tmp, "fonts")))
    p.action("mode", "dyslexia")
    p.action("mode", "large_text")

    # 6. for GitHub's social preview (Settings > General > Social preview)
    social(bg, os.path.join(OUT, "social-preview.jpg"))

    print("Pictures written to", OUT)


if __name__ == "__main__":
    main()
