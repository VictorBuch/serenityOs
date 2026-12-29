# Mal Server Documentation

This document provides setup and maintenance instructions for the Mal homelab server.

## Server Information

- **Hostname**: mal
- **Static IP**: 192.168.0.243
- **OS**: NixOS
- **Role**: Homelab server with media services, development tools, and automation

## Services Overview

The Mal server runs various services managed through NixOS modules:

- **VPN/Networking**: NetBird (mesh VPN, exit node, public access through wash)
- **Reverse Proxy**: Caddy (HTTPS with Cloudflare certificates)
- **Authentication**: Tinyauth, Pocket-ID
- **Media**: Immich (photos), Jellyfin, Mealie (recipes)
- **Development**: Gitea (Git hosting with CI/CD)
- **Monitoring**: Uptime Kuma, Glance Dashboard
- **File Management**: copyparty (NAS UI + share links), Syncthing (two-way sync), Nextcloud (being retired)
- **Downloads**: Deluge with VPN, Sonarr, Radarr, Prowlarr
- **Other**: Crafty (Minecraft), Music Assistant, HyperHDR

## NetBird

mal is a peer on the NetBird mesh, whose server runs on wash
(`https://netbird.victorbuch.com`). Admins reach mal, the home network and, if they switch
it on, the internet through mal. Family reaches the websites only. Everything is written
in `modules/homelab/services/netbird.nix`, and `netbird-sync` puts it on the server.
[docs/netbird-migration.md](../../docs/netbird-migration.md) explains the choices.

```bash
netbird status -d               # peers and connections
sudo netbird-sync --dry-run     # what would change on the server
netbird ssh serenity@mal        # from an admin's device
netbird networks select nix-exit-node   # send all traffic through mal
```

## Gitea Setup

Gitea provides self-hosted Git repository hosting with CI/CD capabilities through Gitea Actions.

### Service Configuration

- **Web UI**: `https://git.victorbuch.com`
- **SSH Port**: 2222
- **Database**: PostgreSQL
- **Features**: Git LFS, Gitea Actions (CI/CD)
- **Runners**: 2 instances (docker-runner, nix-runner)

### Initial Setup

#### 1. Add SOPS Secret

Before first deployment, add the runner token placeholder to your secrets:

```bash
sops secrets/secrets.yaml
```

Add this entry:
```yaml
gitea:
  runner_token: "placeholder-will-be-replaced-after-setup"
```

#### 2. Deploy Configuration

```bash
sudo nixos-rebuild switch --flake .#mal
```

#### 3. Complete Web Setup

1. Visit `https://git.victorbuch.com`
2. The database configuration is pre-configured (PostgreSQL)
3. Create your admin account
4. Complete the initial setup wizard

#### 4. Generate Runner Token

To enable CI/CD runners:

1. Log into Gitea as admin
2. Navigate to **Site Administration** → **Actions** → **Runners**
3. Click **Create new Runner**
4. Copy the registration token
5. Update your SOPS secret:
   ```bash
   sops secrets/secrets.yaml
   # Replace the placeholder with the real token
   ```
6. Rebuild to activate runners:
   ```bash
   sudo nixos-rebuild switch --flake .#mal
   ```

### Usage

#### Git Operations

**Clone via SSH:**
```bash
git clone ssh://git@git.victorbuch.com:2222/username/repo.git
```

**Clone via HTTPS:**
```bash
git clone https://git.victorbuch.com/username/repo.git
```

**Add remote:**
```bash
git remote add origin ssh://git@git.victorbuch.com:2222/username/repo.git
```

#### CI/CD with Gitea Actions

Create `.gitea/workflows/build.yml` in your repository:

```yaml
name: Build
on: [push, pull_request]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - name: Build
        run: |
          echo "Building project..."
          # Your build commands here
```

Available runner labels:
- `ubuntu-latest` - Docker runner with Node.js 20
- `docker` - Generic Docker runner
- `nix` - Native Nix runner for Nix builds

#### Git LFS (Large File Storage)

For repositories with large binary files:

```bash
# Initialize LFS in your repo
git lfs install

# Track file types
git lfs track "*.psd"
git lfs track "*.mp4"

# Commit and push
git add .gitattributes
git commit -m "Enable LFS"
git push
```

### Maintenance

#### Check Service Status

```bash
# Gitea main service
systemctl status gitea

# PostgreSQL database
systemctl status postgresql

# Docker runner
systemctl status gitea-runner-docker

# Nix runner
systemctl status gitea-runner-nix
```

#### View Logs

```bash
# Gitea logs
journalctl -u gitea -f

# Runner logs
journalctl -u gitea-runner-docker -f
journalctl -u gitea-runner-nix -f
```

#### Backup

Gitea data is stored in `/var/lib/gitea/`. Regular backups include:
- Repositories: `/var/lib/gitea/repositories/`
- LFS files: `/var/lib/gitea/data/lfs/`
- Database: PostgreSQL database `gitea`

To create a manual backup:
```bash
sudo -u postgres pg_dump gitea > gitea-backup.sql
sudo tar -czf gitea-repos-backup.tar.gz /var/lib/gitea/repositories
```

### Troubleshooting

#### Runners not appearing

1. Check runner token is correctly set in SOPS
2. Verify runner services are running
3. Check logs for registration errors

#### SSH connection refused

1. Verify port 2222 is open in firewall (handled automatically by module)
2. Test connection: `ssh -T -p 2222 git@git.victorbuch.com`
3. Check Gitea SSH service: `systemctl status gitea`

#### Database connection issues

1. Check PostgreSQL is running: `systemctl status postgresql`
2. Verify database exists: `sudo -u postgres psql -l | grep gitea`
3. Check Gitea logs: `journalctl -u gitea -n 50`

## General Server Maintenance

### System Updates

The Mal server has automatic updates enabled:
- **Schedule**: Daily at 02:00
- **Garbage Collection**: Weekly (keeps last 10 days)

### Manual Operations

```bash
# Rebuild configuration
sudo nixos-rebuild switch --flake .#mal

# Update flake inputs
nix flake update

# Run garbage collection
nix-collect-garbage -d

# Check system status
systemctl status
```

### NFS Mounts

The server mounts storage from TrueNAS (192.168.0.249):
- `/mnt/data` - Media files
- `/mnt/immich` - Immich photos
- `/mnt/nextcloud` - Nextcloud data

All critical services wait for NFS mounts via `nfs-mounts-ready.target`.

### Secrets Management

Secrets are managed with SOPS and age encryption:
- **Secrets file**: `secrets/secrets.yaml`
- **Age key**: `/home/serenity/.config/sops/age/keys.txt`

Edit secrets:
```bash
sops secrets/secrets.yaml
```

### Docker Containers

Some services run as Docker containers managed by systemd:
- **Naming**: `docker-<serviceName>`
- **Control**: Use systemd commands, not docker CLI
  ```bash
  systemctl status docker-wallos
  systemctl restart docker-crafty
  ```

### Firewall

Ports are managed per-service in NixOS configuration. Currently open:
- 22 - SSH
- 80/443 - Caddy (HTTP/HTTPS)
- 2222 - Gitea SSH
- 2283 - Immich
- Various internal service ports

### Monitoring

- **Uptime Kuma**: Service availability monitoring at `status.victorbuch.com`
- **Glance Dashboard**: Service overview at `dashboard.victorbuch.com`
- **System logs**: `journalctl -f`

## Useful Commands

```bash
# Check all running services
systemctl list-units --type=service --state=running

# Check failed services
systemctl --failed

# Check NFS mount status
mount | grep nfs

# Check disk usage
df -h

# Check memory usage
free -h

# Check network status
ip addr show
ss -tulpn
```

## File Storage: copyparty + Syncthing

Replaces Nextcloud with two tools that each do one job well, both pointed at
`homelab.filesDir` (`/mnt/pool/files`):

| Need | Tool | Where |
| --- | --- | --- |
| Browse / upload / download UI, external share links | copyparty | `files.victorbuch.com` |
| Two-way sync with desktops (REAPER projects, etc.) | Syncthing | `/mnt/pool/files/projects` |

### Why both

copyparty ships **no two-way sync client** — its `u2c` CLI only mirrors local
to server (`--dr` deletes remote extras), and WebDAV/partyfuse are live mounts,
not sync. Anything that needs the Nextcloud-desktop-client behaviour goes
through Syncthing instead. Because both point at the same directory, a project
synced up from a laptop is immediately browsable and shareable in copyparty.

### Permissions model

`/mnt/pool/files` is `2770 root:files`. Both `copyparty` and `serenity` (which
Syncthing runs as) are members of `files`, and both services run with
`UMask=0002`, so the setgid bit makes every new file group-writable by the
other service. Getting this wrong is how you end up with a folder copyparty can
list but not delete from.

**After the first switch**, any shell session that was already open predates the
`files` group and will get `Permission denied` on `/mnt/pool/files`, because
supplementary groups are fixed at login. The permissions are fine — the session
is stale. Log out and back in, or `exec su - serenity`, then confirm with
`id -nG`. Migration steps run under `sudo` and are unaffected.

Note that a rebuild which restarts `syncthing.service` can make
`syncthing-init.service` report `failed with result 'dependency'` — it is only
ordered `After=syncthing.service`, so its job gets dropped if syncthing is
mid-restart in the same transaction. `switch-to-configuration` retries it and it
succeeds; check `systemctl show syncthing-init -p Result` before investigating.

### Exposure

`files` is a **public** site (`exposure = "public"` on the
copyparty Service Record in `modules/homelab/services/copyparty.nix`). This is deliberate: copyparty
authenticates users itself, and its share links (`/share/<key>`, with expiry
and optional password) must be reachable by recipients who have no SSO account.
An SSO wall would block them before copyparty ever saw the request.

### Login

Username is `homelab.copyparty.account` (defaults to `serenity`); the password
lives in SOPS at `copyparty/password`:

```bash
sops secrets/secrets.yaml   # edit under the `copyparty:` key
sudo systemctl restart copyparty
```

### Migrating off Nextcloud

Nextcloud stores files as plain files on disk, so the move is a copy — no
export step:

```bash
# 1. Copy the Nextcloud files into the copyparty volume (~3.2 GB)
sudo rsync -aP --info=progress2 \
  /mnt/pool/nextcloud/data/victorbuch@proton.me/files/ \
  /mnt/pool/files/

# 2. Hand them to the shared group
sudo chown -R copyparty:files /mnt/pool/files
sudo chmod -R g+rwX /mnt/pool/files

# 3. Verify at https://files.victorbuch.com, then retire Nextcloud in
#    hosts/mal/configuration.nix:
#      nextcloud.enable = false;
#    (its Service Record goes with the module).

# 4. Only once you are certain, reclaim the space:
sudo rm -rf /mnt/pool/nextcloud
```

Nextcloud's MySQL database and Redis instance are torn down by
`nextcloud.enable = false`; the `nextcloud/*` SOPS secrets can be dropped at
the same time.

### Adding a sync peer

```bash
# On the desktop: Syncthing UI -> Actions -> Show ID
# Then add it to hosts/mal/configuration.nix:
#   homelab.filesync.devices = { jayne = "XXXXXXX-..."; };
sudo nixos-rebuild switch --flake .#mal
```

Syncthing keeps a 30-day staggered version history per folder in
`.stversions`, which covers what Nextcloud's file-versions gave you. REAPER
scratch files (`*.reapeaks`, `*.rpp-bak`, autosaves) are excluded via
`homelab.filesync.ignorePatterns`.

**Caveat:** do not keep a REAPER session open on files that are actively
syncing. Sync agents and DAWs fight over open handles. Work locally, or let the
project settle before switching machines.

## Database Troubleshooting

### PostgreSQL Database Recreation
When manually dropping PostgreSQL databases/users, NixOS won't automatically recreate them because `postgresql-setup.service` is a oneshot that already ran. To force recreation:
```bash
# Force PostgreSQL to re-run setup scripts
sudo systemctl restart postgresql-setup.service
# Then restart the dependent service
sudo systemctl start <service-name>
```
This is needed after manually running `DROP DATABASE` or `DROP USER` commands.

### Paperless-ngx Troubleshooting
If paperless services fail after database reset with "relation auth_user does not exist":
```bash
# Run migrations manually first
sudo paperless-manage migrate
# Then start the services
sudo systemctl reset-failed paperless-scheduler
sudo systemctl start paperless-scheduler
```
The `paperless-manage` command is available system-wide for Django management tasks:
- `sudo paperless-manage migrate` - Run database migrations
- `sudo paperless-manage createsuperuser` - Create admin user interactively
- `sudo paperless-manage changepassword <username>` - Reset user password

## Configuration Files

- **Host config**: `hosts/mal/configuration.nix`
- **Hardware config**: `hosts/mal/hardware-configuration.nix`
- **Homelab modules**: `modules/homelab/`
- **Secrets**: `secrets/secrets.yaml` (encrypted)

## References

- [NixOS Manual](https://nixos.org/manual/nixos/stable/)
- [NetBird Documentation](https://docs.netbird.io/)
- [Gitea Documentation](https://docs.gitea.io/)
- [Gitea Actions](https://docs.gitea.io/en-us/actions/)
- Repository CLAUDE.md for general development guidelines
