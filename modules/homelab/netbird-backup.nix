# Nightly copy of NetBird's accounts, devices and rules, which live only on wash.
# To restore, see "Restoring NetBird" in docs/netbird-migration.md.
{
  flake.modules.nixos.homelab =
    {
      config,
      pkgs,
      ...
    }:
    let
      dir = "/mnt/pool/backups/netbird";
      wash = config.homelab.washIp;
    in
    {
      sops.secrets."netbird/backup_key".owner = "netbird-backup";

      users.groups.netbird-backup = { };
      users.users.netbird-backup = {
        isSystemUser = true;
        group = "netbird-backup";
      };
      systemd.tmpfiles.rules = [ "d ${dir} 0700 netbird-backup netbird-backup -" ];

      programs.ssh.knownHosts.wash = {
        hostNames = [ wash ];
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICxMPXP0qMLgRlmf6SY0yy6JSOqH/n52LoAn42iOKiC+";
      };

      systemd.services.netbird-backup = {
        description = "Back up NetBird from wash";
        onSuccess = [ "ntfy-job@%n.service" ];
        onFailure = [ "ntfy-job@%n.service" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        unitConfig.RequiresMountsFor = "/mnt/pool";
        path = with pkgs; [
          openssh
          gnutar
          gzip
          sqlite
        ];
        script = ''
          set -euo pipefail
          umask 077
          tmp=$(mktemp -d)
          trap 'rm -rf "$tmp"' EXIT

          ssh -i ${config.sops.secrets."netbird/backup_key".path} \
            -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes \
            -o ConnectTimeout=30 -o ServerAliveInterval=15 \
            netbird-server@${wash} > "$tmp/backup.tar.gz"

          # Keep it only if it could be restored.
          tar -C "$tmp" -xzf "$tmp/backup.tar.gz"
          for db in store idp events; do
            [ "$(sqlite3 "$tmp/$db.db" 'PRAGMA integrity_check')" = ok ]
          done
          [ "$(sqlite3 "$tmp/store.db" 'SELECT count(*) FROM accounts')" -gt 0 ]

          name=${dir}/netbird_$(date +%Y%m%d_%H%M%S).tar.gz
          cp "$tmp/backup.tar.gz" "$name.part"
          mv "$name.part" "$name"
          find ${dir} -name '*.tar.gz' -mtime +30 -delete
          echo "saved $name"
        '';
        serviceConfig = {
          Type = "oneshot";
          User = "netbird-backup";
          PrivateTmp = true;
          # A oneshot has no time limit by default, and a hung one never counts
          # as failed, so nobody would hear about it.
          TimeoutStartSec = "10min";
        };
      };

      systemd.timers.netbird-backup = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "01:30";
          Persistent = true;
        };
      };
    };
}
