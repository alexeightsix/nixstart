# Rex, Superlogical's terminal multiplexer: the `rex` command plus a personal
# Rex server as a systemd user service, for the Mac and iPhone clients to
# attach to over SSH. Superlogical has no Linux client yet, so the desktop
# clients are Rex Rune, the open-source one (packages/rex-rune), and the
# Windows client under Wine (rex-wine, below).
{ config, inputs, lib, pkgs, ... }:
{
  home.packages = [ pkgs.rex-rune ];

  imports = [
    inputs.rex.homeManagerModules.default
    inputs.rex-wine.homeModules.default
  ];

  programs.rex = {
    enable = true;
    # The guard is added through home-manager's programs.ssh, which would take
    # over ~/.ssh/config. Without it the server simply doesn't claim the
    # xterm-rex TERM, so nothing breaks over ssh.
    sshGuard = false;
  };

  services.rex.enable = true;

  # The Windows client under Wine, on this server: `rex-wine`, or "Rex (Windows)"
  # in the launcher. The vm appears as a second machine because it is saved as a
  # host on this server (`rex hosts add vm ssh://vm@vm`), so the app needs no ssh.
  programs.rex-wine = {
    enable = true;
    # 0.1.1-preview.61; rex-wine pins an older build. Add it to the store once with
    # `nix run github:b0o/rex-wine-flake#fetch-app -- --as-is <installer.exe>`.
    # shortcut: pinned by hash; drop app.* once rex-wine pins preview.61 or newer.
    app = {
      hash = "sha256-/e/YjGB94HaGCJJwz84KEpAsp5EiXYvIpq6XSU9G4WI=";
      version = "0.1.1-preview.61";
    };
    defaultShell = "zsh";
    settings."client.label" = "laptop";
    # Written only when the prefix has no config.ini yet.
    initialConfig = builtins.readFile ../../dotfiles/rex/config.ini;
    # Its Include needs home-manager's programs.ssh, which nixstart leaves off;
    # ~/.ssh/config sets no ControlMaster, and ssh hosts go through the server.
    ssh.disableMultiplexing = false;
  };

  # Rex Rune's look, matched to Ghostty (home/desktop/apps/ghostty.nix): the
  # font, 10 pt, bar cursor, copy on select, 95% opacity. Ligatures are off by
  # default and Rose Pine is picked in the app. workspace.json also holds the
  # hosts and sessions Rex Rune writes as you use it, so these keys are merged
  # in on each apply rather than the file being replaced. Restart Rex Rune after
  # an apply: a running one saves its own copy over them.
  home.activation.rexRuneSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    f="${config.xdg.configHome}/rex-rune/workspace.json"
    run mkdir -p "$(dirname "$f")"
    [ -s "$f" ] || echo '{}' > "$f"
    ${lib.getExe pkgs.jq} '. * {
      font_family: "JetBrainsMono Nerd Font",
      font_size: 10,
      font_size_unit: "pt",
      terminal: { cursor_style: "bar", copy_on_selection: true },
      interface: { background_opacity: 0.95 }
    }' "$f" > "$f.tmp" && run mv "$f.tmp" "$f"
  '';

  # Rex Rune's key bindings, ported from the Windows client's [keybinds] in
  # dotfiles/rex/config.ini (which Rex Rune does not read): the Ctrl+B prefix
  # as in Ghostty and tmux. Keep the two in step. Punctuation uses
  # physical key names ([Quote] etc.) so Shift doesn't change the key.
  # shortcut: the Windows sticky resize mode (prefix + Ctrl+arrow) is left out;
  # it needs a key mode in a Rex init.lua, since shortcuts.json can't scope keys to one.
  xdg.configFile."rex-rune/shortcuts.json".text =
    let
      bind = action: args: keys: map (k: { keys = k; inherit action; } // (if args == null then { } else { inherit args; })) keys;
      dir = action: direction: bind action { inherit direction; };
      tab = n: bind "client.tab.goto" { index = n; } [ "f${toString n}" "ctrl+shift+[Digit${toString n}]" ];
    in
    builtins.toJSON {
      shortcuts =
        bind "pane.send_key" { key = "ctrl+b"; } [ "ctrl+b>b" ]
        ++ bind "pane.send_key" { key = "ctrl+l"; } [ "ctrl+b>ctrl+l" ]
        ++ bind "client.config.reload" null [ "ctrl+b>shift+r" ]
        ++ bind "client.tab.new" null [ "ctrl+b>c" "ctrl+shift+t" ]
        ++ bind "client.tab.rename" null [ "ctrl+b>r" "ctrl+b>shift+t" ]
        ++ bind "client.tab.next" null [ "ctrl+b>[Period]" "ctrl+tab" "ctrl+shift+[BracketRight]" ]
        ++ bind "client.tab.previous" null [ "ctrl+b>p" "ctrl+shift+tab" "ctrl+shift+[BracketLeft]" ]
        ++ dir "client.tab.move" "left" [ "ctrl+shift+left" "ctrl+shift+pageup" ]
        ++ dir "client.tab.move" "right" [ "ctrl+shift+right" "ctrl+shift+pagedown" ]
        ++ builtins.concatMap tab [ 1 2 3 4 5 6 7 8 ]
        # Rex has no "last tab"; going back through visited panes is the closest.
        ++ bind "client.history.back" null [ "ctrl+b>tab" "ctrl+b>shift+[Digit6]" "ctrl+alt+shift+[BracketLeft]" ]
        ++ bind "session.new" null [ "ctrl+b>n" "ctrl+b>shift+n" "ctrl+shift+n" ]
        ++ dir "pane.split" "right" [ "ctrl+b>shift+[Digit5]" "ctrl+b>v" "alt+d" ]
        ++ dir "pane.split" "down" [ "ctrl+b>shift+[Quote]" "ctrl+b>[Minus]" "alt+shift+d" ]
        ++ bind "pane.close" null [ "ctrl+b>x" "ctrl+shift+w" ]
        ++ bind "pane.zoom" null [ "ctrl+b>z" "ctrl+shift+enter" ]
        ++ dir "pane.focus" "left" [ "ctrl+h" "ctrl+b>h" "alt+left" ]
        ++ dir "pane.focus" "down" [ "ctrl+j" "ctrl+b>j" "alt+down" ]
        ++ dir "pane.focus" "up" [ "ctrl+k" "ctrl+b>k" "alt+up" ]
        ++ dir "pane.focus" "right" [ "ctrl+l" "ctrl+b>l" "alt+right" ]
        # Rex Rune's amount is percent of the split (default 5), not cells as on Windows.
        ++ dir "pane.resize" "left" [ "ctrl+b>shift+h" "ctrl+alt+shift+left" ]
        ++ dir "pane.resize" "down" [ "ctrl+b>shift+j" ]
        ++ dir "pane.resize" "up" [ "ctrl+b>shift+k" ]
        ++ dir "pane.resize" "right" [ "ctrl+b>shift+l" "ctrl+alt+shift+right" ]
        ++ bind "pane.scroll" { lines = -1; } [ "ctrl+up" ]
        ++ bind "pane.scroll" { lines = 1; } [ "ctrl+down" ]
        ++ bind "client.search" null [ "ctrl+shift+[Slash]" "ctrl+shift+f" ]
        ++ bind "pane.copy_mode" null [ "ctrl+b>[BracketLeft]" "ctrl+shift+m" ];
    };
}
