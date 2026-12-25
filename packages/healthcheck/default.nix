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
  util-linux,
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
  ++ lib.optionals stdenv.hostPlatform.isLinux [
    tailscale # the Mac has the app's
    util-linux
  ];
  bashOptions = [
    "nounset"
    "pipefail"
  ];
  text = builtins.readFile ./healthcheck.sh;
}
