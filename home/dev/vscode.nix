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
    "window.menuBarVisibility" = "compact";
    "window.commandCenter" = false;
    "workbench.layoutControl.enabled" = false;
    "workbench.browser.showInTitleBar" = false;
    "workbench.activityBar.location" = "hidden";
    "workbench.activityBar.compact" = true;
    "extensions.ignoreRecommendations" = true;

    # Copilot chat is off; Claude Code is the assistant.
    "chat.agent.enabled" = false;
    "chat.viewSessions.enabled" = false;
    "chat.contextUsage.enabled" = false;

    "git.autofetch" = true;
    "comments.thread.confirmOnCollapse" = "never";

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
    "extensions.autoUpdate" = "off";
    "extensions.autoCheckUpdates" = false;
    "telemetry.telemetryLevel" = "off";
    "intelephense.telemetry.enabled" = false;

    # Language servers from PATH rather than downloaded copies.
    "go.toolsManagement.checkForUpdates" = "off";
    "go.toolsManagement.autoUpdate" = false;
    "rust-analyzer.server.path" = "rust-analyzer";

    # gopls as lua/config/lsp.lua sets it up, and golangci-lint (v2) for
    # linting, as Neovim's diagnostics have it.
    "go.lintTool" = "golangci-lint-v2";
    # The extension looks for a binary named golangci-lint-v2 and downloads
    # one into ~/go/bin when it's missing; use the one on PATH instead.
    "go.alternateTools" = {
      "golangci-lint-v2" = "golangci-lint";
    };
    "gopls" = {
      analyses = {
        unusedparams = true;
        shadow = false;
        nilness = true;
        unusedwrite = true;
        useany = true;
        ST1000 = false;
        ST1003 = false;
        QF1008 = false;
      };
      staticcheck = true;
      gofumpt = true;
      usePlaceholders = true;
      completeUnimported = true;
      semanticTokens = true;
      deepCompletion = false;
      directoryFilters = [
        "-**/node_modules"
        "-**/.git"
      ];
      hints = {
        assignVariableTypes = true;
        compositeLiteralFields = true;
        constantValues = true;
        parameterNames = true;
        rangeVariableTypes = true;
      };
    };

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

      # shift+k in normal mode is Neovim's K (lua/config/keys.lua): the LSP
      # hover, which is a function's signature on a call. gopls shows only a
      # variable's type there, not its fields, so a second shift+k while the
      # hover is up peeks the type's definition: the struct itself.
      {
        key = "shift+k";
        command = "editor.action.showHover";
        when = "editorTextFocus && neovim.mode == normal && !editorHoverVisible";
      }
      {
        key = "shift+k";
        command = "editor.action.peekTypeDefinition";
        when = "editorTextFocus && neovim.mode == normal && editorHoverVisible";
      }
    ]
  );
in
{
  # The Go extension's other tools: the debugger, staticcheck, and the
  # generators behind "Go: Generate Unit Tests", "Add Tags To Struct Fields"
  # and "Generate Interface Stubs". gopls and golangci-lint come from
  # home/dev/neovim.nix.
  home.packages = with pkgs; [
    delve
    go-tools
    gotests
    gomodifytags
    impl
  ];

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
    ]
    # Go by GoLand (public preview): GoLand's Go analysis as a language
    # server. Not in nixpkgs yet. Disable golang.go in a workspace that uses
    # it, or both servers answer and every result shows up twice.
    ++ pkgs.vscode-utils.extensionsFromVscodeMarketplace [
      {
        publisher = "jetbrains";
        name = "goland-server";
        version = "0.0.181";
        arch = "linux-x64";
        hash = "sha256-esDnsZHBp1rMI4qMIadTWtJZ+bRFEUcqA6P+LpWES4Y=";
      }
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
