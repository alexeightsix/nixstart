# Disk migration — Windows to the M.2, NixOS to the SATA SSD

**Written:** 2026-12-20 · **Machine:** MSI PRO B650M-A WIFI, Ryzen 9 7900X
**Audience:** the agent executing this. Read it all before touching a disk.

The workstation currently runs Fedora on its M.2. That install is being
destroyed deliberately. Windows moves from the small SATA SSD onto the M.2 and
grows to fill it; NixOS is then installed onto the SSD Windows vacated, using
`system/machine-studio-desktop.nix` from this repo.

---

## 0. The three disks

Identify by **model string**, never by `/dev/sdX`. Enumeration order is not
stable across boots and you will be on a live USB, where it will differ.

| Today | Model | Size | Holds now | Becomes |
|---|---|---|---|---|
| `nvme0n1` | `WD_BLACK SN770 1TB` | 931.5G | Fedora (btrfs, label `fedora`) | **Windows** |
| `sdb` | `Samsung SSD 850 EVO 250GB` | 232.9G | **Windows** (GPT/UEFI) | **NixOS** |
| `sda` | `WD Blue SA510 2.5 1000GB` | 931.5G | btrfs, label `Backup` | **untouched** |

```bash
lsblk -dno NAME,MODEL,SIZE
NVME=/dev/$(lsblk -dno NAME,MODEL | awk '/SN770/{print $1}')
WIN=/dev/$(lsblk  -dno NAME,MODEL | awk '/850 EVO/{print $1}')
BAK=/dev/$(lsblk  -dno NAME,MODEL | awk '/SA510/{print $1}')
echo "NVME=$NVME WIN=$WIN BAK=$BAK"
```

Check all three are distinct and non-empty before continuing.

Source Windows layout on `sdb`:

```
sdb1   100M  vfat  EFI system partition
sdb2    16M        Microsoft reserved (MSR)
sdb3  231.4G ntfs  Windows — this is what grows
sdb4   918M  ntfs  recovery
```

---

## 1. Hard constraints

1. **Work from the installer USB.** The clone target is the running system's
   disk, and `install.sh` refuses a disk the system is running from anyway.
2. **The `Backup` disk must be unmounted — ideally unplugged — for every
   destructive step.** It holds the only copy of the user's data. See §2.1.
3. **Order is load-bearing.** `sdb` is both the Windows *source* and the NixOS
   *target*. Do not format it until Windows boots from the M.2.
4. **Secure Boot is ON and must be turned off** before installing NixOS — this
   config has no `lanzaboote`. You cannot change firmware settings yourself;
   ask.
5. **Firmware POST takes 3m29s** (DDR5 training). Every reboot here is slow.
   Enabling *Memory Context Restore* in BIOS cuts it to ~20s.

---

## 2. Phase 0 — verify the backups

Backed up and verified on 2026-12-20 to `Backup:/legacy/home/alex/`:

| | size |
|---|---|
| `dev` (includes `dev/incus`, moved from `~/incus`) | 106G |
| `Downloads` | 11G |
| `.ssh` | 164K, 14 files, mode 700 |

Verify **read-only** from the USB:

```bash
mkdir -p /mnt/bak && mount -o ro "${BAK}1" /mnt/bak
du -sh /mnt/bak/legacy/home/alex/{dev,Downloads,.ssh}
ls /mnt/bak/legacy/home/alex/dev     # 12 entries, incl. incus
cd /mnt/bak/legacy/home/alex/dev && find . -type f | shuf -n 200 |
  while read -r f; do [ -r "$f" ] || echo "UNREADABLE: $f"; done
```

> A note on why `legacy/` exists. The old Fedora box ran
> `kickstart/scripts/backup.sh` from root's crontab every 30 minutes: a
> full-system `rsync --delete /` onto this disk. Anything on it that was not
> also on `/` got deleted on the next run — which is exactly what happened to
> an earlier copy of these backups. The cron is disabled now, but if you ever
> boot that Fedora install again, check it is still disabled before writing
> anything here. The disk also still holds that old whole-system image at its
> root; `legacy/` is deliberately separate from it.

**Confirm with the user** what else matters before wiping: GPG keys,
`~/.config/sync-dev/`, browser profiles, shell history, `~/.local/share` app
state. The backup was scoped to the three trees above and nothing else.

> Do not pass this gate without explicit confirmation.

### 2.1 Unmount the backup disk — mandatory gate

```bash
umount /mnt/bak
mount | grep -i "$BAK" && { echo "STILL MOUNTED — STOP"; exit 1; }
lsblk -no MOUNTPOINT "$BAK" | grep -q . && { echo "PARTITION MOUNTED — STOP"; exit 1; }
echo "backup disk clear"
```

**Prefer physically unplugging the SA510** before the clone. A raw `dd` onto a
whole disk cannot hit a disk that is not connected. Reconnect it for §5.

Re-run this immediately before every `dd` / `wipefs` / `sgdisk` /
`install.sh`.

---

## 3. Phase 1 — clone Windows onto the M.2

Boot a live USB with `gdisk`, `ntfs-3g`, `ntfsprogs`. Everything unmounted.

### 3.1 Copy the disk

A whole-disk `dd` preserves the GPT, ESP, MSR and the partition GUIDs the
Windows BCD references, so the clone boots without BCD surgery.

```bash
mount | grep -i "$BAK" && { echo "backup disk mounted — STOP"; exit 1; }
lsblk -dno MODEL "$NVME" | grep -q SN770     || { echo "target not the SN770 — STOP"; exit 1; }
lsblk -dno MODEL "$WIN"  | grep -q "850 EVO" || { echo "source not the 850 EVO — STOP"; exit 1; }

wipefs -a "$NVME"
dd if="$WIN" of="$NVME" bs=64M status=progress conv=fsync
sync
```

### 3.2 Repair the secondary GPT

The copied GPT is sized for a 232.9G disk. On a 931.5G one the backup header
is in the wrong place and the disk reads as damaged.

```bash
sgdisk -e "$NVME"
partprobe "$NVME"
sgdisk -v "$NVME"      # expect: no problems found
lsblk "$NVME"          # p1 100M, p2 16M, p3 231.4G, p4 918M
```

### 3.3 First Windows boot — one disk only

**Disconnect `sdb`, or disable its SATA port in BIOS**, before booting the
clone. Both disks otherwise carry identical GPT GUIDs and firmware can pick
either. This is preferable to `sgdisk -G`, which would give the clone fresh
GUIDs but can invalidate the BCD's device references.

- Boot. Confirm Windows reaches the desktop and shows the right disk in Disk
  Management.
- **Gate:** if it does not boot, stop. `sdb` is still an intact Windows and is
  the fallback. Do not continue.

### 3.4 Grow C: to fill the M.2

In Windows: Disk Management → right-click C: → **Extend Volume**.

The 918M recovery partition sits after `p3` and blocks the extend. Either
delete it in `diskpart` and let Windows recreate it (`reagentc /info`,
`reagentc /disable`, delete, extend, `reagentc /enable`), or move it to the
end of the disk with `gparted` from the USB first.

Verify: C: ~925G, `chkdsk C: /scan` clean, still boots.

---

## 4. Phase 2 — install NixOS onto the SSD

Only once Windows boots reliably from the M.2 **and the user confirms it**.
Reconnect `sdb`, boot the USB again.

```bash
nix-shell -p git
git clone https://github.com/alexeightsix/nixstart
cd nixstart
sudo scripts/install/install.sh "$WIN" --swap 32G --dry-run   # read the plan
sudo scripts/install/install.sh "$WIN" --swap 32G
```

The machine is detected from DMI and printed first — on this board it resolves
to `studio-desktop`. Pass it explicitly (`install.sh studio-desktop "$WIN"`) to be certain.

Do **not** pass `--luks`: that is the laptop's choice.

`install.sh` partitions, formats btrfs with `@ @home @nix @log`, writes
`system/hardware/hw-studio-desktop.nix` and `filesystems-studio-desktop.nix`, adds the
import, and runs `nixos-install --flake .#studio-desktop`.

---

## 5. Phase 3 — verify, restore, push

1. Boot NixOS. Check network, i3, and both outputs at the modes in
   `system/machine-studio-desktop.nix`: `DisplayPort-1` 3840x2160@30 at `0x0`,
   `HDMI-A-0` 1920x1080@60 at `3840x0`.
2. Reconnect the backup disk and restore:
   ```bash
   mount /dev/disk/by-label/Backup /mnt/bak
   rsync -aHAX --info=progress2 /mnt/bak/legacy/home/alex/dev/       ~/dev/
   rsync -aHAX --info=progress2 /mnt/bak/legacy/home/alex/Downloads/ ~/Downloads/
   rsync -aHAX --info=progress2 /mnt/bak/legacy/home/alex/.ssh/      ~/.ssh/
   chmod 700 ~/.ssh && chmod 600 ~/.ssh/id_*
   ```
3. Confirm the boot menu offers Windows as well as NixOS. If not, use the
   firmware boot menu or add an entry pointing at the M.2 ESP.
4. **Commit and push** the generated `hw-studio-desktop.nix` and
   `filesystems-studio-desktop.nix` — see `AGENT-PROMPT.md`.
5. Only once both OSes boot and the restore is verified may the `Backup` disk
   be reused. Confirm with the user first.

---

## 6. Rollback

| Fails at | Fallback |
|---|---|
| clone, or Windows will not boot from the M.2 | `sdb` is still a bootable Windows — this is why it is not touched until §4 |
| NixOS install | Windows on the M.2 is unaffected; retry |
| data | `Backup:/legacy/home/alex/` |

**The one irreversible moment is §4**, when `sdb` is formatted and the
original Windows is gone. Everything before it is recoverable. Get explicit
sign-off there.
