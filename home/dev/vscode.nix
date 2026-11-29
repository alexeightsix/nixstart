# VS Code, for reviewing pull requests, set up to feel like the rest of the
# desktop.
#
# - GitHub Pull Requests checks a PR out, shows each file's diff, and reads
#   and writes its review comments without leaving the editor.
# - vscode-neovim runs the real Neovim (dotfiles/nvim, through
#   ~/.config/nvim) for editing, so the keymaps are the same ones.
# - The language extensions match lua/config/lsp.lua's servers. gopls,
#   rust-analyzer and the rest come from PATH (home/dev/neovim.nix, rustup),
#   as they do for Neovim. templ has no nixpkgs extension: install it from
#   the marketplace if it's wanted.
# - The font is Ghostty's and herdr's: JetBrainsMono Nerd Font at 10pt
#   (13.33px), ligatures off. The theme is Rosé Pine, as in Neovim, Ghostty
#   and herdr.
#
# settings.json and keybindings.json are seeded once and then left alone, as flameshot.ini is
# (lib/home.nix): VS Code's own settings UI writes to it. Extensions installed
# by hand from the marketplace still work; this guarantees the ones below.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  helpers = import ../../lib/home.nix { inherit lib config; };

  font = "'JetBrainsMono Nerd Font', monospace";
  fontSize = 13.33;

  prettier = {
    "editor.defaultFormatter" = "esbenp.prettier-vscode";
  };

  settings = (pkgs.formats.json { }).generate "vscode-settings.json" ({
    "workbench.colorTheme" = "Rosé Pine";
    "workbench.startupEditor" = "none";
    "window.menuBarVisibility" = "toggle";

    "editor.fontFamily" = font;
    "editor.fontSize" = fontSize;
    "editor.fontLigatures" = false;
    "terminal.integrated.fontFamily" = font;
    "terminal.integrated.fontSize" = fontSize;

    # dotfiles/nvim/lua/config/options.lua, as near as VS Code has it.
    "editor.lineNumbers" = "relative";
    "editor.tabSize" = 2;
    "editor.insertSpaces" = true;
    "editor.wordWrap" = "off";
    "editor.cursorSurroundingLines" = 8;
    "editor.renderLineHighlight" = "line";
    "editor.glyphMargin" = true;
    "editor.minimap.enabled" = false;

    # Ghostty's cursor: a bar that doesn't blink.
    "editor.cursorStyle" = "line";
    "editor.cursorBlinking" = "solid";

    # Neovim does the editing, on its own thread.
    "vscode-neovim.neovimExecutablePaths.linux" = "${config.home.profileDirectory}/bin/nvim";
    "extensions.experimental.affinity" = {
      "asvetliakov.vscode-neovim" = 1;
    };

    # Versions come from the lockfile, not VS Code.
    "update.mode" = "none";
    "extensions.autoUpdate" = false;
    "extensions.autoCheckUpdates" = false;
    "telemetry.telemetryLevel" = "off";
    "intelephense.telemetry.enabled" = false;

    # Language servers from PATH rather than downloaded copies.
    "go.toolsManagement.checkForUpdates" = "off";
    "go.toolsManagement.autoUpdate" = false;
    "rust-analyzer.server.path" = "rust-analyzer";

    "[javascript]" = prettier;
    "[javascriptreact]" = prettier;
    "[typescript]" = prettier;
    "[typescriptreact]" = prettier;
    "[json]" = prettier;
    "[css]" = prettier;
  });
  # Toggle the GitHub Pull Requests sidebars (the activity bar is hidden):
  # ctrl+alt+p the PR list, ctrl+alt+r the checked-out PR's review. Each key
  # opens its view, or closes the sidebar when that view is already showing.
  togglePane =
    key: container:
    let
      view = "workbench.view.extension.${container}";
      shown = "sideBarVisible && activeViewlet == '${view}'";
    in
    [
      {
        inherit key;
        command = view;
        when = "!(${shown})";
      }
      {
        inherit key;
        command = "workbench.action.closeSidebar";
        when = shown;
      }
    ];

  keybindings = (pkgs.formats.json { }).generate "vscode-keybindings.json" (
    togglePane "ctrl+alt+p" "github-pull-requests"
    ++ togglePane "ctrl+alt+r" "github-pull-request"
    # space e in the editor is Neovim's <leader>e (lua/config/keys.lua); this
    # one closes the sidebar again once it has focus.
    ++ [
      {
        key = "space e";
        command = "workbench.action.toggleSidebarVisibility";
        when = "sideBarFocus && !inputFocus";
      }
    ]
  );
in
{
  programs.vscode = {
    enable = true;
    package = pkgs.vscode;

    profiles.default.extensions = with pkgs.vscode-extensions; [
      github.vscode-pull-request-github
      asvetliakov.vscode-neovim
      mvllow.rose-pine

      # Claude Code: /ide in a terminal session connects to this window
      # (diffs here, the selection as context); its panel resumes sessions.
      anthropic.claude-code

      # lua/config/lsp.lua's servers.
      golang.go
      dbaeumer.vscode-eslint
      bradlc.vscode-tailwindcss
      esbenp.prettier-vscode
      ms-azuretools.vscode-containers
      bmewburn.vscode-intelephense-client
      rust-lang.rust-analyzer
      sumneko.lua
    ];
  };

  home.activation.seedVscodeKeybindings = helpers.mkSeededFile {
    target = "${config.xdg.configHome}/Code/User/keybindings.json";
    source = keybindings;
  };

  home.activation.seedVscodeSettings = helpers.mkSeededFile {
    target = "${config.xdg.configHome}/Code/User/settings.json";
    source = settings;
  };
}
