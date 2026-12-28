# `burn-bar`: the usage limits of Claude, Codex and Neon, from burn on the server, in the Mac's
# menu bar: a figure per agent, and every limit in the menu. Built like packages/agent-bell.
{ buildGoModule, lib }:
buildGoModule {
  pname = "burn-bar";
  version = "0.1.0";
  src = ./.;
  vendorHash = null;
  subPackages = [ "." ]; # burn-bar itself, not tools/mkicons
  __darwinAllowLocalNetworking = true; # bar tests talk to a local test server

  meta = {
    description = "Usage limits of Claude, Codex and Neon, from burn, in the menu bar";
    mainProgram = "burn-bar";
    platforms = lib.platforms.darwin;
  };
}
