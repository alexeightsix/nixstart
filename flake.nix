{
  description = "nixstart — Alex's workstation, as NixOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # The VM (hosts/vm), stays on stable, the release it was installed with.
    nixpkgs-vm.url = "github:NixOS/nixpkgs/nixos-26.11";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Machine-local secrets. See system/core/secrets.nix.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # No dotfiles input: they live in this repository at `${self}/dotfiles`.
    # Trees that must stay editable at runtime go through
    # `nixstart.home.checkout`.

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
    # Preview, not stable: custom Lua block types (dotfiles/rex/agent-widgets) need
    # 1.1.0-preview.2 or newer.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # rex-wine: the Rex Windows client under Wine (b0o/rex-wine-flake), with its
    # home-manager module used in home/dev/rex.nix. No nixpkgs follows, so its
    # patched Wine comes from its Cachix cache (system/nix/settings.nix).
    rex-wine.url = "github:b0o/rex-wine-flake";

    # nix-darwin for the Mac mini (hosts/macmini). Master follows
    # nixpkgs-unstable, like the nixpkgs input above.
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Hex, local voice dictation, with its home-manager module used in
    # home/desktop/apps/hex.nix. Follows nixpkgs: on its own pinned glibc it
    # finds no Vulkan adapter and its window never opens (upstream docs/nix.md).
    hex = {
      url = "github:anomalyco/hex";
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

      systems = [ "x86_64-linux" ];
      forAllSystems = lib.genAttrs systems;

      overlays = [ (import ./overlays.nix inputs) ];

      pkgsFor =
        system:
        import nixpkgs {
          inherit system overlays;
          config = {
            allowUnfreePredicate = import ./lib/unfree.nix lib;

            # androidenv reads this directly; lib/unfree.nix alone does not
            # open it. Set here, beside the allowlist, as acceptance of the SDK terms.
            android_sdk.accept_license = true;
          };
        };

      # ---------------------------------------------------------- system ---
      # Two machines, one set of modules. `./system` is everything shared;
      # the machine file beside it holds the facts true of that machine and
      # no other, including which hardware module to import — xps13.nix and
      # desktop.nix contradict each other and cannot both be in ./system.
      #
      # home-manager comes along as a NixOS module so `nixos-rebuild switch`
      # does both halves.
      #
      # `utm`, the UTM guest on the Mac mini, is the same modules on
      # aarch64-linux (Apple Silicon); mkMachineFor takes the platform.
      mkMachineFor =
        system: machine:
        lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            { nixpkgs.pkgs = pkgsFor system; }
            ./system
            machine
            home-manager.nixosModules.home-manager
            {
              home-manager = {
                useGlobalPkgs = true;
                useUserPackages = true;
                backupFileExtension = "backup";
                extraSpecialArgs = { inherit inputs self; };
              };
            }
          ];
        };

      mkMachine = mkMachineFor "x86_64-linux";

      laptop = mkMachine ./system/machine-laptop.nix;
      studio = mkMachine ./system/machine-studio.nix;
      utm = mkMachineFor "aarch64-linux" ./system/machine-utm.nix;
    in
    {
      nixosConfigurations = {
        inherit laptop studio utm;

        # The VM: its own small config with none of the laptop's modules.
        # nixos-rebuild switch --flake ~/nixstart#vm --target-host root@vm
        vm = inputs.nixpkgs-vm.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [ ./hosts/vm ];
          specialArgs = {
            rev = self.rev or self.dirtyRev or null;
            inherit (inputs) rex;
          };
        };
      };

      # The Mac mini: nix-darwin + home-manager, Homebrew casks for GUI apps
      # (hosts/macmini, mac/README.md).
      # sudo darwin-rebuild switch --flake ~/nixstart#macmini
      darwinConfigurations.macmini = inputs.nix-darwin.lib.darwinSystem {
        specialArgs = {
          inherit inputs self;
          user = "alex"; # the short name of the account made in Setup Assistant
          rev = self.rev or self.dirtyRev or null;
        };
        modules = [
          ./hosts/macmini
          home-manager.darwinModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              backupFileExtension = "backup";
              extraSpecialArgs = { inherit inputs self; };
            };
          }
        ];
      };

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);

      devShells = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          # Working on this repository itself. `pkgs.home-manager` is
          # qualified: a bare `home-manager` would be the flake input.
          nix = pkgs.mkShellNoCC {
            packages = [
              pkgs.nixd
              pkgs.nixfmt
              pkgs.home-manager
              pkgs.sops
              pkgs.age
            ];
          };
        }
      );
    };
}
