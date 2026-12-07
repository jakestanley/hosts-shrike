# Refresh ROMs: adds the games from every enabled Steam ROM Manager
# parser to Steam (srm-cli add, Steam ROM Manager's Save to Steam).
# Steam has to be closed for that, so this closes Steam, adds, and
# starts Steam again, in Big Picture if it was open in Big Picture.
#
# Run from the "Refresh ROMs" Start menu shortcut, or from Steam itself
# after adding that shortcut as a non-Steam game. The emulation playbook
# also runs it (-Detached -Unattended) when the ROMs change, through the
# "Refresh ROMs" scheduled task so Steam restarts on the desktop.
# Deployed by the emulation role (roles/emulation/files/refresh-roms.ps1).
param(
    # Skip the relaunch below (set by the relaunch itself, and by the
    # playbook).
    [switch]$Detached,
    # No prompts or pauses, and log to refresh-roms.log next to this
    # script: for the hidden scheduled task and the playbook.
    [switch]$Unattended
)

$ErrorActionPreference = 'Stop'

# Launched from Steam, this script counts as a running game, and Steam
# won't shut down while a game runs. So it starts a detached copy of
# itself and exits straight away; the copy does the work.
if (-not $Detached) {
    Start-Process powershell.exe -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass',
        '-File', "`"$PSCommandPath`"", '-Detached')
    exit 0
}

$cli = Join-Path $env:LOCALAPPDATA 'Programs\srm-cli\srm-cli.exe'
$env:SRM_USER_DATA_DIR = Join-Path (Split-Path $cli) 'userData'
$steamExe = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamExe

if ($Unattended) {
    Start-Transcript -Path (Join-Path $PSScriptRoot 'refresh-roms.log') -Force | Out-Null
}

function Fail([string]$message) {
    Write-Host "ERROR: $message" -ForegroundColor Red
    if ($Unattended) { Stop-Transcript | Out-Null } else { Read-Host 'Press Enter to close' }
    exit 1
}

if (-not (Test-Path $cli)) { Fail "srm-cli not found at $cli" }
if (-not $steamExe) { Fail 'Steam not installed' }

Write-Host 'Refreshing ROMs in Steam'
Start-Sleep -Seconds 2  # let Steam see a Steam-launched copy exit

# Big Picture shows as a window titled "Steam Big Picture Mode".
$bigPicture = [bool](Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowTitle -eq 'Steam Big Picture Mode' })
$wasRunning = [bool](Get-Process steam -ErrorAction SilentlyContinue)

# What's about to happen, before anything changes: each enabled parser
# (from SRM's own parser file, read only), its ROM folder and the files
# in it. srm-cli then picks the games out of those by file type.
$configFile = Join-Path $env:SRM_USER_DATA_DIR 'userConfigurations.json'
$parsers = @()
if (Test-Path $configFile) {
    # Assigned first: PowerShell 5.1's ConvertFrom-Json passes a JSON
    # array down the pipeline as one object.
    $all = Get-Content $configFile -Raw | ConvertFrom-Json
    $parsers = @($all | Where-Object { -not $_.disabled })
}
if (-not $parsers) { Fail "No enabled Steam ROM Manager parsers in $configFile" }

Write-Host ''
Write-Host 'Enabled Steam ROM Manager parsers:'
foreach ($p in $parsers) {
    Write-Host "  $($p.configTitle) ($($p.parserType))"
    if (-not $p.romDirectory) { continue }
    if (-not (Test-Path -LiteralPath $p.romDirectory)) {
        Write-Host "    $($p.romDirectory): not reachable, nothing will be added" -ForegroundColor Yellow
        continue
    }
    $files = @(Get-ChildItem -LiteralPath $p.romDirectory -File |
        Where-Object { -not $_.Name.StartsWith('.') } | Sort-Object Name)
    # A Glob parser's pattern ends in its file types, e.g.
    # ${title}@(.iso|.ISO|.chd|.CHD): list only files it will pick up.
    $glob = [string]$p.parserInputs.glob
    if ($glob -match '@\(([^)]*)\)\s*$') {
        $types = @($Matches[1] -split '\|' | ForEach-Object { $_.ToLower() } | Select-Object -Unique)
        $files = @($files | Where-Object { $types -contains $_.Extension.ToLower() })
        Write-Host "    $($p.romDirectory): $($files.Count) games ($($types -join ' '))"
    } else {
        Write-Host "    $($p.romDirectory): $($files.Count) files"
    }
    foreach ($f in $files) { Write-Host "      $($f.Name)" }
}
Write-Host ''
if ($wasRunning) {
    $mode = if ($bigPicture) { 'Big Picture' } else { 'desktop' }
    Write-Host "Steam is running ($mode mode): it will be closed, then started again."
} else {
    Write-Host 'Steam is not running: it will be left closed.'
}
if (-not $Unattended) {
    # No keypress needed (this may be run from Big Picture with a
    # controller): a pause to read, and Ctrl+C or closing the window
    # cancels with nothing changed.
    Write-Host 'Starting in 10 seconds; close this window to cancel.'
    Start-Sleep -Seconds 10
}
Write-Host ''

if ($wasRunning) {
    Write-Host 'Closing Steam...'
    Start-Process $steamExe -ArgumentList '-shutdown'
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Process steam -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 1
    }
    # Never kill Steam: a forced exit can lose its own writes.
    if (Get-Process steam -ErrorAction SilentlyContinue) {
        Fail 'Steam did not close within 60 seconds; nothing was changed'
    }
}

Write-Host 'Adding games (srm-cli add)...'
# Piped so the transcript records it (PowerShell 5.1 doesn't record a
# native program's direct output).
& $cli add | Write-Host
$addExit = $LASTEXITCODE

if ($wasRunning) {
    Write-Host 'Starting Steam...'
    if ($bigPicture) {
        Start-Process $steamExe -ArgumentList '-gamepadui'
    } else {
        Start-Process $steamExe
    }
}

if ($addExit -ne 0) { Fail "srm-cli add failed with exit code $addExit" }
Write-Host 'Done'
if ($Unattended) { Stop-Transcript | Out-Null } else { Start-Sleep -Seconds 15 }
