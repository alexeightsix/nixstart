# The shared zsh (shared/zsh/rc.zsh: Dracula prompt, Atuin, fzf, zoxide, the
# aliases) and the command-line tools in shared/tools.json, as on the VM
# (hosts/vm/zsh.nix) and Windows. Tools that don't build on macOS are skipped.
{ pkgs, lib, ... }:
let
  shared = ../../shared;
  tools = builtins.fromJSON (builtins.readFile (shared + "/tools.json"));

  package =
    t:
    if t.name == "glow" then
      pkgs.callPackage ../../packages/glow-rose-pine { }
    else
      pkgs.${t.nix or t.name} or null;

  available = p: p != null && lib.meta.availableOn pkgs.stdenv.hostPlatform p;
in
{
  programs.zsh = {
    enable = true;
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

  environment.systemPackages = lib.filter available (
    map package (lib.filter (t: !(t ? language)) tools)
  );
}
