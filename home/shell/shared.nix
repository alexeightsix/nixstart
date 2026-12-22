# The tools NixOS and Windows both install, from shared/tools.json. Those
# without a `nix` attribute come from their programs.* modules.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixstart.home;
  tools = builtins.fromJSON (builtins.readFile ../../shared/tools.json);
  wanted = t: t ? nix && (!(t ? language) || builtins.elem t.language cfg.languages);
in
{
  home.packages = map (t: lib.getAttrFromPath (lib.splitString "." t.nix) pkgs) (
    lib.filter wanted tools
  );
}
