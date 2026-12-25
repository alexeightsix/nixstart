# Config files written once and then left alone, for programs that rewrite their
# own settings (flameshot, vicinae, VS Code): a store symlink would be read-only.
{ config, lib, ... }:
{
  options.nixstart.seededFiles = lib.mkOption {
    type = lib.types.attrsOf lib.types.path;
    default = { };
    example = lib.literalExpression ''{ "flameshot/flameshot.ini" = ./flameshot.ini; }'';
    description = "Files to copy into ~/.config, by path, when they don't exist yet.";
  };

  config.home.activation.seedFiles = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    lib.concatStrings (
      lib.mapAttrsToList (path: source: ''
        if [ ! -e "${config.xdg.configHome}/${path}" ]; then
          run mkdir -p "$(dirname "${config.xdg.configHome}/${path}")"
          run install -m 0644 ${source} "${config.xdg.configHome}/${path}"
        fi
      '') config.nixstart.seededFiles
    )
  );
}
