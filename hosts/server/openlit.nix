# OpenLIT: what the coding agents in all orbs use (tokens, cost, models), on every machine.
# They send it to http://server:4318, the setting telemetry.endpoint in hosts/orb/config.toml.
#
# The receiver is open to the tailnet only. The website is on loopback, as agentsview's is:
#   ssh -L 8091:127.0.0.1:8091 server@server     then http://localhost:8091
#   sudo cat /var/lib/openlit/login              the login
#
# It keeps 30 days (OpenLIT's default). An update: change the three hashes and the digests.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  version = "2.3.0";
  state = "/var/lib/openlit";
  asset =
    name: hash:
    pkgs.fetchurl {
      url = "https://raw.githubusercontent.com/openlit/openlit/openlit-${version}/assets/${name}";
      inherit hash;
    };
  dashboard = pkgs.writeText "orbs-dashboard.json" (builtins.toJSON (import ./openlit-dashboard.nix));
  docker = lib.getExe config.virtualisation.docker.package;
in
{
  virtualisation.oci-containers.backend = "docker";
  virtualisation.oci-containers.containers = {
    openlit-db = {
      image = "clickhouse/clickhouse-server@sha256:2e6587b81a267c6152cf2112c3532516424d3eaa36f1b150d5b8847c0e3d5b01"; # 24.4.1
      environment = {
        CLICKHOUSE_USER = "default";
        CLICKHOUSE_DATABASE = "openlit";
        CLICKHOUSE_ALWAYS_RUN_INITDB_SCRIPTS = "true";
      };
      environmentFiles = [ "${state}/env" ];
      volumes = [
        "openlit-db:/var/lib/clickhouse"
        "${asset "clickhouse-config.xml" "sha256-fIuIwgUbqw1G1BsdADBKM73r/3taaO+PFWZDp8DClvE="}:/etc/clickhouse-server/config.d/custom-config.xml:ro"
        "${asset "clickhouse-init.sh" "sha256-8CIn4USY1wvGJn7nd2uP1aoQaZyOChQVzVlQKJx8Nw8="}:/docker-entrypoint-initdb.d/init.sh:ro"
      ];
      networks = [ "openlit" ];
      extraOptions = [ "--memory=2g" ];
    };
    openlit = {
      image = "ghcr.io/openlit/openlit@sha256:c12a8ec017f6edb6f977471f8455f8a0408b77fa1a532cbf140dfacf8e1d6cc9"; # 2.3.0
      environment = {
        TELEMETRY_ENABLED = "false"; # its own, to its makers
        INIT_DB_HOST = "openlit-db";
        INIT_DB_PORT = "8123";
        INIT_DB_DATABASE = "openlit";
        INIT_DB_USERNAME = "default";
        SQLITE_DATABASE_URL = "file:/app/client/data/data.db";
        NATS_URL = ""; # only for findings in real time
        PORT = "3000";
        DOCKER_PORT = "3000";
      };
      environmentFiles = [ "${state}/env" ];
      volumes = [ "openlit-data:/app/client/data" ];
      networks = [ "openlit" ];
      # Loopback: a port that Docker opens itself goes around the firewall.
      ports = [
        "127.0.0.1:8091:3000"
        "127.0.0.1:14318:4318"
      ];
      extraOptions = [ "--memory=2g" ];
      dependsOn = [ "openlit-db" ];
    };
  };

  # Before the first start: a password for the database, a login, and the network of the two.
  systemd.services.openlit-secrets = {
    description = "OpenLIT: passwords and network";
    requiredBy = [ "docker-openlit-db.service" ];
    before = [ "docker-openlit-db.service" ];
    after = [ "docker.service" ];
    requires = [ "docker.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "openlit";
      StateDirectoryMode = "0700";
      UMask = "0077";
    };
    script = ''
      new() { head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
      if [ ! -s ${state}/env ]; then
        password=$(new)
        printf 'CLICKHOUSE_PASSWORD=%s\nINIT_DB_PASSWORD=%s\n' "$password" "$password" >${state}/env.new
        mv ${state}/env.new ${state}/env
      fi
      if [ ! -s ${state}/login ]; then
        printf 'user@openlit.io\n%s\n' "$(new)" >${state}/login.new
        mv ${state}/login.new ${state}/login
      fi
      ${docker} network inspect openlit >/dev/null 2>&1 || ${docker} network create openlit
    '';
  };

  systemd.services.docker-openlit.preStart = ''
    for _ in $(seq 60); do
      ${docker} exec openlit-db sh -c 'clickhouse-client --password="$CLICKHOUSE_PASSWORD" -q "EXISTS openlit.otel_traces"' 2>/dev/null | grep -q 1 && break
      sleep 1
    done
  '';

  # Every OpenLIT starts with the same login. This sets ours, and adds the dashboard "Orbs".
  systemd.services.openlit-setup = {
    description = "OpenLIT: login and dashboard";
    wantedBy = [ "multi-user.target" ];
    after = [ "docker-openlit.service" ];
    requires = [ "docker-openlit.service" ];
    path = [
      config.virtualisation.docker.package
      pkgs.curl
      pkgs.jq
      pkgs.mkpasswd
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      PrivateTmp = true;
      Restart = "on-failure";
      RestartSec = "30s";
    };
    script = ''
      ui=http://127.0.0.1:8091
      for _ in $(seq 60); do curl -fsS -m2 -o /dev/null $ui 2>/dev/null && break; sleep 1; done
      mapfile -t login <${state}/login
      LOGIN_HASH=$(printf %s "''${login[1]}" | mkpasswd -s -m bcrypt)
      export LOGIN_HASH
      docker exec -i -e LOGIN_HASH openlit node - <${./openlit-login.js}

      db() { docker exec -i openlit-db sh -c 'clickhouse-client --password="$CLICKHOUSE_PASSWORD" -d openlit -n'; }
      db <${./openlit-usage.sql}
      [ "$(echo "select count() from openlit_board where title = 'Orbs'" | db)" = 0 ] || exit 0
      csrf=$(curl -fsS -c /tmp/cookies $ui/api/auth/csrf | jq -r .csrfToken)
      # From a file, so that the password isn't in the list of processes.
      jq -Rrs --arg csrf "$csrf" 'split("\n") | "csrfToken=\($csrf | @uri)&email=\(.[0] | @uri)&password=\(.[1] | @uri)&json=true"' ${state}/login |
        curl -fsS -o /dev/null -b /tmp/cookies -c /tmp/cookies --data @- $ui/api/auth/callback/login
      curl -fsS -o /dev/null -b /tmp/cookies -H "origin: $ui" -H 'content-type: application/json' --data @${dashboard} \
        $ui/api/manage-dashboard/board/layout/import
    '';
  };

  # The receiver for the tailnet: this port is behind the firewall, which only lets that in.
  systemd.sockets.openlit-otlp = {
    wantedBy = [ "sockets.target" ];
    listenStreams = [ "4318" ];
  };
  systemd.services.openlit-otlp = {
    description = "OpenLIT's receiver, for the tailnet";
    serviceConfig = {
      ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd 127.0.0.1:14318";
      DynamicUser = true;
    };
  };
}
