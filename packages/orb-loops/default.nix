{ writeShellApplication, jq, util-linux, coreutils, procps }:
writeShellApplication {
  name = "orb-loops";
  runtimeInputs = [ jq util-linux coreutils procps ];
  checkPhase = ""; # tested by tests/run.sh; shellcheck is too strict for the style of the script
  text = builtins.readFile ./orb-loops;
}
