# `rex-tailnet`: rex-tailnet.sh says what it does. It uses the system's own `ssh`.
{
  writeShellApplication,
  coreutils,
  gnugrep,
  jq,
}:
writeShellApplication {
  name = "rex-tailnet";
  runtimeInputs = [
    coreutils
    gnugrep
    jq
  ];
  text = builtins.readFile ./rex-tailnet.sh;
}
