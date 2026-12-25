# Laptop

## Install

1. On any Linux machine, plug in a USB stick and write the installer to it:

   ```sh
   hosts/server/install-iso.sh            # lists the sticks
   hosts/server/install-iso.sh /dev/sdX   # writes one
   ```

2. Boot from it with an Ethernet cable plugged in. On Wi‑Fi: `sudo systemctl start
   wpa_supplicant`, then `wpa_cli`.
3. Install. **This erases the disk**; add `--dry-run` to see the plan first.

   ```sh
   nix-shell -p git
   git clone https://github.com/alexeightsix/nixstart && cd nixstart
   sudo hosts/server/install.sh laptop /dev/nvme0n1 --luks --swap 40G
   ```

4. Reboot, log in as `alex` with password `changeme`, then set your own:

   ```sh
   git clone https://github.com/alexeightsix/nixstart ~/nixstart
   ~/nixstart/shared/password.sh
   ```
5. Wi‑Fi stays off: use Ethernet, or `nmcli radio wifi on`.
6. Run `sudo tailscale up`.
7. Commit the generated `hosts/laptop/hardware.nix` and `detected.nix`.

**Change your password:** `shared/password.sh`

**Saved text for scripts:** `saved-text set`, then `saved-text type` or `saved-text print`

**TV and PS5** (`$mod+d`: TV On, TV Off, Switch to Laptop, Switch to PS5, PS5 Off):

1. Run `tv pair ADDRESS` with the TV's IP address, and accept on the TV. If the laptop is plugged into it, add its port: `tv pair ADDRESS hdmi2`.
2. On the PS5: Settings → System → Remote Play → **Link Device**. Run `tv ps5-link` and type its code.

**Apply changes:** `hosts/laptop/apply.sh`, then reboot. `hosts/laptop/apply.sh switch` applies
them right away.
