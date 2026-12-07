# Nightly maintenance, run by the "Nightly maintenance" scheduled task
# (daily, waking shrike from sleep if needed). Deployed by the
# desktop_apps role (roles/desktop_apps/files/nightly-maintenance.ps1).
#
# Updates the NVIDIA driver, then (with -RefreshRoms) runs Refresh ROMs.
# The driver update runs TinyNvidiaUpdateChecker unattended. Its config (written by the
# role) asks for a minimal install of the listed driver components only,
# never the NVIDIA App. Skips when anything is using the GPU or the
# machine. Always-on GPU services (ollama) are stopped for the update
# and started again after it. If this run woke shrike, it goes back to
# sleep afterwards, unless someone has used it since. Logs to
# nightly-maintenance.log next to this script.
param(
    # Comma-separated process names that block an update (e.g. OBS and
    # ffmpeg, for relay recordings).
    [string]$BlockingProcesses = '',
    # Comma-separated Windows services to stop for the update and start
    # again afterwards: always-on services that hold the GPU while idle.
    [string]$StopServices = '',
    # Also add the ROMs to Steam afterwards: runs Refresh ROMs
    # (refresh-roms.ps1 next to this script, deployed by the emulation
    # role) unattended, if it's there.
    [switch]$RefreshRoms
)

$ErrorActionPreference = 'Stop'
$start = Get-Date
Start-Transcript -Path (Join-Path $PSScriptRoot 'nightly-maintenance.log') -Append | Out-Null
Write-Host "=== Nightly maintenance, $start"

function Split-List([string]$list) {
    @($list -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Why shrike is in use right now, or $null: a game, a recording or a
# stream. A driver swap drops video, so any of these blocks an update.
function Get-Blocker {
    $steam = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    if ($steam.RunningAppID -and $steam.RunningAppID -ne 0) {
        return "a Steam game is running (app $($steam.RunningAppID))"
    }
    $names = Split-List $BlockingProcesses
    if ($names) {
        $running = @(Get-Process -Name $names -ErrorAction SilentlyContinue)
        if ($running) { return "blocking process running ($(($running.Name | Select-Object -Unique) -join ', '))" }
    }
    # Sunshine's ports: HTTPS pairing/launch and RTSP stream setup.
    $stream = @(Get-NetTCPConnection -State Established -LocalPort 47984, 47989, 48010 -ErrorAction SilentlyContinue)
    if ($stream) { return 'a Sunshine client is connected' }
    return $null
}

# Whether the GPU is doing real work, or $null. Sampled over 30 seconds:
# an idle desktop reads near 0%, CUDA work, rendering or a game far
# more. (nvidia-smi's per-process list is no use on Windows: every
# process that draws anything shows up in it, down to dwm.exe.)
function Get-GpuBusy {
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (-not (Test-Path $smi)) { return 'nvidia-smi not found, so GPU use can''t be checked' }
    $samples = foreach ($i in 1..15) {
        [int](& $smi --query-gpu=utilization.gpu --format=csv,noheader,nounits | Select-Object -First 1)
        Start-Sleep -Seconds 2
    }
    $average = ($samples | Measure-Object -Average).Average
    Write-Host ("GPU utilisation over 30s: average {0:N1}% (samples: {1})" -f $average, ($samples -join ' '))
    if ($average -ge 10) { return ("the GPU is busy ({0:N0}% average)" -f $average) }
    return $null
}

# Milliseconds since the last keyboard/mouse/controller input in this
# session.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ShrikeIdle {
    [StructLayout(LayoutKind.Sequential)]
    struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [DllImport("user32.dll")]
    static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
    public static uint IdleMs() {
        var info = new LASTINPUTINFO();
        info.cbSize = (uint)Marshal.SizeOf(info);
        GetLastInputInfo(ref info);
        return (uint)Environment.TickCount - info.dwTime;
    }
}
'@

# The update itself; returns an exit code. Called with the services
# already stopped.
function Invoke-Update {
    $reason = Get-GpuBusy
    if ($reason) { Write-Host "Skipping: $reason"; return 0 }

    $tnuc = (Get-Command TinyNvidiaUpdateChecker -ErrorAction SilentlyContinue).Source
    if (-not $tnuc) {
        $tnuc = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\TinyNvidiaUpdateChecker.exe'
    }
    if (-not (Test-Path $tnuc)) { Write-Host 'ERROR: TinyNvidiaUpdateChecker not found'; return 1 }
    # Minimal install needs 7-Zip; without it TinyNvidiaUpdateChecker
    # falls back to the full installer (NVIDIA App and all), so refuse.
    $sevenZip = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\7-Zip',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\7-Zip',
        'HKLM:\SOFTWARE\7-Zip'
    ) | Where-Object { Test-Path $_ }
    if (-not $sevenZip) {
        Write-Host 'ERROR: 7-Zip not installed; refusing, as the update would fall back to the full installer'
        return 1
    }

    # --quiet silences all of TinyNvidiaUpdateChecker's output, errors
    # included, so the driver version before and after is what shows
    # whether an update happened. (It also reports exit code 1 when
    # NVIDIA's setup returns non-zero, e.g. "reboot recommended", after
    # installing.) To see its messages, run it by hand without --quiet.
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    $before = (& $smi --query-gpu=driver_version --format=csv,noheader | Select-Object -First 1)
    Write-Host "Driver $before; running $tnuc"
    & $tnuc --quiet --noprompt --confirm-dl | Write-Host
    $code = $LASTEXITCODE
    $after = (& $smi --query-gpu=driver_version --format=csv,noheader | Select-Object -First 1)
    if ($after -ne $before) {
        Write-Host "Driver updated: $before -> $after (TinyNvidiaUpdateChecker exit code $code)"
    } elseif ($code -eq 0) {
        Write-Host "No update: driver $after is current"
    } else {
        Write-Host "TinyNvidiaUpdateChecker failed (exit code $code), driver still $after; run it by hand without --quiet to see why"
    }
    return $code
}

$reason = Get-Blocker
if ($reason) {
    # Someone is using shrike: no update, and it stays awake.
    Write-Host "Skipping: $reason"
    Stop-Transcript | Out-Null
    exit 0
}

# Stop the always-on GPU services, update, and always start them again.
$stopped = @()
try {
    foreach ($name in (Split-List $StopServices)) {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') {
            Write-Host "Stopping service $name for the update"
            Stop-Service -Name $name -Force
            $stopped += $name
        }
    }
    if ($stopped) { Start-Sleep -Seconds 5 }  # let their GPU contexts close
    $code = Invoke-Update
} catch {
    Write-Host "ERROR: $_"
    $code = 1
} finally {
    foreach ($name in $stopped) {
        Write-Host "Starting service $name again"
        Start-Service -Name $name -ErrorAction Continue
    }
}

# Refresh ROMs: closes Steam, adds the games from every enabled Steam
# ROM Manager parser, starts Steam again. Safe here: no game was running
# when this run started. It logs to its own refresh-roms.log.
if ($RefreshRoms) {
    $refresh = Join-Path $PSScriptRoot 'refresh-roms.ps1'
    if (Test-Path $refresh) {
        Write-Host 'Running Refresh ROMs (log: refresh-roms.log)'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $refresh -Detached -Unattended
        Write-Host "Refresh ROMs exit code: $LASTEXITCODE"
    } else {
        Write-Host 'Refresh ROMs not deployed (emulation role); skipping'
    }
}

# Did this run wake shrike? Windows logs a resume (Power-Troubleshooter
# event 1) when it wakes; one from just before this run started means
# the task's wake timer did it.
$wake = Get-WinEvent -FilterHashtable @{
    LogName = 'System'; ProviderName = 'Microsoft-Windows-Power-Troubleshooter'; Id = 1
} -MaxEvents 1 -ErrorAction SilentlyContinue
$wokeForThis = $wake -and $wake.TimeCreated -gt $start.AddMinutes(-10)

if ($wokeForThis) {
    $sinceStart = ((Get-Date) - $start).TotalMilliseconds
    $reason = Get-Blocker
    if ($reason) {
        Write-Host "Woke for this run, but staying awake: $reason"
    } elseif ([ShrikeIdle]::IdleMs() -lt $sinceStart) {
        Write-Host 'Woke for this run, but staying awake: someone has used shrike since'
    } else {
        Write-Host 'Woke for this run; going back to sleep'
        Stop-Transcript | Out-Null
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.Application]::SetSuspendState([System.Windows.Forms.PowerState]::Suspend, $false, $false) | Out-Null
        exit $code
    }
}
Stop-Transcript | Out-Null
exit $code
