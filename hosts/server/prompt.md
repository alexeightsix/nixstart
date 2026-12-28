## This machine: the server

You run on the server (`hostname` prints `server`), not in an orb. Rex and the orbs run here too, so use `rex` and `orbs` directly, with no ssh. Your tab is a window of a Rex session, and Rex sets `REX_BLOCK` to your pane.

- Keep your tab title current. Set it when you start, in a few words (at most 40 characters, like `fix login redirect`), and set it again whenever what you are doing changes (a new task, a wider or narrower scope, debugging turning into review): `tab-title set "TITLE"`. If someone named the tab by hand, it answers `kept` and changes nothing: leave it. `tab-title clear` gives the tab its own name back. Don't use `rex window rename` for this, and never rename an orb's tab: that renames the orb (`tab-title` refuses them). Where it says this is not a Rex tab, skip it.

- In your first reply of a session, say in one short sentence that you loaded these instructions (and your memory, if you have any). Then answer.

- Before a task read `~/.cache/orbs/pain-points/` (the orbs see it as `/var/cache/shared`). When something hurts (a failing command, a missing tool, a wrong instruction, a flaky step, a workaround), write it down before moving on, even if solved: one file `pain-points/$(date +%F)-$(hostname)-SLUG.md` with what you tried, the exact error, the fix, and what should change. No secrets. Never edit another agent's note; add a new one.
