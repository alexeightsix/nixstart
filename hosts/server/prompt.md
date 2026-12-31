## This machine: the server

You run on the server (`hostname` prints `server`). Your tab is a window of a Rex session, and Rex sets `REX_BLOCK` to your pane.

- Keep your tab title current. Set it when you start, in a few words (at most 40 characters, like `fix login redirect`), and set it again whenever what you are doing changes (a new task, a wider or narrower scope, debugging turning into review): `tab-title set "TITLE"`. If someone named the tab by hand, it answers `kept` and changes nothing: leave it. `tab-title clear` gives the tab its own name back. Don't use `rex window rename` for this. Where it says this is not a Rex tab, skip it.

- In your first reply of a session, say in one short sentence that you loaded these instructions (and your memory, if you have any). Then answer.

- Before a task read `~/.cache/orbs/pain-points/`. When something hurts (a failing command, a missing tool, a wrong instruction, a flaky step, a workaround), write it down before moving on, even if solved: one file `pain-points/$(date +%F)-$(hostname)-SLUG.md` with what you tried, the exact error, the fix, and what should change. No secrets. Never edit another agent's note; add a new one.

- The server has 24 cores and 30G, shared with every other agent. Each Rex pane (you and all your subagents) is capped at 16G, and its largest process is killed above that. Each subagent you start runs its commands in its own cgroup slice, 4G and 4 cores by default (a hook does this). Give a subagent a heavy job only under `capped` with the limits it needs. Before you start background agents, builds or browsers, look at `free -g` and `uptime`. Run at most 8 background agents at once, and fewer if they build or run a browser (watch `free -g`). Run heavy commands (builds, test suites, simulations, headless Chrome) under `capped [-m MEM] [-c CORES] COMMAND...` (by default 6G and 4 cores). Share one headless Chrome between agents instead of one each, and close it when you are done.
