# MaxMind's own downloads want an account and a license key, so this pins
# node-geolite2-redist's mirror of GeoLite2-Country. Country assignments drift
# slowly: bump rev and hash when it goes stale (the mirror republishes weekly).
{ fetchurl, runCommand }:
runCommand "GeoLite2-Country.mmdb"
  {
    src = fetchurl {
      url = "https://raw.githubusercontent.com/GitSquared/node-geolite2-redist/f12a2cefc912d73f5c073d1cdd97ab1e36d7b26f/redist/GeoLite2-Country.tar.gz";
      hash = "sha256-CP2YNfXvJnPg/l/S4A1WyoeG8hPXvxHMPN0UwGIL1Kk=";
    };
  }
  ''
    tar -xzf $src --strip-components=1
    install -m 0444 GeoLite2-Country.mmdb $out
  ''
