# Tailscale.
{
  config,
  pkgs,
  ...
}:
{
  services.tailscale = {
    enable = true;
    # "client" opens the UDP port and sets up the routing a normal node
    # needs. Change to "both" or "server" if this machine ever advertises
    # routes or runs as an exit node.
    useRoutingFeatures = "client";
    openFirewall = true;

    # Lets the user run `tailscale up`/`status` without sudo. Reasserted on
    # every boot by nixpkgs' `tailscaled-set` oneshot.
    extraSetFlags = [ "--operator=${config.nixstart.system.user.name}" ];
  };

  # On at every boot: a `tailscale down` would otherwise survive reboots.
  # Only acts when stopped, so a missing login is left for `tailscale up`.
  # shortcut: `up` fails if prefs gain flags not passed here (accept-routes,
  # an exit node); add them to the command when that happens.
  systemd.services.tailscale-up = {
    description = "Turn Tailscale on at boot";
    after = [ "tailscaled-set.service" ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    path = [
      config.services.tailscale.package
      pkgs.jq
    ];
    script = ''
      if [ "$(tailscale status --json | jq -r .BackendState)" = Stopped ]; then
        tailscale up --operator=${config.nixstart.system.user.name}
      fi
    '';
  };

  # server (hosts/server): agents' builds (server.sh) and ~/dev's backup reach it
  # as root@server, by tailnet address, with its host key pinned here.
  # After installing the server, change the address (twice) and the key:
  # hosts/server/README.md.
  programs.ssh.extraConfig = ''
    Host server
      HostName 100.112.239.6
      HostKeyAlias server
  '';
  programs.ssh.knownHosts.server = {
    hostNames = [
      "server"
      "100.112.239.6"
    ];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJboaWrQlusjpQLHpUMsoI18mBvDZ6b7xyeyB1f3Ewlt";
  };

  # Let the daemon's own DNS handling through; without this, MagicDNS
  # resolution breaks whenever the firewall is on.
  networking.firewall.trustedInterfaces = [ config.services.tailscale.interfaceName ];
}
