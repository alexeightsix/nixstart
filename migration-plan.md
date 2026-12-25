# Migration plan: desktop → server (2026-12-25)

The desktop's old OS was wiped and replaced with the **server** (`hosts/server`). This plan tracks moving the agent sessions, repos and audio to where they belong. The install and most of the file migration are **done**; what is left needs the booted server (and the Mac mini).

Delete this file when everything under "Left" is done.

## Where things are now

| Disk | What it is now |
| --- | --- |
| WD_BLACK SN770 1 TB, NVMe (serial `24143A810661`) | **the server's system disk.** `p1` 1 GB vfat `BOOT`, `p2` btrfs `nixos` (`@ @home @nix @log`), no swap partition. It was a Windows clone and was erased with the owner's yes. |
| WD Blue SA510 1 TB, SATA | **the backup drive**: btrfs, label `Backup`, UUID `9e0a2469-3e12-4cda-871b-1bb91a782ead`. Never format or repartition it. Holds the laptop backups, `hosts/legacy`, `hosts/desktop-wipe-2026-12-25/{Backup,Audio}` and `hosts/vm/` (below). |
| Samsung 850 EVO 250 GB, SATA | blank, no partitions. |

What the backup drive holds under `hosts/`:

- `hosts/vm/{home-vm,root,etc-nixos,opt}`: a complete copy of the old NixOS VM's home, root, `/etc/nixos` and `/opt`, with every `.git` directory and worktree. Skips only `.cache` and `.npm`. File counts matched the source (207,128 home, 2,779 root). **This is the pristine original**; the paths in it still say `/home/vm`.
- `hosts/desktop-wipe-2026-12-25/Backup`: `HANDOFF-2026-12-25.md`, `NEXT-AGENT-PROMPT.md`, the old Windows Codex sessions (`codex-sessions-2026-12-25/`) and some old photos and zips.
- `hosts/desktop-wipe-2026-12-25/Audio`: the audio from the old Windows desktop (31,037 files).

**Deleted, on purpose, at the owner's request:** the VM disk image and its config (`hosts/desktop-wipe-2026-12-25/VM/`, including the docker volumes), and the a2 git bundles. They cannot be restored from this drive.

## Done (2026-12-25, from the Ventoy live ISO)

- **Backup checked** read-only before anything was erased. (Not compared with the Google Drive copies.)
- **Server installed** on the SN770 from the live ISO: `install.sh server /dev/nvme0n1`, then `nixos-install --flake .#server`. Deviation from the original plan: the SATA disks stayed plugged in (the Backup disk stayed unmounted and was not written to during the install).
- **Swap is 4 GB**: `hosts/server/default.nix` declares one `/var/lib/swapfile` of `4 * 1024` MiB. Not yet checked on a running system.
- **Secure Boot is off** (the owner confirmed). The "Linux Boot Manager" entry is first in the boot order.
- **Config committed to `main`:** `hosts/server/{default,hardware,detected}.nix`.
- **Files copied onto the new disk:**
  - `/home/server`: `.claude`, `.claude.json`, `.codex`, `.agentsview`, `.config/rex` (the Rex widgets), `.claude-monitor`, `.gemini`, `.gitconfig`, `.ssh` (the VM's keypair, `authorized_keys`, `known_hosts`) and all of `dev/` (repos and worktrees).
  - `/root`: `.claude`, `.claude.json`, `.codex`, `brief` (its `secrets` stays mode 700), `agent-chat.md`, `work`, and `.ssh/known_hosts` (root has no keys of its own).
  - Paths were rewritten from `/home/vm` to `/home/server`: 13 `~/.claude/projects/` folders renamed, 223 session `.jsonl` `cwd` fields, `.claude.json` and the Rex config. The `.agentsview` databases and the conversation text inside the sessions were **not** rewritten.
  - **Not copied:** `gh` and `rclone` logins, caches, and the docker volumes.
- **Git:**
  - nixstart: the VM's 94 commits are on branch **`vm-work-2026-12-25`**, PR https://github.com/alexeightsix/nixstart/pull/1. It conflicts with `main` (21 files, mostly `shared/dotfiles/rex/agent-widgets/`, plus `README.md`, `hosts/server/tools.nix`, `hosts/server/usage-tools.nix`). **The conflicts are to be resolved in the PR.**
  - blockwire-framework (private): all 55 local branches pushed (GitHub has 66), and `requests/` committed to `main` (`661092b8`).
  - `my-app` and `dogfood-app` are **backup-only** at the owner's choice.
- Ignore the missing `dev/agent-widgets` and `dev/test/roles-demo-tmp` folders. They were not in the VM image, and the owner said to ignore them.

**Gotcha for `install.sh`:** do not pass `/dev/disk/by-id/…`. It names partitions `${DEVICE}p1` for any path containing `nvme`, which is wrong for by-id links (`…-part1`). Pass `/dev/nvme0n1` after checking the serial with `lsblk -dno NAME,SERIAL`. It also exits 1 after a successful install, because its last line is `[ $KEEP_HOME -eq 1 ] && echo …`.

## Resuming the old sessions on the server

Not tested yet. The server had not booted when this was written.

- **Claude Code** (`claude-code` is in `hosts/server/tools.nix`). Sessions are listed per working folder, so `cd` into the project first, then `claude --resume`. The 13 migrated project folders in `~/.claude/projects/` map to these directories under `/home/server`: `~` itself, `dev/nixstart`, `dev/nixstart` subfolders (agent-roles, blockwire-workspace, bookmarks, compose-logs, wtf), `dev/test`, `dev/test/blockwire-framework` (plus its `.claude/worktrees/release` worktree) and `dev/test/my-app`. Two have no folder on disk: `dev/agent-widgets` and `dev/test/roles-demo-tmp` (not in the VM image, ignore them).
- **Login.** The Claude login may need doing again. It was not confirmed that a login file came across (`~/.claude/.credentials.json`), and expired logins are likely. Ask the owner to sign in. Never put credentials anywhere shared.
- **Root's sessions** (for the brief bot) are in `/root/.claude` and resume from `/root/brief`.
- **Codex** was not found in the server's system packages, so install it before `codex resume`. The migrated Codex sessions are already in `~/.codex`.
- **Not rewritten:** the `.agentsview` databases still contain `/home/vm` paths, and conversation text inside the sessions still mentions `/home/vm`. Resuming works from the `cwd` fields, which were rewritten (223 session files).
- **The old Windows Codex history** is separate: see "Left" item 6.
- **Original copy:** if a session looks wrong, the untouched originals (with `/home/vm` paths) are in `hosts/vm/home-vm/` on the backup drive.

## Left

Run these on the booted server, in order.

1. **First boot.** Log in as `server` (password `changeme`) and run `shared/password.sh`.
2. **Tailscale.** `sudo tailscale up --ssh --hostname=server`. Put the server's address (`tailscale ip -4`) and host key (`/etc/ssh/ssh_host_ed25519_key.pub`) in `system/services/tailscale.nix`, commit, and apply from the laptop (`nixos-rebuild switch --flake ~/nixstart#server --target-host root@server`). Remove the old `vm` machine in the Tailscale admin console.
3. **Check the backup drive.** `backup.nix` mounts it by UUID at `/mnt/backup` (`nofail`). Check `findmnt /mnt/backup` (btrfs, rw), `ls /mnt/backup/hosts`, then `sudo smbpasswd -a server` for the read-only share.
4. **Back up the server to the backup drive.** Add a daily systemd timer in `hosts/server/backup.nix` that rsyncs `/home/server` and `/root` to `/mnt/backup/hosts/server/`, the way the laptop pushes to `hosts/laptop`. Skip it when `/mnt/backup` isn't mounted (`ConditionPathIsMountPoint`). Exclude caches (`.cache`, `go/pkg`, `.npm`, `node_modules`, `target`), and take a read-only btrfs snapshot after each run so deletions can be undone. Test one run.
5. **Check the migrated state.**
   - `swapon --show` lists one 4 GB `/var/lib/swapfile`.
   - `claude --resume` opens the old sessions in `~/dev/nixstart` (`claude-code` is in `hosts/server/tools.nix`). `codex` was **not** found in the server's system packages, so `codex resume` needs it installed first (the sessions are already in `~/.codex`).
   - `git -C ~/dev/test/blockwire-framework worktree list` lists the worktrees. About ten `/tmp/…/scratchpad` entries are expected to be prunable (`git worktree prune` is optional).
   - If the Claude or Codex logins have expired, ask the owner to sign in again. Never put credentials anywhere shared.
6. **Old Windows Codex sessions.** Copy `/mnt/backup/hosts/desktop-wipe-2026-12-25/Backup/codex-sessions-2026-12-25/` to `/home/server/codex-desktop-sessions/` to browse. It is a separate history, so do not merge it into `~/.codex`.
7. **Unpushed work.** The blockwire worktrees have uncommitted files (2 to 22 per checkout; they are on the server disk and in `hosts/vm/`). Ask the owner before committing or pushing them.
8. **Audio to the Mac mini** (once Tailscale is set up there: `ssh macmini`). Read `hosts/macmini/README.md` and `home.nix`. Its `~/Audio` is a link to the Google Drive folder `Other computers/My Computer/dev`, which was the old desktop's `Desktop/dev`; it syncs both ways, with Keep Downloaded on. Projects already there (demo1, beat3 Dry, LiveGuitar, Clips, FreeBass, Live Recordings, vicentino-love-you, User Library) don't need copying, but check they're complete against the backup. Copy from `hosts/desktop-wipe-2026-12-25/Audio/` (the old home folder's layout):
   - **Into `~/Audio`:** `Desktop/Sessions`, `Desktop/Song Ideas`, `Desktop/Templates`, the loose `Desktop/*.mp3`, `moon-midi.mid`, `Downloads/level-check`, `Documents/Ableton/Live Recordings`, `Documents/Sound Recordings` and `Documents/RipX`. Keep each folder's name, and skip anything already there with the same name and size.
   - **Ableton User Library:** merge `Documents/Ableton/User Library` into the Mac's User Library. Ask Live where it is (Settings → Library).
   - **Presets into each app's own folder on the Mac** (look up each location; don't guess): TONEX tones from `Documents/IK Multimedia`, NAM captures from `Documents/NAM` and `AppData/Roaming/TONE3000`, and the SSD5 kits (`Desktop/moon-ssd5.ssd5kit`, `Desktop/SSD5/ssd5-settings.ssd5kit`). Installers are listed in `hosts/macmini/audio.sh` and `drums.sh`.
   - **Don't** copy `AppData/Roaming/Ableton` (old preferences) or `Documents/Codex` (agent scratch renders that duplicate `beat3 Dry`).
   - Then open a few sets in Live on the Mac and check for missing samples.
9. **Report back:** for each repo, what was uncommitted, what you pushed (commit hashes) and anything you couldn't push. For sessions, how many from each source and where you put them. For audio, what you copied to the Mac and anything missing.

Rules: never rebuild from `/etc/nixos`. Push to `main`. The one exception is `vm-work-2026-12-25`, a branch made at the owner's request so its conflicts can be resolved in PR #1.
