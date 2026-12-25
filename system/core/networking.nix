{
  config,
  lib,
  pkgs,
  ...
}:
let
  nftables = config.networking.nftables.enable;
in
{
  networking.networkmanager.enable = true;
  networking.firewall.enable = true;

  # DNS through Cloudflare for Families (malware and adult content blocked),
  # on every network. Global DNS replaces whatever DHCP hands out, so the
  # router's resolver isn't left behind as an unfiltered fallback. Tailscale's
  # 100.100.100.100 still fronts resolv.conf and forwards here. Browsers'
  # own DNS-over-HTTPS is off in system/desktop/apps.nix so they can't go around it.
  networking.networkmanager.settings."global-dns-domain-*".servers =
    "1.1.1.3,1.0.0.3,2606:4700:4700::1113,2606:4700:4700::1003";

  # Wired only: keep the wifi radio off on every boot. NetworkManager already
  # remembers `nmcli radio wifi off` in its state file, but that lives outside
  # this repo; this makes it part of the config. `nmcli radio wifi on` still
  # works for a one-off, until the next boot.
  systemd.services.wifi-radio-off = {
    description = "Turn the wifi radio off";
    after = [ "NetworkManager.service" ];
    requires = [ "NetworkManager.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe' pkgs.networkmanager "nmcli"} radio wifi off";
    };
  };

  # Accept everything arriving from a private address (10/8, 172.16/12,
  # 192.168/16, IPv6 ULA and link-local) rather than naming ports, so a phone
  # on the same network reaches Metro (8081), the local API and whatever comes
  # next without a rebuild each time.
  #
  # The cost: this is every private network the machine joins, cafe wifi
  # included, and behind it sit a bundler, an API, pgweb and Postgres on 5432.
  # Docker's bridges (172.17/16, 172.18/16) are covered too. tailscale0 is
  # already trusted, so a phone on the tailnet needs none of this. Only
  # inbound connections are affected.
  #
  # Orbs are the exception: agents run freely in them, so their bridge gets only
  # the DNS and DHCP that the orbs module opens.
  #
  # Each backend reads only its own option: extraInputRules is nftables, which
  # Incus needs (system/services/orbs.nix), and extraCommands is iptables.
  networking.firewall.extraInputRules = lib.mkIf nftables ''
    iifname != "incusbr0" ip saddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } accept
    iifname != "incusbr0" ip6 saddr { fc00::/7, fe80::/10 } accept
  '';

  # Appending is correct here. The module emits its own rules first, runs
  # extraCommands, and only then appends the `-j nixos-fw-log-refuse` that
  # ends the chain — so these land ahead of the catch-all rather than after
  # it, where they would never be reached. `iptables` and `ip6tables` are the
  # module's own helpers, already carrying -w.
  networking.firewall.extraCommands = lib.mkIf (!nftables) ''
    iptables -A nixos-fw -s 10.0.0.0/8 -j nixos-fw-accept
    iptables -A nixos-fw -s 172.16.0.0/12 -j nixos-fw-accept
    iptables -A nixos-fw -s 192.168.0.0/16 -j nixos-fw-accept
    ip6tables -A nixos-fw -s fc00::/7 -j nixos-fw-accept
    ip6tables -A nixos-fw -s fe80::/10 -j nixos-fw-accept
  '';

  environment.systemPackages = with pkgs; [
    nmap
    inetutils # `telnet`
  ];
}
