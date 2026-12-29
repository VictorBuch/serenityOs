# netbird-sync against a real NetBird server, with fake hosts, a private CA and
# local DNS. mal imports the real modules, so the generated state is tested too.
{ pkgs }:
let
  inherit (pkgs) lib;
  domain = "victorbuch.test";

  # Node numbers follow the alphabetical order of the machine names.
  ip = {
    inet = "192.168.1.2";
    malLan = "192.168.2.3";
    nas = "192.168.2.4";
    wash = "192.168.1.6";
    website = "203.0.113.80"; # reachable only from mal: proves the exit node
  };
  # Visitors from two countries, for the proxy's country rules.
  visitors = [
    "77.75.75.172" # CZ
    "8.8.8.8" # US
  ];
  one = address: {
    inherit address;
    prefixLength = 32;
  };

  certs = pkgs.runCommand "test-certs" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir $out; cd $out
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Test CA" -keyout ca.key -out ca.crt \
      -addext keyUsage=critical,keyCertSign,cRLSign # Python insists on it
    mk() { # name, SANs
      openssl req -newkey rsa:2048 -nodes -subj "/CN=x" -keyout $1.key -out $1.csr
      openssl x509 -req -in $1.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 \
        -extfile <(printf "subjectAltName=$2\nauthorityKeyIdentifier=keyid\n") -out $1.crt
    }
    mk w "DNS:*.${domain}"
    mk netbird "DNS:netbird.${domain}"
    mk proxy "${lib.concatMapStringsSep "," (h: "DNS:${h}") hosts}"
    chmod a+r *
  '';

  # CrowdSec with the proxy module's own settings and the few public rules they need;
  # the real service fetches its rules from the internet.
  crowdsec =
    settings:
    let
      json = pkgs.formats.json { };
      hub =
        path: hash:
        pkgs.fetchurl {
          url = "https://raw.githubusercontent.com/crowdsecurity/hub/a9869b70d510fbf3b1421f05c8033cd98ee3efb2/${path}";
          inherit hash;
        };
      dir = "/var/lib/crowdsec-test";
    in
    pkgs.linkFarm "crowdsec-test" {
      "parsers/s00-raw/syslog-logs.yaml" =
        hub "parsers/s00-raw/crowdsecurity/syslog-logs.yaml" "sha256-a02UIEVeedoyipvsB+6O5mP0m5GpluiZFBHbQacpTtA=";
      "parsers/s01-parse/netbird.yaml" = json.generate "p.yaml" (lib.head settings.parsers.s01Parse);
      "parsers/s02-enrich/dateparse-enrich.yaml" =
        hub "parsers/s02-enrich/crowdsecurity/dateparse-enrich.yaml" "sha256-P1Gmw4m78cOPSdiCS2v/2aJl0Pp4qYr3FiglYBmEeVE=";
      "parsers/s02-enrich/http-logs.yaml" =
        hub "parsers/s02-enrich/crowdsecurity/http-logs.yaml" "sha256-x874L0LYaC3A4uAs2XOglrtlAaHbyF52Vfajiz2Wphw=";
      "scenarios/http-probing.yaml" =
        hub "scenarios/crowdsecurity/http-probing.yaml" "sha256-N64cmt7Yv0oZirpdOKTWUYMcK03+PopQ79E9Ly14IJ4=";
      "hub/.index.json" = json.generate "index.json" { };
      "simulation.yaml" = json.generate "simulation.yaml" { simulation = false; };
      "acquis.yaml" = json.generate "acquis.yaml" (lib.head settings.acquisitions);
      "profiles.yaml" = json.generate "profiles.yaml" {
        name = "ban";
        filters = [ "Alert.Remediation == true" ];
        decisions = [
          {
            type = "ban";
            duration = "4h";
          }
        ];
      };
      "config.yaml" = json.generate "config.yaml" {
        common.log_media = "stdout";
        config_paths = {
          config_dir = dir;
          data_dir = "${dir}/data";
          hub_dir = "${dir}/hub";
          index_path = "${dir}/hub/.index.json";
          simulation_path = "${dir}/simulation.yaml";
          pattern_dir = "${pkgs.crowdsec.out}/share/crowdsec/config/patterns";
        };
        crowdsec_service.acquisition_path = "${dir}/acquis.yaml";
        db_config = {
          type = "sqlite";
          db_path = "${dir}/data/crowdsec.db";
        };
        api.client.credentials_path = "${dir}/credentials.yaml";
        api.server = {
          enable = true;
          listen_uri = "127.0.0.1:8099";
          profiles_path = "${dir}/profiles.yaml";
        };
        prometheus.enabled = false;
      };
    };

  hosts = [
    "one.${domain}"
    "login.${domain}"
    "two.smoothless.test"
  ];

  device = {
    services.netbird.clients.nb = {
      port = 51820;
      hardened = false;
      config.ManagementURL = {
        Scheme = "https";
        Host = "netbird.${domain}:443";
      };
    };
    services.resolved.enable = true;
    services.resolved.settings.Resolve.DNS = ip.inet;
    environment.etc."resolv.conf".text = lib.mkForce null;
    environment.etc."resolv.conf".source = lib.mkForce "/run/systemd/resolve/stub-resolv.conf";
    environment.etc."browser.py".source = ./browser.py;
    environment.systemPackages = [ pkgs.python3 ];
  };

  site = name: {
    enable = true;
    virtualHosts."http://".extraConfig = "respond ${name}";
  };
in
pkgs.testers.runNixOSTest {
  name = "netbird-sync";
  skipTypeCheck = true;
  skipLint = true;
  testScript = builtins.readFile ./test.py;

  containerDefaults = {
    security.pki.certificateFiles = [ "${certs}/ca.crt" ];
    networking = {
      resolvconf.enable = lib.mkDefault false;
      useDHCP = false;
      useHostResolvConf = false;
      firewall.enable = lib.mkDefault false;
    };
    virtualisation.vlans = lib.mkDefault [ 1 ];
    virtualisation.systemd-nspawn.options = [
      "--capability=CAP_NET_ADMIN,CAP_NET_RAW,CAP_SYS_ADMIN"
      "--bind=/dev/net/tun"
    ];
    environment.etc."resolv.conf".text = lib.mkDefault "nameserver ${ip.inet}\n";
    environment.systemPackages = with pkgs; [
      curl
      jq
      netcat-openbsd
    ];
  };

  containers = {
    # The public internet: DNS, and a website only mal can route to.
    inet = {
      networking.interfaces.eth1.ipv4.addresses = map one ([ ip.website ] ++ visitors);
      environment.etc."browser.py".source = ./browser.py;
      environment.systemPackages = with pkgs; [
        openssl
        python3
      ];
      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          no-resolv = true;
          no-hosts = true;
          log-queries = true; # shows which machine asked for which name
          address = [ "/example/${ip.website}" ];
          host-record = map (h: "${h},${ip.wash}") ([ "netbird.${domain}" ] ++ hosts);
          cname = [
            "validation.${domain},netbird.${domain}"
            "validation.smoothless.test,netbird.${domain}"
          ];
        };
      };
      services.caddy = site "website";
    };

    wash = { config, ... }: {
      imports = [
        ./sops-stub.nix
        (import ../../../facts.nix).flake.modules.nixos.homelab-facts
        (import ../../../../nixos/netbird-proxy.nix { self = null; }).flake.modules.nixos.netbird-proxy
      ];
      homelab.domain = domain;
      homelab.netbirdProxy = {
        inherit hosts;
        moved = hosts;
      };
      security.acme.certs = lib.mkForce { };
      systemd.tmpfiles.rules = [
        "d /var/lib/acme/netbird-proxy 0755"
        "L /var/lib/acme/netbird-proxy/fullchain.pem - - - - ${certs}/proxy.crt"
        "L /var/lib/acme/netbird-proxy/key.pem - - - - ${certs}/proxy.key"
      ];
      # Waits for its token, which the test makes.
      systemd.services.netbird-proxy.wantedBy = lib.mkForce [ ];
      networking.interfaces.eth1.ipv4.routes = map (v: one v // { via = ip.inet; }) visitors;
      environment.systemPackages = [
        pkgs.crowdsec
        pkgs.netbird-combined
      ];
      environment.etc.crowdsec-test.source = crowdsec config.services.crowdsec.settings;
      # Started by the test.
      systemd.services.crowdsec-test = {
        path = [ config.systemd.package ];
        script = ''
          cp -rL --no-preserve=mode /etc/crowdsec-test/. .
          mkdir -p data
          touch credentials.yaml
          ${pkgs.crowdsec}/bin/cscli -c config.yaml machines add test --auto --force -u http://127.0.0.1:8099 -f credentials.yaml
          exec ${pkgs.crowdsec}/bin/crowdsec -c config.yaml
        '';
        serviceConfig.StateDirectory = "crowdsec-test";
        serviceConfig.WorkingDirectory = "/var/lib/crowdsec-test";
      };
      systemd.services.netbird-server = {
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment = {
          NB_SETUP_PAT_ENABLED = "true";
          NB_DISABLE_GEOLOCATION = "true";
          NB_AUTH_SECRET = "relay-secret";
          NB_STORE_ENCRYPTION_KEY = "MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=";
        };
        serviceConfig = {
          ExecStart = "${pkgs.netbird-combined}/bin/netbird-server --config ${
            (pkgs.formats.json { }).generate "config.yaml" {
              server = {
                listenAddress = "127.0.0.1:8081";
                exposedAddress = "https://netbird.${domain}:443";
                stunPorts = [ 3478 ];
                metricsPort = 9090;
                healthcheckAddress = "127.0.0.1:9000";
                logLevel = "info";
                logFile = "console";
                dataDir = "/var/lib/netbird/";
                disableAnonymousMetrics = true;
                disableGeoliteUpdate = true;
                store.engine = "sqlite";
                auth = {
                  issuer = "https://netbird.${domain}/oauth2";
                  dashboardRedirectURIs = [ "https://netbird.${domain}/nb-auth" ];
                  cliRedirectURIs = [ "http://localhost:53000/" ];
                };
                reverseProxy.trustedHTTPProxies = [ "127.0.0.1/32" ];
              };
            }
          }";
          StateDirectory = "netbird";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };
      services.traefik = {
        enable = true;
        staticConfigOptions.entryPoints.websecure.address = ":443";
        dynamicConfigOptions = {
          tls.certificates = [
            {
              certFile = "${certs}/w.crt"; # Pangolin's
              keyFile = "${certs}/w.key";
            }
            {
              certFile = "${certs}/netbird.crt";
              keyFile = "${certs}/netbird.key";
            }
          ];
          http = {
            routers.grpc = {
              entryPoints = [ "websecure" ];
              rule = "Host(`netbird.${domain}`) && (PathPrefix(`/signalexchange.SignalExchange/`) || PathPrefix(`/management.ManagementService/`))";
              service = "h2c";
              tls = { };
            };
            routers.http = {
              entryPoints = [ "websecure" ];
              rule = "Host(`netbird.${domain}`)";
              service = "http";
              tls = { };
            };
            # Pangolin keeps a route for every site that has moved, and must lose.
            routers.pangolin = {
              entryPoints = [ "websecure" ];
              rule = lib.concatMapStringsSep " || " (h: "Host(`${h}`)") hosts;
              service = "http";
              priority = 100;
              tls = { };
            };
            services.h2c.loadBalancer.servers = [ { url = "h2c://127.0.0.1:8081"; } ];
            services.http.loadBalancer.servers = [ { url = "http://127.0.0.1:8081"; } ];
          };
        };
      };
    };

    mal = {
      imports = [
        ./sops-stub.nix
        { options.user.userName = lib.mkOption { default = "serenity"; }; }
        (import ../../../facts.nix).flake.modules.nixos.homelab-facts
        (import ../../../records.nix).flake.modules.nixos.homelab
        (import ../../netbird.nix).flake.modules.nixos.homelab
        (import ../../caddy.nix).flake.modules.nixos.homelab
      ];
      homelab = {
        inherit domain;
        smoothlessDomain = "smoothless.test";
        nixosIp = ip.malLan;
        netbird.routeLan = "192.168.2.0/24";
        netbird.exitNode = [
          "admins"
          "family"
        ];
        netbird.publish = true;
        records.one = {
          port = 7001;
          exposure = "public";
          geoAllow = [ "CZ" ];
        };
        records.two = {
          port = 7002;
          domain = "smoothless.test";
          exposure = "public";
        };
        records.login = {
          port = 7003;
          geoBlock = false;
        };
        records.home = {
          port = 7004;
          exposure = "private";
        };
        records.secret = {
          port = 7005;
          exposure = "admins";
        };
      };

      virtualisation.vlans = [
        1
        2
      ];
      networking.interfaces.eth1.ipv4.routes = [
        {
          address = "203.0.113.0";
          prefixLength = 24;
          via = ip.inet;
        }
      ];
      networking.interfaces.eth2.ipv4.routes = [
        {
          address = "172.18.0.0";
          prefixLength = 16;
          via = ip.nas;
        }
      ];
      environment.etc."resolv.conf".text = "nameserver 127.0.0.1\n";
      # eth1 stands in for the home router's WAN side: nothing gets in.
      networking.firewall = {
        enable = true;
        extraCommands = "iptables -I nixos-fw 1 -i eth1 -p tcp --syn -j DROP";
      };
      services.openssh.enable = true;
      users.users = lib.genAttrs [ "serenity" "other" ] (_: {
        isNormalUser = true;
      });
      # As in storage.nix, but printing the message instead of sending it.
      systemd.services."ntfy-job@" = {
        path = [ pkgs.jq ];
        environment.DRY_RUN = "1";
        environment.JOB_UNIT = "%i";
        script = builtins.readFile ../../../ntfy-job.sh;
        serviceConfig.Type = "oneshot";
      };
      # AdGuard's part.
      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          no-resolv = true;
          no-hosts = true;
          server = [ ip.inet ];
          address = [
            "/${domain}/${ip.malLan}"
            "/netbird.${domain}/${ip.wash}"
            "/secret.${domain}/10.78.0.1"
            "/smoothless.test/${ip.malLan}"
          ];
        };
      };
      # The real Caddy module, with these certificates instead of Let's Encrypt's.
      security.acme = {
        acceptTerms = true;
        certs = lib.mkForce { };
      };
      services.caddy.environmentFile = lib.mkForce null;
      services.caddy.enableReload = false;
      services.caddy.virtualHosts =
        lib.genAttrs
          [ "*.${domain}" "*.smoothless.test" "*.${domain}:8446" "*.smoothless.test:8446" "https://:8444" ]
          (_: {
            useACMEHost = lib.mkForce null;
            extraConfig = lib.mkBefore "tls ${certs}/w.crt ${certs}/w.key";
          })
        # The services behind it, saying what they were told about the visitor.
        // lib.genAttrs [ "http://:7001" "http://:7002" "http://:7003" "http://:7004" "http://:7005" ] (_: {
          extraConfig = ''
            @missing path /missing*
            respond @missing 404
            respond "service {host} visitor={header.X-Real-IP} "
          '';
        });
    };

    nas = {
      virtualisation.vlans = [ 2 ];
      # Doubles as a Docker container on mal.
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "172.18.0.2";
          prefixLength = 32;
        }
      ];
      services.caddy = site "nas";
    };

    owner = device;
    family = device;
  };
}
