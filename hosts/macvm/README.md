# Mac VM

The laptop's desktop in Parallels on the Mac mini.

## Install

1. Open Parallels Desktop and sign in.
2. Download the NixOS minimal ISO for ARM (aarch64) and boot a new VM from it: EFI, 100 GB disk, 6 CPUs, 12 GB RAM.
3. In the VM:

   ```sh
   nix-shell -p git
   git clone https://github.com/alexeightsix/nixstart
   sudo nixstart/hosts/server/install.sh macvm /dev/sda
   ```

4. Reboot, log in as `alex` with `changeme`, and run `passwd`.
5. Run `git clone https://github.com/alexeightsix/nixstart ~/nixstart`.

**Apply changes:** `sudo nixos-rebuild switch --flake ~/nixstart#macvm`

**Not here:** Slack, Discord, Zoom, VIA, Claude Desktop, OpenCode Desktop, Hex, Pi, Rex for Windows, the Android SDK, and the `~/dev` and vault backups.
