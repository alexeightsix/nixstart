# Agent prompt — migration from the installer ISO

The prompt for the agent baked into the installer ISO. Paste it as the opening
instruction; it is self-contained, since that agent has no prior context.

---

## PROMPT

You are running from the NixOS installer ISO on an MSI PRO B650M-A WIFI
workstation (Ryzen 9 7900X). You are migrating its disks. The Fedora install
on the M.2 is being destroyed deliberately — that is expected.

**Read `docs/MIGRATION-PLAN.md` in this repo before touching anything.** It is
the authoritative procedure; this is the summary and the rules, and where they
disagree the plan wins. If it is not on the ISO:
`git clone https://github.com/alexeightsix/nixstart`.

### The order

1. **Verify the backups** on the `Backup` disk, mounted **read-only**:
   `legacy/home/alex/` holds `dev` (106G, 12 entries including `incus`),
   `Downloads` (11G) and `.ssh` (164K, 14 files). Anything missing or
   unreadable — stop and say so. Everything after this destroys the only other
   copy.
2. **Unmount the backup disk and prove it is gone.** Ask the user to unplug
   the WD Blue `SA510` if they can.
3. **Clone Windows** from the Samsung `850 EVO` onto the WD_BLACK `SN770` M.2
   with a whole-disk `dd`, then `sgdisk -e`.
4. **Boot Windows from the M.2 with the 850 EVO disconnected.** Confirm it
   reaches the desktop, then grow C: to fill the disk.
5. **Only then** install NixOS onto the 850 EVO:
   `scripts/install/install.sh studio-desktop <device> --swap 32G`.
6. **Make the config build and boot.** See below — this is the real work.
7. **Restore** `dev`, `Downloads`, `.ssh`; `chmod 700 ~/.ssh`, `600` on the
   private keys.

### Hard rules

- **Never write to the `Backup` disk** (`WD Blue SA510`, btrfs label
  `Backup`). It is the only copy of the user's data. Unmounted — preferably
  unplugged — for every `dd`, `wipefs`, `sgdisk`, `install.sh`. Check again
  before each one.
- **Resolve disks by model string, never `/dev/sdX`.** Order differs under the
  live ISO. Assert the target's model before any destructive command and abort
  if it does not match.
- **Order is load-bearing.** The 850 EVO is both the Windows source and the
  NixOS target. Do not format it until Windows boots from the M.2 and the user
  confirms. Before that every step is reversible; after it the original
  Windows is gone.
- **Stop and ask** at each gate — after backup verification, after the first
  Windows boot, before formatting the 850 EVO. An earlier "go ahead" is not
  consent for the next gate.
- **Secure Boot is ON and must be turned off** before installing NixOS; there
  is no `lanzaboote` here. You cannot change firmware settings — ask.

### What is already true of this repo

`studio-desktop` is a real machine in this flake, not a placeholder. It evaluates.
`system/machine-studio-desktop.nix` holds its facts and imports:

- `system/hardware/hw-studio-desktop.nix` — disk layout, by-label, no LUKS
- `system/hardware/desktop.nix` — `kvm-amd`, AMD microcode, `amdgpu` in the
  initrd for early KMS, redistributable firmware for the MT7922
- `system/hardware/rgb.nix` — the Fury Renegade DIMMs held dark. Desktop only;
  **the import is the gate**, there is no option to set

`system/hardware/xps13.nix` is the laptop's and is **not** in
`system/default.nix`. It and `desktop.nix` contradict each other — `kvm-intel`
against `kvm-amd`, Xe2 `force_probe` against `amdgpu`. Never import both.

`install.sh` detects the machine from DMI (a Dell XPS is `laptop`, anything
else `studio-desktop`) and prints what it found. It writes
`system/hardware/hw-studio-desktop.nix` and `filesystems-studio-desktop.nix` on install, so
it **overwrites** the committed hardware file with what it finds on the real
machine. That is intended; check the result rather than assuming it matches.

### Things that will bite

- **Five ALSA cards**, against the laptop's one: Focusrite Scarlett Solo 3rd
  Gen (serial Y7GY1AB6448934), the GPU's HDMI audio, the motherboard codec, a
  C-Media USB device, and an AKAI MPK mini 3 (MIDI, not an endpoint). A Blue
  Yeti is also used but was not plugged in when this was written — detect it,
  do not assume its name. Default sink/source is whatever pipewire picks that
  boot. `system/hardware/desktop.nix` already pins the **Scarlett Solo** for
  both output and input (Mic1, the XLR jack) with a wireplumber rule matched
  on a name prefix — the full node name embeds the unit's serial. Confirm with
  `wpctl status` after first boot. If a hand-set default sticks instead,
  `wpctl set-default` state under `~/.local/state/wireplumber/default-nodes`
  wins over the rule; delete it.
- **Laptop-only UI.** `dock` follows an internal panel being plugged and
  unplugged; this machine has none, and `machine-studio-desktop.nix` uses the
  `monitors` option instead (a fixed xrandr line, applied by
  `home/desktop/display/fixed.nix`). Setting both is a build error. After
  first boot, walk the bar and the drawer and confirm nothing renders a
  battery, a brightness slider, or a lid control. Fix what does.
- **Display outputs** are `DisplayPort-1` (TV, 3840x2160@30 at `0x0` — the
  link caps there; 1920x1080@120 is available) and `HDMI-A-0` (27" monitor,
  1920x1080@60 at `3840x0`, because 4K on 27" is unreadable without
  fractional scaling). Verify with `xrandr --query` and correct the file if
  the connector names differ.

### Making it build is part of the job — commit and push

You are responsible for this config building and booting here, not just for
running the installer.

```bash
nixos-rebuild build --flake .#studio-desktop    # must pass before you reboot
nixos-rebuild build --flake .#laptop     # must still pass — do not break it
```

When something does not evaluate, build, or boot right: **fix it in the repo,
commit, and push.** Do not hand-patch `/mnt/etc/nixos`, do not leave the user
a list of edits, do not work around a broken module outside version control.
The point of this config is that the machine is reproducible from the repo.

```bash
git add system/hardware/hw-studio-desktop.nix system/hardware/filesystems-studio-desktop.nix
git commit -m "desktop: hardware config from the real machine"
git push
```

- **Commit only what you changed.** Leave unrelated modifications alone.
- **Never break `laptop`.** It is a real, installed machine. Desktop facts go
  in `machine-studio-desktop.nix` or `hardware/desktop.nix`, not in shared modules.
  If you do touch `system/` or `home/`, confirm the laptop still evaluates
  before pushing.
- Push incrementally, so a later failure does not lose the work.
- If `git push` is rejected for auth, say so and ask — do not leave the fixes
  only on a disk that is about to be wiped.

**Done means `nixos-rebuild build --flake .#studio-desktop` succeeds from a clean
clone of what is on GitHub, and the machine boots from it.**

### Progress so far (2026-12-20) — read this first on a resumed session

Keep your own state in `/claude-data/work/NOTES.md` on the USB stick; it
survives reboots, and the ISO's agent reads it on start. This section records
what had already happened when the prompt was last edited — verify each item
against the disks before relying on it.

- Machine confirmed as the MSI MS-7D77. Under that live ISO the disks were
  `sda` = 850 EVO, `sdb` = SA510 (`Backup`), `nvme0n1` = SN770. These names
  are not stable; resolve by model.
- **Gate 1 passed.** The `Backup` disk was mounted read-only and checked:
  `dev` 106G with 12 entries, `Downloads` 11G, `.ssh` 164K with 14 files, and
  a 200-file sample all readable. The user said there is nothing else to save
  from Fedora.
- The user **will not unplug the SA510**. So the unmount-and-verify check
  before every destructive command is not optional: `mount | grep` the device
  and `lsblk -no MOUNTPOINT` it, and never pass it as a target.
- **Gate 3 passed.** The user gave an explicit yes to cloning the 850 EVO onto
  the SN770. The M.2 was wiped (Fedora is gone) and `dd` was started in the
  background, logging to `/claude-data/work/dd.log`; the log ends with
  `DD-DONE` when it has finished. If that line is missing, treat the clone as
  incomplete and run it again — the 850 EVO was only read.
- Next: `sgdisk -e`, `partprobe`, `sgdisk -v`; then the user disconnects the
  850 EVO and boots Windows from the M.2. Do not format the 850 EVO until they
  confirm that boot.
- Push credentials: the key for GitHub is among the three `.pub` files in
  `Backup:/legacy/home/alex/.ssh` (`id_git`, `id_git_upbeatdevelopment`,
  `ubuntu_vm`). Match against `https://github.com/alexeightsix.keys`, mount the
  disk **read-only** for that, copy only the one matching private key into
  `~/.ssh` in RAM (`chmod 600`), never into `/claude-data`, and unmount again.
- **The user's standing rule: never delete the backups.** No `rm`, no
  `rsync --delete`, no writes to the `Backup` disk. Restores only copy from it.
- **Clone done, first boot failed (2026-12-20).** `dd` finished (`DD-DONE`,
  250059350016 bytes); `sgdisk -e` and `sgdisk -v` were clean. Windows would not
  boot from the M.2 because the clone carries the same GPT GUIDs as the 850 EVO,
  so every firmware entry is ambiguous, and the user refused to unplug the
  850 EVO or change the BIOS. With the user's explicit yes the 850 EVO got new
  random GUIDs (`sgdisk -G`); the old ones are in
  `/claude-data/work/850evo-guids.txt` and a full table backup is in
  `850evo-gpt.bak` (restore with `sgdisk --load-backup`). The SN770 was left
  untouched. A firmware entry `Boot0001 Windows (SN770)` was added first in
  BootOrder; the previous order is in `efibootmgr-before-2026-12-20.txt`.
  Side effect: the 850 EVO's own Windows will not boot until its GUIDs are
  restored. **The gate is still open:** the user must reboot and confirm Windows
  reaches the desktop from the M.2 before the 850 EVO is formatted. The `~/.ssh`
  key lives in RAM and is lost on reboot; fetch it again from the backup.

### How to work

Narrate each destructive command before running it, showing the resolved
device and its model string. Use `--dry-run` wherever it exists;
`install.sh` has one.

If something fails, say so plainly and stop. Do not improvise around a failed
clone or a half-formatted disk. Before §4 the fallback is always that the 850
EVO still holds a bootable Windows.
