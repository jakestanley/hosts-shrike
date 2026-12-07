# shrike

Ansible bootstrap for the Windows host `shrike`.

## Quick start

On `shrike`, run these one-time steps from an elevated PowerShell:

```powershell
# 1. Dedicated local admin for Ansible (avoids MSA passwordless / MFA pain)
$pw = Read-Host -AsSecureString "ansible password"
New-LocalUser -Name ansible -Password $pw -PasswordNeverExpires:$true -AccountNeverExpires
Add-LocalGroupMember -Group Administrators -Member ansible

# 2. Enable WinRM
winrm quickconfig -q
Set-Item WSMan:\localhost\Service\Auth\Basic $false
Set-Item WSMan:\localhost\Service\AllowUnencrypted $true
New-NetFirewallRule -DisplayName "WinRM HTTP" -Direction Inbound -Protocol TCP -LocalPort 5985 -Action Allow -Profile Domain,Private
```

The only password prompt is the one-time SSH bootstrap (WinRM as
`ansible`, `--ask-pass`). Every other playbook uses SSH key auth.

From the controller (Nix):

```sh
nix-shell                          # installs ansible, pywinrm, collections
cd ansible
# edit inventory.ini (host, user)
ansible-playbook playbooks/shrike-ssh-bootstrap.yml --ask-pass   # one-time: OpenSSH + key (WinRM)
ansible-playbook playbooks/shrike-bootstrap.yml                  # config baseline (SSH as ansible)
ansible-playbook playbooks/shrike-desktop-apps.yml               # desktop apps (SSH as mail)
ansible-playbook playbooks/shrike-doom.yml                       # Doom source ports + Doom Runner (SSH as mail)
ansible-playbook playbooks/shrike-emulation.yml                  # RetroArch + cores (SSH as mail)
ansible-playbook playbooks/shrike-telegraf.yml                   # CPU/mem/GPU -> InfluxDB (needs ~/.config/homelab/telegraf/shrike.token)
```

The SSH bootstrap publishes your `~/.ssh/id_ed25519.pub` into shrike's
`administrators_authorized_keys`, which sshd reads for every admin
account, so it authorises both `ansible` and `mail`. If you don't have a keypair yet run
`ssh-keygen -t ed25519` first. See [docs/unattended.md](docs/unattended.md) for the full
transport rationale.

Non-Nix controllers need `ansible-core`, `pywinrm`, and the collections in
`ansible/requirements.yml` installed manually — see `docs/bootstrap.md`.

## Details

- [docs/bootstrap.md](docs/bootstrap.md) — Ansible-managed provisioning
- [docs/services.md](docs/services.md) — homelab services role
- [docs/wol.md](docs/wol.md) — Wake-on-LAN
- [docs/sleep-on-lan.md](docs/sleep-on-lan.md) — Sleep-on-LAN
- [docs/gaming.md](docs/gaming.md) — gaming role (Steam Remote Play)
- [docs/doom.md](docs/doom.md) — Doom source ports and Doom Runner
- [docs/emulation.md](docs/emulation.md) — RetroArch and libretro cores
- [docs/sunshine.md](docs/sunshine.md) — Sunshine (Moonlight stream host)
- [docs/unattended.md](docs/unattended.md) — first-time manual setup (autologon, SSH transport)
- [docs/maintenance.md](docs/maintenance.md) — periodic manual tasks (NVIDIA driver updates, etc.)

## Platform limitations

Some things on this host are handled outside the standard WinRM
bootstrap by design:

- **NVIDIA driver updates** — TinyNvidiaUpdateChecker itself is installed
  by the `desktop_apps` role, but actually *running* it to swap drivers
  is deliberately manual: the swap is destructive to in-flight gaming
  sessions and CUDA workloads, so you choose when it runs. See
  [docs/maintenance.md](docs/maintenance.md).
- **Unattended autologon** — see `docs/unattended.md`. Configured once
  via Sysinternals Autologon; LSA-stored credential, not re-applied
  per playbook run.
- **DaVinci Resolve** — installed by hand from
  blackmagicdesign.com. It isn't on winget (Blackmagic gates the
  installer behind a registration form), and Chocolatey stays out of
  `desktop_apps`. Resolve updates itself.

## Steam settings (manual)

Set by hand in Steam, not by Ansible:

- **Xbox Guide button opens the overlay** - in Big Picture, **Settings →
  Controller → Advanced Settings**, turn on **Enable Guide Button Chords
  for controllers**. Without it, Steam registers the Guide button (it
  shows up in device inputs) but the button doesn't open the overlay.

## Roadmap

Tracked here to keep them off the immediate critical path. Add as the need
arises, not pre-emptively.

### Remove homelab-rtx from the host

The retired `homelab-rtx` (2026-10-08) was dropped from `homelab_services`,
but the role doesn't uninstall anything. Next time shrike is on, from an
elevated PowerShell:
`C:\homelab\homelab-rtx\scripts\uninstall.ps1`, then
`Remove-Item -Recurse -Force C:\homelab\homelab-rtx`. Optionally archive
the GitHub repo.

### Reintroduce a small set of task-level tags

Tags were stripped from all roles to remove visual noise and a tag-table
that had to stay in sync with the code. The candidates worth reintroducing
when the need shows up:

- `up` — pull latest in each homelab repo + re-run their `scripts/up.ps1`.
  This is the regular "deploy new service code" workflow; doing the full
  playbook to roll service updates is wasteful.
- `networking` — full networking block (Fast Startup, ICMP, NTP, WoL,
  Sleep-on-LAN). Useful as a one-shot when WoL or NTP stops behaving
  (we hit this once with the clock-drift bug).

### Secret injection into service `.env` files

The services role's "Seed .env from .env.example" task
(`ansible/roles/services/tasks/main.yml`) cannot currently deliver
secrets like an InfluxDB token:

- It skips entirely if `.env` already exists on the host, so
  `env_overrides` only fires on a fresh clone.
- Its override regex only matches uncommented `KEY=` lines, so
  commented-out keys in `.env.example` (the InfluxDB block in
  the retired `homelab-rtx` was the example) can't be activated by an override.

To fix: (i) merge `env_overrides` into an existing `.env` instead of
short-circuiting, (ii) widen the regex to match an optional leading
`#\s*` so commented keys can be uncommented and set, (iii) move the
token itself into ansible-vault (e.g. `group_vars/windows/vault.yml`)
and reference it from `env_overrides`. Until this lands, the InfluxDB
token is set by hand on the host and is not reproducible from a clean
rebuild.

### Trust the Stanley Homelab Root CA from service Python processes

`requests` / `urllib3` (as the retired `homelab-rtx` used to publish to
InfluxDB) consult `certifi` — not the OS trust store — so even after the
`common` role installs the root CA into Windows' `LocalMachine\Root`,
service-side Python still rejects `*.stanley.arpa` certificates.

The current workaround is host-local and manual:
`C:\homelab\stanley-homelab-root-ca.crt` was uploaded by hand and
`REQUESTS_CA_BUNDLE=C:\homelab\stanley-homelab-root-ca.crt` was
appended to `homelab-rtx`'s `.env` (retired 2026-10-08). Any other service
whose Python calls `*.stanley.arpa` would need the same.

Two paths to a real fix, not mutually exclusive:

- **Ship the cert + env var from the services role.** Drop the cert
  at a stable path via a `win_copy` task, then add
  `REQUESTS_CA_BUNDLE` to `env_overrides` for any service that talks
  to an internal HTTPS endpoint. Blocked on the secret-injection fix
  above — `env_overrides` currently doesn't apply to an existing
  `.env`.
- **Adopt `truststore` upstream in each service.** Adding
  `import truststore; truststore.inject_into_ssl()` at app startup
  makes Python's `ssl` module (and therefore `requests`) consult the
  Windows trust store. Once that lands, the existing
  `common`-role trust task is sufficient — no per-service env-var
  plumbing needed.

### Verify BoilR

BoilR (`desktop_apps`, GitHub release) is installed but not yet tried.
Check that it adds Epic games to Steam, and that the Steam overlay and
Steam Input attach to the game, not the Epic launcher.

UWPHook has been removed in favour of BoilR, which also reads Xbox /
Game Pass games: check those come through too.

### Verify Steam ROM Manager

Set `emulation_share`, then, with Steam closed, run
`shrike-desktop-apps.yml` and `shrike-emulation.yml`. Steam ROM
Manager should have a PlayStation 2 parser that previews games from the
NAS (if it can't read the UNC path, map a drive), and the run should
add them to Steam: check a game launches into LRPS2. Then try the
Refresh ROMs shortcut, from the Start menu and from Big Picture (as a
non-Steam game): Steam should close, come back, and show any new ROMs.
Decide whether Steam ROM Manager or BoilR owns the store games, so the
two don't fight over the same shortcuts.

### Automate Steam launch options

Launch options for Steam games live in mail's
`userdata\<account id>\config\localconfig.vdf` (`apps > <appid> >
LaunchOptions`). Steam rewrites the file when it exits, so a task must
only edit it while Steam is closed. The task would take a list of
appid → options, skip with a message if Steam is running (shrike is
often in use), and set `LaunchOptions` with a VDF parser. Some of the
file syncs to Steam Cloud, so check that values stick. Launch options
for non-Steam shortcuts live in `shortcuts.vdf` and stay with
BoilR.

### Automate NVIDIA driver updates

TinyNvidiaUpdateChecker is already installed by `desktop_apps`
(winget), but running it is manual on purpose (see
`docs/maintenance.md`): a driver swap drops video and kills games and
CUDA work. Automate the run with a scheduled task as mail, in the
desktop session (the NVIDIA installer needs one), e.g. nightly or at
idle. The task should run only when it's safe, and otherwise wait for
the next trigger:

- no Steam game running (`RunningAppID` 0, as Refresh ROMs checks);
- no CUDA work (`nvidia-smi` lists no compute processes);
- no Sunshine or Remote Play stream connected.

A gentler first step is check-only: run without `--confirm-dl` and
notify when an update is available. Either way, update
`docs/maintenance.md` and README "Platform limitations", which
describe the manual run as deliberate.


## Guest shares

SMB shares for Kodi and the LAN, all opened with one account,
**`kodi` / `kodi`** (deliberately trivial; see below). Read-only unless
marked writable:

- `\\shrike.stanley.arpa\RelayRecordings` - homelab-relay's recordings (`D:\RelayRecordings`)
- `\\shrike.stanley.arpa\Dumps` - `D:\Dumps` (writable)

Add a share as one entry in `ansible/roles/guest_shares/defaults/main.yml`
(`writable: true` to allow writes), then run `ansible-playbook playbooks/shrike-guest-shares.yml` (or a manual
CI run with `DEPLOY_PLAYBOOK=playbooks/shrike-guest-shares.yml`).

The password is public on purpose, so the `guest_shares` role makes the
account useless for anything else: standard user, access only to the
shared folders (read-only unless writable), denied local and Remote Desktop sign-in, refused by sshd
(`DenyUsers kodi`), hidden from the sign-in screen. The real Guest account
stays off and SMB signing stays required (true guest access would need both
weakened). Checked 2026-10-08: reads work; writes, `D$`, anonymous access
and SSH as `kodi` are all refused. Anyone on the LAN can write to a
writable share, so keep those to scratch space like Dumps.

## CI

Deployed by Woodpecker - how it works, secrets, and bootstrapping are
documented once in [hosts-core's "CI deployments"](https://github.com/jakestanley/hosts-core#ci-deployments). Specific to
this host:

- shrike is often in use: a push to `main` only **dry-runs**, and skips
  (green) if shrike is off. Applying is a manual run; set the variable
  `DEPLOY_PLAYBOOK` to pick a playbook (default
  `playbooks/shrike-bootstrap.yml`). `shrike-desktop-apps.yml`,
  `shrike-doom.yml` and `shrike-emulation.yml` run as `mail` and are not
  run from CI.
- shrike has its own `ansible` admin account instead of hosts-core's
  `deploy_user` role: the CI key is added to `administrators_authorized_keys`
  by the `ci_access` role (`playbooks/shrike-ci-access.yml`, run once by hand)
  and kept by `shrike-ssh-bootstrap.yml`. Key line: `ansible/group_vars/all.yml`.
- Pipelines run from `ansible/`; `ansible/ci/known_hosts` pins the host key.
- Secrets: `hosts_core_deploy_token`, `ansible_deploy_key`, `telegraf_token`.
