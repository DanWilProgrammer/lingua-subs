# lingua-subs installer for Windows (mpv and mpv.net).
#
#   From a downloaded copy:   powershell -ExecutionPolicy Bypass -File install.ps1
#   Straight from GitHub:     irm https://raw.githubusercontent.com/OWNER/lingua-subs/main/install.ps1 | iex
#
# Safe to run again: it updates the script and leaves your settings alone.

param(
    [string]$ConfigDir = "",
    [switch]$SkipServices
)

$ErrorActionPreference = "Stop"
$Repo = "OWNER/lingua-subs"

function Say($text, $color = "Gray") { Write-Host $text -ForegroundColor $color }
function Ask($question, $default = "") {
    $suffix = ""
    if ($default -ne "") { $suffix = " [$default]" }
    $answer = Read-Host "$question$suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
    return $answer.Trim()
}
function Yes($question, $default = "y") { return (Ask "$question (y/n)" $default) -match '^[yYjJ]' }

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
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot "lingua-subs\main.lua"))) {
    $source = $PSScriptRoot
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

$hasNvidia = [bool](Get-Command "nvidia-smi.exe" -ErrorAction SilentlyContinue)
$device = "cpu"; $model = "small"
if ($hasNvidia) { $device = "cuda"; $model = "large-v2" }

# ---------------------------------------------------------------- translation services

$catalog = @(
    @{ n = "gemini";     t = "Google Gemini";            u = "https://generativelanguage.googleapis.com/v1beta/openai"; k = "https://aistudio.google.com/apikey";       note = "free tier" },
    @{ n = "openrouter"; t = "OpenRouter";               u = "https://openrouter.ai/api/v1";                            k = "https://openrouter.ai/keys";               note = "free and paid models" },
    @{ n = "groq";       t = "Groq";                     u = "https://api.groq.com/openai/v1";                          k = "https://console.groq.com/keys";            note = "free tier" },
    @{ n = "cerebras";   t = "Cerebras";                 u = "https://api.cerebras.ai/v1";                              k = "https://cloud.cerebras.ai";                note = "free tier" },
    @{ n = "mistral";    t = "Mistral";                  u = "https://api.mistral.ai/v1";                               k = "https://console.mistral.ai/api-keys";      note = "paid" },
    @{ n = "openai";     t = "OpenAI";                   u = "https://api.openai.com/v1";                               k = "https://platform.openai.com/api-keys";     note = "paid" },
    @{ n = "claude";     t = "Anthropic Claude";         u = "https://api.anthropic.com/v1";                            k = "https://console.anthropic.com/settings/keys"; note = "paid" },
    @{ n = "deepseek";   t = "DeepSeek";                 u = "https://api.deepseek.com/v1";                             k = "https://platform.deepseek.com/api_keys";   note = "paid, cheap" },
    @{ n = "xai";        t = "xAI Grok";                 u = "https://api.x.ai/v1";                                     k = "https://console.x.ai";                     note = "paid" },
    @{ n = "ollama";     t = "Ollama on this computer";  u = "http://localhost:11434/v1";                               k = "";                                         note = "free, private, needs a good GPU" },
    @{ n = "lmstudio";   t = "LM Studio on this computer"; u = "http://localhost:1234/v1";                              k = "";                                         note = "free, private" },
    @{ n = "custom";     t = "Another OpenAI-compatible service"; u = "";                                               k = "";                                         note = "you enter the address" }
)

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
    if (-not (Yes "Add another one?" "n")) { $SkipServices = $true }
    else { $lines = @(Get-Content $providers | Where-Object { $_ -notmatch '^\s*#' -and $_.Trim() }) }
}

if (-not $SkipServices) {
    Say ""
    Say "Translation needs a chat model. Add as many services as you like:" "Cyan"
    Say "they are tried in the order you add them, and a free one that runs out"
    Say "for the day is skipped until its quota comes back."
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
    $header = @(
        "# Translation services, tried from top to bottom, models from left to right.",
        "#   name | base address | api key | model, model, ...",
        "# Keep this file to yourself: it holds your keys."
    )
    Set-Content $providers ($header + $lines) -Encoding ascii
    Say "Saved $($lines.Count) service(s) to $providers" "Green"
} elseif (-not (Test-Path $providers)) {
    Say "No translation service set up. Subtitles in the original language still work;" "Yellow"
    Say "run this installer again any time to add one." "Yellow"
}

# ---------------------------------------------------------------- settings file

if (-not (Test-Path $conf)) {
    $example = Get-Content (Join-Path $source "lingua_subs.conf.example")
    $example = $example -replace '^#whisper_path=.*', "whisper_path=$whisper"
    $example = $example -replace '^#device=.*', "device=$device"
    $example = $example -replace '^#model=.*', "model=$model"
    if ($cacheDir -ne "") {
        $example = $example -replace '^#cache_dir=.*', "cache_dir=$cacheDir"
        New-Item -ItemType File -Force -Path (Join-Path $cacheDir ".lingua-subs-cache") | Out-Null
    }
    Set-Content $conf $example -Encoding ascii
    Say "Settings written to $conf" "Green"
    if (-not $hasNvidia) { Say "No NVIDIA card found: using the small model on the CPU. Edit model= for more accuracy." "Yellow" }
} else {
    Say "Kept your existing settings ($conf)."
}

Say ""
Say "Done. Restart mpv, open a video and press Alt+G." "Cyan"
Say "For the dyslexia mode, install the free OpenDyslexic font from https://opendyslexic.org"
