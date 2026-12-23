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

      # Lets Claude Code see the screen and use the mouse and keyboard. It is
      # an MCP server, added to Claude Code once by hand:
      # ("computer-use" is reserved for Claude Code's macOS-only built-in):
      #   claude mcp add --scope user desktop -- computer-use-linux mcp
      (pkgs.callPackage ../../packages/computer-use-linux { })

      # Token spend. agentsview (packages/agentsview, via the overlay) archives
      # and costs every agent's sessions, ~/.claude/projects included:
      # `agentsview report usage daily`, or the web UI the service below runs.
      pkgs.agentsview
      # Claude Code plan limits: the 5-hour and weekly windows, burn rate and a
      # forecast of when they run out. `claude-monitor` (also ccm, cmonitor).
      pkgs.claude-monitor

      # Applying a nix change is part of an agent's work here, not something
      # handed back to be run by hand. See scripts/apply/agent-apply.sh for what it
      # does about the two things that otherwise stop it — the terminal dying
      # mid-rebuild, and a sudo prompt nothing can answer.
      agentApply
    ];

    # agentsview's web UI and session sync, always up, on loopback only.
    # Upstream defaults to 127.0.0.1 too, and refuses a non-loopback host
    # without require_auth; the flag is spelled out so it can't drift. No
    # bearer token is needed on loopback. Should it ever be reached remotely
    # (an SSH tunnel), set `require_auth = true` in ~/.agentsview/config.toml;
    # the token is the generated `auth_token` in that same file.
    #
    # With this running, CLI commands (`report usage`, `session list`) talk to
    # it instead of starting a temporary daemon of their own. If one already
    # exists, `serve` replaces it, or exits 1 when a persistent one holds the
    # port. That is meant for service managers: Restart retries it.
    systemd.user.services.agentsview = {
      Unit = {
        Description = "agentsview: coding-agent sessions and spend, on 127.0.0.1:8090";
        After = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${lib.getExe pkgs.agentsview} serve --host 127.0.0.1 --port 8090 --no-browser --no-update-check";
        Restart = "on-failure";
        RestartSec = 10;
        Nice = 10;
      };
      Install.WantedBy = [ "default.target" ];
    };

    # In the launcher (AGENTS.md). agentsview's entry opens the UI the
    # service above serves. claude-monitor is a TUI, so it opens in ghostty.
    xdg.desktopEntries = {
      agentsview = {
        name = "AgentsView";
        genericName = "Coding agent sessions";
        comment = "Browse, search and cost every coding agent's sessions";
        exec = "${lib.getExe' pkgs.xdg-utils "xdg-open"} http://127.0.0.1:8090";
        terminal = false;
        icon = "utilities-system-monitor";
        categories = [ "Development" ];
        settings.Keywords = "agents;sessions;tokens;spend;cost;usage;claude;codex;";
      };
      claude-monitor = {
        name = "Claude Monitor";
        genericName = "Claude Code plan limits";
        comment = "Claude Code usage against the 5-hour and weekly limits";
        exec = "${lib.getExe config.programs.ghostty.package} -e ${lib.getExe pkgs.claude-monitor}";
        terminal = false;
        icon = "utilities-system-monitor";
        categories = [ "Development" ];
        settings.Keywords = "claude;usage;limits;tokens;plan;quota;monitor;";
      };
    };

    # GTK and Qt apps join the accessibility bus only with this on, so the
    # desktop MCP server can read their buttons and fields by name.
    dconf.settings."org/gnome/desktop/interface".toolkit-accessibility = true;

    # The skills live in this repository, home/dev/skills, one folder each.
    # Every folder there is linked, live (into the checkout, not the store, so
    # an edit needs no rebuild), where agents look for skills: ~/.claude/skills
    # for Claude Code and ~/.agents/skills for Codex and the rest. ~/skills is
    # the whole folder, for you. A new folder is linked at the next apply.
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
