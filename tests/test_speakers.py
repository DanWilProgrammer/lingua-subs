"""Speaker names: only names the transcript proves are used."""
import json, os

from fake_mpv import Player, VIDEO, check, fresh_home
from sample_video import final_cues, sentence


def test_speaker_proof():
    print("speaker names need proof")
    p = Player(fresh_home())
    p.video_info = {"title": "Names episode", "channel": "Names Show", "description": "With Maya and Theo."}
    p.names_reply = ("SPEAKER_00 = Maya | maya what do you think\n"
                     "SPEAKER_01 = Dex | Dex is great\n"
                     "SPEAKER_02 = Theo | theo are you ready for this")
    p.action("start", "none")
    p.finish_whisper(final_cues(45, split=False))
    names = open(os.path.join(p.cache, VIDEO + ".speakers.txt")).read()
    check("a name with made-up proof becomes 'Speaker 2'", "SPEAKER_01 = Speaker 2" in names and "Dex" not in names, names)
    check("a name with real proof is kept", "SPEAKER_00 = Maya" in names, names)
    check("a name clearly used for someone else is refused", "SPEAKER_02 = Speaker 3" in names, names)
    prompt = [r for r in p.requests if r[1] == "names"][0][2]["messages"][0]["content"]
    check("the AI gets the channel and description", "Channel: Names Show" in prompt and "With Maya and Theo." in prompt, prompt[:300])
    people = json.load(open(os.path.join(p.conf_dir, "script-opts", "lingua_subs_people.json")))
    check("confirmed names are remembered for the channel", people == {"Names Show": ["Maya"]}, people)

    p.action("rename", "SPEAKER_01")
    kind, menu = p.menus[-1]
    titles = [i["title"] for i in menu["items"]]
    check("rename offers the channel's people", titles[:1] == ["Maya"] and "Type a name..." in titles, titles)
    p.action("rename-to", "SPEAKER_01", "Theo")
    names = open(os.path.join(p.cache, VIDEO + ".speakers.txt")).read()
    people = json.load(open(os.path.join(p.conf_dir, "script-opts", "lingua_subs_people.json")))
    check("a name picked by hand is used and remembered", "SPEAKER_01 = Theo" in names and people["Names Show"][:2] == ["Theo", "Maya"], (names, people))

    q = Player(fresh_home())
    os.makedirs(os.path.join(q.conf_dir, "script-opts"), exist_ok=True)
    json.dump({"Names Show": ["Theo", "Maya"]}, open(os.path.join(q.conf_dir, "script-opts", "lingua_subs_people.json"), "w"))
    q.video_info = {"title": "Another episode", "channel": "Names Show", "description": ""}
    q.action("start", "none")
    q.finish_whisper(final_cues(12))
    prompt = [r for r in q.requests if r[1] == "names"][0][2]["messages"][0]["content"]
    check("next video of the channel starts out knowing its people", "People seen in earlier videos of this channel: Theo, Maya" in prompt, prompt[-600:])

    r = Player(fresh_home())
    r.names_reply = "SPEAKER_00 = Narrator | role"
    r.action("start", "none")
    r.finish_whisper([(i * 2, i * 2 + 2, "[SPEAKER_00]: " + sentence(i) + ".") for i in range(6)])
    names = open(os.path.join(r.cache, VIDEO + ".speakers.txt")).read()
    check("roles need no proof", "SPEAKER_00 = Narrator" in names, names)
