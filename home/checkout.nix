# Moves the checkout to its place (packages/move-checkout) before anything links into it.
{ lib, pkgs, ... }:
{
  home.activation.moveCheckout =
    lib.hm.dag.entryBetween
      [
        "linkGeneration"
        "linkPi"
        "agentPrompt"
      ]
      [ "writeBoundary" ]
      ''
        run ${lib.getExe pkgs.move-checkout}
      '';
}
