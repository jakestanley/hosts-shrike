# Emulation

`playbooks/shrike-emulation.yml` runs the `emulation` role over the
SSH-as-`mail` transport (same as the desktop apps playbook). It
installs:

| App             | Source                                        | Install location                 |
|-----------------|-----------------------------------------------|----------------------------------|
| RetroArch       | winget `Libretro.RetroArch` (machine scope)   | `C:\RetroArch-Win64` (default)   |
| LRPS2 (PS2)     | libretro nightly buildbot `pcsx2_libretro.dll`| RetroArch's `cores\`             |

RetroArch's installer adds its own Start menu entry.

Systems are listed in `emulation_systems` in
`ansible/roles/emulation/defaults/main.yml`, each with the core that
runs it, by core name (`<core>_libretro.dll`, e.g. `pcsx2`). Cores
come from libretro's nightly buildbot and aren't pinned: the role
installs a core once if it's missing and never replaces it, so update
cores from RetroArch's **Online Updater → Update Installed Cores**.

## BIOS files

Some cores need BIOS files dumped from your own console (LRPS2 does).
They're copied from the NAS share in `emulation_share`: for each
system with a `bios` folder, its files go into `system\<bios_dest>`
under RetroArch's install dir (`system\pcsx2\bios\` for PS2).

- Only missing files are copied; a file already there is never
  overwritten.
- The share is read with guest access, since the SSH session has no
  credentials to pass. If it's unreachable (or `emulation_share` is
  empty), the copy is skipped without failing. Windows 11 refuses guest
  logons by default, so if the skip message shows up with the NAS up,
  that's the likely cause.

## Steam ROM Manager parsers

Each system with a `roms` folder gets a Steam ROM Manager parser named
after the system, scanning `<emulation_share>\<roms>` for its
`extensions` and launching games in RetroArch with the system's core.
The role creates it with `srm-cli`, Steam ROM Manager's command line
(installed by `desktop_apps`; the Steam ROM Manager app itself isn't
installed). Its data lives in
`%LOCALAPPDATA%\Programs\srm-cli\userData`.

- A parser is only created if one with that name doesn't exist yet, so
  changes made with `srm-cli edit-parser` survive re-runs. To recreate
  one from the role, delete it first (`srm-cli delete-parser <name>`).
- Skipped without failing if srm-cli or Steam isn't installed, or the
  ROM folder is unreachable.
- Store games (Epic, GOG, EA etc.) are BoilR's job, not Steam ROM
  Manager's.

## Adding the games to Steam

Steam ROM Manager adds games (from every enabled parser) only while
Steam is closed. The **Refresh ROMs** script does it: it closes Steam,
runs `srm-cli add`, and starts Steam again, in Big Picture if it was in
Big Picture. First it lists each enabled parser with its ROM folder and
the games in it (files matching its file types), says what it will do
with Steam, and waits 10 seconds
(close the window to cancel). If Steam doesn't close within 60 seconds
it stops without changing anything; it never kills Steam. The script is
`roles/emulation/files/refresh-roms.ps1`, deployed to mail's
`%LOCALAPPDATA%\shrike\`. It runs three ways:

- **The playbook**, when the ROMs changed since the last refresh: a
  ROM file added, removed or modified on the NAS, or a system's
  settings changed. Otherwise Steam isn't touched. It skips with a
  message if a game is running (Steam's `RunningAppID`); run Refresh
  ROMs later. With Steam open, it runs the script through the
  "Refresh ROMs" scheduled task, so Steam comes back on the desktop
  (a Steam started from the SSH session would be invisible); with
  Steam closed, it runs the script directly and Steam stays closed.
  Output goes to `refresh-roms.log` next to the script.
- **Nightly**, at 05:00, as part of the NVIDIA driver update task
  (`docs/maintenance.md`), so ROMs added to the NAS during the day are
  in Steam by morning.
- **By hand**, from the "Refresh ROMs" Start menu shortcut, e.g. after
  changing parsers with `srm-cli` (which the playbook doesn't detect). Add the shortcut to Steam as a non-Steam game to run
  it from Big Picture.

Artwork comes from SteamGridDB with Steam ROM Manager's built-in API
key: version 2.6.3 has no setting for your own.

## Not managed

- The ROMs themselves (they stay on the NAS), RetroArch settings,
  controller bindings and per-core options.
