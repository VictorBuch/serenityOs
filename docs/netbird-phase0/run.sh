#!/usr/bin/env bash
# PROTOTYPE, throwaway: runs the Phase 0 checks from docs/netbird-migration.md.
# Needs jq, and Docker or OrbStack; takes about 10 minutes. Touches no real host,
# and removes its container (with everything it downloaded) when it ends.
set -euo pipefail
cd "$(dirname "$0")"
# The nixpkgs the hosts use, which is not always the lock entry called "nixpkgs".
lock() { jq -r "(.nodes[.nodes.root.inputs.nixpkgs].locked | $1)" ../../flake.lock; }
url=$(lock '.url // "https://github.com/\(.owner)/\(.repo)/archive/\(.rev).tar.gz"')

docker run --rm -i --privileged --cgroupns=private -v "$PWD:/src:ro" \
  -v /nix -e "URL=$url" -e "HASH=$(lock .narHash)" nixos/nix:latest sh -s <<'IN'
set -eu
# The test driver expects these from its host; the nix image has none of them.
mkdir -p /run /usr/lib /var /nix/state
ln -sfn /run /var/run
echo ID=nixos > /usr/lib/os-release
head -c16 /dev/urandom | od -An -tx1 | tr -d ' \n' > /etc/machine-id

nix-build --option sandbox false --argstr url "$URL" --argstr hash "$HASH" -o /driver -E '
  { url, hash }:
  let pkgs = import (builtins.fetchTarball { inherit url; sha256 = hash; }) { }; in
  (import /src { inherit pkgs; testScript = builtins.readFile /src/test.py; }).driver
' > /build.log 2>&1 || { tail -30 /build.log; exit 1; }
nix-store -qR /driver | grep -oE 'netbird-(combined|proxy)-[0-9.]+$'
code=0
XDG_RUNTIME_DIR=/nix/state TMPDIR=/nix/state /driver/bin/nixos-test-driver > /test.log 2>&1 || code=$?
grep -aE '^(PASS|FAIL|API|GAVE UP|SUMMARY|server restart|\[|family asks|owner asks)' /test.log || tail -50 /test.log
exit $code
IN
