# agent-picker: what a new tab in the server's Rex opens: a menu of Claude, Neon and Codex with
# each one's usage under it, read from burn's snapshot (hosts/server/usage-tools.nix, :8888).
{
  lib,
  runCommand,
  makeWrapper,
  bash,
  curl,
  jq,
  coreutils,
  ncurses,
}:
runCommand "agent-picker"
  {
    nativeBuildInputs = [ makeWrapper ];
    meta = {
      description = "Menu of coding agents with their usage, for a new Rex tab";
      mainProgram = "agent-picker";
      platforms = lib.platforms.linux;
    };
  }
  ''
    install -Dm755 ${./agent-picker} $out/bin/agent-picker
    substituteInPlace $out/bin/agent-picker --replace-fail '#!/usr/bin/env bash' '#!${lib.getExe bash}'
    # stty (coreutils) and the agents themselves come from the PATH of the tab.
    wrapProgram $out/bin/agent-picker --prefix PATH : ${lib.makeBinPath [ curl jq coreutils ncurses ]}
  ''
