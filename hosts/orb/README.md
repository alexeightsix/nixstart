# Orb

Linux machines in OrbStack on the Mac mini, with the server's setup. Every running one
has a tab in Rex, in the session `Orbs`.

In Rex's menu (Cmd+Shift+P):

| | |
| --- | --- |
| **New Orb…** | Type `xyz` for `orb-xyz`. Without a Tailscale key, open the link it prints |
| **Go to Orb…** | Its tab |
| **Destroy Orb…** | Deletes it and everything in it |

**Rename one:** rename its tab in Rex, or the machine in OrbStack.

**What a tab opens, and how much of the Mac they share:** `config.sh`. The sharing adjusts by itself every few seconds.

**Apply changes:** push, then `hosts/orb/orb.sh update xyz`. New machines get them by themselves.

**From another machine:** `ssh server@orb-xyz`

**Join and leave Tailscale by themselves:** `hosts/orb/orb.sh key`, once every 90 days.
