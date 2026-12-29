# NetBird's control plane: management, signal, relay, STUN and embedded login in
# one process, plus the dashboard. Traefik ends TLS for this one hostname; the
# reverse proxy for services is not part of this yet (docs/netbird-migration.md,
# Phase 4). Needs Traefik with a `letsencrypt` resolver and a `websecure`/`web`
# entry point, which the Pangolin module supplies today.
{
  flake.modules.nixos.netbird-server =
    {
      config,
      pkgs,
      ...
    }:
    let
      host = "netbird.${config.homelab.domain}";
      url = "https://${host}";
      serverPort = 8081;
      dashboardPort = 8083;

      configFile = (pkgs.formats.yaml { }).generate "netbird-server.yaml" {
        server = {
          listenAddress = "127.0.0.1:${toString serverPort}";
          exposedAddress = "${url}:443";
          stunPorts = [ 3478 ];
          metricsPort = 9090; # binds every interface; the firewall keeps it private
          healthcheckAddress = "127.0.0.1:9000";
          logLevel = "info";
          logFile = "console";
          dataDir = "/var/lib/netbird/";
          disableAnonymousMetrics = true;
          disableGeoliteUpdate = true;
          store.engine = "sqlite";
          auth = {
            issuer = "${url}/oauth2";
            dashboardRedirectURIs = [
              "${url}/nb-auth"
              "${url}/nb-silent-auth"
            ];
            cliRedirectURIs = [ "http://localhost:53000/" ];
          };
          # Only Traefik may say who the client is. Left empty, trustedPeers
          # believes a forged X-Forwarded-For from anyone.
          reverseProxy = {
            trustedHTTPProxies = [ "127.0.0.1/32" ];
            trustedPeers = [ "127.0.0.1/32" ];
          };
        };
      };

      # Prints a consistent copy of the databases while the server keeps running.
      # access_logs.db is left out: large, and worth nothing after a restore.
      snapshot = pkgs.writeShellApplication {
        name = "netbird-snapshot";
        runtimeInputs = with pkgs; [
          coreutils
          gnutar
          gzip
          sqlite
        ];
        text = ''
          umask 077
          tmp=$(mktemp -d)
          trap 'rm -rf "$tmp"' EXIT
          for db in store idp events; do
            sqlite3 -cmd '.timeout 10000' "/var/lib/netbird/$db.db" ".backup '$tmp/$db.db'"
          done
          tar -C "$tmp" -cz .
        '';
      };
    in
    {
      sops.secrets = {
        "netbird/relay_secret" = { };
        "netbird/store_key" = { };
        "netbird/cookie_key" = { };
      };
      sops.templates."netbird-server.env" = {
        content = ''
          NB_AUTH_SECRET=${config.sops.placeholder."netbird/relay_secret"}
          NB_STORE_ENCRYPTION_KEY=${config.sops.placeholder."netbird/store_key"}
          NB_IDP_SESSION_COOKIE_ENCRYPTION_KEY=${config.sops.placeholder."netbird/cookie_key"}
        '';
        restartUnits = [ "netbird-server.service" ];
      };

      users.groups.netbird-server = { };
      users.users.netbird-server = {
        isSystemUser = true;
        group = "netbird-server";
        # mal logs in as this user for the nightly backup
        # (modules/homelab/netbird-backup.nix). The key runs the snapshot and
        # nothing else, whatever command the client asks for.
        shell = pkgs.bashInteractive;
        openssh.authorizedKeys.keys = [
          ''restrict,command="${pkgs.lib.getExe snapshot}" ${pkgs.lib.trim (builtins.readFile ./netbird-backup.pub)}''
        ];
      };

      systemd.services.netbird-server = {
        description = "NetBird management, signal, relay and STUN";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment.NB_DISABLE_GEOLOCATION = "true";
        serviceConfig = {
          ExecStart = "${pkgs.netbird-combined}/bin/netbird-server --config ${configFile}";
          EnvironmentFile = config.sops.templates."netbird-server.env".path;
          User = "netbird-server";
          Group = "netbird-server";
          StateDirectory = "netbird";
          StateDirectoryMode = "0700";
          WorkingDirectory = "/var/lib/netbird";
          Restart = "always";
          RestartSec = 5;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
        };
      };

      networking.firewall.allowedUDPPorts = [ 3478 ]; # STUN

      services.netbird.server.dashboard = {
        enable = true;
        enableNginx = true;
        domain = host;
        managementServer = url;
        settings = {
          AUTH_AUTHORITY = "${url}/oauth2";
          AUTH_AUDIENCE = "netbird-dashboard";
          AUTH_CLIENT_ID = "netbird-dashboard";
          AUTH_SUPPORTED_SCOPES = "openid profile email groups";
          AUTH_REDIRECT_URI = "/nb-auth";
          AUTH_SILENT_REDIRECT_URI = "/nb-silent-auth";
        };
      };
      # Traefik owns 80 and 443.
      services.nginx.virtualHosts.${host}.listen = [
        {
          addr = "127.0.0.1";
          port = dashboardPort;
        }
      ];

      # A certificate for this name alone. With the wildcard, a browser would send
      # requests for sites served by netbird-proxy over this connection (see
      # netbird-proxy.nix). Traefik would not request it: the wildcard covers the name.
      security.acme.certs.${host} = {
        dnsProvider = "cloudflare";
        dnsResolver = "1.1.1.1:53";
        environmentFile = config.sops.templates."acme-cloudflare.env".path; # netbird-proxy.nix
        group = config.services.traefik.group;
        reloadServices = [ "traefik.service" ]; # which restarts it, as it cannot reload
      };
      systemd.services.traefik = {
        wants = [ "acme-${host}.service" ];
        after = [ "acme-${host}.service" ];
      };
      services.traefik.dynamicConfigOptions.tls.certificates = [
        {
          certFile = "/var/lib/acme/${host}/fullchain.pem";
          keyFile = "/var/lib/acme/${host}/key.pem";
        }
      ];

      services.traefik.dynamicConfigOptions.http =
        let
          secure = rule: service: {
            rule = "Host(`${host}`)${rule}";
            inherit service;
            entryPoints = [ "websecure" ];
            tls = { }; # the certificate below; Traefik prefers it over the wildcard
          };
        in
        {
          routers = {
            netbird-grpc = secure " && (PathPrefix(`/signalexchange.SignalExchange/`) || PathPrefix(`/management.ManagementService/`))" "netbird-grpc";
            netbird-api = secure " && (PathPrefix(`/api`) || PathPrefix(`/oauth2`) || PathPrefix(`/relay`) || PathPrefix(`/ws-proxy/`))" "netbird-api";
            netbird-dashboard = secure "" "netbird-dashboard";
            # The first call to this creates the owner, without any login. Whoever
            # got there first would own the network, so it only works on wash itself.
            netbird-setup = secure " && Path(`/api/setup`)" "netbird-api" // {
              priority = 10000;
              middlewares = [ "netbird-local-only" ];
            };
            netbird-redirect = {
              rule = "Host(`${host}`)";
              service = "netbird-dashboard";
              entryPoints = [ "web" ];
              middlewares = [ "netbird-https" ];
            };
          };
          middlewares = {
            netbird-local-only.ipAllowList.sourceRange = [ "127.0.0.1/32" ];
            netbird-https.redirectScheme.scheme = "https";
          };
          services = {
            netbird-grpc.loadBalancer.servers = [ { url = "h2c://127.0.0.1:${toString serverPort}"; } ];
            netbird-api.loadBalancer.servers = [ { url = "http://127.0.0.1:${toString serverPort}"; } ];
            netbird-dashboard.loadBalancer.servers = [
              { url = "http://127.0.0.1:${toString dashboardPort}"; }
            ];
          };
        };
    };
}
