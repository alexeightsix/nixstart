# The weather wallpaper: the base image with the current temperature drawn in
# the top-right corner of each screen, refreshed on a schedule. src/mac.rs is the
# Mac's half. See src/main.rs
# for the environment it reads.
{
  lib,
  stdenv,
  craneLib,
  makeWrapper,
  feh,
  dejavu_fonts,
}:
craneLib.buildPackage {
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
    ];
  };
  strictDeps = true;

  # Baked in as the default font (option_env!), and used by the render test.
  WALLPAPER_FONT = "${dejavu_fonts}/share/fonts/truetype/DejaVuSans-Bold.ttf";

  nativeBuildInputs = [ makeWrapper ];

  # On Linux it runs feh to apply the result, so feh has to be on its own PATH.
  postInstall = lib.optionalString stdenv.hostPlatform.isLinux ''
    wrapProgram "$out/bin/wallpaper" --prefix PATH : ${lib.makeBinPath [ feh ]}
  '';

  meta = {
    description = "Wallpaper with the current temperature drawn on it";
    mainProgram = "wallpaper";
  };
}
