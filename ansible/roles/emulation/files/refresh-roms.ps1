# Refresh ROMs: adds the games from every enabled Steam ROM Manager
# parser to Steam (srm-cli add, the same as Save to Steam in the app).
# Steam has to be closed for that, so this closes Steam, adds, and
# starts Steam again, in Big Picture if it was open in Big Picture.
#
# Run from the "Refresh ROMs" Start menu shortcut, or from Steam itself
# after adding that shortcut as a non-Steam game. Deployed by the
# emulation role (roles/emulation/files/refresh-roms.ps1).
param(
    # Internal: set when the script has relaunched itself (see below).
    [switch]$Detached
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
$env:SRM_USER_DATA_DIR = Join-Path $env:LOCALAPPDATA 'Programs\Steam ROM Manager\userData'
$steamExe = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamExe

function Fail([string]$message) {
    Write-Host "ERROR: $message" -ForegroundColor Red
    Read-Host 'Press Enter to close'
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
& $cli add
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
Start-Sleep -Seconds 3
