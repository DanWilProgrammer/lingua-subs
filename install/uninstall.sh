#!/usr/bin/env bash
# Removes lingua-subs from mpv on Linux and macOS.
#
#   bash install/uninstall.sh [--config-dir DIR]
#
# Asks before deleting anything that is yours: settings and keys, saved
# subtitles, the font, the transcription program. Flashcard and export
# files in Documents are never touched.

set -e

config=""
if [ "$1" = "--config-dir" ]; then config="$2"; fi

say() { printf '%s\n' "$*"; }
yes_no() {
    printf '%s (y/n) [%s]: ' "$1" "${2:-y}"
    IFS= read -r answer || answer=""
    [ -n "$answer" ] || answer="${2:-y}"
    case "$answer" in [yYjJ]*) return 0 ;; *) return 1 ;; esac
}
setting() { grep -E "^[[:space:]]*$1[[:space:]]*=" "$2" 2>/dev/null | head -n 1 | sed 's/^[^=]*=[[:space:]]*//; s/[[:space:]]*$//'; }

case "$(uname -s)" in Darwin) os=macos ;; *) os=linux ;; esac

dirs=""
if [ -n "$config" ]; then
    dirs="$config"
else
    for d in "$MPV_HOME" "${XDG_CONFIG_HOME:-$HOME/.config}/mpv" "$HOME/.var/app/io.mpv.Mpv/config/mpv" "$HOME/snap/mpv/current/.config/mpv"; do
        [ -n "$d" ] && [ -d "$d/scripts/lingua-subs" ] && dirs="$dirs$d
"
    done
fi
if [ -z "$dirs" ]; then say "lingua-subs is not installed in mpv."; exit 0; fi

old_ifs=$IFS
IFS='
'
set -f
for dir in $dirs; do
    IFS=$old_ifs
    set +f
    say ""
    say "Removing lingua-subs from $dir"
    opts="$dir/script-opts"
    conf="$opts/lingua_subs.conf"
    providers="$opts/lingua_subs_providers.conf"

    # find the cache before the settings that name it are gone
    if [ "$os" = macos ]; then cache="$HOME/Library/Caches/lingua-subs"; else cache="${XDG_CACHE_HOME:-$HOME/.cache}/lingua-subs"; fi
    custom=$(setting cache_dir "$conf")
    [ -n "$custom" ] && cache="${custom/#\~/$HOME}"

    rm -rf "$dir/scripts/lingua-subs"
    say "Script removed."

    mine=""
    for f in lingua_subs.conf lingua_subs_providers.conf lingua_subs_state.json lingua_subs_people.json \
             lingua_subs_quota.txt lingua_subs_usage.txt lingua_subs_ytdl_checked.txt \
             lingua_subs_anki_queue.json lingua_subs_retired.txt; do
        [ -f "$opts/$f" ] && mine="$mine $opts/$f"
    done
    if [ -n "$mine" ] || [ -d "$opts/lingua-subs-themes" ]; then
        if yes_no "Delete your settings, API keys and saved themes?"; then
            # keys kept in the keyring are named in the files as keychain:<name>
            names=$(cat "$providers" "$conf" 2>/dev/null | grep -o 'keychain:[A-Za-z0-9_-]*' | cut -d: -f2 | sort -u || true)
            for name in $names; do
                if [ "$os" = macos ]; then
                    security delete-generic-password -s lingua-subs -a "$name" >/dev/null 2>&1 || true
                elif command -v secret-tool >/dev/null 2>&1; then
                    secret-tool clear service lingua-subs account "$name" 2>/dev/null || true
                fi
            done
            # shellcheck disable=SC2086  # a list of paths without spaces in their names
            rm -f $mine
            rm -rf "$opts/lingua-subs-themes"
            say "Settings and keys deleted."
        fi
    fi

    # only a folder the plugin made itself carries this marker
    if [ -f "$cache/.lingua-subs-cache" ]; then
        count=$(find "$cache" -type f | wc -l | tr -d ' ')
        if yes_no "Delete saved transcripts and translations ($count files in $cache)?"; then
            rm -rf "$cache"
            say "Saved subtitles deleted."
        fi
    fi

    if ls "$dir/fonts"/OpenDyslexic* >/dev/null 2>&1 && yes_no "Remove the OpenDyslexic font from mpv?"; then
        rm -f "$dir/fonts"/OpenDyslexic*
        say "Font removed."
    fi

    if [ -d "$dir/Faster-Whisper-XXL" ] && yes_no "Delete Faster-Whisper-XXL too (about 1.5 GB, other tools may use it)?" n; then
        rm -rf "$dir/Faster-Whisper-XXL"
        say "Faster-Whisper-XXL deleted."
    fi
done
IFS=$old_ifs
set +f

if command -v pipx >/dev/null 2>&1 && pipx list --short 2>/dev/null | grep -q '^whisper-ctranslate2 ' \
    && yes_no "Uninstall whisper-ctranslate2 too (other tools may use it)?" n; then
    pipx uninstall whisper-ctranslate2
fi

say ""
say "Done. Flashcards and exported subtitles in Documents were left alone."
