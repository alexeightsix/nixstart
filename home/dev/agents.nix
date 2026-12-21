# Coding agents. Pi's configuration is handled separately, in pi.nix.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home;

  # `agent-apply` on PATH, execing the script in the working checkout.
  #
  # A thin wrapper rather than the script inlined into the store, and
  # deliberately: the point of this one is that an agent can edit the
  # configuration and then apply it, and a store copy could only ever apply
  # the version of itself that was built — so fixing agent-apply would
  # require an agent-apply that already worked. Reading it from the checkout
  # at run time breaks that circle, and matches what `checkout` is for
  # everywhere else in this repository.
  #
  # tmux is named here rather than assumed: the script is started by an agent
  # whose environment is whatever spawned it, and the one thing it cannot do
  # without is the session it runs the rebuild in.
  agentApply = pkgs.writeShellApplication {
    name = "agent-apply";
    runtimeInputs = [
      pkgs.tmux
      pkgs.coreutils
    ];
    text = ''
      exec ${cfg.checkout}/scripts/apply/agent-apply.sh "$@"
    '';
  };
in
{
  config = lib.mkIf cfg.agents {
    home.packages = [
      pkgs.claude-code
      pkgs.claude-desktop # packages/claude-desktop, the official Linux beta
      pkgs.opencode-desktop # packages/opencode-desktop, the native 2.6 rewrite
      pkgs.grok-cli
      # Google's agents, for Gemini 4 Neon (a hosted model; nothing runs locally).
      pkgs.antigravity-ide
      pkgs.antigravity-cli # replaces gemini-cli, which Google retired

      # herdr, the agent multiplexer: the TUI from nixpkgs, and the desktop
      # app (with its herdr-core server) from packages/herdr-app.
      pkgs.herdr
      pkgs.herdr-app

      pkgs.tern # packages/tern, Stencil's terminal workspace

      # Lets Claude Code see the screen and use the mouse and keyboard. It is
      # an MCP server, added to Claude Code once by hand:
      # ("computer-use" is reserved for Claude Code's macOS-only built-in):
      #   claude mcp add --scope user desktop -- computer-use-linux mcp
      (pkgs.callPackage ../../packages/computer-use-linux { })

      # Applying a nix change is part of an agent's work here, not something
      # handed back to be run by hand. See scripts/apply/agent-apply.sh for what it
      # does about the two things that otherwise stop it — the terminal dying
      # mid-rebuild, and a sudo prompt nothing can answer.
      agentApply
    ];

    # GTK and Qt apps join the accessibility bus only with this on, so the
    # desktop MCP server can read their buttons and fields by name.
    dconf.settings."org/gnome/desktop/interface".toolkit-accessibility = true;

    # rose-pine is one of herdr's built-in themes, so naming it is enough.
    # The file becomes a read-only store symlink: herdr can no longer write
    # it (e.g. `herdr config reset-keys`), so change settings here instead.
    #
    # Keys follow the tmux/Ghostty set in home/desktop/apps/ghostty.nix. herdr's
    # prefix is already ctrl+b, and c, x, z, h/j/k/l are its defaults, so
    # only the differences are listed; herdr's own keys stay alongside.
    # n is a new workspace here as in tmux.conf, which moves next tab to `.`.
    xdg.configFile."herdr/config.toml".text = ''
      [theme]
      name = "rose-pine"

      [keys]
      split_vertical = ["prefix+v", "prefix+percent"]
      split_horizontal = ["prefix+minus", "prefix+double_quote"]
      rename_tab = ["prefix+shift+t", "prefix+r"]
      new_workspace = ["prefix+shift+n", "prefix+n"]
      next_tab = "prefix+period"
      resize_mode = ["prefix+ctrl+left", "prefix+ctrl+right", "prefix+ctrl+up", "prefix+ctrl+down"]
      focus_pane_left = ["prefix+h", "ctrl+h"]
      focus_pane_down = ["prefix+j", "ctrl+j"]
      focus_pane_up = ["prefix+k", "ctrl+k"]
      focus_pane_right = ["prefix+l", "ctrl+l"]
      move_tab_previous = "ctrl+shift+left"
      move_tab_next = "ctrl+shift+right"
    '';

    # The skills live in this repository, home/dev/skills, one folder each.
    # Every folder there is linked, live (into the checkout, not the store, so
    # an edit needs no rebuild), where agents look for skills: ~/.claude/skills
    # for Claude Code and ~/.agents/skills for Codex and the rest. ~/skills is
    # the whole folder, for you. A new folder is linked at the next apply;
    # home/dev/skills-off holds the ones that are kept but not linked.
    home.file =
      let
        link = config.lib.file.mkOutOfStoreSymlink;
        dir = "${cfg.checkout}/home/dev/skills";
        names = lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir ./skills));
      in
      {
        "skills".source = link dir;
      }
      // lib.listToAttrs (
        lib.concatMap (name: [
          (lib.nameValuePair ".claude/skills/${name}" { source = link "${dir}/${name}"; })
          (lib.nameValuePair ".agents/skills/${name}" { source = link "${dir}/${name}"; })
        ]) names
      );
  };
}
