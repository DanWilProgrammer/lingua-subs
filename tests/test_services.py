"""Translation services, keys and other operating systems."""
import base64, os, sys

from fake_mpv import VIDEO, Player, check, fresh_home
from sample_video import final_cues


def test_reasons_and_limit():
    print("failure reasons and the daily limit")
    p = Player(fresh_home(), conf="max_requests_per_day=1\nauto_speaker_names=no\n")
    p.action("start", "none")
    p.finish_whisper(final_cues(5))
    p.action("redo-names")
    p.action("redo-names")
    check("daily limit: the second request is refused, with the reason", p.count("names") == 1 and "a limit of 1 requests a day" in p.osd()[-1], p.osd()[-1])
    local_only = Player(fresh_home(), conf="max_requests_per_day=1\nlocal_only=yes\n")
    local_only.action("start", "none")
    local_only.finish_whisper(final_cues(5))
    local_only.action("redo-names")
    check("local models do not count towards the limit", local_only.count("names") == 2, local_only.count("names"))
    q = Player(fresh_home())
    q.fail_models = {"model-a": "network", "model-b": "network", "llama": "network"}
    q.action("start", "none")
    q.finish_whisper(final_cues(5))
    check("no internet: says so in plain words", any("are you online?" in o for o in q.osd()), q.osd()[-2:])
    r = Player(fresh_home(), providers=False)
    r.action("start", "none")
    r.finish_whisper(final_cues(5))
    r.action("redo-names")
    check("no service set up: says how to fix it", "run the installer" in r.osd()[-1], r.osd()[-1])
    s2 = Player(fresh_home())
    s2.fail_models = {"model-a": "daily", "model-b": "daily", "llama": "daily"}
    s2.action("start", "none")
    s2.finish_whisper(final_cues(5))
    check("all quotas used: says when they come back", any("reached their free limit - the first is back in" in o for o in s2.osd()), s2.osd()[-2:])


def test_waiting_for_models():
    print("translation waits for models to come back, and carries on by itself")
    p = Player(fresh_home())
    p.action("start", "none")
    p.finish_whisper(final_cues(200))
    p.fail_models = {"model-a": "daily", "model-b": "daily", "llama": "daily"}
    p.action("start", "Spanish")
    paused = [o for o in p.osd() if "Translation paused" in o]
    check("all quotas used: paused, and says it carries on by itself",
          len(paused) == 1 and "carries on by itself in" in paused[0] and "free limit" in paused[0], paused)
    p.fail_models = {}
    p.later(86400 + 600)
    check("once the quota is back it carries on, without picking the language again",
          os.path.exists(os.path.join(p.cache, VIDEO + ".Spanish.done")) and len(p.lines("Spanish")) == 200, p.osd()[-3:])

    q = Player(fresh_home())
    q.action("start", "none")
    q.finish_whisper(final_cues(200))
    q.fail_models = {"model-a": "network", "model-b": "network", "llama": "network"}
    q.action("start", "Spanish")
    q.later(70)
    paused = [o for o in q.osd() if "Translation paused" in o]
    check("offline: tries again every minute, and says so only once", len(paused) == 1 and "are you online?" in paused[0], paused)
    q.fail_models = {}
    q.later(70)
    check("back online: carries on", os.path.exists(os.path.join(q.cache, VIDEO + ".Spanish.done")), q.osd()[-3:])

    r = Player(fresh_home())
    r.action("start", "none")
    r.finish_whisper(final_cues(200))
    r.fail_models = {"model-a": "overloaded"}
    r.action("start", "Spanish")
    asked = [x[0] for x in r.requests if x[1] == "translate"]
    first_b = asked.index("model-b") if "model-b" in asked else len(asked)
    check("an overloaded model is asked twice more, then left to rest while the next one works",
          asked[:3] == ["model-a"] * 3 and "model-a" not in asked[first_b:]
          and os.path.exists(os.path.join(r.cache, VIDEO + ".Spanish.done")), asked)
    r.action("status")
    check("the status screen says it is resting, not out of quota", "model-a@first - overloaded, tried again in 10 minutes" in " ".join(r.panel().split()), r.panel())

    m = Player(fresh_home())
    m.action("start", "none")
    m.finish_whisper(final_cues(50))
    m.fail_models = {"model-a": "minute"}
    m.action("start", "Spanish")
    asked = [x[0] for x in m.requests if x[1] == "translate"]
    check("too many this minute: waits as long as the service says, then the same model again",
          asked[:2] == ["model-a", "model-a"] and any("trying again in 3 seconds" in o for o in m.osd()), (asked, m.osd()[-3:]))


def test_encrypted_keys():
    print("encrypted keys")
    home = fresh_home()
    os.makedirs(os.path.join(home, "config", "script-opts"))
    blob = base64.b64encode(b"\x01\x02\x03\x04" + b"secret-key-123").decode()
    with open(os.path.join(home, "config", "script-opts", "lingua_subs_providers.conf"), "w") as f:
        f.write(f"first | https://one.example/v1 | dpapi:{blob} | model-a\n")
    p = Player(home)
    check("no unlocking until something needs translating", p.unlocks == 0)
    p.action("start", "Dutch")
    p.finish_whisper(final_cues(10))
    check("keys are unlocked once and used", p.unlocks == 1 and p.requests and p.requests[0][3] == ["Authorization: Bearer secret-key-123"], (p.unlocks, p.requests[:1]))
    check("the unlocked key is never on a command line", not any("secret-key-123" in a for r in p.requests for a in r[4]))
    local = Player(fresh_home(), conf="local_only=yes\n")
    local.action("start", "Dutch")
    local.finish_whisper(final_cues(5))
    check("local-only mode sends nothing to online services", {r[0] for r in local.requests} == {"llama"}, {r[0] for r in local.requests})


def test_other_platforms():
    print("Linux and macOS")
    p = Player(fresh_home(), conf="whisper_engine=ctranslate2\nhf_token=hf_test\n")
    p.action("start", "none")
    a = p.whisper_args or []
    check("whisper-ctranslate2: srt output, speakers with the token, count defaults to 2",
          a[:1] == ["whisper-ctranslate2"] and "--output_format" in a and a[a.index("--output_format") + 1] == "srt"
          and a[a.index("--hf_token") + 1] == "hf_test" and a[a.index("--speaker_num") + 1] == "2" and "--diarize" not in a, a)
    p.finish_whisper(final_cues(6))
    check("its transcript is used like any other", len(p.lines()) == 6, len(p.lines()))
    q = Player(fresh_home(), conf="whisper_engine=ctranslate2\n")
    q.action("start", "none")
    check("without a token it transcribes without speaker detection", q.whisper_args and "--hf_token" not in q.whisper_args, q.whisper_args)
    t = Player(fresh_home(), conf="whisper_engine=ctranslate2\nhf_token=keychain:huggingface\n")
    t.keyring = {"huggingface": "hf_fromkeyring"}
    t.action("start", "none")
    a = t.whisper_args or []
    check("a Hugging Face token in the keyring is unlocked first", "--hf_token" in a and a[a.index("--hf_token") + 1] == "hf_fromkeyring", a)
    # Windows has no way to start a program with an argument read from a file
    # that mpv can stop again, so there it goes on the command line (privacy.md says so)
    if sys.platform != "win32":
        check("the token reaches the program through a file, not mpv's command line", getattr(t, "wrapped", False)
              and not [f for f in os.listdir(os.path.join(t.cache, "tmp")) if f.startswith("token-")])
    scrubbed = t.lua("return require('lib.api').scrub('bad token hf_abc123 and Bearer sk-xyz')")
    check("tokens are scrubbed from log lines", "abc123" not in scrubbed and "xyz" not in scrubbed, scrubbed)

    home = fresh_home()
    os.makedirs(os.path.join(home, "config", "script-opts"))
    with open(os.path.join(home, "config", "script-opts", "lingua_subs_providers.conf"), "w") as f:
        f.write("first | https://one.example/v1 | keychain:first | model-a\n")
    k = Player(home)
    k.keyring = {"first": "from-the-keyring"}
    k.action("start", "Dutch")
    k.finish_whisper(final_cues(6))
    check("keys from the Linux keyring / macOS Keychain are used", k.keyring_calls and k.requests
          and k.requests[0][3] == ["Authorization: Bearer from-the-keyring"], (k.keyring_calls, k.requests[:1]))
    check("the keyring is asked once", len(k.keyring_calls) == 1, len(k.keyring_calls))

    c = Player(fresh_home(), conf="flashcards=file\nword_lookup=yes\n")
    c.action("start", "Dutch")
    c.finish_whisper(final_cues(6))
    c.lua("time_pos = 0.5")
    c.key("lookup")
    c.action("lookup", "xalpha")
    c.action("anki-word", "xalpha")
    c.action("cards-file")
    check("'show the cards file' opens the file manager", c.revealed and c.revealed[-1][0] in ("xdg-open", "open", "explorer"), c.revealed)
