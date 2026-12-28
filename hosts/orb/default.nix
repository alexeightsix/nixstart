# orb: every Orb, on the Mac (OrbStack), the server and the laptop (Incus). The server's tools and
# shell, without its disks, backups and brief bot. The orbs flake makes it work under each
# driver (flake.nix), and README.md says how to use them.
{ lib, pkgs, ... }:
let
  # What a new orb's ~/.claude.json starts with: no welcome screen, the dev folder trusted, and
  # the MCP servers every Claude gets.
  claudeJson = builtins.toJSON {
    hasCompletedOnboarding = true;
    projects."/home/server/dev".hasTrustDialogAccepted = true;
    mcpServers = import ../../shared/claude-mcp.nix { inherit pkgs; };
  };

  # The machine that runs the Orbs. The Mac's are ARM. Intel ones are the same on the server
  # and the laptop, so agents are told how to find out.
  onMac = pkgs.stdenv.hostPlatform.isAarch64;
  host = if onMac then "studio" else "server@server"; # the user the daemon runs as
  where = lib.optionalString (!onMac) ''
    `server@server` below is the server. If `ssh server@server orbs ls` doesn't show this orb, it runs on the laptop: use `alex@xps` instead, everywhere below.

  '';
  notify =
    if onMac then
      ''ssh studio "osascript -e 'display notification \"TEXT\" with title \"$(hostname)\"'"''
    else
      ''ssh server@server "rex run -s Orbs --focus=false -- printf '\\033]777;notify;$(hostname);TEXT\\007'"'';
in
{
  imports = [
    ./tools.nix
    ../server/tools.nix
    ../common/ssh.nix
    ../common/zsh.nix
    (import ../common/caches.nix "/var/cache/shared")
  ];

  orbs = {
    user = "server";
    uid = 501;
    # What agents are told, after what orbs says itself.
    extraPrompt = builtins.replaceStrings [ "@where@" "@host@" "@notify@" ] [ where host notify ] (
      builtins.readFile ../../shared/agents.md + "\n" + builtins.readFile ./prompt.md
    );
  };

  # The driver names each machine.
  networking.hostName = lib.mkForce "";

  users.defaultUserShell = pkgs.zsh;
  # The shared logins in every shell, also for a command over SSH or `orbs exec`.
  programs.zsh.shellInit = "source ${../../shared/zsh/env.zsh}";
  users.users.server.extraGroups = [ "docker" ];
  virtualisation.docker.enable = true;

  # Claude skips its welcome, uses the shared login (config.toml) and has the MCP
  # servers in shared/claude-mcp.nix.
  systemd.tmpfiles.rules = [
    "f /home/server/.claude.json 0600 server users - ${claudeJson}"
  ];

  time.timeZone = "America/Toronto";
  system.stateVersion = "25.11";
}
