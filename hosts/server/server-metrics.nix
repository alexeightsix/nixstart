# The server's metrics for the Mac's menu bar: node_exporter, read-only, with only the collectors
# the widget shows. It has no network port. It listens on a socket file that only the user `server`
# (and root) can open; the Mac reads it over SSH, which it may use already. That also keeps
# /debug/pprof, which node_exporter can't turn off, away from the network.
{ lib, ... }:
let
  # systemd reads $ in ExecStart, so a regular expression's $ is written $$.
  only = flag: regex: "--collector.${flag}=${lib.replaceStrings [ "$" ] [ "$$" ] regex}";
in
{
  services.prometheus.exporters.node = {
    enable = true;
    # Not the module's own user: systemd makes one while the service runs (DynamicUser below). A
    # lasting user would also change the shared system path, and with it reload D-Bus.
    user = "node-metrics";
    group = "node-metrics";
    openFirewall = false;
    listenAddress = "127.0.0.1"; # unused with --web.systemd-socket; loopback in case that ever goes
    enabledCollectors = [
      "cpu"
      "filesystem"
      "hwmon"
      "loadavg"
      "meminfo"
      "netdev"
      "pressure"
      "stat" # the boot time
    ];
    disabledCollectors = [ "timex" ]; # off anyway; naming it makes the module set ProtectClock
    extraFlags = [
      "--collector.disable-defaults"
      "--web.systemd-socket"
      "--web.disable-exporter-metrics"
      "--web.max-requests=2"
      (only "filesystem.mount-points-include" "^/(mnt/(backup|samsung))?$")
      (only "netdev.device-include" "^enp12s0$")
      # The processor's sensor only. The graphics card sleeps, and its sensors answer "busy".
      (only "hwmon.chip-include" "^pci0000:00_0000:00:18_3$")
    ];
  };

  systemd.sockets.prometheus-node-exporter = {
    description = "node_exporter's socket, for the user server";
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/node-exporter/metrics.sock";
      SocketUser = "server";
      SocketMode = "0600";
    };
  };

  systemd.services.prometheus-node-exporter = {
    requires = [ "prometheus-node-exporter.socket" ];
    after = [ "prometheus-node-exporter.socket" ];
    serviceConfig = {
      DynamicUser = lib.mkForce true;
      # No IP at all, in or out. (Not PrivateNetwork: the network figures would be those of an
      # empty network.)
      RestrictAddressFamilies = lib.mkForce [
        "AF_UNIX"
        "AF_NETLINK"
      ];
      IPAddressDeny = "any";
      ProtectProc = "invisible"; # other users' processes
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
      MemoryMax = "64M";
      CPUQuota = "20%";
      TasksMax = 64;
    };
  };
}
