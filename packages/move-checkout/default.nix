# `move-checkout`: move-checkout.sh says what it does.
# shortcut: drop it, home/checkout.nix and the server's unit once every machine has moved.
{ writeShellApplication, coreutils }:
writeShellApplication {
  name = "move-checkout";
  runtimeInputs = [ coreutils ];
  text = builtins.readFile ./move-checkout.sh;
}
