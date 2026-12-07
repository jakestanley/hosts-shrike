# Maintenance

Periodic manual tasks for `shrike`. These don't fit Ansible cleanly (most
need an interactive user session) and live here as the canonical checklist
so they can be rerun cold.

## NVIDIA driver updates

shrike runs an RTX 3070 Ti. NVIDIA driver updates matter for both gaming
performance and CUDA correctness in the homelab services (`homelab-demucs`
runs PyTorch CUDA kernels that occasionally break against older drivers).

We use [TinyNvidiaUpdateChecker](https://github.com/ElPumpo/TinyNvidiaUpdateChecker)
because the official GeForce Experience client requires an account and
adds telemetry; TNUC is a tiny standalone CLI/GUI that talks to the same
NVIDIA endpoint.

### Automatic updates

The `desktop_apps` role schedules them (`playbooks/shrike-desktop-apps.yml`):
a scheduled task, **Nightly maintenance**, runs daily at 05:00
(`nightly_maintenance_time`) as mail, waking shrike from sleep if
needed. It runs `nightly-maintenance.ps1`, deployed to mail's
`%LOCALAPPDATA%\shrike\`, which:

1. **Skips** (and leaves shrike awake) if anything is using it: a Steam
   game running, a process in `nvidia_driver_blocking_processes` (OBS,
   ffmpeg: relay recordings; DaVinci Resolve: unsaved work), or a
   Sunshine client connected.
2. Stops the services in `nvidia_driver_stop_services` (ollama), which
   hold the GPU even when idle, and starts them again once the update
   is done. Then it samples GPU utilisation for 30 seconds and skips if
   the average is 10% or more (CUDA work, rendering).
3. Runs `TinyNvidiaUpdateChecker --quiet --noprompt --confirm-dl`. If a
   new driver is out it downloads it and installs **only the driver
   components** in `nvidia_driver_components` (`Display.Driver`,
   `HDAudio`), never the NVIDIA App or GeForce Experience, via
   TinyNvidiaUpdateChecker's minimal install. That needs 7-Zip (also in
   `desktop_packages`); without it the script refuses to run, as
   TinyNvidiaUpdateChecker would otherwise fall back to the full
   installer.
4. Steam work, with Steam closed once for all of it and started again
   afterwards (in Big Picture if it was), if it was running:
   - applies pending Steam launch options (`steam_launch_options`, see
     `docs/gaming.md`);
   - runs Refresh ROMs (`nightly_refresh_roms`, see `docs/emulation.md`),
     if the emulation role has deployed it, adding new ROMs from the
     NAS. Its output goes to `refresh-roms.log`.

   Steam is closed only if there's something to do. If it doesn't close
   within 60 seconds, the Steam work is skipped (it's never killed).
5. If this run woke shrike, puts it back to sleep, unless something is
   now using it or someone has touched it since the run started.

The role also writes TinyNvidiaUpdateChecker's settings
(`%LOCALAPPDATA%\TinyNvidiaUpdateChecker\app.config`: minimal install,
the components, Game Ready drivers) and allows wake timers in the
active power plan. A missed run (shrike off rather than asleep) isn't
made up later; the next night tries again.

Output is appended to `nightly-maintenance.log` next to the script:
the GPU utilisation samples and the driver version before and after
(`Driver updated: … -> …`, `No update`, or a failure).
TinyNvidiaUpdateChecker's own messages aren't in it: `--quiet`
silences them, errors included. It can also report exit code 1 after a
successful install, when NVIDIA's setup returns non-zero; the version
line tells the two apart. To see why it failed, run it by hand without
`--quiet` (below, adding `--debug`). To
see the last run: Task Scheduler → **Nightly maintenance** → History,
or the end of the log.

### Run it by hand

On shrike, from an interactive PowerShell:

```powershell
TinyNvidiaUpdateChecker --quiet --noprompt --confirm-dl
```

It uses the same settings, so it also installs the driver only. If a
driver update is found it downloads (~700 MB-1 GB) and runs NVIDIA's
silent installer. The installer briefly drops video while the driver
swaps; a Steam Remote Play or Moonlight client reconnects once the
display comes back. Run it by hand when you want a driver now, e.g. a
game posts driver-required notes, or `homelab-demucs` starts erroring
on CUDA initialisation.
