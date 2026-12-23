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

  # Rex (home/dev/rex.nix): the laptop's server and the ssh hosts saved on it,
  # and the Windows client (rex-wine) that shows them.
  rex = lib.getExe config.programs.rex.package;
  # Without rex-wine (utm, aarch64) a click only focuses; nothing to start.
  rexWine =
    if config.programs.rex-wine.enable then
      lib.getExe config.programs.rex-wine.finalPackage
    else
      "true";
  rexLabel = config.programs.rex-wine.settings."client.label";

  # Runs on any Rex machine (here, or on a host through `ssh … bash -s`, with
  # that machine's own rex and jq): one JSON line per terminal, with the state
  # its program reports over OSC 7501 (Claude Code does): blocked when it
  # waits for you, working, or idle. --autostart=false so a check never starts
  # a server.
  rexScan = pkgs.writeText "rex-scan.sh" ''
    r() { rex api call --autostart=false --timeout 3s "$@"; }
    for s in $(r session.list | jq -r '.sessions[].session_id'); do
      for b in $(r -s "$s" session.list_blocks | jq -r '.blocks[] | select(.creator_name == "com.superlogical.terminal") | .block_id'); do
        r -s "$s" com.superlogical.terminal.program_status "{\"block_id\":\"$b\"}" \
          | jq -c --arg s "$s" --arg b "$b" '[.records[].state] as $r | {session: $s, block: $b,
              state: (if any($r[]; . == "blocked") then "blocked" elif any($r[]; . == "working") then "working" else "idle" end)}'
      done
    done
  '';

  # Brings one terminal up in the Windows client connected to this machine's
  # server: the client shows its session, then the server focuses the block.
  # Arguments: the client's label, the session, the block.
  rexSelect = pkgs.writeText "rex-select.sh" ''
    c=$(rex api call client.list | jq -r --arg l "$1" '.clients[] | select(.info.name == "rex-win32" and .info.label == $l) | .client_id' | head -n1)
    if [ -n "$c" ]; then
      rex api call client.perform "$(jq -nc --arg c "$c" --arg s "$2" '{client_id: $c, action: "session.select", args: {session_id: $s}}')" >/dev/null
    fi
    rex api call -s "$2" session.focus_block "$(jq -nc --arg b "$3" '{block_id: $b}')" >/dev/null
  '';

  # Every terminal on the laptop's server and on each ssh host saved on it,
  # each line tagged with its host ("" here) and ssh target. {"down": true}
  # when the laptop's server isn't running; {"offline": label} for a host ssh
  # can't reach.
  rexScanAll = pkgs.writeShellApplication {
    name = "rex-scan-all";
    runtimeInputs = [
      config.programs.rex.package
      pkgs.jq
      pkgs.openssh
    ];
    text = ''
      if ! rex api call --autostart=false --timeout 2s server.version >/dev/null 2>&1; then
        echo '{"down": true}'
        exit 0
      fi
      bash ${rexScan} | jq -c '. + {host: "", ssh: ""}' || true
      rex hosts list --json \
        | jq -r '.hosts[].host | .label as $l | .endpoints[] | select(startswith("ssh://")) | "\($l) \(ltrimstr("ssh://"))"' \
        | while read -r label target; do
            ssh -T -o BatchMode=yes -o ConnectTimeout=3 "$target" bash -s < ${rexScan} \
              | jq -c --arg h "$label" --arg t "$target" '. + {host: $h, ssh: $t}' \
              || jq -nc --arg h "$label" '{offline: $h}'
          done
    '';
  };

  # The bar's Rex block: its icon, then the agents waiting on you (red) and
  # working (gold), across every machine. Dimmed when the laptop's server is
  # down, amber with the host's name when an ssh host can't be reached.
  rexStatus = pkgs.writeShellApplication {
    name = "rex-status";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      ${lib.getExe rexScanAll} | jq -sc '
        def tint($c): "<span foreground=\"\($c)\">\(.)</span>";
        if any(.[]; .down) then {state: "Idle", text: "󰆍"}
        else
          (map(select(.state == "blocked")) | length) as $w
          | (map(select(.state == "working")) | length) as $k
          | [.[] | .offline // empty] as $off
          | { state: (if $off == [] then "Info" else "Warning" end),
              text: ([ "󰆍",
                       (if $w > 0 then ("󰝥" | tint("#eb6f92")) + " \($w) waiting" else empty end),
                       (if $k > 0 then ("󰝥" | tint("#f6c177")) + " \($k) working" else empty end),
                       ($off[] | "\(.) offline") ] | join("  ")) }
        end'
    '';
  };

  # Clicking it: the first agent waiting on you comes up in the Windows client,
  # on whichever machine it runs, then i3 focuses the client's window. With
  # nothing waiting it just focuses the window, and starts rex-wine if it isn't
  # running.
  rexFocus = pkgs.writeShellApplication {
    name = "rex-focus";
    runtimeInputs = [
      config.programs.rex.package
      pkgs.jq
      pkgs.openssh
      pkgs.i3
      pkgs.procps
      pkgs.util-linux
    ];
    text = ''
      if ! pgrep -f 'rex-wine-app' >/dev/null; then
        setsid -f ${rexWine} >/dev/null 2>&1
        exit 0
      fi
      t=$(${lib.getExe rexScanAll} | jq -sc 'first(.[] | select(.state == "blocked")) // empty')
      if [ -n "$t" ]; then
        s=$(jq -r .session <<<"$t"); b=$(jq -r .block <<<"$t"); target=$(jq -r .ssh <<<"$t")
        if [ -z "$target" ]; then
          bash ${rexSelect} ${lib.escapeShellArg rexLabel} "$s" "$b"
        else
          ssh -T -o BatchMode=yes -o ConnectTimeout=3 "$target" bash -s -- ${lib.escapeShellArg rexLabel} "$s" "$b" < ${rexSelect}
        fi
      fi
      i3-msg -q '[class="rexapp.exe"] focus'
    '';
  };

  # The control panel as home.nix installs it (with its settings), not the
  # bare package.
  controlPanel = "${config.home.profileDirectory}/bin/control-panel";

  # Every block pads itself with exactly one space each side and nothing
  # else, so the gaps stay even.
  blocks = [
    # Rex, at the left end: the one part of the bar about your work rather
    # than the machine. See rexStatus and rexFocus.
    {
      block = "custom";
      command = lib.getExe rexStatus;
      json = true;
      interval = 3;
      format = " $text.pango-str() ";
      theme_overrides.idle_fg = muted;
      click = [
        {
          button = "left";
          cmd = lib.getExe rexFocus;
          update = true;
        }
      ];
    }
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
