# nixstart

NixOS with this config, on two machines and a VM:

| | `laptop` | `studio` |
|---|---|---|
| board | Dell XPS 13 9350 | MSI PRO B650M-A WIFI (MS-7D77) |
| CPU | Core Ultra 7 258V (Lunar Lake) | Ryzen 9 7900X |
| graphics | Arc 140V (`xe`) | Radeon RX 580 (`amdgpu`) |
| wifi | Killer BE201 | MediaTek MT7922 |
| disk | LUKS | plain |
| displays | `dock` — follows the monitor | `monitors` — fixed, both always attached |
| RAM RGB | soldered, none | Fury Renegade, held dark |

`system/` and `home/` are shared. Settings that Windows and the VM use as well (zsh, aliases,
Atuin, git, Neovim, the command-line tools) are in [`shared/`](shared/README.md). What differs lives in one file per machine —
`system/machine-laptop.nix` and `system/machine-studio.nix` — each importing
its own hardware module. `system/hardware/xps13.nix` and
`system/hardware/desktop.nix` are deliberately *not* in `system/default.nix`:
they contradict each other (`kvm-intel` against `kvm-amd`, Xe2 `force_probe`
against `amdgpu`), so the machine file imports the one that is true.

```sh
sudo nixos-rebuild switch --flake .#studio
sudo nixos-rebuild switch --flake .#laptop
```

### The VM

`vm` is a headless NixOS guest in Hyper-V, on `studio`'s hardware while
that runs Windows. The Rust apps are built on it, and the laptop's hourly backup
of `~/dev` (`packages/backup-dev`) lands there in `/mnt/backup/hosts/laptop/dev/`.
It has SSH, Tailscale, Docker, a Rex server (as `vm`), Rust,
make, Bun, Node, rsync, a plain Neovim, and agentsview (served on 127.0.0.1:8090) and claude-monitor for agent spend (`hosts/vm/tools.nix`, `hosts/vm/usage-tools.nix`), the laptop's zsh setup
(`hosts/vm/zsh.nix`), and it runs the
`brief` bot (`hosts/vm/brief.nix`) with the Claude Code, git and uv that needs.

It lives in `hosts/vm/` rather than `system/`: it is a small config of its own,
on the stable NixOS release, and uses none of the `system/` and `home/` modules,
only `shared/`. Deploy it from the laptop:

```sh
nixos-rebuild switch --flake .#vm --target-host root@vm
```

`vm` is also its user account and its name on Tailscale. Until December 2026 it was
called `studio`, which is now the desktop's name.

### The Mac

`macmini` is an Apple Silicon Mac mini, the music machine (Ableton Live, moved over
from Windows) and a daily driver: nix-darwin + home-manager in `hosts/macmini`, with
GUI apps from Homebrew casks and AeroSpace as its i3. `utm` is a Linux desktop in a
UTM VM on it: the `system/` and `home/` modules above, on aarch64-linux. Setup,
the audio move and the VM install are in [`mac/README.md`](mac/README.md).

```sh
sudo darwin-rebuild switch --flake ~/nixstart#macmini    # on the Mac
sudo nixos-rebuild switch --flake ~/nixstart#utm         # inside the VM
```

### Tailscale

Every device is on one private Tailscale network, where they reach each other by
name from anywhere:

| Device | Name on Tailscale | Notes |
| --- | --- | --- |
| XPS (laptop) | `laptop` | NixOS |
| Studio (desktop) | `studio` | this entry is its Windows install; NixOS on it has none yet, and will need `tailscale up` once |
| VM | `vm` | NixOS; runs inside the studio PC, accepts Tailscale SSH |
| Pixel 9a | `phone` | |
| GL.iNet router | `router` | |

The main traffic is the XPS connecting to `root@vm` over SSH, to deploy the VM, to
build Rust on it and for the backup below. Its address and host key are in
`system/services/tailscale.nix`. The router
offers its local subnets, but the Tailscale admin console shows them as needing
attention and no routes are in use. No device is an exit node.

### Backup

The laptop pushes; the VM has no backup timer of its own.

1. Two minutes after login, and an hour after each run, a user timer on the XPS
   starts `backup-dev` (`packages/backup-dev`).
2. It copies `~/dev` with rsync, over SSH on Tailscale, to `root@vm`.
3. The files land on the backup drive in the studio PC, in
   `/mnt/backup/hosts/<hostname>/dev/` (`hosts/laptop/dev/` for the XPS).

It adds and updates files and never deletes any on the VM. It skips
`node_modules/`, `target/`, `.direnv/`, `result*` and `.cache/`. Nothing is backed
up while the laptop is asleep or offline, or while the studio PC is off. The log is
`~/.local/state/backup-dev/rsync.log`, also shown in the control panel's Backup tab.

### Windows

For Windows 11 setup, see [`windows/`](windows/).

## Install

1. Write the installer to a USB stick, from any Linux machine:

   ```sh
   scripts/install/install-iso.sh            # list the USB sticks it will accept
   scripts/install/install-iso.sh /dev/sdX   # download and write
   ```

2. Boot the machine from the USB stick and get online. The install downloads
   everything, so it needs a network.

   - **Ethernet:** plug it in; it connects by itself.
   - **Wi‑Fi:** the minimal installer has no NetworkManager, so use `wpa_cli`:

     ```sh
     sudo systemctl start wpa_supplicant
     wpa_cli
     > add_network
     > set_network 0 ssid "your-network"
     > set_network 0 psk "your-password"
     > enable_network 0
     > quit
     ```

   Check with `ping -c 3 nixos.org`.

   Once installed, this config keeps Wi‑Fi off, so use Ethernet after the
   first boot (or `nmcli radio wifi on` for a one-off).

3. Then:

   ```sh
   nix-shell -p git
   git clone https://github.com/alexeightsix/nixstart
   cd nixstart
   sudo scripts/install/install.sh /dev/nvme0n1 --luks --swap 40G   # laptop
   sudo scripts/install/install.sh /dev/sdb --swap 32G              # desktop
   ```

   Which machine is detected from DMI — a Dell XPS is `laptop`, anything else
   is `studio` — and printed before anything happens. Pass it explicitly
   (`install.sh studio /dev/sdb`) to override. `--luks` is the laptop's
   choice; the desktop does not leave the desk.

   This erases the disk. Add `--dry-run` first to see the plan.

4. Reboot, log in as `alex` with password `changeme`, and run `passwd`.

5. Commit the generated `system/hardware/hw-<machine>.nix` and
   `filesystems-<machine>.nix`. Installing one machine never rewrites the
   other's.

## Update

```sh
scripts/apply/apply.sh
```

Then reboot.

## Agent tools

`home/dev/agents.nix` installs the coding agents (Claude Code, Claude
Desktop, OpenCode, Grok, Antigravity) and `agent-apply`. It also installs
these, for keeping track of what agents spend:

- **agentsview** (`packages/agentsview`): archives, searches and costs the
  sessions of every agent on the machine. A user service serves its web UI
  on `http://127.0.0.1:8090`, loopback only (not upstream's 8080, which is
  taken on the VM). `agentsview report usage daily` prints spend per day.
- **claude-monitor** (nixpkgs): Claude Code usage against the plan's 5-hour
  and weekly limits, with a forecast. Run `claude-monitor`, or open it from
  the launcher.

The VM has both too, and the same service (`hosts/vm/usage-tools.nix`).

Claude Code is nixpkgs' package behind `packages/claude-code`, on the laptop
(through `overlays.nix`) and on the VM (`hosts/vm/tools.nix`). nixpkgs' wrapper
puts alsa-lib on `LD_LIBRARY_PATH` and exports it, so every process an agent
started inherited it. A child built on an older glibc then died with
"GLIBC_2.43 not found", for example Chromium from a project dev shell on an
older nixpkgs. `packages/claude-code` keeps alsa-lib for claude itself and
gives its children the caller's `LD_LIBRARY_PATH`.

After deploying a change to Claude Code, check this from inside an agent (a
Bash tool call in a Claude Code session, not a plain shell):

```sh
echo "${LD_LIBRARY_PATH-unset}"   # not alsa-lib; whatever the shell had
chromium --headless --dump-dom about:blank
```

The second command must print `<html><head></head><body></body></html>`. Use
the Chromium the agents use, such as the one in a project's dev shell.

## Skills

Instructions for coding agents (Claude Code) working on this config:

- [compiling-rust](home/dev/skills/compiling-rust/SKILL.md): how to build,
  test and work on the Rust apps (the control panel, the shared ui crate,
  weather-wallpaper). Agents do all of it on the VM (`root@vm`, over SSH,
  the headless `vm`),
  with Nix setting up the environment, and clean up after themselves; only
  the final apply runs on the laptop.

The repo's skills live in `home/dev/skills/`. `.claude/skills/` links to
them, so Claude finds them in the checkout. The skill is also linked into
`~/.claude/skills` for every session (`home/dev/agents.nix`).
