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
