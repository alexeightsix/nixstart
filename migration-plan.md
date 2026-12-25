# Migration plan: desktop → server (2026-12-25)

The desktop's old OS was wiped and replaced with the **server** (`hosts/server`). Before the wipe, the old NixOS VM (`hosts/vm`) and the audio were backed up. This plan moves the agent sessions, repos and audio to where they belong.

Delete this file when everything is done.

## The disks

| Disk | What | During the install |
| --- | --- | --- |
| WD_BLACK SN770 1 TB, NVMe | the old OS; **becomes the server's system disk** | erased |
| WD Blue SA510 1 TB, SATA | **the backup drive**: btrfs, label `Backup`, UUID `9e0a2469-3e12-4cda-871b-1bb91a782ead` (checked 2026-12-25), laptop backups plus `hosts/desktop-wipe-2026-12-25` | **unplug it** |
| Samsung 850 EVO 250 GB, SATA | blank, no partitions | unplug it |

Unplugging both SATA disks means the installer can only see the NVMe, so no backup can be erased by mistake.

## Progress (2026-12-25, from the Ventoy live ISO)

- [x] **Step 1 done.** `hosts/desktop-wipe-2026-12-25/` checked read-only: `VM/` (18 GB; `nixos.vhdx.zst` 16 GB passes `zstd -t --long=27`, plus `.VMRS.zst`, `.vmcx`, `.vmgs`), `Backup/` (166 files, both git bundles verify, `HANDOFF-2026-12-25.md` present), `Audio/` (31,037 files, 300 sampled files readable). Not compared with Google Drive. Backup disk unmounted afterwards.
- [x] **Steps 2 and 3, install, done.** The SN770 (serial `24143A810661`, which held a Windows clone) was erased with the owner's explicit yes, and `server` was installed on it. Layout: `p1` 1 GB vfat `BOOT`, `p2` btrfs `nixos` (`@ @home @nix @log`). **Deviation from the plan:** the SATA disks were *not* unplugged, at the owner's choice. The Backup disk stayed unmounted and was never written to, and the install targeted `/dev/nvme0n1` after checking its serial.
- [x] **Swap set to 4 GB.** `hosts/server/default.nix` already declared an 8 GiB swapfile at `/var/lib/swapfile`; its size is now `4 * 1024`. `hardware.nix` is back to the generated form, and `nixos-install` was re-run on the existing disk (no formatting). The config evaluates to one swap device of 4096 MiB. Check after boot with `swapon --show`.
- [x] **Secure Boot is off** (the owner confirmed). `hosts/server/{default,hardware,detected}.nix` and this file are committed to `main`.
- [x] **Files migrated from the VM image onto the new disk, from the live ISO** (step 6, partly): `.claude`, `.claude.json`, `.codex`, `.agentsview`, `.config/rex` (the Rex widgets), `.claude-monitor`, `.gemini`, `.gitconfig`, all of `dev/` (repos and worktrees) and `~/.ssh` (keys, `authorized_keys`, `known_hosts`) are in `/home/server`. `.claude`, `.claude.json`, `.codex`, `brief`, `agent-chat.md` and `work` are in `/root`, and root's `known_hosts` is in `/root/.ssh`. Paths were rewritten from `/home/vm` to `/home/server`. A full pristine copy of the VM's home, root, `/etc/nixos` and `/opt` is on the backup drive at `hosts/vm/`. Docker volumes were **not** migrated, and the owner said to delete them.
- [x] **Pushed:** the VM's nixstart commits are on branch `vm-work-2026-12-25` (PR, 21 conflicts with `main` to resolve there). blockwire-framework's 55 local branches are on GitHub, and its `requests/` notes are committed to `main`. `my-app` and `dogfood-app` are backup-only. The a2 bundles were deleted at the owner's request.
- Ignore the missing `dev/agent-widgets` folder. It is not in the VM image, and the owner said to ignore it.

### Left, in order (needs the booted server)

1. **First boot.** Log in as `server` (password `changeme`) and run `shared/password.sh`.
2. **Tailscale.** `sudo tailscale up --ssh --hostname=server`. Put the server's address (`tailscale ip -4`) and host key (`/etc/ssh/ssh_host_ed25519_key.pub`) in `system/services/tailscale.nix`, and push to `main`. Remove the old `vm` machine in the Tailscale admin console.
3. **Check the backup drive** (step 4): `findmnt /mnt/backup`, `ls /mnt/backup/hosts`, then `sudo smbpasswd -a server`.
4. **Back up the server to the backup drive** (step 5): add the daily timer in `hosts/server/backup.nix`, as written in the steps below. Test one run and push to `main`.
5. **Audio to the Mac mini** (step 7, task 4 of the prompt below), from `/mnt/backup/hosts/desktop-wipe-2026-12-25/Audio/`.
6. **Check the migrated state:** `swapon --show` shows one 4 GB `/var/lib/swapfile`. `claude --resume` and `codex resume` open the old sessions in `~/dev/nixstart`. `git -C ~/dev/test/blockwire-framework worktree list` lists the worktrees (about ten `/tmp/...scratchpad` entries are expected to be prunable; `git worktree prune` is optional).

**Gotcha in step 3:** do not pass `/dev/disk/by-id/…` to `install.sh`. It builds partition names as `${DEVICE}p1` for any path containing `nvme`, which is wrong for by-id links (`…-part1`). Pass `/dev/nvme0n1` after checking the serial with `lsblk -dno NAME,SERIAL`. `install.sh` also exits 1 after a successful install, because its last line is `[ $KEEP_HOME -eq 1 ] && echo …`.

## Steps

1. **Before wiping:** check that `hosts/desktop-wipe-2026-12-25/` on the backup drive is complete (VM image about 17 GB, plus `Backup/` and `Audio/`). Google Drive was throttling uploads, so the backup drive is the copy to trust.
2. **Wipe and install NixOS on the NVMe.** Power off, unplug the WD Blue and Samsung SATA cables, and boot the NixOS installer from USB. Use `hosts/server/install-iso.sh /dev/sdX` from any Linux machine, or the NixOS ISO on the Ventoy stick. Connect Ethernet.
3. **Install the server target** (`hosts/server/README.md`):
   ```sh
   lsblk -o NAME,SIZE,MODEL,SERIAL          # only the WD_BLACK SN770 should be listed
   nix-shell -p git
   git clone https://github.com/alexeightsix/nixstart && cd nixstart
   sudo hosts/server/install.sh server /dev/disk/by-id/nvme-WD_BLACK_SN770_1TB_<serial> --dry-run
   sudo hosts/server/install.sh server /dev/disk/by-id/nvme-WD_BLACK_SN770_1TB_<serial>
   ```
   Reboot, log in as `server` (password `changeme`), run `shared/password.sh`, then `sudo tailscale up --ssh --hostname=server`. Put its Tailscale IP and host key in `system/services/tailscale.nix`, commit the generated `hosts/server/hardware.nix` and `detected.nix`, push to main, and apply from the laptop. In the Tailscale admin console, remove the old `vm` machine.
4. **Remount the backup drive.** Power off, plug the WD Blue back in (the Samsung too, or leave it out), and boot. `backup.nix` mounts it by UUID at `/mnt/backup`, with `nofail`. Check with `findmnt /mnt/backup` (btrfs, rw), then `ls /mnt/backup/hosts` (`laptop`, `legacy`, `desktop-wipe-2026-12-25`). Run `sudo smbpasswd -a server` for the read-only share. Never format or repartition this disk.
5. **Back up the server to the backup drive.** Add a daily systemd timer in `hosts/server/backup.nix` that rsyncs `/home/server` and `/root` to `/mnt/backup/hosts/server/`, the way the laptop pushes to `hosts/laptop`. Skip it when `/mnt/backup` isn't mounted (`ConditionPathIsMountPoint`). Exclude caches (`.cache`, `go/pkg`, `.npm`, `node_modules`, `target`), and take a read-only btrfs snapshot after each run so deletions can be undone. Test one run, then push to main.
6. **Migrate files to the server:** the prompt below, tasks 1–3 and 5.
7. **Migrate files to the Mac mini once Tailscale is set up there** (`ssh macmini` works): task 4 of the prompt.

## Prompt

On 2026-12-25 the old OS on my desktop was wiped. Before that, everything was backed up. Read `HANDOFF-2026-12-25.md` first: it's in `Backup/` in both backup locations.

Backups exist in two places, with the same contents:
- Google Drive: `My Drive/Backup/` (VM image, Codex sessions, git bundles, handoff) and `My Drive/Audio/PC-Backup-2026-12-25/`. Drive was rate-limiting uploads at the time, so check that these files really exist in the cloud before relying on them.
- The WD Blue 1 TB btrfs backup disk (it wasn't wiped): `hosts/desktop-wipe-2026-12-25/{VM,Backup,Audio}`. The server mounts it at `/mnt/backup`.

The VM image is `VM/vm/Virtual Hard Disks/nixos.vhdx.zst` (NixOS, saved while running, caches cleaned). Decompress it with `zstd -d --long=27`, then mount it read-only (`qemu-nbd --read-only`, partition 2 is `/`). Don't boot it unless you need to.

Do this:

1. Move the Claude Code and Codex (Linux) state back onto the new **server** (`hosts/server`: NixOS on the desktop's hardware, `root@server` over Tailscale). It replaces the old VM. The VM's user was `vm` (`/home/vm`); the server's is `server` (`/home/server`, uid 1000). The backup drive is mounted at `/mnt/backup` (`hosts/server/backup.nix`), so the image is already local.
   - **Copy from the image:** `/home/vm/.claude/`, `/home/vm/.claude.json`, `/home/vm/.codex/` and `/home/vm/.agentsview/` go to the same places under `/home/server`, owned by `server`. `/home/vm/dev/*` goes to `/home/server/dev/`.
   - **Rewrite paths so sessions resume:** Claude names project folders after the working directory, so rename `~/.claude/projects/-home-vm-*` to `-home-server-*`. Replace `/home/vm` with `/home/server` in `~/.claude.json` (its `projects` keys) and in the `cwd` fields of the session `.jsonl` files (Claude and Codex). Back up the originals first, then check with `claude --resume` and `codex resume` in `~/dev/nixstart`.
   - **root:** if the image has `/root/.claude` and `/root/brief`, copy them to the server's `/root`. The brief bot (`hosts/server/brief.nix`) runs as root from `/root/brief` using root's Claude login. Keep `/root/brief/secrets` mode 700.
   - **Logins:** copying `.credentials.json` and `auth.json` onto the server is fine (same owner), but never put them anywhere shared. If they've expired, ask me to sign in again.
   - **Codex sessions from the old desktop OS** (`Backup/codex-sessions-2026-12-25/`) are a separate history: put them in `/home/server/codex-desktop-sessions/` to browse, not into `~/.codex`.
   - **Docker volumes** in the image's `/var/lib/docker` (blockwire databases, `dogfood_pgdata`): ask me before migrating them.
2. **nixstart** (`/home/vm/dev/nixstart` in the image): list the uncommitted changes and the commits that aren't on GitHub (it was 94 ahead of a stale `origin/main`). Rebase onto current GitHub main and push to **main**. No branches, ever. Main has since dropped everything for the old desktop OS; resolve conflicts in that direction.
3. **blockwire:** find its checkout(s) under `/home/vm/dev` in the image, list uncommitted and unpushed work, then commit and push it to main on GitHub.
4. **Audio goes to the Mac mini** (`ssh macmini` over Tailscale; read `hosts/macmini/README.md` and `home.nix`). Its `~/Audio` is a link to the Google Drive folder `Other computers/My Computer/dev`, which was the old desktop's `Desktop/dev`. It syncs both ways, with Keep Downloaded on. Projects already there (demo1, beat3 Dry, LiveGuitar, Clips, FreeBass, Live Recordings, vicentino-love-you, User Library) don't need copying, but check they're complete against the backup.
   Copy from the backup's `Audio/` (the old home folder's layout):
   - **Into `~/Audio`:** `Desktop/Sessions`, `Desktop/Song Ideas`, `Desktop/Templates`, the loose `Desktop/*.mp3`, `moon-midi.mid`, `Downloads/level-check`, `Documents/Ableton/Live Recordings`, `Documents/Sound Recordings` and `Documents/RipX`. Keep each folder's name, and skip anything already there with the same name and size.
   - **Ableton User Library:** merge `Documents/Ableton/User Library` into the Mac's User Library. Ask Live where it is (Settings → Library).
   - **Presets into each app's own folder on the Mac** (look up each location; don't guess): TONEX tones from `Documents/IK Multimedia`, NAM captures from `Documents/NAM` and `AppData/Roaming/TONE3000`, and the SSD5 kits (`Desktop/moon-ssd5.ssd5kit`, `Desktop/SSD5/ssd5-settings.ssd5kit`). Installers are listed in `hosts/macmini/audio.sh` and `drums.sh`.
   - **Don't** copy `AppData/Roaming/Ableton` (old preferences) or `Documents/Codex`. The latter is agent scratch renders that duplicate `beat3 Dry`.
   Then open a few sets in Live on the Mac and check for missing samples.
5. **a2 repo** (Ableton tooling): `Backup/git-bundles-2026-12-25/a2-all-branches.bundle` holds 238 commits that were never pushed. `a2-lead.bundle` is its nested `.lead` repo (no remote). Ask me where they should live before pushing anything.
6. **Report back:** for each repo, what was uncommitted, what you pushed (commit hashes) and anything you couldn't push. For sessions, how many from each source and where you put them. For audio, what you copied to the Mac and anything missing.

Rules: never rebuild from `/etc/nixos`. Push to main only.
