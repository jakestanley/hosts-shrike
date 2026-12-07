# Gaming

`shrike` is the at-the-desk gaming PC and the streaming host for Steam
Remote Play (headless via dummy plug). The `gaming` role keeps the
Remote Play surface consistent across rebuilds.

## What the role does

- **Firewall** — inbound UDP 27031-27036 and TCP 27036-27037 (Steam's
  Remote Play ports) allowed on domain and private profiles via
  `community.windows.win_firewall_rule`.

Remote Play itself is switched on in Steam (**Settings → Remote Play**,
on by default). Steam keeps that setting in its own config, not the
registry, and its ports are fixed. The role used to write
`EnableRemotePlay` and `Streaming\ServerPortStart` registry values;
Steam doesn't read either, and they were written to the `ansible`
account's registry anyway, so they're gone.

Windows handles real controllers (Xbox / DualSense / DualShock) natively.
A virtual-bus driver like ViGEmBus is only needed if you use shims
(DS4Windows, HidHide, reWASD) — install those manually if/when you need
them; they are not part of this role.

## Steam launch options

Per-game launch options (Steam's **Properties → Launch Options**) are
set from `steam_launch_options` in
`ansible/roles/desktop_apps/defaults/main.yml`, by Steam app id:

```yaml
steam_launch_options:
  - appid: '379720'
    name: 'DOOM (2016)'
    options: '+com_skipIntroVideo 1'
```

An app id is the number in the game's store URL
(`store.steampowered.com/app/<appid>/`). The desktop-apps playbook
writes them with `steam_launch_options.py` into each Steam account's
`userdata\<account id>\config\localconfig.vdf`, leaving the rest of the
file as it was (with a `localconfig.vdf.bak` from before the write).

Steam rewrites that file when it exits, so it's only edited while Steam
is closed. If Steam is running, the playbook reports the options as
pending, and the 05:00 Nightly maintenance task applies them (closing
Steam and starting it again; see `docs/maintenance.md`). It runs on the
Python the services role installs (`C:\Python312`).

Removing an entry doesn't clear the game's options; clear them in Steam.
Launch options for non-Steam shortcuts live in `shortcuts.vdf` and are
BoilR's and Steam ROM Manager's business.

## After provisioning

Steam itself is installed by the `desktop_apps` role (winget `Valve.Steam`,
applied via `playbooks/shrike-desktop-apps.yml`).
After the playbook finishes:

1. Sign into Steam at least once interactively. Remote Play requires an
   active user session.
2. Pair the controlling device by clicking the Steam Link prompt on the
   client; the host's pairing code lives in **Settings → Remote Play**.

## Verifying Remote Play is reachable

From the controller host:

```sh
nc -zvu shrike.local 27031
```

`Connection successful` on UDP 27031 confirms the firewall rule is live.

## Troubleshooting

- **No video on client**: the host must be signed in and unlocked. Remote
  Play cannot wake the login screen. See `docs/unattended.md` for the
  autologon arrangement that keeps the session live across reboots.
- **Black frame on client with no monitor attached**: Steam Remote Play
  needs a real display target. `shrike` uses a hardware dummy HDMI plug
  for headless operation; if the plug is unseated, the GPU presents no
  display and Remote Play renders nothing.
