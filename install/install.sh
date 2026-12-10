#!/usr/bin/env bash
# lingua-subs installer for Linux and macOS.
#
#   From a downloaded copy:   bash install/install.sh
#   Straight from GitHub:     bash -c "$(curl -fsSL https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.sh)"
#
#   --config-dir DIR    install into this mpv folder instead of looking for one
#   --skip-services     do not ask about translation services
#
# Safe to run again: it updates the script and leaves your settings alone.
# Written for the bash 3.2 that macOS ships, so no bash 4 features.

set -e
REPO="DanWilProgrammer/lingua-subs"

config=""
skip_services=no
while [ $# -gt 0 ]; do
    case "$1" in
        --config-dir) config="$2"; shift 2 ;;
        --skip-services) skip_services=yes; shift ;;
        -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

if [ -t 1 ]; then
    good() { printf '\033[32m%s\033[0m\n' "$*"; }
    warn() { printf '\033[33m%s\033[0m\n' "$*"; }
    title() { printf '\n\033[36m%s\033[0m\n' "$*"; }
else
    good() { printf '%s\n' "$*"; }
    warn() { printf '%s\n' "$*"; }
    title() { printf '\n%s\n' "$*"; }
fi
say() { printf '%s\n' "$*"; }
fail() { printf '%s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
trim() { printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }

# ask "question" "default": the answer ends up in $REPLY
ask() {
    if [ -n "$2" ]; then printf '%s [%s]: ' "$1" "$2"; else printf '%s: ' "$1"; fi
    IFS= read -r REPLY || REPLY=""
    REPLY=$(trim "$REPLY")
    if [ -z "$REPLY" ]; then REPLY="$2"; fi
}
# the same, without showing what is typed or pasted
ask_secret() {
    printf '%s: ' "$1"
    IFS= read -rs REPLY || REPLY=""
    printf '\n'
    REPLY=$(trim "$REPLY")
}
yes_no() {
    ask "$1 (y/n)" "${2:-y}"
    case "$REPLY" in [yYjJ]*) return 0 ;; *) return 1 ;; esac
}

# "curl ... | bash" would feed this script to our own questions
if [ -z "${BASH_SOURCE[0]}" ] && [ ! -t 0 ]; then
    fail "Run it like this so it can ask questions:  bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/$REPO/main/install/install.sh)\""
fi

case "$(uname -s)" in
    Darwin) os=macos ;;
    Linux) os=linux ;;
    *) fail "This installer is for Linux and macOS. On Windows, run install.ps1." ;;
esac
# mpv's Alt is the Option key on a Mac keyboard
if [ "$os" = macos ]; then menu_key="Option+G"; else menu_key="Alt+G"; fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
umask 077   # anything written while this runs is readable only by you

# ---------------------------------------------------------------- packages

if [ "$os" = macos ]; then pm=brew
elif have pacman; then pm=pacman
elif have apt-get; then pm=apt
elif have dnf; then pm=dnf
elif have zypper; then pm=zypper
else pm=""
fi

# the package that provides a program, on this system
package_for() {
    case "$pm:$1" in
        pacman:pipx) echo python-pipx ;;
        pacman:7z) echo 7zip ;;
        pacman:secret-tool) echo libsecret ;;
        apt:7z) echo p7zip-full ;;
        apt:secret-tool) echo libsecret-tools ;;
        dnf:7z) echo p7zip-plugins ;;
        dnf:secret-tool) echo libsecret ;;
        zypper:7z) echo p7zip-full ;;
        zypper:pipx) echo python3-pipx ;;
        zypper:secret-tool) echo libsecret-tools ;;
        *) echo "$1" ;;
    esac
}

found_7z() { for p in 7z 7zz 7za; do if have "$p"; then echo "$p"; return 0; fi; done; return 1; }
has_program() { if [ "$1" = 7z ]; then found_7z >/dev/null; else have "$1"; fi; }

# get_programs "what they are for" program... : offers to install the missing ones
get_programs() {
    why="$1"; shift
    missing=""
    for p in "$@"; do has_program "$p" || missing="$missing $(package_for "$p")"; done
    [ -z "$missing" ] && return 0
    case "$pm" in
        pacman) cmd="sudo pacman -S --needed" ;;
        apt) cmd="sudo apt-get install" ;;
        dnf) cmd="sudo dnf install" ;;
        zypper) cmd="sudo zypper install" ;;
        brew) have brew && cmd="brew install" || cmd="" ;;
        *) cmd="" ;;
    esac
    if [ -z "$cmd" ]; then
        warn "$why needs:$missing - please install it and run this again."
        [ "$os" = macos ] && warn "Homebrew (https://brew.sh) is the easiest way."
        return 1
    fi
    say "$why needs:$missing"
    if yes_no "Install it now with: $cmd$missing ?"; then
        # shellcheck disable=SC2086  # both are lists of words on purpose
        $cmd $missing || warn "That did not work - install$missing yourself and run this again."
    fi
    for p in "$@"; do has_program "$p" || return 1; done
}

# ---------------------------------------------------------------- where is mpv

if [ -z "$config" ]; then
    candidates=""
    for d in "$MPV_HOME" "${XDG_CONFIG_HOME:-$HOME/.config}/mpv" "$HOME/.var/app/io.mpv.Mpv/config/mpv" "$HOME/snap/mpv/current/.config/mpv"; do
        [ -n "$d" ] && [ -d "$d" ] && candidates="$candidates$d
"
    done
    count=$(printf '%s' "$candidates" | grep -c . || true)
    if [ "$count" -eq 0 ]; then
        config="${XDG_CONFIG_HOME:-$HOME/.config}/mpv"
    elif [ "$count" -eq 1 ]; then
        config=$(printf '%s' "$candidates" | head -n 1)
    else
        say "Found more than one mpv folder:"
        printf '%s' "$candidates" | awk '{ printf "  %d) %s\n", NR, $0 }'
        ask "Install into which one" "1"
        case "$REPLY" in *[!0-9]*|'') REPLY=0 ;; esac
        config=$(printf '%s' "$candidates" | sed -n "${REPLY}p")
        [ -n "$config" ] || fail "No such choice."
    fi
fi
scripts="$config/scripts"
opts="$config/script-opts"
mkdir -p "$scripts" "$opts"
title "Installing into $config"

case "$config" in
    */.var/app/io.mpv.Mpv/*)
        warn "This is the Flatpak version of mpv. It runs in a sandbox and cannot start"
        warn "the transcription program, so lingua-subs will not work in it. Your"
        warn "distribution's own mpv package works (for example: sudo apt install mpv)."
        yes_no "Install anyway?" n || exit 1 ;;
esac

if ! have mpv; then
    warn "mpv itself is not installed yet."
    get_programs "Playing videos" mpv || true
fi
get_programs "Translation (and downloading streams)" curl yt-dlp || true
have curl || fail "curl is needed to continue."

# ---------------------------------------------------------------- copy the script

here=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)
if [ -n "$here" ] && [ -f "$here/../lingua-subs/main.lua" ]; then
    source_dir=$(cd "$here/.." && pwd)
else
    say "Downloading lingua-subs..."
    curl -fsSL "https://github.com/$REPO/archive/refs/heads/main.tar.gz" | tar -xz -C "$tmp"
    source_dir=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)
fi
rm -rf "$scripts/lingua-subs"
cp -R "$source_dir/lingua-subs" "$scripts/lingua-subs"
good "Script copied."

# the menu needs uosc, or mpv 0.38 and newer for the built-in list
mpv_minor=$(mpv --version 2>/dev/null | head -n 1 | grep -o '0\.[0-9][0-9]*' | head -n 1 | cut -d. -f2 || true)
if [ ! -d "$scripts/uosc" ]; then
    if [ -n "$mpv_minor" ] && [ "$mpv_minor" -lt 38 ]; then
        say "Your mpv (0.$mpv_minor) is older than 0.38, so the menu needs uosc (https://github.com/tomasklaen/uosc)."
        default=y
    else
        say "The menu looks best with uosc (https://github.com/tomasklaen/uosc), a modern interface for mpv."
        default=n
    fi
    if yes_no "Install uosc?" "$default"; then
        if curl -fsSL -o "$tmp/uosc.zip" "https://github.com/tomasklaen/uosc/releases/latest/download/uosc.zip" \
            && { unzip -qo "$tmp/uosc.zip" -d "$config" 2>/dev/null || python3 -m zipfile -e "$tmp/uosc.zip" "$config"; }; then
            good "uosc installed."
        else
            warn "Could not install uosc. See https://github.com/tomasklaen/uosc for other ways."
        fi
    fi
fi

# ---------------------------------------------------------------- transcription

conf="$opts/lingua_subs.conf"
providers="$opts/lingua_subs_providers.conf"
engine=""; whisper=""; hf_token=""

# Keys go to the macOS Keychain or the Linux keyring (GNOME Keyring,
# KWallet...), and the files only say "keychain:<name>". mpv reads them
# back with the same tools. Without a keyring they stay in the file,
# which only you can read.
asked_keyring=no
want_keyring() {
    [ "$os" = linux ] && [ "$asked_keyring" = no ] && ! have secret-tool || return 0
    asked_keyring=yes
    get_programs "Keeping keys in your keyring" secret-tool || true
}

# keep_secret name secret: sets $kept to what goes in the file
keep_secret() {
    name="$1"; secret="$2"; back=""
    if [ "$os" = macos ]; then
        # through stdin, so the key never shows up in the list of running programs
        printf 'add-generic-password -U -s lingua-subs -a "%s" -w "%s"\n' "$name" "$secret" | security -i >/dev/null 2>&1 || true
        back=$(security find-generic-password -s lingua-subs -a "$name" -w 2>/dev/null || true)
    elif have secret-tool; then
        printf '%s' "$secret" | secret-tool store --label="lingua-subs: $name" service lingua-subs account "$name" 2>/dev/null || true
        back=$(secret-tool lookup service lingua-subs account "$name" 2>/dev/null || true)
    fi
    if [ -n "$secret" ] && [ "$back" = "$secret" ]; then
        kept="keychain:$name"
    else
        warn "No keyring found for the $name key (GNOME Keyring, KWallet...), so it stays in the file, readable only by you."
        kept="$secret"
    fi
}

xxl_dir="$config/Faster-Whisper-XXL"
for c in "$xxl_dir/faster-whisper-xxl" "$(command -v faster-whisper-xxl || true)"; do
    if [ -n "$c" ] && [ -x "$c" ]; then engine=xxl; whisper="$c"; break; fi
done
if [ -z "$engine" ]; then
    for c in "$(command -v whisper-ctranslate2 || true)" "$HOME/.local/bin/whisper-ctranslate2"; do
        if [ -n "$c" ] && [ -x "$c" ]; then engine=ctranslate2; whisper="$c"; break; fi
    done
fi

nvidia=no
have nvidia-smi && nvidia-smi -L >/dev/null 2>&1 && nvidia=yes

install_ctranslate2() {
    get_programs "whisper-ctranslate2" pipx || return 1
    say "Installing whisper-ctranslate2 (a few hundred MB)..."
    pipx install whisper-ctranslate2 || pipx upgrade whisper-ctranslate2 || return 1
    engine=ctranslate2
    whisper="$(command -v whisper-ctranslate2 || echo "$HOME/.local/bin/whisper-ctranslate2")"
    good "whisper-ctranslate2 installed."
}

install_xxl() {
    zipper=$(found_7z) || { get_programs "Unpacking Faster-Whisper-XXL" 7z || return 1; zipper=$(found_7z); }
    say "Downloading Faster-Whisper-XXL - this takes a while..."
    url=$(curl -fsSL "https://api.github.com/repos/Purfview/whisper-standalone-win/releases/tags/Faster-Whisper-XXL" \
        | grep -o '"browser_download_url": *"[^"]*linux[^"]*\.7z"' | head -n 1 | sed 's/.*"\(http[^"]*\)"$/\1/')
    if [ -z "$url" ] || ! curl -fL -o "$tmp/whisper.7z" "$url" || ! "$zipper" x "$tmp/whisper.7z" "-o$config" -y >/dev/null; then
        warn "Automatic download failed. Get the Linux build from"
        warn "https://github.com/Purfview/whisper-standalone-win/releases/tag/Faster-Whisper-XXL"
        warn "and unpack it so that this file exists: $xxl_dir/faster-whisper-xxl"
        return 1
    fi
    rm -f "$tmp/whisper.7z"
    chmod +x "$xxl_dir/faster-whisper-xxl" 2>/dev/null || true
    engine=xxl; whisper="$xxl_dir/faster-whisper-xxl"
    good "Faster-Whisper-XXL installed."
}

if [ -n "$engine" ]; then
    good "Found $whisper"
else
    title "Transcription"
    say "A transcription program turns speech into text on this computer."
    if [ "$os" = macos ]; then
        say "  1) whisper-ctranslate2 - installed with pipx"
        say "  2) I have one - let me type the path"
        say "  3) Skip for now"
        ask "Choose" "1"
        case "$REPLY" in 1) REPLY=ct ;; 2) REPLY=path ;; *) REPLY=skip ;; esac
    else
        first=1; [ "$nvidia" = yes ] && first=2
        say "  1) whisper-ctranslate2 - installed with pipx, good on any computer"
        say "  2) Faster-Whisper-XXL - about 1.5 GB, fastest with an NVIDIA graphics card"
        say "  3) I have one - let me type the path"
        say "  4) Skip for now"
        ask "Choose" "$first"
        case "$REPLY" in 1) REPLY=ct ;; 2) REPLY=xxl ;; 3) REPLY=path ;; *) REPLY=skip ;; esac
    fi
    case "$REPLY" in
        ct) install_ctranslate2 || warn "whisper-ctranslate2 could not be installed: try 'pipx install whisper-ctranslate2' yourself." ;;
        xxl) install_xxl || true ;;
        path)
            ask "Full path to faster-whisper-xxl or whisper-ctranslate2" ""
            whisper="$REPLY"
            case "$whisper" in *ctranslate2*) engine=ctranslate2 ;; *) engine=xxl ;; esac ;;
    esac
fi

# whisper-ctranslate2 detects speakers with pyannote, which needs a free
# Hugging Face token. Faster-Whisper-XXL brings its own.
if [ "$engine" = ctranslate2 ] && ! grep -q '^hf_token=.' "$conf" 2>/dev/null; then
    title "Telling speakers apart"
    say "whisper-ctranslate2 can give every voice its own colour. That needs"
    say "pyannote (about 2 GB more) and a free Hugging Face account:"
    say "  1. Accept the terms at https://huggingface.co/pyannote/speaker-diarization-community-1"
    say "  2. Make a token with 'Read' access at https://huggingface.co/settings/tokens"
    if yes_no "Set this up now?" n; then
        if have pipx && pipx inject whisper-ctranslate2 pyannote.audio; then
            ask_secret "Paste the token (Enter to skip)"
            if [ -n "$REPLY" ]; then
                token="$REPLY"
                want_keyring
                keep_secret huggingface "$token"
                hf_token="$kept"
                good "Speaker detection is set up."
            fi
        else
            warn "Could not add pyannote. Try: pipx inject whisper-ctranslate2 pyannote.audio"
        fi
    fi
fi

if ! have ffmpeg && ! [ -x "$xxl_dir/ffmpeg" ]; then
    title "Speaking your answers"
    say "Answering by voice, and sound clips on flashcards, use ffmpeg."
    get_programs "Speaking answers and flashcard clips" ffmpeg || say "You can still type answers."
fi

device=cpu; model=small
if [ "$engine" = xxl ] && [ "$nvidia" = yes ]; then device=cuda; model=large-v2; fi

# ---------------------------------------------------------------- translation services

services="$source_dir/install/services.txt"
catalog=$(grep -v '^[[:space:]]*#' "$services" | grep '|' | sed 's/[[:space:]]*|[[:space:]]*/|/g; s/[[:space:]]*$//')
lines=""

# models a key can use, newest names first, without the ones that cannot chat
list_models() {   # list_models url key
    write_headers "$1" "$2"
    curl -fsS --max-time 30 -H @"$tmp/headers" "$1/models" 2>/dev/null \
        | grep -o '"id" *: *"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/; s#^models/##' \
        | grep -viE 'embed|whisper|tts|image|audio|rerank|moderation|guard|veo|imagen|aqa|dall-e|sora|realtime|transcri' \
        | sort -ru || true
}
works() {   # works url key model: does the model answer?
    write_headers "$1" "$2"
    model_json=$(printf '%s' "$3" | sed 's/\\/\\\\/g; s/"/\\"/g')
    printf '{"model":"%s","messages":[{"role":"user","content":"Reply with the single word OK."}]}' "$model_json" > "$tmp/body.json"
    curl -fsS --max-time 60 -H @"$tmp/headers" -H "Content-Type: application/json" \
        --data-binary @"$tmp/body.json" "$1/chat/completions" 2>/dev/null | grep -q '"choices"'
}
# keys go to curl in a file, never on its command line
write_headers() {
    : > "$tmp/headers"
    [ -n "$2" ] && printf 'Authorization: Bearer %s\n' "$2" >> "$tmp/headers"
    case "$1" in *anthropic.com*) printf 'x-api-key: %s\nanthropic-version: 2023-06-01\n' "$2" >> "$tmp/headers" ;; esac
    return 0
}
name_taken() { printf '%s\n' "$lines" | cut -d'|' -f1 | sed 's/[[:space:]]//g' | grep -qx "$1"; }

if [ -f "$providers" ]; then
    lines=$(grep -v '^[[:space:]]*#' "$providers" | grep '|' || true)
    if [ "$skip_services" = no ]; then
        title "Translation services are already set up ($providers)."
        yes_no "Add another one?" n || skip_services=yes
    fi
fi

if [ "$skip_services" = no ]; then
    title "Translation"
    say "Translation uses an AI service. Add as many as you like: they are tried"
    say "in the order you add them, and when a free one reaches its limit, the next"
    say "one takes over until it is back. Several free ones together go a long way."
    while :; do
        say ""
        printf '%s\n' "$catalog" | awk -F'|' '{ printf "  %2d) %s  (%s)\n", NR, $2, $5 }'
        ask "Add which service? (number, or Enter when done)" ""
        [ -z "$REPLY" ] && break
        case "$REPLY" in *[!0-9]*) continue ;; esac
        entry=$(printf '%s\n' "$catalog" | sed -n "${REPLY}p")
        [ -n "$entry" ] || continue
        name=$(echo "$entry" | cut -d'|' -f1)
        url=$(echo "$entry" | cut -d'|' -f3)
        key_page=$(echo "$entry" | cut -d'|' -f4)
        key=""
        if [ "$name" = custom ]; then
            ask "Short name for it (letters only)" "custom"
            name=$(printf '%s' "$REPLY" | tr -cd 'A-Za-z0-9_-')
            ask "Base address, e.g. https://example.com/v1" ""
            url="${REPLY%/}"
            [ -n "$url" ] || continue
        fi
        base="$name"; n=2
        while name_taken "$name"; do name="$base$n"; n=$((n + 1)); done
        case "$url" in
            *localhost*|*127.0.0.1*) ;;
            *)
                [ -n "$key_page" ] && say "Get a key at $key_page"
                ask_secret "Paste the API key (Enter to cancel)"
                key="$REPLY"
                if [ -z "$key" ] && [ "$base" != custom ]; then continue; fi ;;
        esac
        models=$(list_models "$url" "$key")
        if [ -n "$models" ]; then
            say "Models on offer:"
            printf '%s\n' "$models" | head -n 40 | awk '{ printf "  %2d) %s\n", NR, $0 }'
            total=$(printf '%s\n' "$models" | wc -l | tr -d ' ')
            [ "$total" -gt 40 ] && say "  ... and $((total - 40)) more - you can also type a name"
        else
            warn "Could not list the models (wrong key, or the service has no list). Type the names yourself."
        fi
        ask "Which models, best first? (numbers or names, separated by commas)" ""
        working=""
        old_ifs=$IFS; IFS=','
        set -f   # a model name is never a file pattern
        for part in $REPLY; do
            IFS=$old_ifs
            part=$(trim "$part")
            case "$part" in
                '') continue ;;
                *[!0-9]*) m="$part" ;;
                *) m=$(printf '%s\n' "$models" | sed -n "${part}p") ;;
            esac
            [ -n "$m" ] || continue
            if works "$url" "$key" "$m"; then
                good "  $m works"
                working="${working:+$working, }$m"
            else
                warn "  $m did not answer - left out"
            fi
        done
        set +f
        IFS=$old_ifs
        if [ -n "$working" ]; then
            kept=""
            if [ -n "$key" ]; then want_keyring; keep_secret "$name" "$key"; fi
            lines="${lines:+$lines
}$name | $url | $kept | $working"
        fi
    done
fi

# keys typed into the file by hand move to the keyring too
if [ -n "$lines" ]; then
    locked=""
    field() { trim "$(printf '%s' "$1" | cut -d'|' -f"$2")"; }
    if printf '%s\n' "$lines" | cut -d'|' -f3 | grep -qvE '^[[:space:]]*(keychain:.*)?[[:space:]]*$'; then want_keyring; fi
    while IFS= read -r line <&3; do
        key=$(field "$line" 3)
        case "$key" in
            ''|keychain:*) ;;
            dpapi:*) warn "The $(field "$line" 1) key was encrypted on Windows and cannot be read here - add it again." ;;
            *)
                keep_secret "$(field "$line" 1)" "$key"
                line="$(field "$line" 1) | $(field "$line" 2) | $kept | $(field "$line" 4-)" ;;
        esac
        locked="${locked:+$locked
}$line"
    done 3<<EOF
$lines
EOF
    {
        say "# Translation services, tried from top to bottom, models from left to right."
        say "#   name | base address | api key | model, model, ..."
        say "# keychain:<name> means the key is in your keyring (macOS Keychain, GNOME"
        say "# Keyring, KWallet). Run the installer again to change one."
        printf '%s\n' "$locked"
    } > "$providers"
    chmod 600 "$providers"
    good "Saved $(printf '%s\n' "$locked" | grep -c '|') service(s) to $providers"
elif [ ! -f "$providers" ]; then
    warn "No translation service set up. Subtitles in the original language still work;"
    warn "run this installer again any time to add one."
fi

# ---------------------------------------------------------------- dyslexia font

# mpv loads every font in its own fonts folder, so nothing is installed
# for the rest of the system.
fonts="$config/fonts"
font_found=no
ls "$fonts"/OpenDyslexic* >/dev/null 2>&1 && font_found=yes
ls "$HOME/Library/Fonts"/OpenDyslexic* /Library/Fonts/OpenDyslexic* >/dev/null 2>&1 && font_found=yes
have fc-list && fc-list 2>/dev/null | grep -qi opendyslexic && font_found=yes
if [ "$font_found" = no ]; then
    title "Dyslexia-friendly font"
    say "The dyslexia-friendly mode uses OpenDyslexic, a free font designed for readers"
    say "with dyslexia (SIL Open Font License, about 360 KB). It is not installed yet."
    if yes_no "Install it for mpv?" n; then
        mkdir -p "$fonts"
        for f in OpenDyslexic-Regular.otf OpenDyslexic-Bold.otf; do
            curl -fsSL -o "$fonts/$f" "https://raw.githubusercontent.com/antijingoist/opendyslexic/main/compiled/$f" || true
            # every OpenType font of this kind starts with "OTTO"
            [ "$(head -c 4 "$fonts/$f" 2>/dev/null)" = OTTO ] || rm -f "$fonts/$f"
        done
        if [ -f "$fonts/OpenDyslexic-Regular.otf" ]; then
            good "OpenDyslexic installed for mpv. Turn the mode on under $menu_key > Accessibility."
        else
            warn "Could not download the font. Get it from https://opendyslexic.org and put the .otf files in $fonts"
        fi
    fi
fi

# ---------------------------------------------------------------- settings file

# set_option file key value: uncomments or replaces key=..., or adds it
set_option() {
    K="$2" V="$3" awk '
        BEGIN { k = ENVIRON["K"]; v = ENVIRON["V"] }
        { line = $0; sub(/^#/, "", line) }
        index(line, k "=") == 1 {
            if (!done) { print k "=" v; done = 1 }
            else if (substr($0, 1, 1) == "#") print
            next
        }
        { print }
        END { if (!done) print k "=" v }' "$1" > "$1.new"
    mv "$1.new" "$1"
}

if [ ! -f "$conf" ]; then
    title "A few preferences (all can be changed later in the menu)"
    ask "Which language do you speak best? Explanations and marks are written in it" "English"
    native="$REPLY"
    ask "Days to keep saved subtitles after you last watch a video (0 = until you delete them)" "5"
    case "$REPLY" in *[!0-9]*|'') keep=5 ;; *) keep="$REPLY" ;; esac
    ancient=no
    yes_no "Also offer ancient languages such as Latin and Ancient Greek? Their translations are much rougher" n && ancient=yes

    cp "$source_dir/lingua_subs.conf.example" "$conf"
    set_option "$conf" device "$device"
    set_option "$conf" model "$model"
    [ "$native" != English ] && set_option "$conf" native_language "$native"
    [ "$keep" != 5 ] && set_option "$conf" keep_days "$keep"
    [ "$ancient" = yes ] && set_option "$conf" ancient_languages yes
    say "Settings written to $conf"
    [ "$device" = cpu ] && warn "The small speech model runs on the processor. For better accuracy (but slower), set model=medium in lingua_subs.conf."
else
    say "Kept your existing settings ($conf)."
fi
[ -n "$engine" ] && set_option "$conf" whisper_engine "$engine"
[ -n "$whisper" ] && set_option "$conf" whisper_path "$whisper"
[ -n "$hf_token" ] && set_option "$conf" hf_token "$hf_token"
chmod 600 "$conf"

# ---------------------------------------------------------------- privacy

# A debug log records everything mpv does, including file names.
mpv_conf="$config/mpv.conf"
log_line=$(grep -E '^[[:space:]]*log-file[[:space:]]*=' "$mpv_conf" 2>/dev/null | head -n 1 || true)
if [ -n "$log_line" ]; then
    log_path=$(trim "${log_line#*=}")
    log_path="${log_path%\"}"; log_path="${log_path#\"}"
    title "mpv is writing a full debug log to $log_path"
    say "It lists everything you watch."
    if yes_no "Switch the log off and delete it?"; then
        grep -vE '^[[:space:]]*log-file[[:space:]]*=' "$mpv_conf" > "$tmp/mpv.conf" || true
        cat "$tmp/mpv.conf" > "$mpv_conf"
        case "$log_path" in
            \~\~/*) log_path="$config/${log_path#\~\~/}" ;;
            \~/*) log_path="$HOME/${log_path#\~/}" ;;
        esac
        rm -f "$log_path"
        good "Log switched off."
    fi
fi

title "Done. Restart mpv, open a video and press $menu_key."
