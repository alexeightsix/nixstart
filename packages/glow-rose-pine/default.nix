# glow, with the Rose Pine style.
#
# The `md` alias is `glow`, and everything else on this desktop is Rose Pine —
# Ghostty's theme, the i3 bar, vicinae, Neovim. Upstream glow has no rose-pine
# style but reads one from a JSON file, so this is nixpkgs' glow with
# rose-pine.json as its default. `-s` or GLOW_STYLE still pick another.
{
  symlinkJoin,
  makeWrapper,
  glow,
}:
symlinkJoin {
  name = "glow-rose-pine-${glow.version}";
  paths = [ glow ];
  nativeBuildInputs = [ makeWrapper ];
  postBuild = ''
    wrapProgram $out/bin/glow --set-default GLOW_STYLE ${./rose-pine.json}
  '';
  meta = glow.meta // {
    description = "Render markdown on the CLI, with a Rose Pine style";
    mainProgram = "glow";
  };
}
