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

  # vm, the VM (hosts/vm): agents' builds (vm.sh) and ~/dev's backup reach it
  # as root@vm. By tailnet address, so it works whatever the tailnet calls it
  # (the Windows desktop is studio-windows); its host key is pinned here.
  programs.ssh.extraConfig = ''
    Host vm
      HostName 100.70.108.68
      HostKeyAlias vm
  '';
  programs.ssh.knownHosts.vm = {
    hostNames = [ "vm" "100.70.108.68" ];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKoqQUPVUGcEzJStdHFCVaM+dtk4n8CtD8qz+gUOmZqw";
  };

  # Let the daemon's own DNS handling through; without this, MagicDNS
  # resolution breaks whenever the firewall is on.
  networking.firewall.trustedInterfaces = [ config.services.tailscale.interfaceName ];
}
