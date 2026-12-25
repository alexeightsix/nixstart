# `healthcheck`, on every machine: healthcheck.sh says what it does.
{
  lib,
  stdenv,
  writeShellApplication,
  coreutils,
  gawk,
  gh,
  gnugrep,
  jq,
  openssh,
  perl,
  tailscale,
}:
writeShellApplication {
  name = "healthcheck";
  runtimeInputs = [
    coreutils
    gawk
    gh
    gnugrep
    jq
    openssh
    perl
  ]
  ++ lib.optional stdenv.hostPlatform.isLinux tailscale; # the Mac has the app's
  bashOptions = [
    "nounset"
    "pipefail"
  ];
  text = builtins.readFile ./healthcheck.sh;
}
