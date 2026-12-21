# nixos-vm: headless NixOS VM on this PC (Hyper-V)

A console-only NixOS 26.11 VM that runs on the desktop. It's used for SSH, Docker and dev tools, and as the target for laptop backups (rsync over SSH) onto the old btrfs drive. Set up on December 20–21, 2026.

The older `configuration.nix` and `install.sh` at the top of this folder are an earlier plan (host `nix-vm`, user `alex`, flake install) that was never deployed. `deployed/` and `scripts/` are the **first install** (host and user `vm`). Later on December 21, 2026 the system was rebuilt as host and user `studio` from [nixstart](https://github.com/alexeightsix/nixstart) (`hosts/studio`), deployed from the laptop.

**It is being renamed to `vm`.** The Hyper-V VM was renamed on December 21, 2026. The host name and login become `vm` when nixstart's branch `rename-studio-machines` (`hosts/vm`) is deployed. Until then, log in as `studio`. The running system was built from nixstart commit `f1cd802`, which wasn't on GitHub that day and includes the `brief` service: merge it before deploying, or `brief` is removed.

**Don't run `nixos-rebuild` from `/etc/nixos` on the VM.** Those files are still the first install's and would bring back the `vm` host name and user.

## What's running

| Item | Value |
|---|---|
| Hyper-V VM | `vm` (was `nixos`; guest host name `studio`, was `vm`), Generation 2, Secure Boot off, 4 vCPU, 1–8 GB dynamic RAM, 64 GB `nixos.vhdx` |
| Starts with Windows | Yes: Automatic Start Action = Always start, Stop = Shut down |
| Network | Internal switch `NixNAT` + `New-NetNat` on `192.168.100.0/24`. Host is `192.168.100.1`, VM is `192.168.100.10` (static; the NAT has no DHCP) |
| SSH from the LAN | Host port 22 → VM:22 (`Add-NetNatStaticMapping`), firewall rule "NixOS VM SSH" limited to `LocalSubnet` |
| SSH from this PC | `ssh studio@192.168.100.10` with this PC's `~/.ssh/id_rsa` (in `studio`'s `~/.ssh/authorized_keys` since December 21, 2026). VM host key: `SHA256:B42F0guA1VFP/fv4f5HyGie+5GsWh1qEqeayfegEeKY` (ED25519) |
| SSH from anywhere | Tailscale, machine name `studio-vm` (was `vm`, `nixos-vm`), 100.70.108.68. From this PC, Tailscale SSH as `studio` asks for browser approval, and the user `vm` is refused |
| User | `studio` (was `vm`): wheel + docker, passwordless sudo, console auto-login, bash |
| Backup drive | Physical disk 0, **WD Blue SA510 1 TB**, passed through to the VM (offline in Windows). btrfs partition labeled `Backup`, UUID `9e0a2469-3e12-4cda-871b-1bb91a782ead`, mounted read-write at `/mnt/backup` with `nofail`. Holds **only** `hosts/legacy/` (the old backup, for example `hosts/legacy/home/alex/dev`; read-only ACL for `studio`) and `hosts/<host>/` for the hourly pushes (`hosts/laptop/dev/`). The old OS root that was also on this drive was deleted on December 21, 2026 |
| Packages | Docker, Tailscale, OpenSSH, git, tmux, ripgrep, fd, jq, rsync, and the agent CLIs `claude`, `codex`, `gemini`, `copilot`, `opencode`. The first install's zsh, atuin, zoxide and neovim aren't on the `studio` system |

The other 1 TB drive (WD_BLACK) is the Windows boot drive. The Samsung 850 EVO 250 GB showed no partitions and is untouched.

## Rebuild from scratch

These steps recreate the **first install** (host and user `vm`), not the current `studio` system.

1. **Installer ISO.** Download `nixos-minimal-26.11...-x86_64-linux.iso` to `Downloads` and check its `.sha256` from `channels.nixos.org/nixos-26.11/`.
2. **Host side (admin PowerShell).** Run `powershell -ExecutionPolicy Bypass -File scripts\setup-nixos-vm.ps1`. It's safe to rerun: it checks the ISO hash and refuses if port 22 is already taken on the host. Then it creates the switch, NAT, VM, backup-disk passthrough (matched by model name, and it refuses boot/system disks or disks with a drive letter), port forward and firewall rule, and starts the VM.
3. **Serve the install scripts to the VM.** From a normal terminal:
   `python -m http.server 8000 --bind 192.168.100.1 -d <folder with the .sh files>`
4. **In the VM console** (Hyper-V Manager → double-click `vm`):
   ```bash
   sudo systemctl stop NetworkManager          # it wipes manual IPs on the live ISO
   sudo ip a add 192.168.100.10/24 dev eth0
   curl -O 192.168.100.1:8000/1-install-base.sh && sudo bash 1-install-base.sh
   ```
   `1-install-base.sh` partitions **only** the exactly-64 GiB disk, checks the backup drive read-only, writes the config and runs `nixos-install`. If it runs out of memory, run `2-install-resume.sh`, which adds 8 GB of swap on the target disk, Docker and passwordless sudo, then reinstalls. `3-install-extras.sh` adds `extras.nix` (auto-login, zsh/atuin/zoxide, neovim, agent CLIs).
5. **First boot.** Shut down, eject the ISO (or move it below the disk in Firmware boot order), then start. The console logs in as `vm`. Run `sudo tailscale up --ssh` and approve the login link.

## Gotchas hit during setup

- **The VM console and Hyper-V Manager run elevated**, so remote-control tools can't type into them. After `Add-LocalGroupMember -Group "Hyper-V Administrators" -Member $env:USERNAME` and a sign-out/in, `vmconnect` opens unelevated and accepts key presses. Hyper-V Manager (MMC) still elevates.
- **Hyper-V's "Clipboard → Type clipboard text" garbles text** on the NixOS console and is length-limited. It can also leave Caps Lock stuck inside the VM; fix that with the on-screen keyboard (Win+Ctrl+O → Caps) or a VM reset.
- **NetworkManager on the live ISO** removes manually added IPs and routes after a while, which shows up as `Could not resolve host` during `nixos-install`. Stop it first.
- **`nixos-install` OOM-killed** with dynamic memory. Add swap on the target disk and set `TMPDIR=/mnt/tmp`.
- **The backup drive is btrfs, not ext3.** `nologreplay` is now `rescue=nologreplay` on current kernels.
- **Partition names.** Use `${DISK}1`/`${DISK}2` and explicit `-t ext4`/`-t vfat` when mounting.
- **Boot order.** After install the firmware boots `systemd-bootx64.efi` before the DVD. To get back into the installer, shut the VM down and move the DVD up in Settings → Firmware.
- **Ways in.** Console auto-login, this PC's SSH key, or Tailscale SSH. Don't remove `services.getty.autologinUser` without a working key.
- **The console ignores text pasted by remote-control tools.** Single key presses work.

## Hourly backups of the laptop (push)

The **laptop** (`laptop` on Tailscale, formerly `xps`) runs the schedule and pushes its files to `/mnt/backup/hosts/laptop/dev/` with rsync over Tailscale SSH, a couple of minutes after login and then every hour (`packages/backup-dev` in nixstart). It connects to the VM as `root`, and files are stored as `studio:users`. The VM has no backup timer. Details are in [`laptop-backup-agent.md`](laptop-backup-agent.md).

The VM's old `backup-pull` timer, which fetched from the laptop, was removed on December 21, 2026, along with its config and setup script here (still in git history, commit `39693d7`). [`vm-backup-pull.pub`](vm-backup-pull.pub) was that timer's key. If the laptop still authorizes it, it's no longer needed for backups.

Check for recent pushes on the VM:

```bash
journalctl --since today | grep 'rsync --server.*hosts/laptop'
```

## Still to do

- Finish the rename to `vm`: merge and deploy nixstart, update the laptop, then rename `studio-vm` to `vm` in the Tailscale admin console. After that, replace `studio` with `vm` on this page.
- Windows power plan: set sleep to **Never** (Control Panel → Power Options), so the VM and backups stay reachable.
