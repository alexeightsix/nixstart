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
- **Swap is 4 GB**: `hosts/server/default.nix` declares one `/var/lib/swapfile` of `4 * 1024` MiB; `swapon --show` confirmed it on the running server.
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

## Done (2026-12-25, on the booted server)

- **Backup drive** is mounted at `/mnt/backup` (btrfs, rw) and holds `hosts/{desktop-wipe-2026-12-25,laptop,legacy,vm}`.
- **The server backs itself up** (`hosts/server/backup.nix`): `backup-server.timer` runs daily. It mirrors `/home/server` and `/root` into the subvolume `hosts/server/current`, then takes a read-only snapshot in `hosts/server/snapshots/`, keeping the last 30. The first run made `2026-12-25T193652Z` (3.7 GB home, 59 MB root).
- **Codex** is in `hosts/server/tools.nix`.
- **Tailscale** is up, with Tailscale SSH: `server`, `100.112.239.6`. Its address and host key are pinned in `system/services/tailscale.nix`.
- **Machines renamed** to match their Tailscale names: the laptop is `xps` (`hosts/xps`, `nixosConfigurations.xps`) and the Mac mini is `studio` (`hosts/studio`, `darwinConfigurations.studio`). Updated: `ssh` aliases, `healthcheck`, the `creds` hub address and the Rex client label. The laptop's backups on the drive moved to `hosts/xps`. `hosts/laptop` is a link to it until the laptop runs the new config.
- **blockwire's uncommitted work is pushed**, each worktree's as one WIP commit on its own branch (the owner's choice; not main): `feat/block-call` `62dab4aa`, `feat/resources-m2` `bd5a24a9`, `feat/block-switch-coalesce` `2088b745`, `feat/field-access-ui` `4c89afea`, `test/fuzz-bwrt-budget` `80be1d89`, `feat/pipeline-rules-ui` `b0ed7f2f`. GitHub already had the rest. `feat/field-defs-ui` held it in `6f9aca78`. `feat/settings-core` has a newer version in `c380007c`, so the local draft `7044ae42` was left unpushed. The repo's push URL is SSH, but the server's key isn't on GitHub: push with `https://github.com/alexeightsix/blockwire-framework.git` (gh is logged in), or add `~/.ssh/id_ed25519.pub` to GitHub.
- **The password** for `server` was changed (it was `changeme`). The read-only Samba share `smb://server/backup` has its login set (`smbpasswd`) and was tested. **The console logs in as `server` by itself** (`services.getty.autologinUser`), since there is no screen manager.
- **The old Windows Codex sessions** (145 files, 665 MB) are in `/home/server/codex-desktop-sessions/`, kept apart from `~/.codex`.
- **Checked:** swap is 4 GB. `claude --resume` works under `/home/server` (23 project folders in `~/.claude/projects`). `git -C ~/dev/test/blockwire-framework worktree list` lists them; 10 are prunable `/tmp` scratchpads.
- **The VM had no Codex sessions to migrate:** its `.codex` (on the server and in `hosts/vm/home-vm/` on the backup) holds only lock files. There is no Codex login (`~/.codex/auth.json`); run `codex login` if you want Codex.

**Gotcha for `install.sh`:** do not pass `/dev/disk/by-id/…`. It names partitions `${DEVICE}p1` for any path containing `nvme`, which is wrong for by-id links (`…-part1`). Pass `/dev/nvme0n1` after checking the serial with `lsblk -dno NAME,SERIAL`. It also exits 1 after a successful install, because its last line is `[ $KEEP_HOME -eq 1 ] && echo …`.

## Resuming the old sessions on the server

- **Claude Code** (`claude-code` is in `hosts/server/tools.nix`). Sessions are listed per working folder, so `cd` into the project first, then `claude --resume`. The 13 migrated project folders in `~/.claude/projects/` map to these directories under `/home/server`: `~` itself, `dev/nixstart`, `dev/nixstart` subfolders (agent-roles, blockwire-workspace, bookmarks, compose-logs, wtf), `dev/test`, `dev/test/blockwire-framework` (plus its `.claude/worktrees/release` worktree) and `dev/test/my-app`. Two have no folder on disk: `dev/agent-widgets` and `dev/test/roles-demo-tmp` (not in the VM image, ignore them).
- **Login.** The Claude login may need doing again. It was not confirmed that a login file came across (`~/.claude/.credentials.json`), and expired logins are likely. Ask the owner to sign in. Never put credentials anywhere shared.
- **Root's sessions** (for the brief bot) are in `/root/.claude` and resume from `/root/brief`.
- **Codex** is installed, but the VM had no Codex sessions, so there is nothing to resume.
- **Not rewritten:** the `.agentsview` databases still contain `/home/vm` paths, and conversation text inside the sessions still mentions `/home/vm`. Resuming works from the `cwd` fields, which were rewritten (223 session files).
- **The old Windows Codex history** is separate, in `/home/server/codex-desktop-sessions/`.
- **Original copy:** if a session looks wrong, the untouched originals (with `/home/vm` paths) are in `hosts/vm/home-vm/` on the backup drive.

## Left

Run these on the booted server, in order.

1. **Apply on the laptop and the Mac.** On the laptop, `agent-apply`: it becomes `xps`, and its `ssh server` and `backup-dev` use the new address and host key. Then remove the `/mnt/backup/hosts/laptop` link on the server. On the Mac, `hosts/studio/setup.sh`, which builds `darwinConfigurations.studio`; it is no longer `macmini`. Remove the stale `minivm` machine in the Tailscale admin console.
2. **Power-on after a power cut.** In the BIOS (MSI: Settings > Advanced > Power Management), set Restore after AC Power Loss to Power On. Everything after that needs no one: the boot menu times out in 5 s, nothing is encrypted, the backup drive is `nofail`, and the console logs in as `server` on its own.
3. **Audio to the Mac mini** (once Tailscale is set up there: `ssh studio`). Read `hosts/studio/README.md` and `home.nix`. Its `~/Audio` is a link to the Google Drive folder `Other computers/My Computer/dev`, which was the old desktop's `Desktop/dev`; it syncs both ways, with Keep Downloaded on. Projects already there (demo1, beat3 Dry, LiveGuitar, Clips, FreeBass, Live Recordings, vicentino-love-you, User Library) don't need copying, but check they're complete against the backup. Copy from `hosts/desktop-wipe-2026-12-25/Audio/` (the old home folder's layout):
   - **Into `~/Audio`:** `Desktop/Sessions`, `Desktop/Song Ideas`, `Desktop/Templates`, the loose `Desktop/*.mp3`, `moon-midi.mid`, `Downloads/level-check`, `Documents/Ableton/Live Recordings`, `Documents/Sound Recordings` and `Documents/RipX`. Keep each folder's name, and skip anything already there with the same name and size.
   - **Ableton User Library:** merge `Documents/Ableton/User Library` into the Mac's User Library. Ask Live where it is (Settings → Library).
   - **Presets into each app's own folder on the Mac** (look up each location; don't guess): TONEX tones from `Documents/IK Multimedia`, NAM captures from `Documents/NAM` and `AppData/Roaming/TONE3000`, and the SSD5 kits (`Desktop/moon-ssd5.ssd5kit`, `Desktop/SSD5/ssd5-settings.ssd5kit`). Installers are listed in `hosts/studio/audio.sh` and `drums.sh`.
   - **Don't** copy `AppData/Roaming/Ableton` (old preferences) or `Documents/Codex` (agent scratch renders that duplicate `beat3 Dry`).
   - Then open a few sets in Live on the Mac and check for missing samples.
4. **Report back:** for each repo, what was uncommitted, what you pushed (commit hashes) and anything you couldn't push. For sessions, how many from each source and where you put them. For audio, what you copied to the Mac and anything missing.

Rules: never rebuild from `/etc/nixos`. Push to `main`. The one exception is `vm-work-2026-12-25`, a branch made at the owner's request so its conflicts can be resolved in PR #1.
