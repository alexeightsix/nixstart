# `rex-up`: rex-up.sh says what it does. It uses the `rex` that is on PATH.
{
  writeShellApplication,
  coreutils,
  jq,
  yq-go,
}:
writeShellApplication {
  name = "rex-up";
  runtimeInputs = [
    coreutils
    jq
    yq-go
  ];
  text = builtins.readFile ./rex-up.sh;
}
