# Server

## Install

1. On any Linux machine, plug in a USB stick and write the installer to it:

   ```sh
   hosts/server/install-iso.sh            # lists the sticks
   hosts/server/install-iso.sh /dev/sdX   # writes one
   ```

2. Boot from it with an Ethernet cable plugged in.
3. Install. **This erases the disk**; add `--dry-run` to see the plan first.

   ```sh
   nix-shell -p git
   git clone https://github.com/alexeightsix/nixstart && cd nixstart
   sudo hosts/server/install.sh server /dev/sdX
   ```

4. Reboot, log in as `server` with password `changeme`, then set your own:

   ```sh
   git clone https://github.com/alexeightsix/nixstart ~/dev/nixstart
   ~/dev/nixstart/shared/password.sh
   ```
5. Run `sudo tailscale up --ssh --hostname=server`.
6. Put its address (`tailscale ip -4`) and host key (`/etc/ssh/ssh_host_ed25519_key.pub`) in
   `system/services/tailscale.nix`, then apply on the laptop.
7. Plug in the backup drive and run `sudo smbpasswd -a server`.
8. Commit the generated `hosts/server/hardware.nix` and `detected.nix`.

**Change your password:** `shared/password.sh`

**Apply changes**, from the laptop:

```sh
nixos-rebuild switch --flake ~/dev/nixstart#server --target-host root@server
```

## Agent spend

`hosts/server/usage-tools.nix` installs these on the server (not in the orbs), as `home/dev/agents.nix` does on the laptop:

- **agentsview** (`packages/agentsview`): archives, searches and costs the sessions of every
  agent here. A user service serves its web UI on `127.0.0.1:8090`, loopback only (8080 is
  taken). From another machine: `ssh -L 8090:127.0.0.1:8090 server@server`.
  `agentsview report usage daily` prints spend per day.
- **OpenLIT** (`hosts/server/openlit.nix`): tokens and cost of the agents in all orbs, on
  every machine. `ssh -L 8091:127.0.0.1:8091 server@server`, then <http://localhost:8091> and the
  dashboard "Orbs". The login: `sudo cat /var/lib/openlit/login`.
- **claude-monitor**: Claude Code usage against the plan's 5-hour and weekly limits.

Claude Code here and on the laptop is `packages/claude-code` (through `overlays.nix`): nixpkgs'
package, except that alsa-lib's `LD_LIBRARY_PATH` stays with claude and does not reach the
processes it starts, where it broke anything built on an older glibc ("GLIBC_2.43 not found").
