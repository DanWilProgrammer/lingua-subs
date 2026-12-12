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


def test_names_in_a_story():
    print("speaker names: films, cartoons and games")
    p = Player(fresh_home())
    p.video_info = {"title": "The Long Wait", "channel": "Story Shorts", "description": ""}
    said = [
        "[SPEAKER_00]: I think she is going to say yes this time.",
        "[SPEAKER_02]: Nobody touches my sandwich while I am gone.",
        "[SPEAKER_03]: I miss the old days, before all of this.",
        # the name, the same voice going on in the next line, then the answer
        "[SPEAKER_01]: Listen to me, Rex.",
        "[SPEAKER_01]: You have to be patient with her.",
        "[SPEAKER_00]: Patient? I have been patient for years.",
        "[SPEAKER_02]: Captain Vega, I have been thinking all night about the plan.",
        "[SPEAKER_01]: Then tell me what you have found.",
        "[SPEAKER_04]: The machine is ready when you are.",
        "[SPEAKER_00]: Let us go then.",
        "[SPEAKER_04]: Mind the wires on the floor.",
        "[SPEAKER_03]: Be careful, all of you.",
    ]
    p.names_reply = ("SPEAKER_00 = Rex | [SPEAKER_01]: Listen to me, Rex.\n"
                     "SPEAKER_01 = Captain Vega | Captain Vega... about the plan\n"
                     "SPEAKER_02 = Bruno | character: Nobody touches my sandwich\n"
                     "SPEAKER_03 = Miss Holloway | I miss the old days\n"
                     "SPEAKER_04 = Gus | character: I think she is going to say yes this time")
    p.action("start", "none")
    p.finish_whisper([(i * 2, i * 2 + 2, line) for i, line in enumerate(said)])
    names = open(os.path.join(p.cache, VIDEO + ".speakers.txt")).read()
    check("a name still counts when the same voice goes on for another line", "SPEAKER_00 = Rex" in names, names)
    check("a quote shortened with ... still counts", "SPEAKER_01 = Captain Vega" in names, names)
    check("a character is recognised by a line that voice really says", "SPEAKER_02 = Bruno" in names, names)
    check("'I miss...' is not proof of being Miss Holloway", "SPEAKER_03 = Speaker 4" in names, names)
    check("a character line said by someone else proves nothing", "SPEAKER_04 = Speaker 5" in names, names)
    check("the message names who was found and counts the rest",
          "Speakers: Rex, Captain Vega, Bruno and 2 more without a name" in p.osd(), p.osd()[-3:])
    prompt = [r for r in p.requests if r[1] == "names"][0][2]["messages"][0]["content"]
    check("the AI is told characters are for stories only", "character:" in prompt and "Never do this for real people" in prompt)


def test_names_from_the_title():
    print("speaker names: the title and channel as a guide")
    p = Player(fresh_home())
    p.video_info = {"title": "Rosa reacts to Victor Hale's last interview", "channel": "Rosa Reacts",
                    "description": "Part 2 of the interview."}
    said = [
        "[SPEAKER_00]: Welcome back to the channel everybody, today we are finishing this one.",
        "[SPEAKER_01]: When I left the label in ninety-four, nobody believed I would make it on my own.",
        "[SPEAKER_02]: And what made you so sure you could do it?",
        "[SPEAKER_01]: I had already written every song on that first record myself.",
        "[SPEAKER_00]: See, this is what I keep telling you all about him.",
        "[SPEAKER_03]: He was always the hardest worker in the room, every single night.",
        "[SPEAKER_04]: Nobody outworked him, that is just the truth of it.",
        "[SPEAKER_05]: The tour started in the spring and sold out in a week.",
        "[SPEAKER_02]: Do you ever miss those days on the road?",
        "[SPEAKER_01]: Every single day of my life, to be honest with you.",
    ]
    p.names_reply = ("SPEAKER_00 = Rosa | named: Welcome back to the channel everybody\n"
                     "SPEAKER_01 = Victor Hale | named: When I left the label in ninety-four\n"
                     "SPEAKER_02 = Interviewer | role\n"
                     "SPEAKER_03 = Man 1 | role\n"
                     "SPEAKER_04 = Man 2 | role\n"
                     "SPEAKER_05 = Dana | named: The tour started in the spring")
    p.action("start", "none")
    p.finish_whisper([(i * 3, i * 3 + 3, line) for i, line in enumerate(said)])
    names = open(os.path.join(p.cache, VIDEO + ".speakers.txt")).read()
    check("the channel's presenter is named from the channel", "SPEAKER_00 = Rosa" in names, names)
    check("the person in the title, telling their own story, is named", "SPEAKER_01 = Victor Hale" in names, names)
    check("a role that says what someone does stays", "SPEAKER_02 = Interviewer" in names, names)
    check("numbered guesses like Man 1 and Man 2 are dropped", "SPEAKER_03 = Speaker 4" in names and "SPEAKER_04 = Speaker 5" in names, names)
    check("a name that isn't in the title, channel or description is not taken", "SPEAKER_05 = Speaker 6" in names, names)
    prompt = [r for r in p.requests if r[1] == "names"][0][2]["messages"][0]["content"]
    check("the AI is told how reaction videos and interviews work", "reaction" in prompt and "named:" in prompt and "Never number roles" in prompt)

    q = Player(fresh_home())
    q.video_info = p.video_info
    q.names_reply = "SPEAKER_00 = Rosa | named: When I left the label in ninety-four\nSPEAKER_05 = Woman | role"
    q.action("start", "none")
    q.finish_whisper([(i * 3, i * 3 + 3, line) for i, line in enumerate(said)])
    names = open(os.path.join(q.cache, VIDEO + ".speakers.txt")).read()
    check("a line said by someone else proves nothing", "SPEAKER_00 = Speaker 1" in names, names)
    check("one plain Woman or Man may stay", "SPEAKER_05 = Woman" in names, names)
