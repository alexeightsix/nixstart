# tab-title: an agent in a tab of the server's Rex names that tab (hosts/server/agents.nix tells it to).
# A name someone typed on the tab wins. Not for orbs: their tabs are named by the Orbs block.
{
  lib,
  runCommand,
  makeWrapper,
  bash,
  coreutils,
  gnused,
  gawk,
  jq,
  util-linux,
}:
runCommand "tab-title"
  {
    nativeBuildInputs = [ makeWrapper ];
    meta = {
      description = "Name the Rex tab an agent runs in, unless someone named it";
      mainProgram = "tab-title";
      platforms = lib.platforms.linux;
    };
  }
  ''
    install -Dm755 ${./tab-title} $out/bin/tab-title
    substituteInPlace $out/bin/tab-title --replace-fail '#!/usr/bin/env bash' '#!${lib.getExe bash}'
    # rex comes from the PATH of the tab, as the version of the server that runs it.
    wrapProgram $out/bin/tab-title --prefix PATH : ${lib.makeBinPath [ coreutils gnused gawk util-linux jq ]}
  ''
