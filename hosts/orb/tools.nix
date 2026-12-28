# The development tools in an Orb, besides the server's (../server/tools.nix) and all of
# shared/tools.json.
{ pkgs, ... }:
{
  imports = [ ../../system/nix/nix-ld.nix ]; # binaries that npm, pip and playwright download

  nixstart = {
    languageTools = true;
    # Neovim is below, and Rust is the server's, not rustup's.
    withoutTools = [
      "nvim"
      "rustup"
    ];
  };

  environment.systemPackages = with pkgs; [
    # Agents, with the server's claude-code and codex.
    opencode
    grok-cli
    antigravity-cli
    pi-coding-agent

    # A browser for agents to test web apps in: headless, through the
    # chrome-devtools MCP server (shared/claude-mcp.nix) or Playwright.
    chromium

    # Languages
    python3
    php
    phpPackages.composer
    clippy
    rustfmt
    rust-analyzer
    lua
    luarocks

    # Language servers, linters and formatters
    gopls
    golangci-lint
    templ
    typescript-language-server
    vscode-langservers-extracted
    tailwindcss-language-server
    dockerfile-language-server
    docker-compose-language-service
    prettierd

    # Databases, for their clients
    postgresql
    mariadb.client

    docker-compose
    lazydocker
  ];

  # Plain: no config and no plugins.
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    withNodeJs = false;
    withPython3 = false;
    withRuby = false;
  };

  # As on the other machines. Name and email come from the host.
  programs.git.config = {
    include.path = "${../../shared/git/config}";
    core.pager = "delta";
    interactive.diffFilter = "delta --color-only";
    credential."https://github.com".helper = "!gh auth git-credential";
    credential."https://gist.github.com".helper = "!gh auth git-credential";
  };
}
