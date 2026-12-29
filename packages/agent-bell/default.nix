# `agent-bell`: what waits for you in Rex, in the Mac's menu bar and as a notification.
{ buildGoModule, lib }:
buildGoModule {
  pname = "agent-bell";
  version = "0.1.0";
  src = ./.;
  vendorHash = null;

  meta = {
    description = "What waits for you in Rex, in the menu bar and as a notification";
    mainProgram = "agent-bell";
    platforms = lib.platforms.darwin;
  };
}
