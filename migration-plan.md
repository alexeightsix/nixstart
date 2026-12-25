# Migration plan: desktop → server (2026-12-25)

The desktop's old OS was wiped and replaced with the **server** (`hosts/server`). This plan tracks what is still left of moving the agent sessions, repos and audio to where they belong. Finished steps are removed from this file; `git log -- migration-plan.md` has them.

Delete this file when everything under "Left" is done.

## Where things are now

| Disk | What it is now |
| --- | --- |
| WD_BLACK SN770 1 TB, NVMe (serial `24143A810661`) | **the server's system disk.** `p1` 1 GB vfat `BOOT`, `p2` btrfs `nixos` (`@ @home @nix @log`), no swap partition (a 4 GB swapfile instead). |
| WD Blue SA510 1 TB, SATA | **the backup drive**, at `/mnt/backup`: btrfs, label `Backup`, UUID `9e0a2469-3e12-4cda-871b-1bb91a782ead`. Never format or repartition it. Holds the laptop backups (`hosts/xps`), `hosts/legacy`, `hosts/desktop-wipe-2026-12-25/{Backup,Audio}`, `hosts/vm/` (below) and the server's own daily backups (`hosts/server`, `hosts/server/backup.nix`). Shared read-only as `smb://server/backup`. |
| Samsung 850 EVO 250 GB, SATA | **shared scratch disk**, at `/mnt/samsung`: exFAT (GPT, one partition, label `SAMSUNG`, UUID `6FFE-DE22`), so it also works plugged into the Mac. Shared read-write as `smb://server/samsung` (`hosts/server/samsung.nix`); the Mac mounts it at login (`hosts/studio/samsung.nix`). Not backed up. |

Both Samba shares are Tailscale-only, with the login `server` (password set with `sudo smbpasswd -a server`).

What the backup drive holds under `hosts/`:

- `hosts/vm/{home-vm,root,etc-nixos,opt}`: a complete copy of the old NixOS VM's home, root, `/etc/nixos` and `/opt`, with every `.git` directory and worktree. Skips only `.cache` and `.npm`. **This is the pristine original**; the paths in it still say `/home/vm`.
- `hosts/desktop-wipe-2026-12-25/Backup`: `HANDOFF-2026-12-25.md`, `NEXT-AGENT-PROMPT.md`, the old Windows Codex sessions (`codex-sessions-2026-12-25/`) and some old photos and zips.
- `hosts/desktop-wipe-2026-12-25/Audio`: the audio from the old Windows desktop (31,037 files).

**Deleted, on purpose, at the owner's request:** the VM disk image and its config (`hosts/desktop-wipe-2026-12-25/VM/`, including the docker volumes), and the a2 git bundles. They cannot be restored from this drive.

## Resuming the old sessions on the server

- **Claude Code** (`claude-code` is in `hosts/server/tools.nix`). Sessions are listed per working folder, so `cd` into the project first, then `claude --resume`. The 13 migrated project folders in `~/.claude/projects/` map to these directories under `/home/server`: `~` itself, `dev/nixstart`, `dev/nixstart` subfolders (agent-roles, blockwire-workspace, bookmarks, compose-logs, wtf), `dev/test`, `dev/test/blockwire-framework` (plus its `.claude/worktrees/release` worktree) and `dev/test/my-app`. Two have no folder on disk: `dev/agent-widgets` and `dev/test/roles-demo-tmp` (not in the VM image, ignore them).
- **Login.** The Claude login may need doing again. It was not confirmed that a login file came across (`~/.claude/.credentials.json`), and expired logins are likely. Ask the owner to sign in. Never put credentials anywhere shared.
- **Root's sessions** (for the brief bot) are in `/root/.claude` and resume from `/root/brief`.
- **Codex** is installed, but the VM had no Codex sessions, so there is nothing to resume. There is no Codex login; run `codex login` if you want Codex.
- **Not rewritten:** the `.agentsview` databases still contain `/home/vm` paths, and conversation text inside the sessions still mentions `/home/vm`. Resuming works from the `cwd` fields, which were rewritten (223 session files).
- **The old Windows Codex history** is separate, in `/home/server/codex-desktop-sessions/`.
- **Original copy:** if a session looks wrong, the untouched originals (with `/home/vm` paths) are in `hosts/vm/home-vm/` on the backup drive.

## Left

Run these on the booted server, in order.

1. **Apply on the laptop.** `agent-apply`: it becomes `xps`, and its `ssh server` and `backup-dev` use the new address and host key. Then remove the `/mnt/backup/hosts/laptop` link on the server. Remove the stale `minivm` machine in the Tailscale admin console. (The Mac is applied as `studio`.)
2. **The Samsung share on the Mac.** The Finder login is saved and `/Volumes/samsung` is mounted, with the `mount-samsung` agent loaded. Left: check that it comes back by itself after a logout (errors go to `/tmp/mount-samsung.log`).
3. **Resolve PR #1.** nixstart's `vm-work-2026-12-25` branch (the VM's 94 commits, https://github.com/alexeightsix/nixstart/pull/1) conflicts with `main` in 21 files, mostly `shared/dotfiles/rex/agent-widgets/`, plus `README.md`, `hosts/server/tools.nix` and `hosts/server/usage-tools.nix`. Resolve them in the PR.
4. **The server's GitHub key.** Repos push over SSH, but `~/.ssh/id_ed25519.pub` isn't on GitHub yet; until it is, push with the `https://` URL (gh is logged in). blockwire's `feat/settings-core` local draft `7044ae42` was left unpushed on purpose (GitHub has the newer `c380007c`).
5. **Audio on the Mac mini: what is left.** Everything listed here before was copied from `hosts/desktop-wipe-2026-12-25/Audio/` and checked by size, without overwriting anything. The projects already in `~/Audio` matched the backup exactly. Where things went: the folders and loose files into `~/Audio`; the User Library into Live's, `~/Music/Ableton/User Library` (Settings → Library); the SSD5 kits into `~/DAW/SSD5Library/DrumKitPresets/User.lib` (SSD5's `pathToLibrary`); TONE3000's `LocalModels` and `Presets` into `~/Library/Application Support/TONE3000`; `Documents/NAM` into `~/Documents/NAM` (the NAM plugin has no folder of its own).
   - **TONEX:** restore the MESA/Boogie Reference purchase in IK Product Manager. The Mac's library lacks its 69 tone models; every tone of your own is already there. 51 presets in `~/Documents/IK Multimedia/TONEX/Library/Presets` differ in size from the Windows ones (probably another TONEX version), so they were left alone.
   - **SSD5:** `test.ssd5kit` (from the old `SSD5Library\DrumKitPresets\User.lib`) is not in the backup.
   - **Live:** open a few sets and check for missing samples. A scan of the 31 sets found no missing audio files, only references to Live's own devices.
6. **Report back:** for each repo, what was uncommitted, what you pushed (commit hashes) and anything you couldn't push. For audio, what you copied to the Mac and anything missing.

**Gotcha for `install.sh`** (reinstalling the server): do not pass `/dev/disk/by-id/…`. It names partitions `${DEVICE}p1` for any path containing `nvme`, which is wrong for by-id links (`…-part1`). Pass `/dev/nvme0n1` after checking the serial with `lsblk -dno NAME,SERIAL`. It also exits 1 after a successful install, because its last line is `[ $KEEP_HOME -eq 1 ] && echo …`.

Rules: never rebuild from `/etc/nixos`. Push to `main`. The one exception is `vm-work-2026-12-25`, a branch made at the owner's request so its conflicts can be resolved in PR #1.
