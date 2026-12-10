{
  description = "nixstart — Alex's workstation, as NixOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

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

    # The weather wallpaper generator — the base image with the current
    # temperature drawn on it.
    weather-wallpaper = {
      url = "github:upbeatdevelopment/wealther-wallpaper";
      flake = false;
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

    # A fork of glow with a built-in rose-pine style, matching Ghostty, the
    # bar, vicinae and Neovim. The `md` alias is glow.
    glow-rose-pine = {
      url = "github:upbeatdevelopment/glow-rose-pine";
      flake = false;
    };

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
    # to a per-release URL, so `nix flake update` moves it to the newest stable.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Neovim's source, ahead of nixpkgs. Pinned to the v0.13.0 release commit;
    # overlays.nix builds nixpkgs' neovim-unwrapped from it. Drop this and the
    # overlay once nixpkgs carries 0.13.
    neovim-src = {
      url = "github:neovim/neovim/16d7f0183c8213197910de9c444f7e918d30cf30";
      flake = false;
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
      # The one machine: the system modules, plus system/machine.nix, which
      # holds the facts true of this machine. home-manager comes along as a
      # NixOS module so `nixos-rebuild switch` does both halves.
      laptop =
        let
          system = "x86_64-linux";
        in
        lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            { nixpkgs.pkgs = pkgsFor system; }
            ./system
            ./system/machine.nix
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
    in
    {
      nixosConfigurations = {
        inherit laptop;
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
