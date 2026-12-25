# Orb

Linux machines in OrbStack on the Mac mini, with the server's setup. Every running one
has a tab in Rex, in the session `Orbs`.

In Rex's menu (Cmd+Shift+P):

| | |
| --- | --- |
| **New Orb…** | Type `xyz` for `orb-xyz`. The first time, open the Tailscale link it prints |
| **Go to Orb…** | Its tab |
| **Destroy Orb…** | Deletes it and everything in it |

**What a tab opens, and CPU and memory:** `config.sh`

**Apply changes:** push, then `hosts/orb/orb.sh update xyz`. New machines get them by themselves.

**From another machine:** `ssh server@orb-xyz`

**No Tailscale link:** put a reusable, ephemeral auth key in `~/.config/orb/tailscale-key` on the Mac.
