---
name: compiling-rust
description: How to build, test, run and work on the Rust apps in ~/nixstart (packages/control-panel, the shared ui crate in packages/ui, weather-wallpaper, computer-use-linux and any other packages/* with a Cargo.toml). All of it runs on studio (root@studio, the VM, over SSH), in an environment Nix sets up, and is cleaned up after. Use before compiling, testing or running one, before changing its Cargo.toml or Cargo.lock, and before a rebuild that compiles Rust.
---

# Building and working on the Rust apps in nixstart

## The rule: everything on studio, set up by Nix, cleaned up after

Agents build, test and run the Rust apps **on studio**, never on this
laptop. Studio is `root@studio`, a headless NixOS VM on the user's desktop,
reached over Tailscale SSH (no password). It is used for two things: agents'
work, as here, and the backup of the xps laptop (this machine's ~/dev, in
/mnt/backup/hosts/xps/dev, from packages/backup-dev). Whatever the task is, building, testing,
running the app, trying a dependency or a script:

1. **On studio.** Through `studio.sh` (below), which copies the working tree to
   a fresh folder there and runs one command in it.
2. **Set up by Nix.** Every tool comes from Nix: `nix build`, `nix shell
   nixpkgs#…`, `nix develop`, `nix run`. Never `rustup`, `cargo install`,
   `apt`, `pip install`, a downloaded binary or a hand-made toolchain, on the
   studio or here. If a tool is missing, it is `nix shell nixpkgs#<tool> -c …`.
3. **Cleaned up after.** Nothing an agent starts outlives its task: no
   folders, result links, servers, GUIs, background jobs. `studio.sh` does this
   for each run, even on failure or Ctrl-C; at the end of the task, run
   `studio.sh --sweep` as well.
4. **Garbage-collected, always.** Rust builds are big (GPUI's deps layer is
   gigabytes). Every task that built Rust ends with its builds collected:
   `studio.sh --sweep` runs `nix-collect-garbage` on studio, and must be the
   last thing you do there. On the laptop, after `agent-apply`, the
   rebuild's GC step (`sudo nix-collect-garbage --delete-older-than 30d`)
   needs the user's password: tell them to run it, every time. The next
   build compiles the deps again; that is the price, and it is wanted.

Studio is a **headless** VM: no screen, no desktop session. Everything
there is a build, a test or a headless run. Desktop programs never run on
it: weather-wallpaper (it paints the X root window), the control panel's
audio, screen and i3 actions, anything that needs the user's session. They
are built and tested there, and only run for real on the laptop after
`agent-apply`. A GUI check is a window under Xvfb, a virtual screen that
lives and dies with the run (see Running an app).

The only step that runs on the laptop is the final `agent-apply`, which
installs the result on this machine (see Applying).

## studio.sh

    ~/skills/compiling-rust/studio.sh -- <command…>      # one run, then cleanup
    ~/skills/compiling-rust/studio.sh --sweep            # end of task: remove every run's leftovers

(`~/skills` and `~/.claude/skills` both lead to this folder.)

- The copy is the nixstart working tree as it stands, edits and new files
  included (`-r <repo>` for another checkout), in `/root/work/<id>`, with no
  `.git`. So flake refs there are **`"path:$PWD#…"`**, never `.#…`.
- The command runs from that folder, with flakes on, in a systemd scope of
  its own. When it ends, the scope is stopped (everything it started is
  killed) and the folder deleted.
- `--keep` leaves the folder for the next run to read: rerun with
  `STUDIO_RUN_ID=<the id it printed>`; a run without `--keep`, or the sweep,
  removes it.
- Each run also removes runs older than a day that were killed outright,
  and garbage-collects studio's store when its disk is over 80% full.

## The loop: one binary, with its tests

Build only the app's compiled layer, not the whole system:

    ~/skills/compiling-rust/studio.sh -- sh -c \
      'nix build --no-link -L "path:$PWD#nixosConfigurations.laptop.pkgs.control-panel.passthru.binary" > build.log 2>&1
       rc=$?; grep -E "(error|warning)(\[|:)|Killed" -A8 build.log | head -80; echo "exit $rc"'

Write the log to a file and filter that. Never pipe `nix build` straight
into `head`: when head has its lines it closes the pipe and the build dies
with it, looking like a success. crane runs
`cargo test` in its check phase, so a build that succeeds passed its tests.
To see them, in the same run: `nix log <the .drv it built> | grep -E '^test |test result'`.

- **Each build has two layers.** The deps layer (GPUI and its ~700 crates)
  rebuilds only when `Cargo.lock` or the Rust toolchain moves; a source
  change rebuilds only the app. Within a task studio's store keeps the
  deps layer between runs, so only the task's first build is long; the
  sweep at its end collects it (rule 4). Change `Cargo.lock` only when you
  must.
- **A long build:** run it in the background and read its log when it
  ends. Don't wait on a foreground timeout.
- **Memory:** studio is small. A build killed for memory shows as signal 9
  / "Killed". Build one thing at a time, and tell the user if it keeps
  happening; don't move the build to the laptop.

## Running an app

GUI apps run headless on studio, under Xvfb from nixpkgs, and stop with the
run:

    ~/skills/compiling-rust/studio.sh -- sh -c '
      bin=$(nix build --no-link --print-out-paths "path:$PWD#nixosConfigurations.laptop.pkgs.control-panel")
      nix shell nixpkgs#xvfb-run nixpkgs#imagemagick -c xvfb-run -a sh -c "
        $bin/bin/control-panel & sleep 5; import -window root /root/work/shot.png"'
    scp root@studio:/root/work/shot.png /tmp/claude-…/scratchpad/   # then delete it on studio

A screenshot or anything else copied off studio goes in your scratchpad,
and is deleted on studio (`ssh root@studio rm -f /root/work/shot.png`).

## Cargo.lock without network

To add a dependency, edit `Cargo.toml`, then let cargo fix the lock offline
on studio, with a toolchain from nixpkgs, and copy the lock back:

    ~/skills/compiling-rust/studio.sh --keep -- sh -c \
      'cd packages/control-panel && nix shell nixpkgs#cargo nixpkgs#rustc -c cargo metadata --offline --format-version 1 >/dev/null'
    scp root@studio:/root/work/<id>/packages/control-panel/Cargo.lock ~/nixstart/packages/control-panel/
    ~/skills/compiling-rust/studio.sh --sweep

## The shared ui crate

`packages/ui` is the UI crate: components, theme, `edge` (where a drawer
goes), with markdown and highlighting behind its `markdown` feature. The
control panel uses it by path, without that feature; its Nix source is rooted
at `packages/` and the build `cd`s into `control-panel/`. UI an app needs
goes in ui, not into the app.

The agent drawer that shared it is its own repository now
(`~/projects/drawer`, with its own copy of ui) and is not built here.

## Applying

When the change is done and builds on studio, apply it here with
`agent-apply`, following AGENTS.md (full rebuild sequence). It is the one
build that runs on the laptop, through the Nix daemon and its caps
(`system/nix/settings.nix`); never raise them, and never start a second
rebuild while one runs (`agent-apply` follows a running one).

A running app keeps its old build until it restarts. For the control panel:
`pkill -x control-panel`, then `i3-msg 'exec --no-startup-id control-panel --login'`.
If `i3-msg` says "connection refused", your shell's `I3SOCK` is stale:
`export I3SOCK=$(command ls -1t /run/user/$UID/i3/ipc-socket.* | head -1)`.

Then `studio.sh --sweep`, so studio is left as it was found and its builds
are garbage-collected, and ask the user to run the laptop's GC.
