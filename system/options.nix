# The `nixstart.system.*` namespace: the account this machine is set up for.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.nixstart.system = {

    user = {
      name = mkOption {
        type = types.str;
        default = "alex";
        description = "The human account this machine is set up for.";
      };
      fullName = mkOption {
        type = types.str;
        default = "Alexander Latour";
        description = "Description on the account.";
      };
      initialPassword = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Password set on first boot, in the clear and world-readable in the Nix
          store. Run `passwd` on first login; it is ignored from then on.

          Prefer a `user-password` secret in secrets/<hostname>.yaml, which is
          used in preference to this when present. Generate the hash with
          `mkpasswd -m yescrypt`.
        '';
      };
      extraGroups = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = ''
          Groups on top of the ones the enabled modules add themselves. Each
          module that needs a group declares it, so the real list is derived
          rather than maintained here.
        '';
      };
    };

    orbs = {
      enable = lib.mkEnableOption "Orbs on this machine, which moves its firewall to nftables, as Incus needs";
      cpu = mkOption {
        type = types.ints.positive;
        description = "Cores that all Orbs share.";
      };
      memory = mkOption {
        type = types.ints.positive;
        description = "MiB of memory that all Orbs share.";
      };
    };

  };
}
