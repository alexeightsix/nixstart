# The packages of shared/tools.json that `wanted` picks and the platform has.
{
  lib,
  pkgs,
  wanted,
}:
let
  tools = builtins.fromJSON (builtins.readFile ../shared/tools.json);
  package = tool: pkgs.${tool.nix or tool.name} or null;
  available = p: p != null && lib.meta.availableOn pkgs.stdenv.hostPlatform p;
in
lib.filter available (map package (lib.filter wanted tools))
