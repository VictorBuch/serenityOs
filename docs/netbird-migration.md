# NetBird migration

Moves the homelab from Pangolin (wash) and Tailscale (mal) to NetBird, side by
side. The reasons are in
[ADR 0001](adr/0001-netbird-replaces-pangolin-and-tailscale.md).

**Status:** Phase 0 finished on 2026-12-28. Phase 1 is finished and live since 2026-12-28.
Phase 2: mal has joined and the sync is live; step 4 still has to be switched on mal. Facts marked *(tested)* were seen on NetBird 0.83.2,
which `flake.lock` pins, and on 0.85.2; the rest come from the docs and
source.

## Target

```
Internet ──▶ wash: Traefik :443
               ├─ netbird.victorbuch.com ──▶ NetBird server + dashboard  (Traefik ends TLS)
               └─ public / sso hostnames ──▶ netbird-proxy ══ mesh ══▶ mal: Caddy :8444 ──▶ service
                                             (TLS passed through)

Your devices ══ mesh ══▶ mal: AdGuard (names), Caddy :443, SSH, LAN, exit node
```

| Exposure  | From the internet                 | On the mesh              | At home     |
| --------- | --------------------------------- | ------------------------ | ----------- |
| `public`  | proxy → Caddy                     | Caddy                    | Caddy       |
| `sso`     | proxy, NetBird login, → Caddy     | Caddy                    | Caddy       |
| `private` | no route                          | Caddy                    | Caddy       |
| `admins`  | no route                          | Caddy, `admins` only     | mesh only   |
| `lan`     | no route                          | `admins` only, by port   | `IP:port`   |

## Module shape

| File                                     | Aspect           | Hosts        | Owns                                                                |
| ---------------------------------------- | ---------------- | ------------ | ------------------------------------------------------------------- |
| `modules/nixos/netbird-edge.nix`         | `netbird-edge`   | wash         | What the certificates of the next three share                       |
| `modules/nixos/traefik.nix`              | `netbird-edge`   | wash         | Ports 80 and 443                                                    |
| `modules/nixos/netbird-server.nix`       | `netbird-edge`   | wash         | Combined server and dashboard |
| `modules/nixos/netbird-proxy.nix`        | `netbird-edge`   | wash         | The proxy, its certificate, and which hostnames Traefik passes to it |
| `modules/homelab/services/netbird.nix`   | `homelab`        | mal          | mal's peer, NetBird SSH, and the sync from `homelab.records`          |
| `modules/apps/utilities/netbird.nix`     | `netbird`        | jayne, inara | GUI client: NixOS module on jayne, Homebrew cask on inara           |

A service module needs no NetBird settings. Its `homelab.records.<name>` entry
already says enough. The few options are:

```nix
homelab.netbird = {
  range = "10.77.0.0/16";          # mesh addresses, see "Address range"
  routeLan = "192.168.0.0/24";     # reachable by admins
  exitNode = [ "admins" ];         # not "family", decided 2026-12-28
};
```

### Sync rules

- Shows its plan before applying it, and has a dry-run mode.
- Creates, updates and deletes only objects it owns, marked by the name prefix
  `nix-`. It never touches people, peers or account settings: a person's group is
  set in the dashboard, as an auto-assigned group.
- Refuses to run when the generated config is empty, when it would delete more than
  a quarter of its public sites or of its other objects (`--allow-deletes` overrides
  that), when the address range differs, when IPv6 is on for anyone but `admins`, or
  when a site's domain is not validated yet.
- Also refuses a state with fields or groups that do not exist. Nix rejects those first,
  along with rules that cannot do anything, such as one without sources; the refusal is
  for states made by hand.
- A failure leaves the running setup alone and fails the systemd unit.
- Warns when its API token has under 30 days left. The token belongs to a service
  user with the role `network_admin`, which cannot change people or settings. Phase 4
  needs `admin`, see "Known traps".

The code is `modules/homelab/services/_netbird/sync.py`, and `state.nix` beside it says
what its input may hold. `nix flake check --no-build` tests the latter. Building
`netbird-sync` tests its refusals, repairs, deletions and restarts against an in-memory
NetBird, and `test/run.sh` runs it against a real one in containers.

### Secrets

The repo is public, so names and emails are secrets too.

| File                   | New secrets                                                                                        |
| ---------------------- | -------------------------------------------------------------------------------------------------- |
| `secrets/vps.yaml`     | relay secret, store encryption key, session cookie key, proxy token                                 |
| `secrets/secrets.yaml` | sync API token, mal's setup key, Pocket-ID client id and secret                                    |

The backup admin's password goes in Vaultwarden **and** somewhere offline, because
Vaultwarden runs on mal.

## Known traps

- **Address range.** NetBird and Tailscale both default to `100.64.0.0/10`, and
  Tailscale's firewall rules drop traffic in that range from other interfaces.
  Set NetBird's `network_range` before the first peer joins.
- **Hard-coded Tailscale range.** `samba.nix` (`hostsAllow`) and
  `qbittorrent-vpn.nix` (`LOCAL_NETWORKS`) allow `100.64.0.0/10`. Both need the
  new range.
- **Real client addresses** *(tested)*. The proxy gets a new mesh address on every
  restart, so Caddy cannot trust "the proxy's address". Give the proxy its own
  Caddy port, 8444, and trust the mesh range on that port only. NetBird opens it
  for the proxy by itself; `family` cannot reach it. Never trust the mesh range on
  443: any device could then fake its address.
- **Caddy rejects connections without a hostname** *(tested)*. `default_sni` alone
  does nothing, contrary to the comment in `caddy.nix`. It needs a catch-all
  `https://` site with the victorbuch.com certificate and `abort` as its body.
  Caddy then picks the right site from the Host header.
- **NetBird bypasses the NixOS firewall** *(tested)*. It accepts everything arriving
  on its own interface before the NixOS rules run. NetBird's policies are the only
  guard there, so a missing or too-wide policy exposes every port on mal.
- **The exit node opens the home network** *(tested)*. It adds an "accept
  everything" rule, which lets `family` reach the LAN and mal's containers. A
  `drop` policy from `family` to `192.168.0.0/24` and `172.16.0.0/12` closes that.
  The exit node also covers IPv6, which that policy does not: keep IPv6 off for
  `family`, or add the IPv6 ranges. A new NetBird account has IPv6 on for everyone
  *(tested)*, so switch it off in the dashboard; the sync refuses to run until then.
- **Names point at mal's LAN address** *(tested)*. AdGuard answers `192.168.0.243`,
  which mesh devices cannot reach by default. Add that one address as a network
  resource, open to `family` on TCP 443, and the same URLs work everywhere.
- **The NixOS client starts on NetBird's own cloud** *(tested)*. Until told
  otherwise it dials `api.netbird.io`, and `netbird up` hangs. `NB_MANAGEMENT_URL`
  is ignored. Set
  `services.netbird.clients.<name>.config.ManagementURL = { Scheme = "https"; Host = "netbird.victorbuch.com:443"; }`.
- **The server hangs at startup while mal is unreachable** *(tested, solved)*. It asks
  Pocket-ID for its settings with no time limit, through Traefik and the proxy to
  mal, and serves nothing until that ends: 319 s once, over 7 minutes another time.
  If mal vanished abruptly (power, home internet), it stays stuck even after mal is
  back, until the proxy is restarted. Set both on the proxy:
  `NB_PROXY_MAX_DIAL_TIMEOUT=5s` and `NB_PROXY_RESPONSE_HEADER_TIMEOUT=30s`. The
  server is then up within 36 s, and sites return by themselves. The first
  setting alone, or a `request_timeout` on Pocket-ID's own service, does not help.
  The cost: any public site that takes longer to start answering is cut off. The
  real proxy allows 60 s, as WannaShare may take 40 s to read a receipt; the server
  is then up within 65 s. The container test covers this.
- **Geo-blocking also hits wash itself** *(seen live)*. NetBird on wash reaches Pocket-ID
  by its public name, and Pangolin's country rules answered 401. `newt.nix` lets
  wash's address through; the NetBird proxy needs the same exception in Phase 4.
- **Geo-blocking fails closed.** Without its country database the proxy refuses
  every request to a geo-blocked service. It downloads the database on first
  start, so check that it arrived before moving traffic.
- **AdGuard.** `netbird.victorbuch.com` needs its own rewrite to wash, like
  `pangolin` has now. Without it, the wildcard sends devices to mal. There is no
  smoothless.org rewrite today; check what else uses that zone before adding one.
- **DNS leaks unless all of it goes through AdGuard** *(tested)*. Sending only the two
  domains to mal leaves every other lookup with the local network's resolver, which
  then sees site names. Decided: `admins` devices send all DNS to AdGuard over the
  mesh, which also gives ad blocking everywhere. In NetBird that is a nameserver
  group with `primary: true` and no domains. The only name still asked locally is
  `netbird.victorbuch.com`, when the client starts.
- **With mal off, `admins` devices have no DNS** *(tested)*. They stay connected to
  NetBird, but no other name resolves until mal is back or NetBird is switched off,
  which restores DNS at once. Do not add a public resolver as fallback: NetBird asks
  both every time, so every lookup leaks.
- **Both domains need registering** *(tested)*. Only names under
  `netbird.victorbuch.com` are free. victorbuch.com and smoothless.org each need a
  CNAME in Cloudflare from `validation.<domain>` to `netbird.victorbuch.com`. One
  proxy serves both from a single certificate that covers the two wildcards.
- **Ports on wash.** Pangolin's Gerbil holds UDP 51820 and 21820. The NetBird
  proxy needs a different WireGuard port until Phase 5. STUN needs UDP 3478.
  TCP 8443 is also taken there until Phase 5, so the proxy cannot listen on the 8443
  that Phase 0 used.
- **Traefik belongs to the Pangolin module.** Removing Pangolin removes Traefik's
  setup as well, so Phase 5 must supply our own.
- **NetBird's DNS on mal would block AdGuard.** The client serves DNS on port 53 of
  its mesh address. Started before AdGuard at boot, it would keep AdGuard from
  binding. `DisableDNS` is set on mal.
- **Version drift.** Homebrew upgrades inara's client on every activation, so it
  will run ahead of the server version in `flake.lock`.

- **NetBird SSH takes port 22 on the mesh address** *(tested)*. Plain `ssh` to mal's
  mesh address then meets NetBird's server. OpenSSH keeps answering on
  `192.168.0.243`, over the mesh too, so deploys go there.
- **NetBird SSH checks the person, not the device** *(tested)*. The person's own
  account needs `nix-admins` in the dashboard; having it on the device is not
  enough. A rule without `authorized_groups` lets every user in as any account.

- **Browsers share connections between sites.** A browser reuses one HTTP/2 connection
  for every name its certificate covers. With a wildcard on both sides, a login at
  `netbird.victorbuch.com` could arrive at the proxy, which answers 404 *(tested)*. So
  the proxy's certificate names each site, and `netbird.*` has one of its own. Traefik
  cannot request that one: it skips names its wildcard covers, so `security.acme` does.
  Pangolin's wildcard stays until Phase 5: while a browser has a Pangolin site open, a
  moved site may still load through Pangolin.
- **NetBird's country rules allow no exceptions** *(seen in the source)*. An allowed
  address and an allowed country must both match. wash, in Germany, asks Pocket-ID for its
  settings by public name, so `pocket-id` also allows `DE`.
- **The sync needs the role `admin` to publish** *(seen in the source)*. `network_admin`
  may not touch the proxy's services. From then on its token can also change people and
  settings.

- **The proxy's log must stay JSON at level debug** *(tested)*. CrowdSec reads its
  `response:` lines. As text, a line break in a URL lets a visitor write log lines and get
  any address banned. An update may reword the line; the container test then fails. The
  log has no query strings, so attacks in the part after `?` go unnoticed.
- **CrowdSec does not read Traefik's log** *(tested on a sample line)*. Its label on wash
  is `traefik`, but `journalctl` puts a date first, which only the label `syslog` expects.

- **Traefik prefers its own routes** *(seen live)*. An HTTP route for an exact hostname
  beats a passthrough route for it, whatever the priority, so Pangolin kept `tools` after
  it had moved. Until Phase 5, a separate entry point on 443 sorted by name first. Never
  give a public site an HTTP route on wash.
- **A switch could leave Traefik on its old settings** *(seen live)*. Gerbil's `Upholds=`
  starts it again before the new units are loaded. `stopIfChanged = false` closes that gap.
  After undoing Phase 5, check that Traefik runs with the new settings, or restart it.
- **NetBird's rules for mal itself know ports, not addresses** *(tested)*. Family may use
  443 on mal, so an address of its own did not keep them out of `admins` sites. Those are
  on port 8446; the firewall leads 443 on `10.78.0.1` there. Ports opened on the LAN with
  `openFirewall` still work at home, also when NetBird is down.

## Rules during the overlap

- Pause `autoupgrade` on wash. mal still rebuilds from GitHub `main` on Sundays,
  so push every step you want to keep before then.
- Do not update `flake.lock`. mal would upgrade its half of the Pangolin tunnel
  while wash stays behind, which has caused an outage before.
- Cap Pangolin's memory with `MemoryMax` (2.5 GB to start with) before NetBird
  starts on wash, and build wash's system on jayne rather
  than on wash.
- Each phase must meet its "Done when" before the next one starts.

## Phase 0: test the risky parts

Six throwaway NixOS containers: a fake wash, mal, LAN machine, public internet, and
one device each for `admins` and `family`. That code is gone (last in commit
`8586b825`, `docs/netbird-phase0`). `modules/homelab/services/_netbird/test/run.sh` now
repeats every check except T7, on the modules mal and wash really run.

| #   | Question                                                                    | Result                                                                    |
| --- | --------------------------------------------------------------------------- | ------------------------------------------------------------------------- |
| T1  | Does the proxy reach Caddy, and does Caddy pick the right site?             | **Yes**, with mal as a peer target, once Caddy has a catch-all site       |
| T2  | Do victorbuch.com and smoothless.org both work through one proxy?           | **Yes**, once both are registered                                         |
| T3  | With mal off, can a device still find `netbird.victorbuch.com` and connect? | **Yes**, also with all DNS through mal                                    |
| T4  | Can `family` use the exit node without reaching the LAN or mal's SSH?       | **Yes**, but only with the `drop` policy. IPv6 not tested                 |
| T5  | Does the backup admin log in while Pocket-ID is unreachable?                | **Yes**, also after a server restart, once the proxy has both timeouts    |
| T6  | Does Caddy see the visitor's real address?                                  | **Yes**, through the separate port. Forged headers are ignored            |
| T7  | Do the server and proxy fit in wash's memory beside capped Pangolin?        | **Yes**, by estimate: they need about 230 MB of wash's 4 GB               |
| T8  | Does all DNS of `admins` go through mal, without leaks?                     | **Yes**, but with mal off there is no DNS until NetBird is switched off   |

T7 was measured with 48 services (mal has 25 `public` and `sso` ones): server
106 MB, proxy 121 MB at most, both without their location databases. wash itself
was not measured. The estimate depends on the cap, since Pangolin has grown to
about 3 GB there.

Not covered, so check them on the real hosts: country rules, CrowdSec, large
uploads, WebSockets, AdGuard itself (dnsmasq stood in for it), a real Pocket-ID
login, the dashboard, `sso` logins, NetBird SSH, and phone or macOS clients. All-DNS
was tested on Linux; browsers with their own secure DNS bypass it.

**Done when:** every row has a result. Met.

## Phase 1: server on wash

Written: `modules/nixos/netbird-server.nix` (server, dashboard, Traefik routes), the
AdGuard rewrite, Pangolin's memory cap, and `autoupgrade` off on wash. The public
wildcard already points `netbird.victorbuch.com` at wash, and Traefik reuses its
existing wildcard certificate. The proxy's own certificate waits for Phase 4.

1. Add `netbird/relay_secret`, `netbird/store_key` and `netbird/cookie_key` to
   `secrets/vps.yaml`. Without them wash does not build, so do this before pushing.
2. Switch wash, then mal (for the AdGuard rewrite).
3. Create the backup admin **on wash itself**, at `127.0.0.1:8081/api/setup`. That
   call needs no login and makes the caller the owner, so Traefik refuses it from
   outside.
4. In the dashboard: set the address range to `10.77.0.0/16`, delete the "Default"
   policy, and attach Pocket-ID.
5. Back up `/var/lib/netbird` off wash, where peers and accounts otherwise live
   alone. mal fetches it every night at 01:30 into `/mnt/pool/backups/netbird` and
   keeps 30 days (`modules/homelab/netbird-backup.nix`). First copy made on
   2026-12-28.

**Done when:** both logins work, the backup login works with Pocket-ID unreachable,
and Pangolin's sites still load. Met on 2026-12-28: with the tunnel to mal cut, the
server restarted in 30 s twice and the backup admin got in.
**Undo:** then, remove `netbird-server` from wash's `features`. It is part of `netbird-edge` now.

### Restoring NetBird

*(tested)* On a wash that runs the same config, with a copy of the newest backup from
mal at `/tmp/netbird.tar.gz`, in a root `bash`:

```bash
systemctl stop netbird-server
rm -f /var/lib/netbird/*.db*
tar -C /var/lib/netbird -xzf /tmp/netbird.tar.gz
chown -R netbird-server: /var/lib/netbird && chmod 700 /var/lib/netbird
systemctl start netbird-server
rm /tmp/netbird.tar.gz
```

The copy only works with the `netbird/store_key` it was made with, from
`secrets/vps.yaml`. Never replace that key.

## Phase 2: mal joins, sync goes live

1. Write the sync with its VM test. A second run must change nothing. Done.
   To read its plan before mal joins, on any machine with this repo and a token in
   a file (both lines work in nushell and bash):

   ```bash
   nix eval --json .#nixosConfigurations.mal.config.homelab.netbird.state | tee /tmp/netbird-state.json
   python3 modules/homelab/services/_netbird/sync.py --dry-run --token-file <file> --state /tmp/netbird-state.json
   ```
2. Switch mal. It joins with its setup key, and the `netbird-sync` unit applies the
   plan on every switch and boot, and daily at 06:30. Tailscale stays on.
   Live since 2026-12-28. A user's auto-assigned groups only reach devices that join
   later, unless user group propagation is on; otherwise add the group to the device.
3. Sync groups, access rules, the LAN route, mal's own LAN address, the exit node,
   the `family` drop policy, DNS for both domains, and all DNS through AdGuard for
   `admins`. Create the drop policy before the exit node. Run dry first and read the plan.
4. Turn on NetBird SSH for `admins`, as `serenity` only. OpenSSH stays. Written and
   tested in containers. From a device: `netbird ssh serenity@mal.netbird.selfhosted`,
   then log in to NetBird in the browser within 30 seconds.
5. Add the mesh range to Samba and qBittorrent, next to the Tailscale one. Written.

**Done when:** a test device outside the house opens a `private` service, reaches
the LAN, uses the exit node, gets an SSH session, and passes a DNS leak test. A `family` test account can do
none of the admin-only things.
**Undo:** stop NetBird on mal; Tailscale still works.

**Checked on 2026-12-28**, from inara outside the house:

- Works: a `private` service, the LAN, normal SSH, the exit node, and DNS, which
  leaves from the home address with the exit node on or off.
- The exit node also routes IPv6 into the tunnel. Seen in inara's routes only: that
  network had no IPv6, so no real traffic was tested.
- Parked: opening a Samba share with the real password.
- Assumed, not tested on the real hosts: the limits on `family`. The container test
  covers them. Check them on the first family device, in Phase 3.

## Phase 3: move the devices

1. jayne, through the `netbird` feature. Written; its unused Tailscale block is gone.
   After the switch, log in with `netbird up`.
2. inara, through the same feature, which installs the Homebrew cask. Written; the
   `tailscale` package is gone. Do not also enable nix-darwin's NetBird service.
3. Your phone, then invites for family.
   On the first family device, check that sites open, and that SSH to mal, the
   router and `IP:port` addresses do not.

**Done when:** a week passes without needing Tailscale.
**Undo:** turn Tailscale back on for that device.

## Phase 4: move public traffic

Create every proxy service up front. Traffic moves only when Traefik is told to
pass a hostname to the NetBird proxy, so each step can be undone alone.

Steps 1 and 2 are done: `homelab.netbird.publish` is on since 2026-12-29. `tools` moved
the same day. The rest followed in one step instead of batches, and `id.victorbuch.com`
right after: left on Pangolin, it broke the `sso` sites. A login ends on Pocket-ID's
connection, whose wildcard certificate made the browser reuse it for the site. `homelab.netbirdProxy.moved` on wash decides which sites go through NetBird.

1. By hand, in this order:
   1. In Cloudflare, add two `CNAME` records with the proxy (orange cloud) off:
      `validation.victorbuch.com` and `validation.smoothless.org`, both to
      `netbird.victorbuch.com`.
   2. On wash, make the proxy's token, in `bash`:
      `sudo -u netbird-server $(sed -n 's/^ExecStart=//p' /etc/systemd/system/netbird-server.service) token create --name proxy`.
      Put it in `secrets/vps.yaml` as `netbird/proxy_token`. wash does not build without it.
   3. Switch wash. NetBird's own address may show a certificate warning for a few minutes,
      until its new certificate arrives. Then check that it names one host:
      `echo | openssl s_client -connect netbird.victorbuch.com:443 2>/dev/null | openssl x509 -noout -ext subjectAltName`.
      The certificate for all sites is requested too: `journalctl -u '*netbird-proxy*'`.
   4. In the dashboard, add both domains to the reverse proxy and validate them, and give
      the sync's service user the role `admin`.
2. Set `homelab.netbird.publish = true` and switch mal. Visitors still go to Pangolin.
3. Check that CrowdSec reads the proxy, once a site has moved: `sudo cscli metrics` on
   wash lists `netbird-proxy.service` with parsed lines. Nothing is sent from mal: the
   proxy logs every request itself, and bans are enforced before Traefik.
4. Move one unimportant service, by adding it to `moved`, and watch it for a day.
5. Move smoothless.org.
6. Move the rest of victorbuch.com, the `sso` sites together. Move `id.victorbuch.com`
   last, since other logins depend on it.

Check for each batch: the page loads, large uploads and WebSockets work, `sso`
asks for a login, a blocked country is refused, and the service logs the visitor's
real address.

**Done when:** Pangolin has had no traffic for a week.
**Undo:** remove the hostname from Traefik's passthrough list.

## Phase 5: remove the old stack

Written in one commit, not live. Push it only when Phase 4 is done: it removes Pangolin and
passes every site to NetBird, so there is no `moved` list to go back to.

1. Push, and switch wash first, then mal. Between the two, mal only logs that it cannot
   reach Pangolin. Open connections through wash break once.
2. Check: a public site, an `sso` site, `id.victorbuch.com`, NetBird's dashboard, and
   `http://` going to `https://`. Reboot each server and check again.
3. On wash, `sudo cscli metrics show acquisition` shows parsed lines for `traefik` and
   `netbird-proxy`.
4. Delete `tailscale:` and `pangolin:` from `secrets/secrets.yaml`, `pangolin:` from
   `secrets/vps.yaml`, and mal from Tailscale's admin console.
5. In Cloudflare, nothing changes: every name already points to wash.
6. After a week, delete `/var/lib/pangolin` on wash, and `/var/lib/tailscale` and
   `/var/lib/newt` on mal.
7. `flake.lock` may be updated again. wash stays off the weekly rebuild until it can
   read WannaShare from Gitea (403 on 2026-12-29). A rebuild now fails after 6 hours: one hung unnoticed from 2026-11-22 to
   2026-12-28, because a job that never ends does not count as failed.

**Undo:** revert the commit and switch wash, then mal. Works until step 4 deletes the
secrets and step 6 the data.

**Done when:** `nix flake check --no-build` passes, a reboot of each server brings
everything back, and a search for `pangolin|newt|tailscale` finds only history.
