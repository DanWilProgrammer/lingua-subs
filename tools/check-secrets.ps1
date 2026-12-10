# Looks for things that must never be published: API keys, personal
# files and personal email addresses. Run it before making the repo
# public, or let git run it before every commit:
#
#   powershell -ExecutionPolicy Bypass -File tools\check-secrets.ps1            # files + whole history
#   powershell -ExecutionPolicy Bypass -File tools\check-secrets.ps1 -Staged    # only what is about to be committed
#   powershell -ExecutionPolicy Bypass -File tools\check-secrets.ps1 -InstallHook

param([switch]$Staged, [switch]$InstallHook)

$root = (& git rev-parse --show-toplevel 2>$null)
if (-not $root) { Write-Host "Run this inside the repository folder." -ForegroundColor Red; exit 2 }
Set-Location $root

if ($InstallHook) {
    $hook = Join-Path $root ".git\hooks\pre-commit"
    Set-Content $hook "#!/bin/sh`npowershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/check-secrets.ps1 -Staged" -Encoding ascii
    Write-Host "Installed: every commit is checked first." -ForegroundColor Green
    exit 0
}

$keyPatterns = @(
    @('Google API key',      'AIza[0-9A-Za-z_\-]{30,}'),
    @('OpenAI-style key',    'sk-(proj-|or-v1-|ant-)?[A-Za-z0-9_\-]{20,}'),
    @('Groq key',            'gsk_[A-Za-z0-9]{20,}'),
    @('Cerebras key',        'csk-[A-Za-z0-9]{20,}'),
    @('xAI key',             'xai-[A-Za-z0-9]{20,}'),
    @('GitHub token',        'gh[pousr]_[A-Za-z0-9]{30,}'),
    @('Hugging Face token',  'hf_[A-Za-z0-9]{30,}'),
    @('encrypted key',       'dpapi:[A-Za-z0-9+/=]{40,}'),
    @('bearer token',        'Bearer\s+[A-Za-z0-9._\-]{24,}')
)
$privateFiles = '(lingua_subs_providers\.conf|lingua_subs_state\.json|lingua_subs_quota\.txt|sub_fastwhisper\.conf|translate-providers\.conf|mpv-log\.txt|\.srt|\.ass|\.tr|\.tsv|\.env)$'

$problems = 0
function Report($what) { Write-Host "  $what" -ForegroundColor Red; $script:problems++ }

if ($Staged) {
    $files = @(& git diff --cached --name-only --diff-filter=ACM)
    $text = (& git diff --cached -U0) -join "`n"
} else {
    $files = @(& git ls-files)
    $text = (& git log -p --all --no-color) -join "`n"
    $text += "`n" + ((& git ls-files | ForEach-Object { Get-Content -Raw -ErrorAction SilentlyContinue $_ }) -join "`n")
}

Write-Host "Checking for keys and tokens..."
foreach ($p in $keyPatterns) {
    foreach ($m in [regex]::Matches($text, $p[1])) {
        $v = $m.Value
        Report ("{0}: {1}...{2}" -f $p[0], $v.Substring(0, [Math]::Min(8, $v.Length)), $v.Substring([Math]::Max(0, $v.Length - 3)))
    }
}

Write-Host "Checking for personal files..."
$everFiles = if ($Staged) { $files } else { @(& git log --all --name-only --format="" | Sort-Object -Unique) }
foreach ($f in $everFiles) { if ($f -match $privateFiles -and $f -notmatch '^tests/') { Report "personal file: $f" } }

Write-Host "Checking for personal folder paths..."
foreach ($m in [regex]::Matches($text, '(?i)[A-Z]:\\Users\\(?!User\\|Public\\)[^\\\s"'']+')) { Report "path with a user name: $($m.Value)" }

if (-not $Staged) {
    Write-Host "Commit authors (shown publicly on GitHub):"
    $authors = @(& git log --all --format="%an <%ae>" | Sort-Object -Unique)
    foreach ($a in $authors) {
        if ($a -match 'users\.noreply\.github\.com>$') { Write-Host "  $a  (private address)" -ForegroundColor Green }
        else { Report "$a  - this email becomes public with the repo" }
    }
}

if ($problems -eq 0) { Write-Host "Nothing sensitive found." -ForegroundColor Green; exit 0 }
Write-Host "$problems problem(s) found - fix them before publishing." -ForegroundColor Red
exit 1
