# Migration plan: desktop → server (2026-12-25)

The desktop's old OS was wiped and replaced with the **server** (`hosts/server`). Before the wipe, the old NixOS VM (`hosts/vm`) and the audio were backed up. This plan moves the agent sessions, repos and audio to where they belong.

Give the prompt below to the agent that does the migration. Delete this file when everything is done.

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
