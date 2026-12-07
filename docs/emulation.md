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

## Not managed

- Games, RetroArch settings, controller bindings and per-core options.
