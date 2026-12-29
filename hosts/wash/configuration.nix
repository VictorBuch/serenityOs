# wash — Netcup VPS, the public way in to the homelab: NetBird's server and proxy.
# Public entrypoint for *.victorbuch.com and *.smoothless.org.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  username = "wash";
in
{
  imports = [
    ./hardware-configuration.nix
    ./disko.nix
  ];

  boot = {
    loader.systemd-boot.enable = true;
    # Netcup's UEFI NVRAM does not persist reliably across power cycles —
    # skip EFI variables and rely on the fallback \EFI\BOOT\BOOTX64.EFI path
    loader.efi.canTouchEfiVariables = false;
  };

  networking = {
    hostName = "wash";
    useDHCP = true;
    # Static resolvers: DHCP fills resolv.conf too late for services that need names
    # as soon as they start.
    nameservers = [
      "1.1.1.1"
      "9.9.9.9"
    ];
  };

  # GC, store optimization, boot cleanup

  # Off: wash cannot build its own config. That needs WannaShare from Gitea on mal,
  # which answered 403 on 2026-12-29, probably because wash is in Germany (geoAllow).
  autoupgrade.enable = false;

  zramSwap.enable = true;

  user.userName = username;

  # Key-only SSH box with no console password — wheel must sudo without one
  security.sudo.wheelNeedsPassword = false;

  # Sops configuration — wash only gets secrets/vps.yaml, not the homelab vault
  sops = {
    defaultSopsFile = ../../secrets/vps.yaml;
    # Staged by nixos-anywhere --extra-files before first boot
    age.keyFile = "/var/lib/sops-nix/key.txt";
  };

  # CrowdSec on the public edge: sshd bruteforce + HTTP scanning/CVE probing,
  # enforced in the kernel by the firewall bouncer (iptables+ipset — nftables
  # is off on this host). fail2ban (server aspect) still covers sshd independently.
  services.crowdsec = {
    enable = true;
    autoUpdateService = true;

    settings = {
      config.config_paths.data_dir = "/var/lib/crowdsec";
      config.api.server.online_client.credentials_path = "/var/lib/crowdsec/online_api_credentials.yaml";

      # Bans whoever opens 40 different addresses in a burst, also when all of them work.
      # SparkyFitness does that on every start. Still listed as an alert, without a ban.
      simulation = {
        simulation = false;
        exclusions = [ "crowdsecurity/http-crawl-non_statics" ];
      };

      acquisitions = [
        {
          source = "journalctl";
          journalctl_filter = [ "_SYSTEMD_UNIT=sshd.service" ];
          labels.type = "syslog";
        }
      ];
    };

    hub.collections = [
      "crowdsecurity/linux" # includes sshd parsers + scenarios
      "crowdsecurity/traefik"
      "crowdsecurity/http-cve"
      "crowdsecurity/base-http-scenarios"
    ];
  };

  # Upstream runs crowdsec under DynamicUser, and the bouncer's register unit
  # claims "crowdsec" in its StateDirectory — so systemd migrates /var/lib/crowdsec
  # into /var/lib/private/crowdsec and leaves a symlink behind, which the module's
  # own tmpfiles rules and every host-side cscli then choke on:
  #   Error: while setting up trace directory: mkdir /var/lib/crowdsec: file exists
  # A static user takes that mechanism out of play for all three units (systemd
  # refuses DynamicUser against a user that exists statically).
  users.groups.crowdsec = { };
  users.users.crowdsec = {
    isSystemUser = true;
    group = "crowdsec";
  };

  # The upstream unit is hardened past what a journalctl acquisition survives:
  # `path = mkForce []` leaves journalctl off PATH, and the journal files are
  # 0640 root:systemd-journal, which PrivateUsers keeps out of reach even with
  # the group. Both have to be undone for the acquisition to read anything.
  systemd.services.crowdsec = {
    environment.PATH = lib.mkForce "${config.systemd.package}/bin";
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      SupplementaryGroups = [ "systemd-journal" ];
      PrivateUsers = lib.mkForce false;
    };
  };

  systemd.services.crowdsec-setup = {
    startLimitIntervalSec = 120;
    startLimitBurst = 5;
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "10s";
    };
  };

  systemd.services.crowdsec-update-hub.serviceConfig.DynamicUser = lib.mkForce false;

  systemd.services.crowdsec-firewall-bouncer-register.serviceConfig.DynamicUser = lib.mkForce false;

  # The bouncer `requires` the register unit but is only ordered after crowdsec,
  # so on a cold boot it can hit LoadCredential before the API key file exists
  # and dies with 243/CREDENTIALS. Order it behind the unit that writes the key.
  systemd.services.crowdsec-firewall-bouncer = {
    after = [ "crowdsec-firewall-bouncer-register.service" ];
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "15s";
    };
  };

  # First-run bootstrap deadlock: the setup script runs `cscli machine add`
  # before `cscli capi register`, but naming capi.credentialsFile puts the path
  # in config.yaml straight away, so the machine add dies on the file that
  # register has not written yet. An empty placeholder satisfies the load, and
  # `capi register` fills it on the same run (its guard greps for a password).
  systemd.tmpfiles.settings."20-crowdsec-capi"."/var/lib/crowdsec/online_api_credentials.yaml".f = {
    user = "crowdsec";
    group = "crowdsec";
    mode = "0600";
  };

  # registerBouncer defaults to true whenever crowdsec is enabled, so the API
  # key is minted and handed over by a oneshot unit — nothing to put in sops.
  services.crowdsec-firewall-bouncer.enable = true;

  # The Sunday auto-upgrade builds its own closure, and on 2026-08-30 05:09 a
  # 1.6G node process in that build triggered a *global* OOM on this 3.8G box:
  #
  #   task_memcg=/system.slice/nixos-upgrade.service, task=node, anon-rss:1630052kB
  #   nixos-upgrade.service: Failed with result 'oom-kill'
  #
  # The build genuinely runs inside this unit's cgroup (not nix-daemon's), so a
  # cap here contains it. MemoryHigh throttles and reclaims first so a build that
  # merely runs hot swaps instead of dying; MemoryMax is the hard stop that keeps
  # the kernel's global OOM killer from ever having to choose between the build
  # and the public edge. A capped build that fails just leaves the old
  # generation booted and retries next Sunday.
  systemd.services.nixos-upgrade = lib.mkIf config.autoupgrade.enable {
    serviceConfig = {
      MemoryHigh = "1500M";
      MemoryMax = "2G";
    };
  };

  environment.systemPackages = with pkgs; [
    neovim
    git
    jq
    sops
    # Inspecting what the crowdsec bouncer actually enforces: the ban sets live
    # in ipset, matched from CROWDSEC_CHAIN, not in the iptables rules themselves.
    ipset
  ];

  system.stateVersion = "25.11";
}
