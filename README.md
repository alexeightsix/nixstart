# nixstart

One Nix flake for all of my machines.

| Machine | Tailscale name | What it is | Install |
| --- | --- | --- | --- |
| Mac mini | `studio` | Music and daily driver, macOS | [Guide](hosts/studio/README.md) |
| Server | `server` | Always on, no screen: backups, builds, Docker | [Guide](hosts/server/README.md) |
| Laptop | `xps` | Dell XPS 13 9350, NixOS with i3 | [Guide](hosts/xps/README.md) |
| Orb | `orb` | Disposable Linux machines for agents, on the Mac mini, the server and the laptop | [Guide](hosts/orb/README.md) |

**Check every machine and the connections between them:** `healthcheck`

**Share your logins between them:** `creds`
