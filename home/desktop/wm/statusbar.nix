# i3status-rust.
{
  config,
  lib,
  pkgs,
  ...
}:
let

  # Rosé Pine: the bar's background, its text, and the dimmed text for
  # things that are off.
  base = "#191724";
  text = "#e0def4";
  muted = "#6e6a86";

  rosePine = {
    theme = "plain";
    # One flat surface: every state sits on the bar's own base, and colour
    # is spent on the text only when something wants attention. Idle, info
    # and good all read as plain text — a CPU at 30% or a full battery is
    # not news. Amber and red are the only signals.
    #
    # No separator and no background changes between blocks, so the only
    # spacing is each block's own one-space padding: every gap in the bar
    # is the same two spaces.
    overrides = {
      idle_bg = base;
      idle_fg = text;
      info_bg = base;
      info_fg = text;
      good_bg = base;
      good_fg = text;
      warning_bg = base;
      warning_fg = "#f6c177";
      critical_bg = base;
      critical_fg = "#eb6f92";
      separator = "";
      separator_bg = "auto";
      separator_fg = "auto";
    };
  };

  # Just the lock: bright while connected, dimmed when stopped, amber when it
  # wants a login. The exit node's name is the only text, and only while
  # traffic goes through one. A daemon that is not running at all reads as
  # stopped rather than leaving the block without JSON.
  tailscaleStatus = pkgs.writeShellApplication {
    name = "tailscale-status";
    runtimeInputs = [
      pkgs.tailscale
      pkgs.jq
    ];
    text = ''
      { tailscale status --json 2>/dev/null || echo '{}'; } | jq -c '
        (first(.Peer[]? | select(.ExitNode) | .HostName) // null) as $exit
        | if .BackendState == "Running" then
            {state: "Good", text: (if $exit then " \($exit)" else "" end)}
          elif .BackendState == "NeedsLogin" then {state: "Warning", text: ""}
          else {state: "Idle", text: ""} end
        | .icon = "net_vpn"'
    '';
  };

  # The control panel as home.nix installs it (with its settings), not the
  # bare package.
  controlPanel = "${config.home.profileDirectory}/bin/control-panel";

  # Every block pads itself with exactly one space each side and nothing
  # else, so the gaps stay even.
  blocks = [
    # What is playing and at what volume, from the control panel's own state
    # (`control-panel --bar`, packages/control-panel). Amber while muted.
    # Clicking it opens the panel, as does the cog after it.
    {
      block = "custom";
      command = "${controlPanel} --bar";
      json = true;
      interval = 3;
      format = " $text ";
      click = [
        {
          button = "left";
          cmd = "${controlPanel} --open";
          update = true;
        }
      ];
    }
    {
      block = "custom";
      command = "echo '{\"text\":\"󰒓\"}'"; # nf-md-cog
      json = true;
      interval = "once";
      format = " $text ";
      click = [
        {
          button = "left";
          cmd = "${controlPanel} --open";
        }
      ];
    }
    {
      block = "battery";
      device = "BAT0";
      # The same thresholds batsignal notifies on, so the bar turning amber
      # and the popup arriving are one event.
      warning = 25.0;
      critical = 15.0;
      info = 60.0;
      good = 90.0;
      format = " $icon $percentage {$time_remaining.dur(hms:true, min_unit:m) |}";
      full_format = " $icon ";
      # No BAT0 means no output rather than an error line in the bar.
      missing_format = "";
    }
    {
      block = "cpu";
      info_cpu = 20;
      warning_cpu = 50;
      critical_cpu = 90;
      format = " $icon $utilization ";
    }
    {
      block = "temperature";
      # The hottest sensor is the one that matters; the average next to it
      # was half the bar's width for no decision it ever changed.
      format = " $icon $max ";
    }
    {
      block = "memory";
      format = " $icon $mem_total_used_percents.eng(w:2) ";
      format_alt = " $icon_swap $swap_used_percents.eng(w:2) ";
    }
    {
      block = "net";
      # Just which link carries traffic: the wifi or ethernet glyph (see
      # `icons` below), or a struck-out network when there is none. nmtui is
      # a click away for the network's name.
      #
      # `missing_format` is a literal glyph rather than `$icon`: the block
      # leaves the icon unset when there is no device, and the line then
      # fails as "Failed to render full text" rather than falling back.
      format = " $icon ";
      missing_format = " 󰲛 "; # nf-md-network_off
      click = [
        {
          button = "left";
          cmd = "${lib.getExe config.programs.ghostty.package} -e ${lib.getExe' pkgs.networkmanager "nmtui"}";
        }
      ];
    }
    # Zoom, in place of its tray icon (i3.nix turns the tray off): shown
    # while it runs, and a click brings its window back, which `zoom` does
    # for the instance already running.
    {
      block = "custom";
      command = "${lib.getExe' pkgs.procps "pgrep"} -x zoom >/dev/null && echo '{\"text\":\"󰕧\"}' || echo '{\"text\":\"\"}'"; # nf-md-video
      json = true;
      hide_when_empty = true;
      interval = 10;
      format = " $text ";
      click = [
        {
          button = "left";
          cmd = "zoom";
        }
      ];
    }
    {
      block = "custom";
      command = lib.getExe tailscaleStatus;
      json = true;
      interval = 10;
      # `$text` is empty or " <exit node>", so no space before it here.
      format = " $icon$text ";
      theme_overrides.idle_fg = muted;
    }
    {
      block = "time";
      interval = 5;
      format = " $timestamp.datetime(f:'%a %-d %b %H:%M') ";
    }
  ];
in
{
  home.packages = [ pkgs.i3status-rust ];

  xdg.configFile."i3status-rust/config.toml".source =
    (pkgs.formats.toml { }).generate "i3status-rust-config.toml"
      {
        icons_format = "{icon}";
        theme = rosePine;
        icons = {
          icons = "awesome4";
          # awesome4 has no ethernet glyph and draws wired as a globe; these
          # two are Material Design icons from the Nerd Font the bar uses.
          overrides = {
            net_wired = "󰈀"; # nf-md-ethernet
            net_wireless = "󰖩"; # nf-md-wifi
          };
        };
        block = blocks;
      };
}
