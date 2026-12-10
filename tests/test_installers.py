"""install.sh and uninstall.sh, run for real with a made-up home folder.

Nothing touches the real system: every outside program the installers
use (curl, pipx, the keyrings, package managers, mpv) is replaced by a
small stand-in that records how it was called. Answers to the
installer's questions are typed in through stdin, one per line.
"""
import os, shutil, stat, subprocess, sys, tempfile, textwrap

from fake_mpv import ROOT, check

# macOS ships bash 3.2 as /bin/bash; the installers have to work with it
BASH = os.environ.get("INSTALL_BASH", "/bin/bash")
TOOLS = ("bash sh env sed awk grep cut tr sort head tail wc find cp rm mkdir mv chmod cat ls "
         "mktemp tar unzip dirname basename tee date id readlink").split()

CURL = r'''
import json, os, sys, zipfile
args = sys.argv[1:]
with open(os.environ["STUB_LOG"], "a") as log:
    log.write(json.dumps(["curl"] + args) + "\n")
url = [a for a in args if a.startswith("http")][-1]
out = args[args.index("-o") + 1] if "-o" in args else None
def from_file(flag):
    for i, a in enumerate(args):
        if a == flag and args[i + 1].startswith("@"):
            return open(args[i + 1][1:]).read()
    return ""
headers, body = from_file("-H"), from_file("--data-binary")
if url.endswith("/models"):
    if "localhost" in url:
        print(json.dumps({"data": [{"id": "llama3"}]}))
    elif "Bearer good-key" in headers:
        print(json.dumps({"data": [{"id": "models/model-a"}, {"id": "model-b"}, {"id": "text-embedding-3"}]}))
    else:
        sys.exit(22)
elif url.endswith("/chat/completions"):
    if json.loads(body)["model"] not in ("model-a", "model-b", "llama3", "m1"):
        sys.exit(22)
    print(json.dumps({"choices": [{"message": {"content": "OK"}}]}))
elif url.endswith("uosc.zip"):
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("scripts/uosc/main.lua", "-- uosc")
        z.writestr("fonts/uosc_icons.otf", "font")
elif "opendyslexic" in url:
    open(out, "wb").write(b"OTTO" + b"\0" * 64)
else:
    sys.exit(22)
'''

SECURITY = r'''
import json, os, sys
args = sys.argv[1:]
store = os.path.join(os.environ["HOME"], ".fake-keychain")
os.makedirs(store, exist_ok=True)
with open(os.environ["STUB_LOG"], "a") as log:
    log.write(json.dumps(["security"] + args) + "\n")
def value(flag, words):
    return words[words.index(flag) + 1].strip('"')
if args == ["-i"]:
    for line in sys.stdin:
        words = line.split()
        if words and words[0] == "add-generic-password":
            open(os.path.join(store, value("-a", words)), "w").write(value("-w", words))
elif args[0] == "find-generic-password":
    path = os.path.join(store, value("-a", args))
    if not os.path.exists(path):
        sys.exit(44)
    print(open(path).read())
elif args[0] == "delete-generic-password":
    os.remove(os.path.join(store, value("-a", args)))
'''

SHELL_STUBS = {
    "uname": 'echo "${FAKE_UNAME:-Linux}"',
    "mpv": 'echo "mpv ${FAKE_MPV:-0.37.0} Copyright"',
    "yt-dlp": "exit 0",
    "ffmpeg": "exit 0",
    "secret-tool": '''
        echo "secret-tool $*" >> "$STUB_LOG"
        mkdir -p "$HOME/.fake-keyring"
        for last; do :; done
        case "$1" in
            store) cat > "$HOME/.fake-keyring/$last" ;;
            lookup) cat "$HOME/.fake-keyring/$last" 2>/dev/null ;;
            clear) rm -f "$HOME/.fake-keyring/$last" ;;
        esac''',
    "pipx": '''
        echo "pipx $*" >> "$STUB_LOG"
        bin="$HOME/.local/bin/whisper-ctranslate2"
        case "$1" in
            install) mkdir -p "$HOME/.local/bin"; printf '#!/bin/sh\\n' > "$bin"; chmod +x "$bin" ;;
            inject) ;;
            list) [ -f "$bin" ] && echo "whisper-ctranslate2 0.5.9" ;;
            uninstall) rm -f "$bin" ;;
        esac
        exit 0''',
}


class Machine:
    """A home folder, a PATH of stand-ins, and a way to run the installers."""

    def __init__(self, uname="Linux", mpv="0.37.0", without=(), extra=None):
        self.home = tempfile.mkdtemp(prefix="lingua-install-")
        self.bin = os.path.join(self.home, ".stubs")
        self.log = os.path.join(self.home, ".stub-log")
        os.makedirs(self.bin)
        open(self.log, "w").close()
        for tool in TOOLS:
            real = shutil.which(tool, path="/usr/bin:/bin:/usr/local/bin")
            if real:
                os.symlink(real, os.path.join(self.bin, tool))
        os.symlink(sys.executable, os.path.join(self.bin, "python3"))
        self.write("curl", "#!" + sys.executable + "\n" + CURL)
        self.write("security", "#!" + sys.executable + "\n" + SECURITY)
        for name, body in dict(SHELL_STUBS, **(extra or {})).items():
            self.write(name, "#!/bin/sh\n" + textwrap.dedent(body).strip() + "\n")
        for name in without:
            os.remove(os.path.join(self.bin, name))
        self.env = {"HOME": self.home, "PATH": self.bin, "STUB_LOG": self.log, "FAKE_UNAME": uname,
                    "FAKE_MPV": mpv, "LANG": "C"}
        self.config = os.path.join(self.home, ".config", "mpv")
        self.opts = os.path.join(self.config, "script-opts")

    def write(self, name, text):
        path = os.path.join(self.bin, name)
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, 0o755)

    def run(self, script, answers, *args):
        result = subprocess.run([BASH, os.path.join(ROOT, "install", script), *args], env=self.env,
                                input="\n".join(answers) + "\n", capture_output=True, text=True, timeout=60)
        self.output = result.stdout + result.stderr
        return result.returncode

    def read(self, *parts):
        path = os.path.join(self.home, *parts)
        return open(path).read() if os.path.exists(path) else ""

    def calls(self):
        return self.read(".stub-log")

    def mode(self, path):
        return stat.S_IMODE(os.stat(path).st_mode)


def test_install_on_linux():
    print("install.sh on Linux")
    m = Machine()
    os.makedirs(m.config)
    with open(os.path.join(m.config, "mpv.conf"), "w") as f:
        f.write("volume=80\nlog-file=~~/mpv.log\n")
    open(os.path.join(m.config, "mpv.log"), "w").close()
    code = m.run("install.sh", [
        "y",                                # uosc, because this mpv is older than 0.38
        "1",                                # whisper-ctranslate2
        "y", "hf_faketoken1234",            # speaker detection
        "1", "good-key", "2, model-b, broken-model",
        "10", "1",                          # Ollama, its only model
        "1", "good-key", "1",               # Gemini a second time
        "",                                 # done with services
        "y",                                # dyslexia font
        "Dutch", "14", "y",                 # own language, days to keep subtitles, ancient languages
        "y",                                # switch the debug log off
    ])
    out = m.output
    check("it finishes", code == 0 and "Done." in out, out[-600:])
    check("the plugin is copied with its modules and themes",
          all(os.path.exists(os.path.join(m.config, "scripts", "lingua-subs", p)) for p in ("main.lua", "lib/api.lua", "themes/cinema.conf")))
    check("uosc is installed for an mpv older than 0.38", os.path.exists(os.path.join(m.config, "scripts", "uosc", "main.lua")), out[-400:])
    conf = m.read(".config", "mpv", "script-opts", "lingua_subs.conf")
    check("settings name the engine, its path and the keyring token",
          "\nwhisper_engine=ctranslate2\n" in conf and f"\nwhisper_path={m.home}/.local/bin/whisper-ctranslate2\n" in conf
          and "\nhf_token=keychain:huggingface\n" in conf, [l for l in conf.splitlines() if not l.startswith("#") and l])
    check("no graphics card: small model on the processor", "\ndevice=cpu\n" in conf and "\nmodel=small\n" in conf)
    check("your language, how long to keep subtitles and ancient languages are asked once",
          "\nnative_language=Dutch\n" in conf and "\nkeep_days=14\n" in conf and "\nancient_languages=yes\n" in conf)
    check("pyannote is added for speaker detection", "pipx inject whisper-ctranslate2 pyannote.audio" in m.calls())
    providers = m.read(".config", "mpv", "script-opts", "lingua_subs_providers.conf")
    lines = [l for l in providers.splitlines() if not l.startswith("#")]
    check("services are saved in order with the models that answered", lines == [
        "gemini | https://generativelanguage.googleapis.com/v1beta/openai | keychain:gemini | model-a, model-b",
        "ollama | http://localhost:11434/v1 |  | llama3",
        "gemini2 | https://generativelanguage.googleapis.com/v1beta/openai | keychain:gemini2 | model-b"], lines)
    check("broken models are left out with a message", "broken-model did not answer" in out)
    check("keys are in the keyring, not in the files",
          m.read(".fake-keyring", "gemini") == "good-key" and m.read(".fake-keyring", "huggingface") == "hf_faketoken1234"
          and "good-key" not in providers and "hf_fake" not in conf)
    check("keys never appear on a command line", "good-key" not in m.calls() and "hf_fake" not in m.calls())
    check("settings and services can only be read by you",
          m.mode(os.path.join(m.opts, "lingua_subs.conf")) == 0o600 and m.mode(os.path.join(m.opts, "lingua_subs_providers.conf")) == 0o600)
    check("the font goes into mpv's fonts folder", os.path.exists(os.path.join(m.config, "fonts", "OpenDyslexic-Regular.otf")))
    mpv_conf = m.read(".config", "mpv", "mpv.conf")
    check("the debug log is switched off and deleted", mpv_conf == "volume=80\n" and not os.path.exists(os.path.join(m.config, "mpv.log")), mpv_conf)

    # again, with a key someone typed into the file by hand
    with open(os.path.join(m.opts, "lingua_subs_providers.conf"), "a") as f:
        f.write("manual | https://manual.example/v1 | plain-key | m1\n")
    with open(os.path.join(m.opts, "lingua_subs.conf"), "a") as f:
        f.write("font_size=70\n")
    code = m.run("install.sh", ["n"])
    providers = m.read(".config", "mpv", "script-opts", "lingua_subs_providers.conf")
    check("running it again only asks about new services", code == 0 and m.output.count("(y/n)") == 1, m.output[-800:])
    check("a key typed into the file moves to the keyring",
          "manual | https://manual.example/v1 | keychain:manual | m1" in providers and m.read(".fake-keyring", "manual") == "plain-key", providers)
    check("your own settings are kept", "font_size=70" in m.read(".config", "mpv", "script-opts", "lingua_subs.conf"))

    os.makedirs(os.path.join(m.home, ".cache", "lingua-subs"))
    open(os.path.join(m.home, ".cache", "lingua-subs", ".lingua-subs-cache"), "w").close()
    code = m.run("uninstall.sh", ["y", "y", "y", "y"])
    check("uninstall removes the script, settings, keys, cache, font and program",
          code == 0 and not os.path.exists(os.path.join(m.config, "scripts", "lingua-subs"))
          and not os.listdir(m.opts) and not os.listdir(os.path.join(m.home, ".fake-keyring"))
          and not os.path.exists(os.path.join(m.home, ".cache", "lingua-subs"))
          and not [f for f in os.listdir(os.path.join(m.config, "fonts")) if f.startswith("OpenDyslexic")]
          and not os.path.exists(os.path.join(m.home, ".local", "bin", "whisper-ctranslate2")), m.output[-600:])
    check("uosc is left alone", os.path.exists(os.path.join(m.config, "scripts", "uosc")))


def test_install_on_macos():
    print("install.sh on macOS")
    m = Machine(uname="Darwin", mpv="v0.39.0")
    code = m.run("install.sh", [
        "n",                                # uosc: optional with mpv 0.39
        "1",                                # whisper-ctranslate2
        "y", "hf_mactoken",
        "1", "good-key", "1", "",
        "n",                                # font
    ])
    providers = m.read(".config", "mpv", "script-opts", "lingua_subs_providers.conf")
    check("it finishes", code == 0 and "Done." in m.output, m.output[-600:])
    check("macOS is offered whisper-ctranslate2 only", "Faster-Whisper-XXL" not in m.output)
    conf = m.read(".config", "mpv", "script-opts", "lingua_subs.conf")
    check("default answers leave the defaults alone", "\nkeep_days=" not in conf and "\nnative_language=" not in conf
          and "\nancient_languages=" not in conf)
    check("keys go to the Keychain through stdin",
          "keychain:gemini" in providers and m.read(".fake-keychain", "gemini") == "good-key"
          and m.read(".fake-keychain", "huggingface") == "hf_mactoken" and "good-key" not in m.calls(), m.calls()[-500:])


def test_missing_programs():
    print("install.sh installs what is missing")
    pacman = 'echo "pacman $*" >> "$STUB_LOG"; printf "#!/bin/sh\\n" > "$(dirname "$0")/yt-dlp"; chmod +x "$(dirname "$0")/yt-dlp"'
    m = Machine(without=["yt-dlp"], extra={"pacman": pacman, "sudo": 'echo "sudo $*" >> "$STUB_LOG"; exec "$@"'})
    code = m.run("install.sh", ["y", "n", "4", "n"], "--skip-services")
    check("offers the package manager's command and runs it",
          code == 0 and "sudo pacman -S --needed yt-dlp" in m.output and "pacman -S --needed yt-dlp" in m.calls(), m.output[-600:])
    check("skipping transcription still writes settings", os.path.exists(os.path.join(m.opts, "lingua_subs.conf"))
          and "\nwhisper_engine=" not in m.read(".config", "mpv", "script-opts", "lingua_subs.conf"))

    flatpak = Machine()
    os.makedirs(os.path.join(flatpak.home, ".var", "app", "io.mpv.Mpv", "config", "mpv"))
    code = flatpak.run("install.sh", ["n"])
    check("warns that Flatpak mpv cannot run the transcription", code == 1 and "Flatpak" in flatpak.output, flatpak.output[-300:])


if os.name == "nt":   # these need bash
    del test_install_on_linux, test_install_on_macos, test_missing_programs
