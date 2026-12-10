# Removes lingua-subs from mpv / mpv.net.
#
#   powershell -ExecutionPolicy Bypass -File install\uninstall.ps1
#
# Asks before deleting anything that is yours: settings and keys, saved
# subtitles, the font, Faster-Whisper. Flashcard and export files in
# Documents are never touched.

param([string]$ConfigDir = "")

$ErrorActionPreference = "Stop"

function Say($text, $color = "Gray") { Write-Host $text -ForegroundColor $color }
function Yes($question, $default = "y") {
    $answer = Read-Host "$question (y/n) [$default]"
    if ([string]::IsNullOrWhiteSpace($answer)) { $answer = $default }
    return $answer -match '^[yYjJ]'
}

$dirs = @()
if ($ConfigDir -ne "") { $dirs = @($ConfigDir) }
else { $dirs = @(@("$env:APPDATA\mpv.net", "$env:APPDATA\mpv") | Where-Object { Test-Path (Join-Path $_ "scripts\lingua-subs") }) }
if ($dirs.Count -eq 0) { Say "lingua-subs is not installed in mpv or mpv.net."; exit 0 }

foreach ($dir in $dirs) {
    Say ""
    Say "Removing lingua-subs from $dir" "Cyan"
    $opts = Join-Path $dir "script-opts"
    $conf = Join-Path $opts "lingua_subs.conf"

    # find the cache before the settings that name it are gone
    $cache = Join-Path $env:TEMP "mpv-lingua-subs"
    if (Test-Path $conf) {
        $line = Get-Content $conf | Where-Object { $_ -match '^\s*cache_dir\s*=\s*\S' } | Select-Object -First 1
        if ($line) { $cache = ($line -replace '^\s*cache_dir\s*=\s*', '').Trim() }
    }

    $script = Join-Path $dir "scripts\lingua-subs"
    if (Test-Path $script) { Remove-Item $script -Recurse -Force; Say "Script removed." "Green" }

    $mine = @("lingua_subs.conf", "lingua_subs_providers.conf", "lingua_subs_state.json", "lingua_subs_people.json", "lingua_subs_quota.txt",
              "lingua_subs_usage.txt", "lingua_subs_ytdl_checked.txt", "lingua_subs_anki_queue.json", "lingua_subs_retired.txt") | ForEach-Object { Join-Path $opts $_ } | Where-Object { Test-Path $_ }
    $themes = Join-Path $opts "lingua-subs-themes"
    if ($mine.Count -gt 0 -or (Test-Path $themes)) {
        if (Yes "Delete your settings, API keys and saved themes?") {
            $mine | ForEach-Object { Remove-Item $_ -Force }
            if (Test-Path $themes) { Remove-Item $themes -Recurse -Force }
            Say "Settings and keys deleted." "Green"
        }
    }

    # only a folder the plugin made itself carries this marker
    if (Test-Path (Join-Path $cache ".lingua-subs-cache")) {
        $count = @(Get-ChildItem $cache -Recurse -File).Count
        if (Yes "Delete saved transcripts and translations ($count files in $cache)?") {
            Remove-Item $cache -Recurse -Force
            Say "Saved subtitles deleted." "Green"
        }
    }

    $fonts = @(Get-ChildItem (Join-Path $dir "fonts") -Filter "OpenDyslexic*" -ErrorAction SilentlyContinue)
    if ($fonts.Count -gt 0 -and (Yes "Remove the OpenDyslexic font from mpv?")) {
        $fonts | Remove-Item -Force
        Say "Font removed." "Green"
    }

    $whisper = Join-Path $dir "Faster-Whisper-XXL"
    if ((Test-Path $whisper) -and (Yes "Delete Faster-Whisper-XXL too (about 1.5 GB, other tools may use it)?" "n")) {
        Remove-Item $whisper -Recurse -Force
        Say "Faster-Whisper-XXL deleted." "Green"
    }

    $backup = Join-Path $dir "lingua-subs-backup"
    if (Test-Path $backup) { Say "Your scripts from before lingua-subs are still in $backup" }
}

Say ""
Say "Done. Flashcards and exported subtitles in Documents were left alone." "Cyan"
