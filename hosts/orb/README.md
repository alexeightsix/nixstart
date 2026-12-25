# Orb

Linux machines for agents, with the server's setup: in OrbStack on the Mac mini and in
Incus on the server and the laptop. [orbs](https://github.com/alexeightsix/orbchestra) makes them.
Every running one has a tab in Rex, in the session `Orbs`.

In Rex's menu (Cmd+Shift+P):

| | |
| --- | --- |
| **New Orb…** | Type `xyz` for `orb-xyz`. Without a Tailscale key, open the link it prints |
| **Go to Orb…** | Its tab |
| **Destroy Orb…** | Deletes it and everything in it |

**In a terminal:** `orbs` lists the commands.

**Rename one:** rename its tab in Rex, or `orbs rename xyz new`.

**What a tab opens, and how much of the machine they share:** `config.toml`. The laptop's
share is in `hosts/xps/default.nix`.

**Apply changes:** push, then `orbs rebuild xyz`. New machines get them by themselves.

**From another machine:** `ssh server@orb-xyz`

**Make them from the laptop:** in Rex, open a session on `studio` or `server`, or a local one
for the laptop's own, then **New Orb…** as above. `rex hosts check` shows if they can be reached.

**Join and leave Tailscale by themselves:** `orbs key set`, once every 90 days.
