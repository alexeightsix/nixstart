# Switch plan v4 (HELD: nothing here has been applied; no switch, reload, integration or activation). Supersedes v3.

Candidate: /nix/store/ml2xxr4zb0pycrxhwxkzrg04db4fni7l-nixos-system-server-26.11.20261223.a70507a   (user-owned root: ~/.local/state/switch-roots/result-final)
Previous / generation 58: /nix/store/f4fxj0k8q0mssi3kggw99mskbi1dz7hn-...   (the BOOTED system is a different one: the 58 fallback boot entry must still exist)

## What v4 changes (each from the independent v3 retest)
Integration (integrate.sh)
- Index changes are ONE git call each (add -N / rm --cached): entirely or not at all. Intent-to-add is recognised by git's own flag (ls-files --debug, bit 0x20000000); an ordinary staged EMPTY file has the same blob and is NOT taken for ours.
- A revert verifies, immediately before replacing each path, that it is still exactly what the run left; on any mismatch it undoes what it already swapped. No "empty file" cleanup anywhere; files are removed only when they are byte-identical to what this run created.
- Refuses before changing anything if an owned index record is not ours (someone staged it), a touched path changed, or HEAD moved. Failed index update -> files put back, state stays exactly "applied", resumable.
- verify checks files, index and HEAD. The test hook needs INTEGRATE_TEST=1. Residual (said plainly): between a path's last check and its replacement a writer can still win; the FROZEN window is what closes that.
Activation (activation.sh)
- Every switch program and nix-env profile write goes through $SUDO (the stubs refuse without it). User-manager commands do not.
- Each phase is bound to inputs recorded at begin (running system, profile target, highest generation NUMBER, shares, orbs Up), is one-way, and revalidates just before mutation. verify.ok holds a hash of the verified state; persist refuses if anything moved since. Persist after rollback, repeated persist, repeated test/detach/rollback are refused.
- A changed user or runtime override, a corrupted backup copy, a user unit shadowing orbs-rex, a failed effective-unit query: refuse and preserve. Rollback only restores what the transaction itself changed (it compares against the state the test activation produced); anything changed since is left and reported (rollback exits nonzero).
- Rollback chooses its path from the ACTUAL state (profile target, current-system), not from markers. A failed --set that never moved the profile leads to undoing only the live test.
- Exact IDs for Rex (structured session.list/session.view for every session; no substring), exact generation numbers (59 is not 590), exact boot entry files, fallback entry, and the boot default (read through sudo; unreadable = not confirmed). The watcher is verified by unit state AND the running process's real NUL-separated argv (script then --all), and verify-rollback requires the restored watcher, the same Rex pid, and the same orbs binary.
- Found while testing: maxgen() used `ls` on links to directories and recorded "bin" instead of 58. Fixed (names printed, numeric only).

## Phases (APPLY=1 for each that changes anything)
preflight -> begin -> detach -> test -> verify -> [persist -> verify]; recovery: rollback -> verify-rollback. Quiet window: no vulnerable attachments, no live web links (blocked unless ALLOW_LINK_LOSS=1). A Rex config reload is separate and refused here.

## Still NOT covered by any fixture
Real unit convergence, real CLI output schemas (session.list/view, systemctl show, orbs ls on this host), timing/ordering of the orbs vs orbs-rex restarts, session and attachment survival, boot selection and the generation limit, GC registration after a real switch, privilege/sudo behaviour, old-Orb socat fallback, provider loading, a real Rex reload, reboot rollback.
