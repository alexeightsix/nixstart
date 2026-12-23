# nixos-vm: headless NixOS VM on this PC (Hyper-V)

A console-only NixOS 26.11 VM that runs on the desktop. It's used for SSH, Docker and dev tools, and as the target for laptop backups (rsync over SSH) onto the old btrfs drive. Set up on December 20–21, 2026.

The older `configuration.nix` and `install.sh` at the top of this folder are an earlier plan (host `nix-vm`, user `alex`, flake install) that was never deployed. `deployed/` and `scripts/` are the **first install** (host and user `vm`). Later on December 21, 2026 the system was rebuilt as host and user `studio` from [nixstart](https://github.com/alexeightsix/nixstart) (`hosts/studio`), deployed from the laptop.

**It has been `vm` everywhere since the evening of December 21, 2026:** the Hyper-V VM, the host name, the login and the Tailscale name. Its config is nixstart's [`hosts/vm`](../../hosts/vm). `studio` is now this PC's Tailscale name.

**Don't run `nixos-rebuild` from `/etc/nixos` on the VM.** Those files are still the first install's. A plain `sudo nixos-rebuild switch` on the VM builds from them, and it drops `brief`, the `signal-cli` container and the swap file, because those come only from nixstart. This happened on December 22, 2026 and was undone with `sudo nixos-rebuild switch --rollback`. It also happened at 7:19 PM on December 21, 2026: that config has no Rex, so the switch stopped the Rex server and Rex clients could not reconnect. If a Rex client then starts its own server over SSH, it holds the socket and `rex.service` keeps failing with "server endpoint is already in use"; stop that `rex server run --listen …` process and `rex.service` takes over. To apply a change from the VM itself, see [Applying a change from the VM](#applying-a-change-from-the-vm).

## What's running

| Item | Value |
|---|---|
| Hyper-V VM | `vm` (was `nixos`), Generation 2, Secure Boot off, 8 vCPU, 1–12 GB dynamic RAM, 64 GB `nixos.vhdx`. Changed December 21, 2026 from 4 vCPU and 8 GB; the PC keeps the rest for Ableton. 8 GB swap file at `/var/lib/swapfile` |
| Starts with Windows | Yes: Automatic Start Action = Always start, Stop = Shut down |
| Network | Internal switch `NixNAT` + `New-NetNat` on `192.168.100.0/24`. Host is `192.168.100.1`, VM is `192.168.100.10` (static; the NAT has no DHCP) |
| SSH from the LAN | Host port 22 → VM:22 (`Add-NetNatStaticMapping`), firewall rule "NixOS VM SSH" limited to `LocalSubnet` |
| SSH from this PC | `ssh vm@192.168.100.10` with this PC's `~/.ssh/id_rsa` (in `vm`'s `~/.ssh/authorized_keys`). VM host key: `SHA256:B42F0guA1VFP/fv4f5HyGie+5GsWh1qEqeayfegEeKY` (ED25519) |
| SSH from anywhere | Tailscale, machine name `vm` (was `studio-vm`), 100.70.108.68. Tailscale SSH works as `root` and `vm` |
| User | `vm` (`studio` for part of December 21, 2026): wheel + docker, passwordless sudo, console auto-login, zsh |
| Backup drive | Physical disk 0, **WD Blue SA510 1 TB**, passed through to the VM (offline in Windows). btrfs partition labeled `Backup`, UUID `9e0a2469-3e12-4cda-871b-1bb91a782ead`, mounted read-write at `/mnt/backup` with `nofail`. Holds **only** `hosts/legacy/` (the old backup, for example `hosts/legacy/home/alex/dev`; read-only ACL for uid 1000, now `vm`) and `hosts/<host>/` for the hourly pushes (`hosts/laptop/dev/`). The old OS root that was also on this drive was deleted on December 21, 2026 |
| Backup drive in Windows | Read-only SMB share `\\192.168.100.10\backup` of `/mnt/backup`, mapped as **`B:`** on this PC (persistent). Samba user `vm`, NAT subnet only. Since December 22, 2026; see [Reading the backup drive from Windows](#reading-the-backup-drive-from-windows) |
| Software | SSH, Tailscale, Docker, Samba (`hosts/vm/samba.nix`), a Rex server (as `vm`), Rust, make, Bun, Node, rsync, a plain Neovim, the laptop's zsh setup and command-line tools (`hosts/vm/zsh.nix`), and the `brief` bot with what it needs (`claude`, git, signal-cli in Docker) |
| Kept running | `rex.service` (user `vm`, starts at boot through linger) restarts 5 s after any exit and never gives up, and the `rex-watchdog` user timer starts it every minute if it is stopped. Docker starts at boot, not on first use, and restarts the same way. All in `hosts/vm/tools.nix`; added December 22, 2026. Check with `systemctl --user status rex.service rex-watchdog.timer` and `systemctl status docker` |

The other 1 TB drive (WD_BLACK) is the Windows boot drive. The Samsung 850 EVO 250 GB showed no partitions and is untouched.

## Rebuild from scratch

These steps recreate the **first install** (host and user `vm`), not the current system, which comes from nixstart.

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

## Reading the backup drive from Windows

The backup drive is passed through to the VM, so Windows must keep it **Offline**. Don't mount it in Windows as well, not even read-only: two systems mounting one btrfs volume at once corrupts it or shows stale data, and `wsl --mount` needs the disk to itself anyway. The VM shares it with Windows over SMB instead (added December 22, 2026).

- **VM side:** nixstart's [`hosts/vm/samba.nix`](../../hosts/vm/samba.nix), imported by `hosts/vm/default.nix`. It shares `/mnt/backup` as `backup` with `read only = yes`, allows only `192.168.100.` and localhost, requires SMB3, has no guest access and lets only user `vm` in. `openFirewall` opens 139/445; `hosts allow` keeps everyone outside the NAT out (Tailscale is a trusted interface either way). NetBIOS (`nmbd`) is off, so use the IP, not a name.
- **Samba password:** separate from any login (`vm` has no login password). It was set to a random value that only Windows Credential Manager holds. Set a new one with `ssh vm@192.168.100.10 sudo smbpasswd -a vm`; Samba keeps it in `/var/lib/samba`, outside nixstart.
- **Windows side** (normal PowerShell, not admin, or the drive is invisible to Explorer):
  ```powershell
  cmdkey /add:192.168.100.10 /user:vm /pass:<samba password>
  net use B: \\192.168.100.10\backup /persistent:yes
  ```
  Check: `dir B:\` lists `hosts`, and creating a file on `B:` fails with access denied.
- **If `B:` is missing after a reboot,** the VM was probably still starting when Windows reconnected. Open `B:` in Explorer once, or run `net use B: \\192.168.100.10\backup`.

## Applying a change from the VM

nixstart normally deploys from the laptop (`nixos-rebuild switch --flake ~/nixstart#vm --target-host root@vm`). To apply a change from the VM's own copy (`~/dev/nixstart`) instead, build the flake directly. Flakes are off on the VM, so pass the feature flag:

```bash
cd ~/dev/nixstart
git add <new files>    # a flake only sees files git tracks
NEW=$(nix --extra-experimental-features 'nix-command flakes' build .#nixosConfigurations.vm.config.system.build.toplevel --no-link --print-out-paths)
nix --extra-experimental-features nix-command store diff-closures /run/current-system $NEW   # only your change should show
sudo nix-env -p /nix/var/nix/profiles/system --set $NEW
sudo $NEW/bin/switch-to-configuration switch
```

Building first, before changing anything, shows whether the VM's copy matches the deployed system: the result should be the same store path as `readlink -f /run/current-system`. Then **copy the change to the laptop's nixstart** (or commit and push it), or the next deploy from the laptop removes it.

## Hourly backups of the laptop (push)

The **laptop** (`laptop` on Tailscale, formerly `xps`) runs the schedule and pushes its files to `/mnt/backup/hosts/laptop/dev/` with rsync over Tailscale SSH, a couple of minutes after login and then every hour (`packages/backup-dev` in nixstart). It connects to the VM as `root`, and files are stored as `studio:users`. The VM has no backup timer. Details are in [`laptop-backup-agent.md`](laptop-backup-agent.md).

The VM's old `backup-pull` timer, which fetched from the laptop, was removed on December 21, 2026, along with its config and setup script here (still in git history, commit `39693d7`). [`vm-backup-pull.pub`](vm-backup-pull.pub) was that timer's key. If the laptop still authorizes it, it's no longer needed for backups.

Check for recent pushes on the VM:

```bash
journalctl --since today | grep 'rsync --server.*hosts/laptop'
```

## Still to do

- Update the laptop: `git pull` in nixstart there, reconcile its unpushed commit `f1cd802`, then apply it. Until then its backups fail, because its installed config still connects to `studio-vm` and stores files as the user `studio`, and neither name exists any more.
- Commit `hosts/vm/samba.nix` and the import in `hosts/vm/default.nix` (applied from the VM's copy on December 22, 2026, uncommitted there) and get them into the laptop's nixstart, or the next deploy from the laptop removes the `B:` share.
- Windows power plan: set sleep to **Never** (Control Panel → Power Options), so the VM and backups stay reachable.
