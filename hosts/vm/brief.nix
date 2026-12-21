# NixOS module for the "brief" bot (see PLAN.md / SPEC.md).
# Copied from the brief repo (root@vm:/root/brief/nix/brief.nix); its settings are in default.nix.
{ config, lib, pkgs, ... }:
let
  cfg = config.services.brief;
  inherit (lib) mkOption mkEnableOption mkIf mkMerge types;

  runtimePath = lib.makeBinPath ([ cfg.uvPackage cfg.pythonPackage cfg.llmPackage pkgs.git pkgs.util-linux pkgs.coreutils pkgs.bash ]
    ++ lib.optional (cfg.hcPackage != null) cfg.hcPackage);
  claudeDir = builtins.dirOf cfg.claudePath;
  # hc: either a package (bin/hc) or found in the system PATH.
  hcBin = if cfg.hcPackage != null then "${cfg.hcPackage}/bin/hc" else cfg.hcPath;

  # Who runs the oneshot: the herdr server's user when starting a herdr terminal, else the brief user.
  runUser = if cfg.runInHerdr then cfg.herdrUser else cfg.user;
  runGroup = if cfg.runInHerdr then "root" else cfg.group;
  runHome = if cfg.runInHerdr then config.users.users.${cfg.herdrUser}.home else cfg.home;

  runScript = pkgs.writeShellScript "brief-run" ''
    set -eu
    export PATH="$PATH:${claudeDir}"
    cd ${cfg.repoDir}
    ${lib.optionalString (cfg.repoUrl != null) ''
      if [ ! -d .git ]; then
        echo "brief: ${cfg.repoDir} is not a git checkout; clone ${cfg.repoUrl} there first" >&2
        exit 1
      fi
      git pull --ff-only || echo "brief: git pull failed, running the existing checkout" >&2
    ''}
    ${if cfg.runInHerdr then ''
      # The terminal is started by the herdr server, NOT by this unit, so it does not inherit
      # this unit's environment or credentials: pass what it needs through `env`.
      exec ${hcBin} run --bg --name "brief-$(date +%Y%m%d-%H%M)" \
        --label app=brief --label role=run --cwd ${cfg.repoDir} \
        env PATH=${runtimePath}:${claudeDir}:/run/current-system/sw/bin \
            UV_PYTHON_DOWNLOADS=never UV_PYTHON=${cfg.pythonPackage}/bin/python3 \
            BRIEF_SECRETS_DIR=${cfg.secretsDir} BRIEF_ENV=${cfg.env} \
            HOME=${runHome} XDG_RUNTIME_DIR=/run/user/${toString cfg.herdrUid} \
        uv run --script brief.py
    '' else ''
      exec uv run --script brief.py
    ''}
  '';
in
{
  options.services.brief = {
    enable = mkEnableOption "the brief bot (timer + optional signal-cli container)";

    user = mkOption {
      type = types.str;
      default = "brief";
      description = "User the run executes as when runInHerdr = false (ignored when runInHerdr = true: see herdrUser).";
    };
    group = mkOption { type = types.str; default = "brief"; };
    createUser = mkOption {
      type = types.bool;
      default = true;
      description = "Create user/group when user = \"brief\"; set false if you use an existing user.";
    };
    home = mkOption { type = types.path; default = "/var/lib/brief"; };
    repoDir = mkOption { type = types.path; default = "/var/lib/brief/repo"; description = "Checkout of the private brief repo (contains brief.py)."; };
    repoUrl = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Informational/clone hint. null = never git pull. Non-null = `git pull --ff-only` before each run (the checkout must already exist; clone it once by hand with the user's credentials).";
    };
    schedule = mkOption {
      type = types.listOf types.str;
      default = [ "*-*-* 08,12,16,20:00:00" ];
      description = "systemd OnCalendar expressions WITHOUT a zone; timeZone is appended to each.";
    };
    env = mkOption {
      type = types.enum [ "dev" "prod" ];
      default = "dev";
      description = "BRIEF_ENV for the run (both modes). dev: the brief is written to files under state/out and never sent. prod: it is sent through the configured channel (Signal). Set \"prod\" only when real sends should start.";
    };
    timeZone = mkOption {
      type = types.str;
      default = "America/Toronto";
      description = "IANA zone appended to every schedule entry (the host clock is UTC).";
    };
    claudePath = mkOption {
      type = types.str;
      default = "/run/current-system/sw/bin/claude";
      description = "The claude CLI used by the summarizer (`claude -p`). Its directory is added to the run PATH; the run is root with HOME=/root, so it uses that user's Claude login.";
    };

    secretsDir = mkOption {
      type = types.path;
      default = "/var/lib/brief/secrets";
      description = "Directory with one file per secret: signal_number (the user's own number; linked device), llm_key, healthchecks_url, calendar_ics_urls. Created 0700, owned by the run user; BRIEF_SECRETS_DIR points here.";
    };

    runInHerdr = mkOption {
      type = types.bool;
      default = true;
      description = "Start the run as a labelled herdr terminal via `hc run --bg` (the service then runs as herdrUser). false = run brief.py directly under systemd as `user`.";
    };
    herdrUser = mkOption {
      type = types.str;
      default = "root";
      description = "User running the herdr server. With runInHerdr = true the oneshot runs as this user with XDG_RUNTIME_DIR=/run/user/<herdrUid> so `hc` finds the server socket.";
    };
    herdrUid = mkOption {
      type = types.int;
      default = 0;
      description = "Numeric uid of herdrUser (for XDG_RUNTIME_DIR); 0 for root.";
    };
    hcPackage = mkOption { type = types.nullOr types.package; default = null; description = "Package providing bin/hc (not in nixpkgs). null = use hcPath."; };
    hcPath = mkOption { type = types.str; default = "/run/current-system/sw/bin/hc"; };
    uvPackage = mkOption { type = types.package; default = pkgs.uv; };
    pythonPackage = mkOption { type = types.package; default = pkgs.python3; };
    llmPackage = mkOption { type = types.package; default = pkgs.llm; };

    signal = {
      enable = mkEnableOption "the signal-cli-rest-api container (json-rpc mode)";
      port = mkOption { type = types.port; default = 8080; description = "Host port, bound to 127.0.0.1 only."; };
      image = mkOption {
        type = types.str;
        # Digest recorded in docs/signal-setup.md (API 0.102, pulled 2026-12-21; the tag there was `latest`).
        default = "bbernhard/signal-cli-rest-api@sha256:6b35b3527459aec9c459398de33f4f229239b3f17b0989d4bceb5191ad71fca9";
        description = "Pinned image reference (digest).";
      };
      dataDir = mkOption { type = types.path; default = "/var/lib/signal-cli"; };
    };
  };

  config = mkIf cfg.enable (mkMerge [
    (mkIf (cfg.createUser && cfg.user == "brief") {
      users.users.brief = { isSystemUser = true; group = cfg.group; home = cfg.home; createHome = true; };
      users.groups.${cfg.group} = { };
    })

    {
      systemd.tmpfiles.rules = [
        "d ${cfg.home} 0750 ${cfg.user} ${cfg.group} -"
        "d ${cfg.secretsDir} 0700 ${runUser} ${runGroup} -"
      ];

      systemd.services.brief = {
        description = "Brief: gather sources and send the Signal briefing";
        after = [ "network-online.target" ] ++ lib.optional cfg.signal.enable "docker-signal-cli.service";
        wants = [ "network-online.target" ] ++ lib.optional cfg.signal.enable "docker-signal-cli.service";
        path = [ cfg.uvPackage cfg.pythonPackage cfg.llmPackage pkgs.git pkgs.util-linux ]
          ++ lib.optional (cfg.hcPackage != null) cfg.hcPackage;
        environment = {
          UV_PYTHON_DOWNLOADS = "never";
          UV_PYTHON = "${cfg.pythonPackage}/bin/python3";
          BRIEF_SECRETS_DIR = cfg.secretsDir;
          BRIEF_ENV = cfg.env;
          HOME = runHome;
        } // lib.optionalAttrs cfg.runInHerdr {
          XDG_RUNTIME_DIR = "/run/user/${toString cfg.herdrUid}";
        };
        serviceConfig = {
          Type = "oneshot";
          User = runUser;
          Group = runGroup;
          WorkingDirectory = cfg.repoDir;
          ExecStart = runScript;
          TimeoutStartSec = "10min";
          NoNewPrivileges = true;
          PrivateTmp = true;
        };
      };

      systemd.timers.brief = {
        description = "Brief schedule";
        wantedBy = [ "timers.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        timerConfig = {
          OnCalendar = map (e: "${e} ${cfg.timeZone}") cfg.schedule;
          Persistent = true;
          Unit = "brief.service";
        };
      };
    }

    (mkIf cfg.signal.enable {
      virtualisation.docker.enable = true;
      virtualisation.oci-containers.backend = lib.mkDefault "docker";
      virtualisation.oci-containers.containers.signal-cli = {
        image = cfg.signal.image;
        environment.MODE = "json-rpc";
        volumes = [ "${cfg.signal.dataDir}:/home/.local/share/signal-cli" ];
        ports = [ "127.0.0.1:${toString cfg.signal.port}:8080" ];
      };
      systemd.tmpfiles.rules = [ "d ${cfg.signal.dataDir} 0750 1000 1000 -" ];
    })
  ]);

  # --- sops-nix wiring (when studio imports sops-nix) -------------------------------------
  #   sops.secrets = lib.genAttrs [ "signal_number" "llm_key" "healthchecks_url" "calendar_ics_urls" ]
  #     (n: { sopsFile = ./secrets.yaml; key = "brief/${n}"; owner = "root" /* the run user: root with runInHerdr */; path = "/var/lib/brief/secrets/${n}"; });
  #   (or per secret: sops.secrets."brief/signal_number" = { owner = "root" /* the run user: root with runInHerdr */; path = "/var/lib/brief/secrets/signal_number"; };)
  #   services.brief.secretsDir = "/var/lib/brief/secrets";
}
