# The fonts the terminals, editors and desktops here use.
{ pkgs, ... }:
{
  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    jetbrains-mono
    inter # the control panel's interface font (packages/ui)
  ];
}
