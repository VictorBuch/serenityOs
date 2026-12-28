---
status: accepted
date: 2026-12-28
---

# NetBird replaces Pangolin and Tailscale

Public access runs through Pangolin on wash and remote access through Tailscale
on mal: two access models, two client apps, and a Pangolin stack that needs many
systemd workarounds and has run wash (3.8 GB) out of memory. We replace both with
self-hosted NetBird. wash runs the combined server and the reverse proxy, and
everything NetBird knows is generated from Nix and the Service Records.

The migration itself is in [`docs/netbird-migration.md`](../netbird-migration.md).

## Decisions

- **Login lives on wash.** NetBird's embedded identity provider is the root.
  Pocket-ID is attached to it for Victor's passkey, other people use email and
  password, and one password-only admin exists for when mal is down.
- **Two groups.** `admins` reach everything. `family` reach only Caddy, and the
  exit node if it can be kept off the LAN.
- **Public traffic goes through Caddy on mal**, never straight to service ports.
- **`private` records never get an edge route.** Devices on the mesh resolve them
  through AdGuard and reach Caddy with the same URLs as at home.
- **Our own sync script writes NetBird's state.** It runs on mal, where the
  records are, as newt does today.
- **Traefik passes TLS through for every service.** The proxy terminates it with a
  `security.acme` certificate and enforces geo-blocking. CrowdSec's bans are enforced
  before it, by the firewall bouncer on wash. The
  one exception is NetBird's own hostname, `netbird.victorbuch.com`: Traefik
  terminates TLS there, because its gRPC, web and dashboard traffic go to different
  backends by path.

## Considered options

- **Pocket-ID as the only identity provider**: rejected. It runs on mal, behind
  the proxy it would guard, so an outage at home would lock out the repair. It is
  also passkey-only, which rules it out for everyone except Victor.
- **The nixpkgs `services.netbird.server` module**: rejected. It runs the
  components separately and has no options for the proxy or embedded login. The
  combined binary is one unit, but we maintain that unit ourselves.
- **Terraform's NetBird provider**: rejected. It adds a tool and a state file to
  keep, for a handful of resource types.
- **Tailscale only, or Pangolin only**: rejected in favour of one tool that
  covers both the public edge and the mesh.

## Consequences

- NetBird's reverse proxy is in beta and carries all public traffic.
- wash becomes a single point of failure for new logins and public access.
- The sync script is ours to maintain across NetBird API changes, so a VM test
  has to cover it.
- Traefik no longer sees HTTP requests to services, so CrowdSec needs another log source to
  detect scanning. Caddy's logs on mal are the candidate.
- Pangolin's "Down for maintenance" page has no known NetBird equivalent.
- API tokens last at most 365 days, so the sync token needs yearly rotation.
