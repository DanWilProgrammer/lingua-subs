# lingua-subs installer for Windows (mpv and mpv.net).
#
#   From a downloaded copy:   powershell -ExecutionPolicy Bypass -File install\install.ps1
#   Straight from GitHub:     irm https://raw.githubusercontent.com/DanWilProgrammer/lingua-subs/main/install/install.ps1 | iex
#
# Safe to run again: it updates the script and leaves your settings alone.

param(
    [string]$ConfigDir = "",
    [switch]$SkipServices
)

$ErrorActionPreference = "Stop"
# Windows PowerShell 5.1 still offers old TLS versions that GitHub refuses,
# and its progress bar makes downloads many times slower.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$ProgressPreference = "SilentlyContinue"
$Repo = "DanWilProgrammer/lingua-subs"

function Say($text, $color = "Gray") { Write-Host $text -ForegroundColor $color }
function Ask($question, $default = "") {
    $suffix = ""
    if ($default -ne "") { $suffix = " [$default]" }
    $answer = Read-Host "$question$suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
    return $answer.Trim()
}
function Yes($question, $default = "y") { return (Ask "$question (y/n)" $default) -match '^[yYjJ]' }

# Keys are stored encrypted with Windows DPAPI: only this Windows account
# on this computer can read them back, so a copied or synced config
# folder leaks nothing. mpv unlocks them with the same call the check
# below makes.
try { Add-Type -AssemblyName System.Security -ErrorAction Stop } catch { }
function Protect-Key($key) {
    if ($key -eq "" -or $key.StartsWith("dpapi:")) { return $key }
    $bytes = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($key), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    return "dpapi:" + [Convert]::ToBase64String($bytes)
}
function Test-Unlock($protected) {
    $blob = $protected.Substring(6)
    $script = "Add-Type -AssemblyName System.Security; foreach(`$b in @('$blob')){ [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String(`$b), `$null, 'CurrentUser')) }"
    try {
        $out = & powershell -NoProfile -NonInteractive -Command $script 2>$null
        return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("$out".Trim()))
    } catch { return "" }
}
function Protect-Line($line) {
    $parts = $line -split '\|', 4
    if ($line -match '^\s*#' -or $parts.Count -lt 4) { return $line }
    $key = $parts[2].Trim()
    if ($key -eq "" -or $key.StartsWith("dpapi:")) { return $line }
    $locked = ""
    try { $locked = Protect-Key $key } catch { }
    if ($locked -eq "" -or (Test-Unlock $locked) -ne $key) {
        Say "Could not encrypt the key for $($parts[0].Trim()) on this PC - it stays readable in the file." "Yellow"
        return $line
    }
    return "$($parts[0].Trim()) | $($parts[1].Trim()) | $locked | $($parts[3].Trim())"
}

# ---------------------------------------------------------------- where is mpv

if ($ConfigDir -eq "") {
    $found = @(@("$env:APPDATA\mpv.net", "$env:APPDATA\mpv") | Where-Object { Test-Path $_ })
    if ($found.Count -eq 0) {
        $ConfigDir = Ask "Could not find an mpv config folder. Enter its path"
    } elseif ($found.Count -eq 1) {
        $ConfigDir = $found[0]
    } else {
        Say "Found more than one player:"
        for ($i = 0; $i -lt $found.Count; $i++) { Say "  $($i + 1)) $($found[$i])" }
        $ConfigDir = $found[[int](Ask "Install into which one" "1") - 1]
    }
}
if (-not (Test-Path $ConfigDir)) { throw "Folder not found: $ConfigDir" }
$scripts = Join-Path $ConfigDir "scripts"
$opts = Join-Path $ConfigDir "script-opts"
New-Item -ItemType Directory -Force -Path $scripts, $opts | Out-Null
Say "Installing into $ConfigDir" "Cyan"

# ---------------------------------------------------------------- copy the script

$source = $null
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot "..\lingua-subs\main.lua"))) {
    $source = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
} else {
    $zip = Join-Path $env:TEMP "lingua-subs.zip"
    $unpacked = Join-Path $env:TEMP "lingua-subs-download"
    Say "Downloading lingua-subs..."
    Invoke-WebRequest "https://github.com/$Repo/archive/refs/heads/main.zip" -OutFile $zip -UseBasicParsing
    if (Test-Path $unpacked) { Remove-Item $unpacked -Recurse -Force }
    Expand-Archive $zip $unpacked
    $source = (Get-ChildItem $unpacked -Directory | Select-Object -First 1).FullName
}
$target = Join-Path $scripts "lingua-subs"
if (Test-Path $target) { Remove-Item $target -Recurse -Force }
Copy-Item (Join-Path $source "lingua-subs") $target -Recurse
Say "Script copied." "Green"

if (-not (Test-Path (Join-Path $scripts "uosc"))) {
    Say "Tip: the menu looks best with uosc (https://github.com/tomasklaen/uosc)." "Yellow"
    Say "     Without it, mpv 0.38 or newer shows a plain list instead." "Yellow"
}

# ---------------------------------------------------------------- earlier hand-made setup

$providers = Join-Path $opts "lingua_subs_providers.conf"
$conf = Join-Path $opts "lingua_subs.conf"
$cacheDir = ""
$imported = @()

$oldKeyFiles = @()
$oldScript = Join-Path $scripts "sub-fastwhisper.lua"
if (Test-Path $oldScript) {
    Say ""
    Say "Found the older sub-fastwhisper setup."
    if (Yes "Move it aside and bring its settings over?") {
        $backup = Join-Path $ConfigDir "lingua-subs-backup"
        New-Item -ItemType Directory -Force -Path $backup | Out-Null
        Move-Item $oldScript $backup -Force
        foreach ($name in "hotkeys.lua", "autoclean.lua") {
            $path = Join-Path $scripts $name
            if ((Test-Path $path) -and ((Get-Content $path -Raw) -match 'gen-subs-lang|mpv-subs')) { Move-Item $path $backup -Force }
        }
        Say "Old scripts moved to $backup" "Green"

        $old = @{}
        $oldConf = Join-Path $opts "sub_fastwhisper.conf"
        if (Test-Path $oldConf) {
            Get-Content $oldConf | ForEach-Object { if ($_ -match '^\s*([\w-]+)\s*=\s*(.*?)\s*$') { $old[$matches[1]] = $matches[2] } }
        }
        if ($old["output_path"] -and (Test-Path $old["output_path"])) { $cacheDir = $old["output_path"] }
        if ($old["api_key"] -and -not (Test-Path $providers)) {
            $extra = @{}
            $oldProviders = Join-Path $opts "translate-providers.conf"
            if (Test-Path $oldProviders) {
                Get-Content $oldProviders | ForEach-Object {
                    if ($_ -match '^\s*([\w.-]+)\s*=\s*(\S+)\s*\|\s*(\S+)') { $extra[$matches[1]] = @($matches[2], $matches[3]) }
                }
            }
            $all = @(@($old["api_mode"]) + ($old["api_fallbacks"] -split ',') | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
            $main = @($all | Where-Object { $_ -notmatch '@' })
            $base = $old["api_url"] -replace '/chat/completions/?$', ''
            $imported += "main | $base | $($old['api_key']) | $($main -join ', ')"
            foreach ($name in $extra.Keys) {
                $models = @($all | Where-Object { $_ -match "@$([regex]::Escape($name))$" } | ForEach-Object { $_ -replace '@.*$', '' })
                if ($models.Count -gt 0) {
                    $imported += "$name | $($extra[$name][0] -replace '/chat/completions/?$', '') | $($extra[$name][1]) | $($models -join ', ')"
                }
            }
            Say "Imported $($imported.Count) translation service(s) with their models." "Green"
            $oldKeyFiles = @($oldConf, $oldProviders) | Where-Object { Test-Path $_ }
        }
    }
}

# ---------------------------------------------------------------- Faster-Whisper

$whisper = ""
$candidates = @(
    (Join-Path $ConfigDir "Faster-Whisper-XXL\faster-whisper-xxl.exe"),
    "$env:LOCALAPPDATA\Faster-Whisper-XXL\faster-whisper-xxl.exe",
    "C:\Faster-Whisper-XXL\faster-whisper-xxl.exe"
)
foreach ($c in $candidates) { if (Test-Path $c) { $whisper = $c; break } }
if ($whisper -eq "") {
    $onPath = Get-Command "faster-whisper-xxl.exe" -ErrorAction SilentlyContinue
    if ($onPath) { $whisper = $onPath.Source }
}
if ($whisper -eq "") {
    Say ""
    Say "Faster-Whisper-XXL does the transcription and is not installed yet (about 1.5 GB)." "Yellow"
    Say "  1) Download and unpack it for me"
    Say "  2) I already have it - let me type the path"
    Say "  3) Skip for now"
    switch (Ask "Choose" "1") {
        "1" {
            $archive = Join-Path $env:TEMP "Faster-Whisper-XXL.7z"
            $sevenZip = Join-Path $env:TEMP "7zr.exe"
            try {
                Say "Downloading - this takes a while..."
                Invoke-WebRequest "https://www.7-zip.org/a/7zr.exe" -OutFile $sevenZip -UseBasicParsing
                $release = Invoke-RestMethod "https://api.github.com/repos/Purfview/whisper-standalone-win/releases/tags/Faster-Whisper-XXL"
                $asset = $release.assets | Where-Object { $_.name -match 'windows\.7z$' } | Select-Object -First 1
                & curl.exe -L --fail -o $archive $asset.browser_download_url
                & $sevenZip x $archive "-o$ConfigDir" -y | Out-Null
                Remove-Item $archive, $sevenZip -Force
                if (Test-Path $candidates[0]) { $whisper = $candidates[0]; Say "Faster-Whisper-XXL installed." "Green" }
            } catch {
                Say "Automatic download failed: $($_.Exception.Message)" "Red"
            }
            if ($whisper -eq "") {
                Say "Download it by hand from https://github.com/Purfview/whisper-standalone-win/releases/tag/Faster-Whisper-XXL" "Yellow"
                Say "and unpack it so that this file exists: $($candidates[0])" "Yellow"
                $whisper = $candidates[0]
            }
        }
        "2" { $whisper = Ask "Full path to faster-whisper-xxl.exe" }
        default { $whisper = $candidates[0] }
    }
} else {
    Say "Found Faster-Whisper-XXL at $whisper" "Green"
}

# ---------------------------------------------------------------- ffmpeg

# Speaking your answers, and sound clips on flashcards, use ffmpeg.
$ffmpegFound = [bool](Get-Command "ffmpeg.exe" -ErrorAction SilentlyContinue) -or
    (Test-Path "$env:LOCALAPPDATA\Microsoft\WinGet\Links\ffmpeg.exe") -or
    ($whisper -and (Test-Path (Join-Path (Split-Path $whisper) "ffmpeg.exe")))
if (-not $ffmpegFound) {
    Say ""
    Say "Answering out loud, and sound clips on flashcards, use ffmpeg (free, about 100 MB)."
    if ((Get-Command "winget.exe" -ErrorAction SilentlyContinue) -and (Yes "Install it with winget?")) {
        & winget install --id Gyan.FFmpeg --exact --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -eq 0) { Say "ffmpeg installed." "Green" }
        else { Say "winget could not install it. Typing answers works without it." "Yellow" }
    } else {
        Say "Skipped. Typing answers works without it; get it later from https://www.gyan.dev/ffmpeg/builds" "Yellow"
    }
}

$hasNvidia = [bool](Get-Command "nvidia-smi.exe" -ErrorAction SilentlyContinue)
$device = "cpu"; $model = "small"
if ($hasNvidia) { $device = "cuda"; $model = "large-v2" }

# ---------------------------------------------------------------- translation services

# The list of services lives in services.txt, shared with install.sh.
$catalog = @(Get-Content (Join-Path $source "install\services.txt") | Where-Object { $_ -match '\|' -and $_ -notmatch '^\s*#' } | ForEach-Object {
    $f = @($_ -split '\|' | ForEach-Object { $_.Trim() })
    @{ n = $f[0]; t = $f[1]; u = $f[2]; k = $f[3]; note = $f[4] }
})

function Get-Models($url, $key) {
    $headers = @{}
    if ($key -ne "") { $headers["Authorization"] = "Bearer $key" }
    if ($url -match 'anthropic\.com') { $headers["x-api-key"] = $key; $headers["anthropic-version"] = "2023-06-01" }
    try {
        $reply = Invoke-RestMethod "$url/models" -Headers $headers -TimeoutSec 30
        $ids = @($reply.data | ForEach-Object { "$($_.id)" -replace '^models/', '' })
        return @($ids | Where-Object { $_ -and $_ -notmatch 'embed|whisper|tts|image|audio|rerank|moderation|guard|veo|imagen|aqa|dall-e|sora|realtime|transcri' } | Sort-Object -Descending)
    } catch {
        return @()
    }
}

function Test-Model($url, $key, $model) {
    $headers = @{}
    if ($key -ne "") { $headers["Authorization"] = "Bearer $key" }
    $body = @{ model = $model; messages = @(@{ role = "user"; content = "Reply with the single word OK." }) } | ConvertTo-Json -Depth 5
    try {
        $reply = Invoke-RestMethod "$url/chat/completions" -Method Post -Headers $headers -ContentType "application/json" -Body $body -TimeoutSec 60
        return [bool]$reply.choices[0].message.content
    } catch {
        return $false
    }
}

$lines = @($imported)
if (-not $SkipServices -and ($imported.Count -eq 0) -and (Test-Path $providers)) {
    Say ""
    Say "Translation services are already set up ($providers)."
    $lines = @(Get-Content $providers | Where-Object { $_ -notmatch '^\s*#' -and $_.Trim() })
    if (-not (Yes "Add another one?" "n")) { $SkipServices = $true }
}

if (-not $SkipServices) {
    Say ""
    Say "Translation uses an AI service. Add as many as you like: they are tried" "Cyan"
    Say "in the order you add them, and when a free one reaches its limit, the next"
    Say "one takes over until it is back. Several free ones together go a long way."
    while ($true) {
        Say ""
        for ($i = 0; $i -lt $catalog.Count; $i++) { Say ("  {0,2}) {1}  ({2})" -f ($i + 1), $catalog[$i].t, $catalog[$i].note) }
        $pick = Ask "Add which service? (number, or Enter when done)"
        if ($pick -eq "") { break }
        $index = 0
        if (-not [int]::TryParse($pick, [ref]$index) -or $index -lt 1 -or $index -gt $catalog.Count) { continue }
        $svc = $catalog[$index - 1]
        $name = $svc.n; $url = $svc.u; $key = ""
        if ($name -eq "custom") {
            $name = Ask "Short name for it (letters only)" "custom"
            $url = (Ask "Base address, e.g. https://example.com/v1").TrimEnd("/")
        }
        if ($url -notmatch 'localhost') {
            if ($svc.k -ne "") { Say "Get a key at $($svc.k)" }
            $key = Ask "Paste the API key (Enter to cancel)"
            if ($key -eq "" -and $svc.n -ne "custom") { continue }
        }
        $models = Get-Models $url $key
        if ($models.Count -gt 0) {
            Say "Models on offer:"
            $shown = @($models | Select-Object -First 40)
            for ($i = 0; $i -lt $shown.Count; $i++) { Say ("  {0,2}) {1}" -f ($i + 1), $shown[$i]) }
            if ($models.Count -gt 40) { Say "  ... and $($models.Count - 40) more - you can also type a name" }
        } else {
            Say "Could not list the models (wrong key, or the service has no list). Type the names yourself." "Yellow"
        }
        $answer = Ask "Which models, best first? (numbers or names, separated by commas)"
        $chosen = @()
        foreach ($part in ($answer -split ',')) {
            $part = $part.Trim()
            $n = 0
            if ([int]::TryParse($part, [ref]$n) -and $n -ge 1 -and $n -le $models.Count) { $chosen += $models[$n - 1] }
            elseif ($part -ne "") { $chosen += $part }
        }
        $working = @()
        foreach ($m in $chosen) {
            if (Test-Model $url $key $m) { Say "  $m works" "Green"; $working += $m }
            else { Say "  $m did not answer - left out" "Red" }
        }
        if ($working.Count -gt 0) { $lines += "$name | $url | $key | $($working -join ', ')" }
    }
}

if ($lines.Count -gt 0) {
    $before = @($lines | Where-Object { ($_ -split '\|', 4)[2] -match 'dpapi:' }).Count
    $lines = @($lines | ForEach-Object { Protect-Line $_ })
    $after = @($lines | Where-Object { ($_ -split '\|', 4)[2] -match 'dpapi:' }).Count
    if ($after -gt $before) { Say "Encrypted $($after - $before) API key(s): they only work for your Windows account on this PC." "Green" }
    $header = @(
        "# Translation services, tried from top to bottom, models from left to right.",
        "#   name | base address | api key | model, model, ...",
        "# Keys starting with dpapi: are encrypted for your Windows account. To change one,",
        "# run the installer again or paste the plain key over it (it gets encrypted next run).",
        "# Keep this file to yourself anyway."
    )
    Set-Content $providers ($header + $lines) -Encoding ascii
    Say "Saved $($lines.Count) service(s) to $providers" "Green"
} elseif (-not (Test-Path $providers)) {
    Say "No translation service set up. Subtitles in the original language still work;" "Yellow"
    Say "run this installer again any time to add one." "Yellow"
}

# ---------------------------------------------------------------- dyslexia font

# mpv's subtitle renderer loads every font in mpv's own fonts folder, so the
# font works there without installing it for all of Windows or admin rights.
$fontDir = Join-Path $ConfigDir "fonts"
$fontFound = [bool](Get-ChildItem $fontDir -Filter "OpenDyslexic*" -ErrorAction SilentlyContinue)
foreach ($hive in "HKLM", "HKCU") {
    $fonts = Get-ItemProperty "${hive}:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts" -ErrorAction SilentlyContinue
    if ($fonts -and ($fonts.PSObject.Properties.Name -match 'OpenDyslexic')) { $fontFound = $true }
}
if (-not $fontFound) {
    Say ""
    Say "The dyslexia-friendly mode uses OpenDyslexic, a free font designed for readers"
    Say "with dyslexia (SIL Open Font License, about 360 KB). It is not installed yet."
    if (Yes "Install it for mpv?" "n") {
        New-Item -ItemType Directory -Force -Path $fontDir | Out-Null
        $base = "https://raw.githubusercontent.com/antijingoist/opendyslexic/main/compiled"
        foreach ($name in "OpenDyslexic-Regular.otf", "OpenDyslexic-Bold.otf") {
            $target = Join-Path $fontDir $name
            try {
                Invoke-WebRequest "$base/$name" -OutFile $target -UseBasicParsing
                # every OpenType font of this kind starts with "OTTO"
                if ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($target), 0, 4) -ne "OTTO") { Remove-Item $target -Force }
            } catch {
                if (Test-Path $target) { Remove-Item $target -Force }
            }
        }
        if (Test-Path (Join-Path $fontDir "OpenDyslexic-Regular.otf")) {
            Say "OpenDyslexic installed for mpv. Turn the mode on under Alt+G > Accessibility." "Green"
        } else {
            Say "Could not download the font. Get it from https://opendyslexic.org and put the .otf files in $fontDir" "Yellow"
        }
    }
}

# ---------------------------------------------------------------- settings file

if (-not (Test-Path $conf)) {
    Say ""
    Say "A few preferences (all can be changed later in the menu)" "Cyan"
    $native = Ask "Which language do you speak best? Explanations and marks are written in it" "English"
    $keep = Ask "Days to keep saved subtitles after you last watch a video (0 = until you delete them)" "5"
    if ($keep -notmatch '^\d+$') { $keep = "5" }
    $ancient = Yes "Also offer ancient languages such as Latin and Ancient Greek? Their translations are much rougher" "n"
    $example = Get-Content (Join-Path $source "lingua_subs.conf.example")
    if ($native -ne "English") { $example = $example -replace '^#native_language=.*', "native_language=$native" }
    if ($keep -ne "5") { $example = $example -replace '^#keep_days=.*', "keep_days=$keep" }
    if ($ancient) { $example = $example -replace '^#ancient_languages=.*', "ancient_languages=yes" }
    $example = $example -replace '^#whisper_path=.*', "whisper_path=$whisper"
    $example = $example -replace '^#device=.*', "device=$device"
    $example = $example -replace '^#model=.*', "model=$model"
    if ($cacheDir -ne "") {
        $example = $example -replace '^#cache_dir=.*', "cache_dir=$cacheDir"
        New-Item -ItemType File -Force -Path (Join-Path $cacheDir ".lingua-subs-cache") | Out-Null
    }
    # UTF-8 without a byte order mark, so a language like Français survives
    [IO.File]::WriteAllLines($conf, [string[]]$example)
    Say "Settings written to $conf" "Green"
    if (-not $hasNvidia) { Say "No NVIDIA graphics card found, so the small speech model runs on the processor. For better accuracy (but slower), set model=medium in lingua_subs.conf." "Yellow" }
} else {
    Say "Kept your existing settings ($conf)."
}

# ---------------------------------------------------------------- privacy clean-up

# Only offered once the keys live in the new file, so nothing is lost.
if (Test-Path $providers) {
    $oldKeyFiles = @(@((Join-Path $opts "sub_fastwhisper.conf"), (Join-Path $opts "translate-providers.conf")) | Where-Object { Test-Path $_ })
}
if ($oldKeyFiles.Count -gt 0) {
    Say ""
    Say "Your old settings files still hold your API keys in plain text:" "Yellow"
    $oldKeyFiles | ForEach-Object { Say "  $_" }
    if (Yes "Delete them? lingua-subs no longer uses them") {
        $oldKeyFiles | ForEach-Object { Remove-Item $_ -Force }
        foreach ($name in "translate-exhausted.txt", "hotkeys-last-language.txt", "ytdlp-updated.txt") {
            $path = Join-Path $opts $name
            if (Test-Path $path) { Remove-Item $path -Force }
        }
        Say "Deleted." "Green"
    }
}

# A debug log records everything mpv does, including file names, and with
# older scripts the API keys they passed to curl.
$mpvConf = Join-Path $ConfigDir "mpv.conf"
if (Test-Path $mpvConf) {
    $logLine = Get-Content $mpvConf | Where-Object { $_ -match '^\s*log-file\s*=' } | Select-Object -First 1
    if ($logLine) {
        $logPath = ($logLine -replace '^\s*log-file\s*=\s*', '').Trim().Trim('"')
        Say ""
        Say "mpv is writing a full debug log to $logPath" "Yellow"
        Say "It lists everything you watch and may contain API keys from older scripts."
        if (Yes "Switch the log off and delete it?") {
            $kept = Get-Content $mpvConf | Where-Object { $_ -notmatch '^\s*log-file\s*=' }
            [IO.File]::WriteAllLines($mpvConf, [string[]]@($kept))
            if (Test-Path $logPath) { Remove-Item $logPath -Force -ErrorAction SilentlyContinue }
            Say "Log switched off." "Green"
        }
    }
}

Say ""
Say "Done. Restart mpv, open a video and press Alt+G." "Cyan"
