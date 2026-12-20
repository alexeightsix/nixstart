# A fixed display layout.
#
# dock.nix follows an internal panel being plugged and unplugged. A desktop
# has no internal panel and its monitors never move, so the layout is one
# xrandr line applied at login rather than a rule re-evaluated on every drm
# event.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home;
  desktop = cfg.desktop;

  script = pkgs.writeShellApplication {
    name = "display-fixed";
    runtimeInputs = [ pkgs.xrandr ];
    text = desktop.monitors;
  };
in
{
  config = lib.mkIf (desktop.monitors != null) {
    assertions = [
      {
        assertion = !desktop.dock.enable;
        message = ''
          nixstart.home.desktop.monitors and desktop.dock.enable are mutually
          exclusive: dock re-applies a layout on every drm event and would
          undo the fixed line. Pick one.
        '';
      }
    ];

    home.packages = [ script ];

    systemd.user.services.display-fixed = {
      Unit = {
        Description = "Apply the fixed display layout";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = lib.getExe script;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
