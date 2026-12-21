# Laptop → VM backup: the laptop pushes every hour

For anyone, or any coding agent, working on Alex's laptop (`laptop` on Tailscale, formerly `xps`). This replaces the earlier setup, where the VM pulled from the laptop.

## How it works

- The laptop owns the schedule. The VM has no backup timer, so don't add one there.
- A couple of minutes after login and then every hour, a systemd user timer (`backup-dev`, from `packages/backup-dev` in nixstart) connects over Tailscale SSH to `vm` (100.70.108.68; the config installed on the laptop on December 21, 2026 still uses the old name `studio-vm`, so it fails until nixstart is applied there again) as `root` and rsyncs `~/dev` into `/mnt/backup/hosts/laptop/dev/`.
- Before copying, it checks that `/mnt/backup` is mounted and creates the target folder if needed.
- Files on the VM are stored as `vm:users`.
- It does **not** pass `--delete`, so files deleted on the laptop stay in the backup. Keep it that way.
- It leaves out `node_modules/`, `target/`, `.direnv/`, `result*` and `.cache/`.
- If the laptop is asleep or offline, nothing is pushed until it's back.

The laptop keeps rsync's log in `~/.local/state/backup-dev/rsync.log`.

## Check it

On the VM (`ssh vm@192.168.100.10` from the Windows PC):

```bash
journalctl --since today | grep 'rsync --server.*hosts/laptop'
ls -la /mnt/backup/hosts/laptop/dev
```

The log line shows that a push started, not that it finished. Check the laptop's log for the result.

## Left over from the old setup

The VM's pull key (`vm@vm backup-pull`, in [`vm-backup-pull.pub`](vm-backup-pull.pub)) isn't needed for backups any more. If the laptop still lists it in `authorized_keys` or `nixstart`, ask Alex before removing it.
