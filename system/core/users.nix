# The account, its password, and the groups the enabled modules need it in.
#
# With no password set the account cannot log in at all (lightdm rejects an
# empty password, and sudo needs one), so one of the two password sources
# below has to be set or the build fails.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.system;
  sops = config.sops.secrets or { };
  hasSopsPassword = sops ? user-password;
in
{
  programs.zsh.enable = true;

  # The user's .zshrc (home/shell/zsh.nix) runs compinit through
  # oh-my-zsh and sets its own prompt, so /etc/zshrc doing both first only
  # doubled them: a second compinit, with its compaudit scan of every
  # completion directory, was the largest single cost of opening a shell.
  programs.zsh.enableGlobalCompInit = false;
  programs.zsh.promptInit = "";
  # LS_COLORS comes from a file generated at build time instead; see
  # home/shell/zsh.nix.
  programs.zsh.enableLsColors = false;

  # An account nobody can log into is worse than a weak first password, and
  # far harder to notice — it looks fine until the first boot.
  assertions = [
    {
      assertion = hasSopsPassword || cfg.user.initialPassword != null;
      message = ''
        No password for ${cfg.user.name} on ${config.networking.hostName}.
        Either add a `user-password` secret to secrets/${config.networking.hostName}.yaml
        (a hash from `mkpasswd -m yescrypt`), or set
        nixstart.system.user.initialPassword and change it after first boot.
      '';
    }
  ];

  # Pinned, and a group of its own rather than the shared `users`: files in /home
  # carry these numbers, so an account that came back with others would own none
  # of them.
  users.groups.${cfg.user.name}.gid = 1000;

  users.users.${cfg.user.name} = {
    isNormalUser = true;
    uid = 1000;
    group = cfg.user.name;
    description = cfg.user.fullName;
    shell = pkgs.zsh;
    hashedPasswordFile = lib.mkIf hasSopsPassword sops.user-password.path;
    initialPassword = lib.mkIf (!hasSopsPassword) cfg.user.initialPassword;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
    ]
    ++ cfg.user.extraGroups;
  };

  security.sudo.execWheelOnly = true;

  # A password typed once holds for sudo's timeout across all of the user's
  # processes, not per terminal: agents have no terminal, so
  # per-tty caching asked again on every command ("if i already added my
  # sudo pw dont re-prompt"). Any process of the user's can then use sudo
  # for those minutes.
  security.sudo.extraConfig = ''
    Defaults:${cfg.user.name} timestamp_type=global
  '';

  # No sudo password for the rebuild itself.
  #
  # A coding agent has no terminal to type a sudo password into, so without
  # this it cannot apply what it edits. This is effectively root (the flake
  # is user-writable); acceptable on a single-user laptop with an encrypted
  # disk, not elsewhere. Named by /run/current-system/sw/bin because a store
  # path would stop matching at the next generation.
  security.sudo.extraRules = [
    {
      users = [ cfg.user.name ];
      commands = [
        {
          command = "/run/current-system/sw/bin/nixos-rebuild";
          options = [ "NOPASSWD" ];
        }
        # hosts/laptop/apply.sh starts this first when a failed activation has
        # left the daemon down, and a password prompt there would block
        # the rebuild before it began. Spelled out with its argument, so
        # it permits this one unit and not `systemctl start` in general.
        {
          command = "/run/current-system/sw/bin/systemctl start nix-daemon.socket";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];
}
