# `creds`: one folder of logins on the Mac, the laptop and the server
# (creds.sh says how). hosts/common/creds.nix and hosts/studio/home.nix run
# the Syncthing it uses. The Orbs, where agents run
# freely, get a copy (hosts/orb/config.toml).
{
  writeShellApplication,
  coreutils,
  curl,
  diffutils,
  findutils,
  gh,
  gnugrep,
  gnused,
  jq,
  openssh,
  python3Minimal,
}:
let
  # The Mac's Syncthing ID. Not a secret: a machine still needs a yes on the Mac.
  hubId = "R4VF4FR-GC3M7ND-XRDQD6N-CR5IO3G-KZUQIBR-LUXB4C6-Q4HESQA-UH6TLA7";
in
writeShellApplication {
  name = "creds";
  runtimeInputs = [
    coreutils
    curl
    diffutils
    findutils
    gh
    gnugrep
    gnused
    jq
    openssh
    python3Minimal
  ];
  text = builtins.replaceStrings [ "@hubId@" "@claudeToken@" ] [ hubId "${./claude-token.py}" ] (
    builtins.readFile ./creds.sh
  );
  excludeShellChecks = [ "SC2015" ];
}
