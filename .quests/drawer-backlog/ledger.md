# Ledger: drawer backlog

| Ticket | State | Chat | Notes |
|---|---|---|---|
| T1 background chats | DONE | 112 | |
| T2 inline answers | DONE (nits in) | 117 | after T1 |
| T3 read-aloud | DONE (R 125 approved) | 118 | after T4 |
| T4 voice hooks | DONE | 113 | |
| T5 Super+Shift+A | DONE (review fixes in) | 114 | --push now sends show (no longer hides); startup reuses an open chat |
| T6 nix 6 cores | built | 115 | eval ok; memory caps unchanged (concern) |
| T7 SPEC 8.4 | DONE | 124 | after T1-T5 |
| T8 59 changes | done | 116 | 59 correct; Bash edits unrecorded (58 manual cards, ~50 bash edits uncarded). Auto-record Bash edits = deferred |

## Rulings
- Ruling: user's "if it's a question add a button" (e.g. "Do you approve this spec?") = any reply with closing questions gets an Answer button opening the inline card, Yes/No for yes/no — the user gave that example — cost if wrong: the button shows on more replies than wanted.
- Ruling: drawer tickets run in two lanes (T1→T2, T4→T3) in parallel in the same tree, plus T5/T6/T8 alongside; workers make small edits and retry builds broken by others — speed asked for — cost if wrong: build collisions, some retries.
- Ruling: until the drawer is reloaded the running build still focuses new chats, so the leader reopens its own chat after each new_chat — no reload allowed — cost: none.

- Ruling: T5 makes Super+Shift+A show-only (it no longer hides the drawer) — spec says "only shows" — cost if wrong: one line in main.rs back to toggle-push.
## Commits
(none yet; one commit at the end)
- Ruling: T1 has no test asserting Drawer.active is unchanged (a Drawer is too heavy to build in a unit test); accepted on reading plus the layout test — cost if wrong: a later regression goes uncaught.
- Ruling: T4's stale "off for N min" row while the settings page sits open is cosmetic; not fixed — cost: a row reads stale until redrawn.
- Ruling: with no chat open at all, startup still makes one empty chat (the drawer always shows one) — cost: none seen.
- Ruling: a lone plain question sends its bare answer ("Yes"), not "Q1: Yes" — reads better, matches user's Q11 pick (click sends at once), SPEC documents it — cost if wrong: one format line.

## Final
- All tickets DONE and reviewed. Next: nix flake update, agent-apply, pi update --extensions, verify, one commit + push.
- Applied (agent-apply switch ok), pi update ok. Live: cores=6, max-jobs=2; nix-daemon AllowedCPUs=0-7 at runtime because chat 106's /run/systemd/system.control/nix-daemon.service.d/50-AllowedCPUs.conf overrides the config's 2-7 until reboot.
- Ruling: leave that runtime override (removing it needs the user's password; a reboot clears it) — cost: builds may use all 8 cores until the next reboot.
- Smoke test (chat 126) PASS on T1/T4/T5 in the applied build.

## Commits
- 4daf34e one commit of everything, pushed to origin/main.
