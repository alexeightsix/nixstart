# `workspace up`: main.go says what it does. It uses the `rex` that is on PATH.
{ buildGoModule, lib }:
buildGoModule {
  pname = "workspace";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./go.sum
      (lib.fileset.fileFilter (f: f.hasExt "go") ./.)
    ];
  };
  vendorHash = "sha256-QE/EwVzMqUO24ZAl0WBibGx6x0kNo1AUTZtfnQvX50k=";
  meta.mainProgram = "workspace";
}
