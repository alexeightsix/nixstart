# Follow the external monitor.
#
# autorandr with no saved profiles does nothing, and home-manager's unit only
# runs at login (its hotplug udev rule is not installed). This applies a rule
# about kinds of output instead, so it works on a display this machine has
# never seen. autorandr still runs first at login, so a saved profile wins.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home;
  desktop = cfg.desktop;
  dock = desktop.dock;

  # Emitted conditionally rather than unconditionally: writeShellApplication
  # runs shellcheck, and a row_width assigned on every docked run but read
  # only by the centring branch trips SC2034, which fails the build.
  below = dock.keepInternal && dock.internalPosition == "below";

  # The panel's mode, for every branch that turns it on. --auto takes its
  # preferred mode; internalMode overrides it, which is how the panel gets
  # driven below native to enlarge text without touching the monitor.
  internalModeArg = if dock.internalMode == null then "--auto" else "--mode ${dock.internalMode}";

  # `xrandr --query` prints a header line per output with the connector name
  # first and the word connected/disconnected second, then one indented line
  # per available mode. Both facts are needed below, so the parsing is on the
  # second field rather than a substring match — "disconnected" contains
  # "connected", and telling them apart by anchoring on a leading space is a
  # trick that works right up until it does not.
  script = pkgs.writeShellApplication {
    name = "display-dock";
    runtimeInputs = [
      pkgs.coreutils # id, rm
      pkgs.xrandr
      pkgs.gawk
      pkgs.gnugrep
    ];
    text = ''
      internal=${lib.escapeShellArg dock.internal}

      # Set by display-panel-toggle, below. A flag rather than an xrandr call
      # of its own because the watcher re-runs this on every drm event — and
      # switching an output off is one — so a panel turned off behind this
      # script's back comes straight back on. Runtime dir, so a reboot or a
      # new session always starts with the panel lit.
      panel_off="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/display-panel-off"
      ${lib.optionalString below ''
        # The mode --auto would pick, as WxH, so the centred placement
        # further down can do arithmetic on a layout not yet applied.
        #
        # The preferred mode is the one xrandr marks with "+", which is
        # neither always the first listed nor always the current one: this
        # panel reports "1920x1200  60.00 + 120.00" with the + as a field of
        # its own, while the monitor reports "1920x1080  144.00*+" with it
        # welded to the refresh rate. Matching a + anywhere on the line
        # covers both; a field position, or the first-line shortcut, covers
        # one of them and quietly picks the wrong mode on the other.
        preferred_mode() {
          xrandr --query | awk -v out="$1" '
            $1 == out        { inblock = 1; next }
            /^[^ ]/          { inblock = 0 }
            inblock && /\+/ { print $1; exit }
          '
        }
      ''}

      all=$(xrandr --query | awk '$2 ~ /^(dis)?connected$/ { print $1 }')

      # Connected *and* carrying at least one mode. A DisplayPort connector
      # reports itself connected as soon as the link is up, which can be a
      # moment before the sink has handed over an EDID; in that window the
      # output has no modes, --auto cannot bring it up, and treating it as a
      # working monitor would switch the panel off in favour of a display
      # that shows nothing. Waiting for modes costs nothing — another drm
      # event arrives when the EDID lands, and the watcher below re-runs.
      usable=$(xrandr --query | awk '
        /^[^ ]/            { out = ($2 == "connected") ? $1 : ""; next }
        out != ""          { print out; out = "" }
      ')

      external=$(printf '%s\n' "$usable" | grep -vx "$internal" || true)

      args=()

      # Hand back the CRTC of anything that is no longer usable, before
      # deciding on the rest.
      #
      # An unplugged monitor keeps the mode and position it had until
      # something explicitly takes them away: xrandr goes on listing it as
      # "DP-1 disconnected 1920x1080+0+0" with its old modeline attached. i3
      # then sees two outputs sharing the origin, treats them as clones, and
      # clamps the panel to the stale geometry — a 1920x1200 screen laid out
      # as 1920x1080, with the bottom 120px of every window and the bar
      # falling off the end of it. Turning the panel back on is not enough to
      # clear that, which is what the undocked branch below used to do and
      # all it used to do.
      #
      # The panel is skipped here because both branches below give it an
      # explicit state of its own, and naming one output twice in a single
      # xrandr invocation is ambiguous.
      for output in $all; do
        if [ "$output" = "$internal" ]; then
          continue
        fi
        if ! printf '%s\n' "$usable" | grep -qx "$output"; then
          args+=(--output "$output" --off)
        fi
      done

      if [ -z "$external" ]; then
        # Undocked. The panel is the only thing left, so it had better be on —
        # this is the branch that recovers from unplugging the last monitor
        # while the panel was off, which otherwise leaves a machine with no
        # enabled output at all and no way to fix it from the GUI.
        #
        # --pos, because an output keeps the position it was last given and
        # the docked branch below hands this one a y of row_height. Switching
        # the monitor off without moving the panel back leaves it at +0+1080
        # as the only enabled CRTC, and the screen is the bounding box of
        # those: 1680x2130, with 1080px of nothing above the only thing you
        # can see. i3 lays out against the CRTC so windows look right, which
        # is what makes it easy to miss — what gives it away is `flameshot
        # gui` grabbing a canvas twice the height of the screen.
        args+=(--output "$internal" ${internalModeArg} --primary --pos 0x0)
        # Undocked, the panel is the only screen, so the flag cannot apply —
        # and it is dropped rather than kept, so that docking again later
        # does not come back to a dark panel nobody remembers turning off.
        rm -f "$panel_off"
        xrandr "''${args[@]}"
        exit 0
      fi

      # Docked. The first external output is primary; any further ones extend
      # to its right, in the order xrandr lists them.
      last=""
      ${lib.optionalString below ''
        row_width=0
        row_height=0
      ''}
      for output in $external; do
        if [ -z "$last" ]; then
          # --pos 0x0 anchors the row. Everything downstream of here is
          # absolute: --right-of chains off this output, and the panel's
          # placement below is computed as `(row_width - int_width) / 2`,
          # which is an offset from the origin and is only the centre of the
          # row if the row actually starts there. Nothing made that true —
          # the first external was brought up with --auto and no position at
          # all, so it kept whatever coordinates it was last left at, and the
          # panel was then centred under a row that was somewhere else
          # entirely. Docked, that showed up as the pointer refusing to cross
          # downwards: DP-1 sitting at +1440+0 over a panel at +0+1080 share
          # a 240px strip of x, and the mouse only passes between two screens
          # where their edges actually touch.
          args+=(--output "$output" --auto --primary --pos 0x0)
        else
          args+=(--output "$output" --auto --right-of "$last")
        fi
        last="$output"
      ${lib.optionalString below ''
        # The row runs left to right from +0+0, so its width is the sum of
        # the external widths and its lower edge is the tallest of them —
        # which is exactly where the panel's top edge belongs.
        mode=$(preferred_mode "$output")
        row_width=$(( row_width + ''${mode%x*} ))
        if [ "''${mode#*x}" -gt "$row_height" ]; then
          row_height=''${mode#*x}
        fi
      ''}
      done

      # The panel: off, or kept on at the end of the chain it sits next to.
      # right-of anchors to the last external, left-of to the first, so that
      # it lands outside the row rather than in the middle of it.
      if [ -e "$panel_off" ]; then
        args+=(--output "$internal" --off)
      else
      ${
        lib.optionalString (!dock.keepInternal) ''
          args+=(--output "$internal" --off)
        ''
      }${
        lib.optionalString (dock.keepInternal && dock.internalPosition == "right-of") ''
          args+=(--output "$internal" ${internalModeArg} --right-of "$last")
        ''
      }${
        lib.optionalString (dock.keepInternal && dock.internalPosition == "left-of") ''
          args+=(--output "$internal" ${internalModeArg} --left-of "$(printf '%s\n' "$external" | head -n1)")
        ''
      }${lib.optionalString below ''
        # Centred under the row rather than left-aligned against it: the
        # panel's left edge is inset by half the difference in width.
        # Clamped at zero so a panel wider than the row above it starts at
        # the origin instead of a negative x, which xrandr rejects.
        # The width to centre is the one the panel is actually driven at, so
        # a forced internalMode is read from the config rather than from the
        # mode the panel would have preferred.
        int_mode=${
          if dock.internalMode == null then
            "$(preferred_mode \"$internal\")"
          else
            lib.escapeShellArg dock.internalMode
        }
        int_width=''${int_mode%x*}

        x=$(( (row_width - int_width) / 2 ))
        if [ "$x" -lt 0 ]; then
          x=0
        fi

        args+=(--output "$internal" ${internalModeArg} --pos "''${x}x''${row_height}")
      ''}
      fi

      xrandr "''${args[@]}"
    '';
  };

  # The panel on and off while docked — for watching something on the
  # monitor without the laptop lit up underneath it. Flips the flag and lets
  # the script above apply it, so there is one place that decides the layout.
  toggle = pkgs.writeShellApplication {
    name = "display-panel-toggle";
    runtimeInputs = [
      pkgs.coreutils # id, touch, rm
      pkgs.xrandr
      pkgs.gawk
      pkgs.libnotify
    ];
    text = ''
      internal=${lib.escapeShellArg dock.internal}
      panel_off="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/display-panel-off"

      # Same test as the script's: connected and carrying a mode.
      external=$(xrandr --query | awk -v panel="$internal" '
        /^[^ ]/            { out = ($2 == "connected" && $1 != panel) ? $1 : ""; next }
        out != ""          { print out; out = "" }
      ')

      if [ -z "$external" ]; then
        notify-send --app-name=Display --icon=video-display \
          -h string:x-dunst-stack-tag:display-panel \
          "Laptop screen" "No external monitor — keeping the panel on"
        exit 0
      fi

      if [ -e "$panel_off" ]; then
        rm -f "$panel_off"
        state="on"
      else
        touch "$panel_off"
        state="off"
      fi

      ${lib.getExe script}

      notify-send --app-name=Display --icon=video-display \
        -h string:x-dunst-stack-tag:display-panel \
        "Laptop screen" "Panel $state"
    '';
  };
in
{
  config = lib.mkIf dock.enable {
    home.packages = [
      script
      toggle
    ];

    # Named for what you would type: "screen", "panel", "laptop".
    xdg.desktopEntries.display-panel-toggle = {
      name = "Toggle Laptop Screen";
      genericName = "Laptop Screen";
      comment = "Turn the built-in panel off or back on while an external monitor is connected";
      icon = "video-display";
      exec = lib.getExe toggle;
      terminal = false;
      categories = [
        "Settings"
        "HardwareSettings"
      ];
      settings.Keywords = "screen;panel;laptop;display;monitor;internal;off;on;toggle;movie;blank;";
    };

    # Applied once when the session comes up. After autorandr, so that a saved
    # profile is the starting point and this only has to correct it.
    systemd.user.services.display-dock = {
      Unit = {
        Description =
          if dock.keepInternal then
            "Use the external monitor and extend onto the built-in panel"
          else
            "Use the external monitor and switch the built-in panel off";
        PartOf = [ "graphical-session.target" ];
        After = [
          "graphical-session.target"
          "autorandr.service"
        ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe script;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # And on every hotplug.
    #
    # The obvious way to do this is the udev rule in the autorandr package,
    # but it runs `systemctl start autorandr.service` against the *system*
    # manager, and the unit that matters here is a user one belonging to a
    # session started by startx — udev cannot see which user that is, and
    # reaching into the user manager from a udev rule means guessing at
    # XAUTHORITY and DISPLAY.
    #
    # Watching the same events from inside the session avoids all of that. The
    # service is part of the graphical session, so it already has the right
    # DISPLAY and dies with it; `udevadm monitor` needs no privileges to read
    # kernel uevents. One line of output per drm change, one run of the script.
    systemd.user.services.display-dock-watch = {
      Unit = {
        Description = "Re-apply the display layout when a monitor is plugged or unplugged";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Service = {
        # `udevadm monitor` never exits, so this is the long-running half.
        # --udev rather than --kernel: the udev-processed event arrives after
        # the kernel has updated the connector state, so xrandr sees the new
        # topology. A drm change is also emitted on DPMS and mode sets, so the
        # script runs more often than strictly necessary; it is idempotent and
        # takes milliseconds, which is cheaper than trying to filter.
        ExecStart = pkgs.writeShellScript "display-dock-watch" ''
          ${pkgs.systemd}/bin/udevadm monitor --udev --subsystem-match=drm \
            | while read -r _; do
                ${lib.getExe script} || true
              done
        '';
        Restart = "always";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
