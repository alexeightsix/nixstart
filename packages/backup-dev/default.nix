# `backup-dev`: the one-way backup of ~/dev from this laptop to the VM
# (backup-dev.sh says how). home.nix runs it at login and every hour; the
# control panel's Backup tab ($mod+s) shows its runs and starts one.
{
  writeShellApplication,
  coreutils,
  gnugrep,
  gnused,
  jq,
  openssh,
  rsync,
  util-linux,
}:
writeShellApplication {
  name = "backup-dev";
  runtimeInputs = [
    coreutils
    gnugrep
    gnused
    jq
    openssh
    rsync
    util-linux # flock
  ];
  text = builtins.readFile ./backup-dev.sh;
  # SC2029: the ssh command lines expand here on purpose (paths this script
  # makes). SC2016: `prepare` is a script for the VM, its $s are its own.
  excludeShellChecks = [
    "SC2029"
    "SC2016"
  ];
}
