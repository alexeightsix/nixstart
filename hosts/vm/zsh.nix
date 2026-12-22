# The laptop's zsh, for vm and root: Dracula prompt, Atuin, fzf, zoxide and the
# aliases, from shared/. There is no home-manager here, so /etc/zshrc runs
# shared/zsh/rc.zsh.
{ pkgs, lib, ... }:
let
  shared = ../../shared;
  tools = builtins.fromJSON (builtins.readFile (shared + "/tools.json"));

  # Tools without a `nix` attribute come from home-manager modules on the
  # laptop; here they are packages like the rest. The language toolchains are
  # tools.nix's business.
  package = t:
    if t.name == "glow" then pkgs.callPackage ../../packages/glow-rose-pine { } # no overlay here
    else pkgs.${t.nix or t.name};
in {
  programs.zsh = {
    enable = true;
    # rc.zsh does these, through oh-my-zsh.
    enableGlobalCompInit = false;
    promptInit = "";
    interactiveShellInit = ''
      export NIXSTART_SHARED=${shared}
      ZSH=${pkgs.oh-my-zsh}/share/oh-my-zsh
      ZSH_CUSTOM=${pkgs.callPackage ../../packages/dracula-zsh-theme { }}
      NIXSTART_ZSH_HIGHLIGHT=${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
      source ${shared}/zsh/rc.zsh
    '';
  };
  users.defaultUserShell = pkgs.zsh;

  environment.systemPackages = map package (lib.filter (t: !(t ? language)) tools);
}
