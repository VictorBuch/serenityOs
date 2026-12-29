#!/usr/bin/env bash
# Tests netbird-sync, NetBird SSH and the public proxy against a real NetBird server, in throwaway NixOS containers.
# Needs jq, and Docker or OrbStack. Touches no real host. The container, with
# everything it downloaded, is removed at the end; KEEP=1 keeps it for a fast
# second run (`docker rm -f -v netbird-sync-test` when done).
set -euo pipefail
cd "$(dirname "$0")"
name=netbird-sync-test
repo=$(cd ../../../../.. && pwd)
# The nixpkgs the hosts use, which is not always the lock entry called "nixpkgs".
lock() { jq -r "(.nodes[.nodes.root.inputs.nixpkgs].locked | $1)" "$repo/flake.lock"; }
url=$(lock '.url // "https://github.com/\(.owner)/\(.repo)/archive/\(.rev).tar.gz"')
[[ -n ${KEEP:-} ]] || trap 'docker rm -f -v $name >/dev/null' EXIT

docker inspect $name >/dev/null 2>&1 ||
  docker run -d --name $name --privileged --cgroupns=private -v "$repo/modules:/src/modules:ro" -v "$repo/packages:/src/packages:ro" -v /nix \
    nixos/nix:latest sleep infinity >/dev/null

# Passed here and not to `docker run`, so a kept container follows flake.lock.
docker exec -i -e "URL=$url" -e "HASH=$(lock .narHash)" $name sh -s <<'IN'
set -eu
# The test driver expects these from its host; the nix image has none of them.
mkdir -p /run /usr/lib /var /nix/state
ln -sfn /run /var/run
echo ID=nixos > /usr/lib/os-release
[ -s /etc/machine-id ] || head -c16 /dev/urandom | od -An -tx1 | tr -d ' \n' > /etc/machine-id

nix-build --option sandbox false --argstr url "$URL" --argstr hash "$HASH" -o /driver -E '
  { url, hash }:
  let pkgs = import (builtins.fetchTarball { inherit url; sha256 = hash; }) { }; in
  (import /src/modules/homelab/services/_netbird/test { inherit pkgs; }).driver
' > /build.log 2>&1 </dev/null || { tail -40 /build.log; exit 1; }
nix-store -qR /driver | grep -oE 'netbird-combined-[0-9.]+$'
code=0
# The driver must not read stdin: it would swallow the rest of this script.
XDG_RUNTIME_DIR=/nix/state TMPDIR=/nix/state /driver/bin/nixos-test-driver </dev/null > /test.log 2>&1 || code=$?
grep -aE '^(PASS|FAIL|API|ALL PASS|[0-9]+ FAILED)' /test.log || true
[ $code = 0 ] || { echo; tail -40 /test.log; }
exit $code
IN
