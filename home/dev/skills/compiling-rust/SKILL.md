---
name: compiling-rust
description: How to build, type-check, test and apply the Rust apps in ~/nixstart (packages/drawer, packages/control-panel, the shared ui crate, computer-use-linux and any other packages/* with a Cargo.toml). Use before compiling or testing one, before changing its Cargo.toml or Cargo.lock, and before a rebuild that compiles Rust. Builds go through the Nix daemon under resource caps; never local cargo.
---

# Compiling Rust in nixstart

Every Rust app here is built by Nix (crane), through the Nix daemon. The
daemon is capped so a build cannot bog the laptop down
(`system/nix/settings.nix`): idle CPU and IO priority, two builds at a time,
only on six cores (2-7; performance cores 0-1 stay free), and
a memory ceiling (slowed past 10 GiB, the build killed past 14 GiB, 2 GiB of
swap at most). Builds are slower for it; that is the point. Work within
those caps. A build killed at the ceiling shows as signal 9 / "Killed": build
one thing at a time rather than raising it.

## Never

- Run `cargo build`/`check`/`test` directly. There is no local toolchain
  (rustup has no default), and installing one would build outside the caps.
  Do not run `rustup default`.
- Raise the caps: no `--option cores`, `--max-jobs`, `-j`, or building in a
  container or outside the daemon.
- Start a second full rebuild while one runs. `agent-apply` follows a running
  one instead of starting another, so call it rather than the script.

## The fast loop: one binary, with its tests

Build only the app's compiled layer, not the whole system:

    cd ~/nixstart
    nix build --no-link -L '.#nixosConfigurations.laptop.pkgs.control-panel.passthru.binary' 2>&1 \
      | grep -E '(error|warning)(\[|:)' -A8 | head -80
    nix build --no-link -L '.#nixosConfigurations.laptop.pkgs.drawer' 2>&1 | grep -E '(error|warning)(\[|:)' -A8 | head -80

Without `-L` nothing prints, so a clean build shows no output.

crane runs `cargo test` in its check phase, so a successful build means the
tests passed. To see them:

    nix log <the -0.1.0.drv the build named> | grep -E '^test |test result'

- **New files are invisible** until git knows them: the flake reads the git
  tree. Run `git add -N <file>` (intent to add, no content staged), or build
  with `"path:$PWD#…"`.
- **Each build has two layers.** The deps layer (GPUI and its ~700 crates,
  ~7 minutes) rebuilds only when `Cargo.lock` or the Rust toolchain moves. A
  source change rebuilds only the app, in under a minute. So change
  `Cargo.lock` only when you must, and expect `nix flake update` to cost a
  deps rebuild.
- **Caching that is already on:** GC keeps what the current system was
  built from (`keep-outputs`), so the deps layers survive a cleanup. The
  drawer's deps layer starts from control-panel's (`control-panel.deps`), so
  build the panel first after a lock or toolchain change. Downloads come
  from cache.nixos.org and ghostty.cachix.org. cargo outside Nix (~/dev) goes
  through sccache with four jobs.
- **A long build:** run it in the background, then read its log. Don't wait
  on a foreground timeout.

## Cargo.lock without network

To add a dependency, edit `Cargo.toml`, then let cargo fix the lock offline
from the package's folder, with a toolchain borrowed from nixpkgs:

    nix shell nixpkgs#cargo nixpkgs#rustc -c cargo metadata --offline --format-version 1 >/dev/null

The drawer's lock is the control panel's plus markdown and highlighting, at
the same versions. When the panel needs a crate the drawer already has, seed
its lock with the drawer's entries first, so the versions stay the same and
the vendored sources are shared. `cargo metadata --offline` then prunes what
is unused.

## The shared ui crate

`packages/drawer/ui` is the one UI crate for both apps: components, theme,
`edge` (where a drawer goes). The control panel uses it by path, without the
`markdown` feature. Its Nix source is rooted at `packages/` and the build
`cd`s into `control-panel/`. After changing ui, build both apps.

UI that either app needs goes in ui, not into one app.

## Applying

`agent-apply` is on PATH. It is a wrapper that brings tmux and runs the
rebuild detached, so it survives an i3 or X restart. Don't run
`scripts/apply/agent-apply.sh` directly. Then, per the repo's rules, run
`pi update --extensions`, and let the user run GC (it needs their password).

A running app keeps its old build until it restarts:

- **control-panel:** `pkill -x control-panel`, then `i3-msg 'exec --no-startup-id control-panel --login'`.
- **drawer:** a reload ends any chat that is mid-reply. Ask the user first.

If `i3-msg` says "connection refused", your shell's `I3SOCK` is stale. Run
`export I3SOCK=$(ls -1t /run/user/$UID/i3/ipc-socket.* | head -1)`, using
plain `ls` (`command ls` if `ls` is aliased).
