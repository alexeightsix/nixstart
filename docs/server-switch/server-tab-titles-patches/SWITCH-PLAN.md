# Switch plan v2 - combined Server candidate (corrects the stale v1). NOTHING is applied.

Candidate (the three-feature one): /nix/store/ml2xxr4zb0pycrxhwxkzrg04db4fni7l-nixos-system-server-26.11.20261223.a70507a   (/tmp/tt-final/result-final)
  NOT the candidate: result = snyyzssiwij5.. (titles only), result-combined = gkzih6bhipb1.. (titles + Resources, no socat). Names are alike; compare the hash.
Previous (running, system-58): /nix/store/f4fxj0k8q0mssi3kggw99mskbi1dz7hn-nixos-system-server-26.11.20261223.a70507a
Layers on the live tree: titles/prompt/tab-title (0001-server-tab-titles.patch) + bronze Resources (e5da088bdda53454, 640 lines) + velvet socat (37408a7a30820a7f, 170 lines).
Orbs package: wg9d7c51..-orbs-0.1.0 = locked source + orbs-socat-lookup.patch (derivation lists the patch; the Nix build's checkPhase ran: go packages ok).

## What the switch does (corrected)
- orbs.service RESTARTS (ExecStart -> the patched Nix binary). Ends: live web links (none now), in-flight orbs shell/exec attachments (they reconnect), the daemon's own children. Orbs and their sessions keep running. A few seconds.
- orbs-rex (user) restarts a few seconds AFTER orbs. rex.service (user) unchanged: Rex server, sessions, panes untouched.
- dbus-broker: reload only. systemd-tmpfiles-resetup re-runs: GEMINI.md link (new), init.lua (same file as now), agent-tab.lua (same content), picker copy removed+copied again (same bytes), the ~/.cache/orbs/bin dir.
- Both hand-placed drop-ins SHADOW the Nix units: the runtime orbs drop-in (/run, ExecStart -> orbs-candidate) and my user drop-in (orbs-rex ExecStart -> staged watcher). If left, the restart would load the OLD binaries, not the Nix ones.
- Running agents (Claude/Codex/Neon tabs) are not restarted and do not see the new prompt text until they start again.

## Sequence (activation.sh; APPLY=1 needed for any change, default prints)
0. preflight (read-only). The candidate now has a user-owned root outside /tmp (~/.local/state/switch-roots/result-final, registered; `rm` it to undo); preflight fails closed if it is gone.
1. backup  -> ~/.local/state/switch-backup-<ts>/: both drop-ins, init.lua/agent-tab.lua targets, picker copy, PIDs, orbs Up set, window hash.
2. detach  -> remove BOTH drop-ins + daemon-reload (system and user). No restart: processes keep running their current binaries.
   Window: if orbs or orbs-rex dies between detach and test, systemd restarts it on the OLD Nix unit (unfixed orbs / original watcher). Run 2 and 3 back to back.
3. test    -> sudo <candidate>/bin/switch-to-configuration test   (activation only: no boot entry, no profile; a reboot returns to system-58).
4. verify  -> orbs PID changed and its exe is the candidate's binary; same orbs Up; orbs-rex restarted and on the Nix watcher (if the switch did not restart it: ONE manual `systemctl --user restart orbs-rex`); rex PID unchanged; one Resources window; GEMINI link; links.
5. later, once happy, make it persistent the way nixos-rebuild does: `nix-env -p /nix/var/nix/profiles/system --set <candidate>` (creates system-59-link; systemd-boot builds its entries from these links, so `switch-to-configuration switch` alone would give NO boot entry) and then `<candidate>/bin/switch-to-configuration switch`. activation.sh `switch` now does both, in that order. Verify again.
Not used: velvet's rollback.sh (restarts orbs immediately) and my rollout.sh remove-dropin (extra orbs-rex restart).

## Rollback (activation.sh rollback; restores drop-ins FIRST, then the old system, then links)
A. after detach, before test: restore both drop-ins from the backup + daemon-reload. No restart; state identical to before.
B. after test: rollback with SWITCHED=1 -> drop-ins restored (no restart), then old system `switch-to-configuration test`: orbs restarts ONCE, onto the candidate through the restored drop-in (the old Nix unit differs, so the switch restarts it); orbs-rex once, onto the staged watcher. The old tmpfiles re-point init.lua to the OLD target: the script relinks it from the backup (and agent-tab.lua), restores the picker copy, removes the dangling GEMINI.md link.
C. after a persistent switch: rollback with SWITCHED=1 MODE=switch -> drop-ins first, then `nix-env -p .../system --switch-generation 58`, then `.../system/bin/switch-to-configuration switch`. The profile commands were tested on a private throwaway profile only (--set, --switch-generation, forward again); the real profile and bootloader were not touched, the boot entry itself is untested.
Reboot facts: /run is cleared, so after any reboot without a Nix-managed fix orbs runs the unfixed installed binary; after `test` + reboot everything returns to system-58 (picker overlay init.lua boot rule included).
Restore logic was tested in a sandbox (fake dirs, stubbed systemctl/sudo/switch): drop-ins and picker copy byte-identical, links restored, GEMINI link removed, order drop-ins -> switch -> links.

## Verified / not verified
Verified: patches stack; closure files = source+patches; unit tests; runtime suite 24/24 with the new block.lua and 24/24 watcher-only (private Rex, live Rex unchanged); exact links (two pickers are by design: Ctrl-B A uses the wrapped package, the orbs "+" the plain script); unit diffs; source-level fallback test (closure case fails on original source, passes on patched); Nix build ran the package tests.
NOT verified: the exact built binary's socat fallback through a supported interface (needs a real older orb; orb-navy-badger is stopped - not started); that the switch restarts user units (hence step 4's fallback); passwordless sudo (velvet reports it, not probed); Codex/Antigravity loading the server text; Antigravity's GEMINI.md location (derived earlier from binary strings - withdrawn); `nix-env --switch-generation` path; block.lua (Resources, `kept: manual`) only loads in the live Rex server at its next config reload - not part of the switch.
