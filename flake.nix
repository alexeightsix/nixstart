{
  description = "nixstart: all of Alex's machines";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # The server (hosts/server) stays on stable.
    nixpkgs-server.url = "github:NixOS/nixpkgs/nixos-26.11";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Machine-local secrets. See system/core/secrets.nix.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pi: not in nixpkgs, and its npm tarball has no lockfile; this flake
    # builds it from source. Only its pi package is used, not the overlay.
    # No nixpkgs follows: its npmDepsHash is tied to its own nixpkgs.
    coding-agents.url = "github:kissgyorgy/coding-agents";

    # Ghostty from a pinned main commit; bump it by editing this line. No
    # nixpkgs follows: upstream pins the Zig/GTK it is tested against. Its
    # binary cache is repeated in system/nix/settings.nix, because a
    # dependency's nixConfig does not apply to this flake.
    ghostty.url = "github:ghostty-org/ghostty/ca91d0a24e67b3eecdb23c943227cd2b3908747b";

    # witr — "why is this running?": traces a process, port, container or file
    # back to the chain that started it. Taken from its own flake.
    witr = {
      url = "github:pranshuparmar/witr";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Rust builds with the dependencies as their own derivation, so changing
    # packages/control-panel recompiles the panel and not GPUI's ~700 crates.
    crane.url = "github:ipetkov/crane";

    # Rose Pine for GTK, so Thunar and the other GTK applications match
    # Ghostty, the bar, vicinae and Neovim. nixpkgs had this and removed it —
    # see packages/rose-pine-gtk-theme for what that was about — so it is built
    # from the same upstream here. The icons are still nixpkgs'
    # `rose-pine-icon-theme`, which survived.
    rose-pine-gtk-theme = {
      url = "github:Fausto-Korpsvart/Rose-Pine-GTK-Theme";
      flake = false;
    };

    # Rex, Superlogical's terminal multiplexer: its own prebuilt flake, with
    # the home-manager module used in home/dev/rex.nix. The channel URL locks
    # to a per-release URL, so `nix flake update` moves it to the newest preview.
    # Preview, not stable: custom Lua block types (shared/dotfiles/rex/agent-widgets) need
    # 1.1.0-preview.2 or newer.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # rex-wine: the Rex client under Wine (b0o/rex-wine-flake), with its
    # home-manager module used in home/dev/rex.nix. No nixpkgs follows, so its
    # patched Wine comes from its Cachix cache (system/nix/settings.nix).
    rex-wine.url = "github:b0o/rex-wine-flake";

    # nix-darwin for the Mac mini (hosts/studio). Master follows
    # nixpkgs-unstable, like the nixpkgs input above.
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Homebrew itself and its cask list, pinned, so the Mac installs the same
    # app versions, by checksum, until these move. `nix flake update` won't
    # move homebrew-cask while its URL names a commit: edit it to upgrade apps.
    nix-homebrew.url = "github:zhaofengli/nix-homebrew/b279e781fbfede43b2b20e7278cf3c5312ca3301";
    homebrew-cask = {
      url = "github:Homebrew/homebrew-cask/9c385c70b6c94c8d8f55817eca2482176c60c6d5";
      flake = false;
    };

    # Hex, local voice dictation, with its home-manager module used in
    # home/desktop/apps/hex.nix. Follows nixpkgs: on its own pinned glibc it
    # finds no Vulkan adapter and its window never opens (upstream docs/nix.md).
    hex = {
      url = "github:anomalyco/hex";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Disposable machines for coding agents (hosts/orb), and the daemon that makes them.
    orbs = {
      url = "github:alexeightsix/orbchestra";
      inputs.nixpkgs.follows = "nixpkgs-server";
    };

    # The Neovim prompt for agents in Rex. Private: a machine that installs it, or updates
    # this, has to be logged in with `gh auth login`.
    agentvim = {
      url = "git+https://github.com/alexeightsix/agentvim";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      home-manager,
      ...
    }:
    let
      inherit (nixpkgs) lib;

      # What nixpkgs allows and adds, on every machine.
      nixpkgsConfig = {
        overlays = [ (import ./overlays.nix inputs) ];
        config = {
          allowUnfreePredicate = import ./lib/unfree.nix lib;

          # androidenv reads this directly; lib/unfree.nix alone does not
          # open it. Set here, beside the allowlist, as acceptance of the SDK terms.
          android_sdk.accept_license = true;
        };
      };

      # The start of every machine: hosts/common, plus what only it has in
      # hosts/<name>.
      host = name: {
        imports = [
          ./hosts/common
          ./hosts/${name}
        ];
        networking.hostName = name;
        nixpkgs = nixpkgsConfig;
        # The nixstart commit, for `nixos-version --json` and `darwin-version --json`
        # ("<rev>-dirty" when applied from uncommitted changes).
        system.configurationRevision = self.rev or self.dirtyRev or null;
      };

      specialArgs = { inherit inputs; };

      # home-manager as a module, so one switch does both halves.
      homeManager = {
        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          backupFileExtension = "backup";
          extraSpecialArgs = specialArgs;
        };
      };

      forAllSystems =
        f:
        lib.genAttrs [ "x86_64-linux" "aarch64-darwin" ] (
          system: f (import nixpkgs (nixpkgsConfig // { inherit system; }))
        );
    in
    {
      # sudo nixos-rebuild switch --flake ~/dev/nixstart#<name>
      nixosConfigurations = {
        # The desktop: all of ./system and ./home.
        xps = lib.nixosSystem {
          inherit specialArgs;
          modules = [
            (host "xps")
            ./system
            home-manager.nixosModules.home-manager
            homeManager
          ];
        };

        # Headless, on the stable release, without ./system and ./home. From the
        # laptop: nixos-rebuild switch --flake ~/dev/nixstart#server --target-host root@server
        server = inputs.nixpkgs-server.lib.nixosSystem {
          inherit specialArgs;
          modules = [
            (host "server")
            ./hosts/server/orb-rex-titles.nix # Rex tab titles: the fix, until the orbs input has it
          ];
        };

        # Every Orb (hosts/orb): in OrbStack on the Mac, and in Incus on the server and the laptop.
        orb = inputs.nixpkgs-server.lib.nixosSystem {
          inherit specialArgs;
          modules = [
            (host "orb")
            inputs.orbs.nixosModules.orbstack
            { nixpkgs.hostPlatform = "aarch64-linux"; }
          ];
        };
        orb-incus = inputs.nixpkgs-server.lib.nixosSystem {
          inherit specialArgs;
          modules = [
            (host "orb")
            inputs.orbs.nixosModules.incus
            { nixpkgs.hostPlatform = "x86_64-linux"; }
          ];
        };
      };

      # sudo darwin-rebuild switch --flake ~/dev/nixstart#studio
      darwinConfigurations.studio = inputs.nix-darwin.lib.darwinSystem {
        inherit specialArgs;
        modules = [
          (host "studio")
          inputs.nix-homebrew.darwinModules.nix-homebrew
          home-manager.darwinModules.home-manager
          homeManager
        ];
      };

      formatter = forAllSystems (pkgs: pkgs.nixfmt);

      # Working on this repository itself.
      devShells = forAllSystems (pkgs: {
        nix = pkgs.mkShellNoCC {
          packages = with pkgs; [
            nixd
            nixfmt
            home-manager
            sops
            age
          ];
        };
      });
    };
}
