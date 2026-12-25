# How Ghostty looks and behaves on every machine: ./ghostty.nix on Linux,
# hosts/macmini/home.nix on the Mac.
{
  theme = "Rose Pine";
  background-opacity = 0.95;
  background-blur = 10;
  font-family = "JetBrainsMono Nerd Font";
  font-feature = [
    "-dlig"
    "-calt"
    "-liga"
  ];
  cursor-style = "bar";
  cursor-style-blink = false;
  copy-on-select = "clipboard";
  shell-integration-features = "no-cursor";
  mouse-hide-while-typing = true;
}
