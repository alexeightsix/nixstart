# nixstart

NixOS with this config, on two machines:

| | `laptop` | `desktop` |
|---|---|---|
| board | Dell XPS 13 9350 | MSI PRO B650M-A WIFI (MS-7D77) |
| CPU | Core Ultra 7 258V (Lunar Lake) | Ryzen 9 7900X |
| graphics | Arc 140V (`xe`) | Radeon RX 580 (`amdgpu`) |
| wifi | Killer BE201 | MediaTek MT7922 |
| disk | LUKS | plain |
| displays | `dock` — follows the monitor | `monitors` — fixed, both always attached |
| RAM RGB | soldered, none | Fury Renegade, held dark |

`system/` and `home/` are shared. What differs lives in one file per machine —
`system/machine-laptop.nix` and `system/machine-desktop.nix` — each importing
its own hardware module. `system/hardware/xps13.nix` and
`system/hardware/desktop.nix` are deliberately *not* in `system/default.nix`:
they contradict each other (`kvm-intel` against `kvm-amd`, Xe2 `force_probe`
against `amdgpu`), so the machine file imports the one that is true.

```sh
sudo nixos-rebuild switch --flake .#desktop
sudo nixos-rebuild switch --flake .#laptop
```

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
   is `desktop` — and printed before anything happens. Pass it explicitly
   (`install.sh desktop /dev/sdb`) to override. `--luks` is the laptop's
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

## Skills

Instructions for coding agents (Claude Code) working on this config:

- [compiling-rust](home/dev/skills/compiling-rust/SKILL.md): how to build,
  test and work on the Rust apps (the control panel, the shared ui crate,
  weather-wallpaper). Agents do all of it on studio (`root@studio`, over SSH,
  the headless VM used for agents and for the xps laptop's backup),
  with Nix setting up the environment, and clean up after themselves; only
  the final apply runs on the laptop.

The drawer, the side-panel Claude Code chat that was `packages/drawer`, is
its own repository now (`~/projects/drawer`) and is not on the desktop.

The repo's skills live in `home/dev/skills/`. `.claude/skills/` links to
them, so Claude finds them in the checkout. The skill is also linked into
`~/.claude/skills` for every session (`home/dev/agents.nix`).
