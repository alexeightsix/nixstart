# `rex-float`: rex-float.sh says what it does. It uses the `rex` that is on PATH.
{
  writeShellApplication,
  coreutils,
  jq,
}:
writeShellApplication {
  name = "rex-float";
  runtimeInputs = [
    coreutils
    jq
  ];
  text = builtins.readFile ./rex-float.sh;
}
