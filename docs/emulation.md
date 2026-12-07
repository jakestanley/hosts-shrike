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
The role creates it with `srm-cli` (installed by `desktop_apps`, next
to Steam ROM Manager), in the app's own data
(`%LOCALAPPDATA%\Programs\Steam ROM Manager\userData`).

- A parser is only created if one with that name doesn't exist yet, so
  changes made in Steam ROM Manager survive re-runs. To recreate one
  from the role, delete it in the app first.
- Skipped without failing if Steam ROM Manager or Steam isn't installed,
  or the ROM folder is unreachable.

## Adding the games to Steam

Steam ROM Manager adds games (from every enabled parser) only while
Steam is closed. Two ways, both running `srm-cli add`:

- **The playbook**, at the end of every run, if Steam isn't running.
  If it is, the step is skipped with a message (shrike is often in use).
- **Refresh ROMs**, a Start menu shortcut: it closes Steam, adds the
  games and starts Steam again, in Big Picture if it was in Big
  Picture. Add the shortcut to Steam as a non-Steam game to run it
  from Big Picture. If Steam doesn't close within 60 seconds it stops
  without changing anything; it never kills Steam. The script is
  `roles/emulation/files/refresh-roms.ps1`, deployed to mail's
  `%LOCALAPPDATA%\shrike\`.

Artwork comes from SteamGridDB with Steam ROM Manager's built-in API
key: version 2.6.3 has no setting for your own.

## Not managed

- The ROMs themselves (they stay on the NAS), RetroArch settings,
  controller bindings and per-core options.
