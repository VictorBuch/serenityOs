import base64, hashlib, json, re, shlex, time, urllib.parse

DOMAIN = "victorbuch.test"
MALLAN, NAS, CONTAINER, WEBSITE = "192.168.2.3", "192.168.2.4", "172.18.0.2", "203.0.113.80"

results = []
def check(label, ok, info=""):
    results.append(bool(ok))
    print("PASS" if ok else "FAIL", label, "" if ok else info)

def sh(m, cmd, t=60):
    code, out = m.execute(f"timeout {t} bash -c {shlex.quote(cmd)} 2>&1")
    return code, out.strip()

def api(method, path, body=None, token=None):
    """The test's own view of NetBird, as the owner."""
    d = f"-H 'Content-Type: application/json' -d {shlex.quote(json.dumps(body))}" if body is not None else ""
    _, out = sh(wash, f"curl -sS -w '\\n%{{http_code}}' -X {method} -H 'Authorization: Token {token or OWNER}' {d} http://127.0.0.1:8081/api/{path}")
    text, _, code = out.rpartition("\n")
    if not code.startswith("2"):
        print(f"API {method} {path} -> {code} {text}")
    return json.loads(text) if text else None

def join(m, key):
    for _ in range(6):  # a client that dialled before the server was up can fail its first try
        sh(m, f"netbird-nb up --setup-key {key}")
        if "Management: Connected" in sh(m, "netbird-nb status -d")[1]:
            return True
        time.sleep(5)
    return False

def sync(args="", state=None, token=None):
    extra = (f"--state {state} " if state else "") + (f"--token-file {token} " if token else "")
    code, out = sh(mal, f"netbird-sync {extra}{args}")
    print(f"[sync {args}] exit {code}\n{out}\n")
    return code, out

def edited(jq):
    """The state with a change, as if the Nix config had changed."""
    sh(mal, f"jq {shlex.quote(jq)} $(grep -o '/nix/store/[^ ]*netbird-sync.json' $(command -v netbird-sync)) > /tmp/state.json")
    return "/tmp/state.json"

def named(path): return {o.get("name") or o["network_id"]: o for o in api("GET", path)}
def ours():
    return sorted(f"{p}/{n}" for p in ("groups", "networks", "policies", "dns/nameservers", "routes", "reverse-proxies/services")
                  for n in named(p) if n.startswith("nix-"))
def events(): return len(api("GET", "events/audit"))
def tcp(m, host, port): return any(m.execute(f"timeout 6 nc -z -w 4 {host} {port}")[0] == 0 for _ in range(2))

start_all()
for _ in range(60):
    if wash.execute("curl -sf http://127.0.0.1:8081/api/instance")[0] == 0: break
    time.sleep(1)
# Whoever calls setup first owns the network.
attempts = [sh(inet, f"curl -sS -m 9 --path-as-is -o /dev/null -w '%{{http_code}}' -H 'X-Forwarded-For: 127.0.0.1' -H 'Content-Type: application/json' -d '{{\"email\":\"x@b.test\",\"password\":\"Some-Password1!\",\"name\":\"X\"}}' https://netbird.{DOMAIN}{path}")[1]
            for path in ("/api/setup", "/api/setup/", "//api/setup", "/api/x/../setup", "/api/%73etup")]
fresh = sh(wash, "curl -s http://127.0.0.1:8081/api/instance")[1]
check("setup: nobody outside can claim the network", attempts[0] == "403" and '"setup_required":true' in fresh.replace(" ", ""), (attempts, fresh))
print("setup attempts:", attempts)
out = sh(inet, f"curl -sS -m 9 -w ' code=%{{http_code}}' https://netbird.{DOMAIN}/")[1]
check("the dashboard loads", "<html" in out and "code=200" in out, out[-600:])
OWNER = ""
OWNER = api("POST", "setup", dict(email="a@b.test", password="Some-Password1!", name="A", create_pat=True, pat_expire_in=365))["personal_access_token"]
for p in api("GET", "policies"): api("DELETE", f"policies/{p['id']}")

# The sync gets a service user that can change networks but not people or settings.
bot = api("POST", "users", dict(name="sync", role="admin", auto_groups=[], is_service_user=True))["id"]
def token(name, days, file):
    t = api("POST", f"users/{bot}/tokens", dict(name=name, expires_in=days))
    sh(mal, f"mkdir -p /run/secrets/netbird; umask 077; echo {t['plain_token']} > {file}; chown netbird-sync {file}")
    return t["personal_access_token"]["id"]
token("year", 365, "/run/secrets/netbird/sync_token")

# --- before mal has joined
before = events()
code, out = sync("--dry-run")
check("a dry run works before mal joins", code == 0 and "+ create policies nix-family-no-private" in out and "not joined" in out)
check("a dry run changes nothing", ours() == [] and events() == before)
code, out = sync()
check("a real run without mal is refused and changes nothing", code != 0 and ours() == [])

def key(name, groups): return api("POST", "setup-keys", dict(name=name, type="one-off", expires_in=86400, auto_groups=groups, usage_limit=1))["key"]
def connected(): return "Management: Connected" in sh(mal, "netbird status -d")[1]
sh(mal, f"umask 077; echo {key('mal', [])} > /run/secrets/netbird/setup_key; systemctl restart netbird-login", 200)
for _ in range(20):
    if connected(): break
    time.sleep(1)
check("mal joins by itself with its setup key", connected(), sh(mal, "journalctl -u netbird -u netbird-login -o cat --no-pager | tail -20")[1])
MESH = api("GET", "peers")[0]["ip"]

# --- account settings the sync relies on
def settings(**kw):
    account = api("GET", "accounts")[0]
    api("PUT", f"accounts/{account['id']}", dict(settings={**account["settings"], **kw}))
code, out = sync()
check("refused while the address range differs", code != 0 and "address range" in out and ours() == [])
settings(network_range="10.77.0.0/16"); time.sleep(10)
MESH = api("GET", "peers")[0]["ip"]
print("mal is", MESH, "ipv6 groups:", api("GET", "accounts")[0]["settings"].get("ipv6_enabled_groups"))
code, out = sync()
check("refused while family gets IPv6", code != 0 and "IPv6 is on for All" in out and ours() == [])
settings(ipv6_enabled_groups=[])

code, out = sync()
check("refused while the domains are not set up for the proxy", code != 0 and f"{DOMAIN} is not a validated" in out and "smoothless.test is not" in out and ours() == [])

# --- the proxy on wash
tok = re.search(r"nbx_\S+", sh(wash, "runuser -u netbird-server -- netbird-server --config $(systemctl cat netbird-server | grep -o '/nix/store/[^ ]*netbird-server.yaml') token create --name proxy")[1])
sh(wash, f"mkdir -p /run/secrets; echo NB_PROXY_TOKEN={tok and tok[0]} > /run/secrets/netbird-proxy.env; systemctl start netbird-proxy")
for _ in range(40):
    if "127.0.0.1:8445" in sh(wash, "ss -ltn")[1]: break
    time.sleep(1)
time.sleep(5)
for d in (DOMAIN, "smoothless.test"):
    made = api("POST", "reverse-proxies/domains", dict(domain=d, target_cluster=f"netbird.{DOMAIN}"))
    check(f"{d} is validated", made and made.get("validated"), made or sh(wash, "journalctl -u netbird-proxy -o cat --no-pager | tail -20")[1])

# --- applying
api("POST", "groups", dict(name="by-hand"))
unit = lambda: sh(mal, "systemctl start netbird-sync", 200)[0]
report = lambda: sh(mal, "sleep 3; journalctl -u 'ntfy-job@*' -o cat --no-pager | grep -E '^netbird-sync(:| f)' | tail -1")[1]
code = unit()
check("the unit's first run applies everything", code == 0 and len(ours()) == 21, sh(mal, "journalctl -u netbird-sync -o cat --no-pager | tail -30")[1])
check("a clean run is not reported", report() == "netbird-sync: clean run, nothing sent", report())
before = events()
code, out = sync()
check("a second run changes nothing", code == 0 and "nothing to change" in out and events() == before)

sh(mal, "systemctl restart netbird netbird-login", 200); time.sleep(10)
check("mal reconnects after a restart, the one-off key being used up", connected() and api("GET", "peers")[0]["ip"] == MESH and len(api("GET", "peers")) == 1)
check("NetBird leaves port 53 on mal alone", "netbird" not in sh(mal, "ss -lunp | grep ':53 '")[1] and sh(mal, "systemctl restart dnsmasq && getent hosts home.victorbuch.test")[0] == 0)

sh(mal, "systemctl stop dnsmasq; systemd-run --on-active=5 --timer-property=AccuracySec=100ms systemctl start dnsmasq")
code, out = sh(mal, "systemctl start netbird-sync", 40)
check("the unit waits for DNS, and no longer than that", code == 0, out)
hook = "$(systemctl show -P ExecStart ntfy-job@x | grep -o '/nix/store/[^ ;]*' | head -1)"
out = sh(mal, f"DRY_RUN=1 MONITOR_SERVICE_RESULT=exit-code MONITOR_UNIT=netbird-sync.service MONITOR_INVOCATION_ID=$(systemctl show -P InvocationID netbird-sync) {hook}")[1]
check("a report counts the wait", re.search(r"Ran 0m ([4-9]|[1-3]\d)s", out), out)
sh(mal, "systemctl stop dnsmasq; systemctl start --no-block netbird-sync; sleep 3; systemctl stop netbird-sync; systemctl start dnsmasq")
out = sh(mal, "systemctl show -P Result netbird-sync")[1]
check("a run stopped by a switch is no failure", out == "success" and report() == "netbird-sync: clean run, nothing sent", out + report())

G = {n: g["id"] for n, g in named("groups").items()}
check("devices join", join(owner, key("a", [G["nix-admins"]])) and join(family, key("f", [G["nix-family"]])))
seen = {p["name"]: p.get("connection_ip") for p in api("GET", "peers")}
check("NetBird sees the devices' own addresses, not Traefik's", seen.get("owner") == "192.168.1.5" and seen.get("family") == "192.168.1.1", seen)
before = events()
code, out = sync()
check("devices joining is not a difference", "nothing to change" in out and events() == before)
check("members stay in their groups", named("groups")["nix-family"]["peers_count"] == 1 and named("groups")["nix-admins"]["peers_count"] == 1)

# --- what the generated rules allow
time.sleep(15)
check("the exit node is off until chosen", not tcp(owner, WEBSITE, 80) and not tcp(family, WEBSITE, 80))
for m in (owner, family):
    for _ in range(30):  # the device may not have its networks yet
        if "nix-exit-node" in sh(m, "netbird-nb networks list")[1]: break
        time.sleep(2)
    print(sh(m, "netbird-nb networks select nix-exit-node; netbird-nb networks list")[1])
time.sleep(8)
def access(when):
    for m in (owner, family):
        check(f"{m.name}: exit node, {when}", tcp(m, WEBSITE, 80))
        for host in (f"home.{DOMAIN}", "two.smoothless.test"):
            check(f"{m.name}: {host}, {when}", "service" in sh(m, f"curl -sSk -m 15 https://{host}")[1])
    secret = lambda m, ip: "service secret" in sh(m, f"curl -sSk -m 8 --resolve secret.{DOMAIN}:443:{ip} https://secret.{DOMAIN}")[1]
    check(f"admins site: open to admins by its name, {when}", "service secret" in sh(owner, f"curl -sSk -m 15 https://secret.{DOMAIN}")[1])
    bad = [f"{m.name} {ip}" for m, ip in [(family, "10.78.0.1"), (family, MESH), (family, MALLAN), (nas, MALLAN), (nas, "10.78.0.1"), (owner, MALLAN)] if secret(m, ip)]
    check(f"admins site: closed any other way, {when}", not bad, bad)
    places = [("nas", NAS, 80), ("container", CONTAINER, 80), ("ssh mesh", MESH, 22), ("ssh lan", MALLAN, 22), ("caddy http", MESH, 80), ("caddy proxy port", MESH, 8444), ("caddy proxy port lan", MALLAN, 8444), ("caddy admins port", MESH, 8446), ("caddy admins port lan", MALLAN, 8446)]
    bad = [n for n, h, p in places if tcp(family, h, p)]
    check(f"family reaches nothing else, {when}", not bad, bad)
    check(f"admins reach the LAN and SSH, {when}", tcp(owner, NAS, 80) and tcp(owner, MESH, 22))
access("fresh")

# --- NetBird SSH
def nbssh(target, command):
    """`netbird ssh` from the owner's device, logged in as the owner; no command means a shell."""
    typed = "sleep 4; echo 'echo shell-of-$(whoami)'; sleep 2; echo exit; sleep 2" if not command else "true"
    return sh(owner, f"""
        rm -f /tmp/out /tmp/in; touch /tmp/out; mkfifo /tmp/in
        script -qfec 'netbird-nb ssh --no-browser {target} {command}' /tmp/out < /tmp/in >/dev/null 2>&1 & ssh=$!
        exec 3>/tmp/in
        for _ in $(seq 40); do
          url=$(grep -aoE 'https://[^[:space:]]*/oauth2/auth[?][^[:space:]]*' /tmp/out | head -1); [ -n "$url" ] && break; sleep 0.5
        done
        python3 /etc/browser.py "$url" a@b.test Some-Password1! > /tmp/browser 2>&1
        ({typed}) >&3; sleep 3; exec 3>&-
        timeout 20 tail --pid=$ssh -f /dev/null; kill $ssh 2>/dev/null
        cat /tmp/out; echo "--- browser"; cat /tmp/browser""", 100)[1]
banner = lambda host: sh(owner, f"timeout 5 nc {host} 22 </dev/null | head -1")[1]
check("the mesh address answers with NetBird SSH, the LAN address with OpenSSH", "OpenSSH" not in banner(MESH) and "OpenSSH" in banner(MALLAN), (banner(MESH), banner(MALLAN)))
out = nbssh(f"serenity@{MESH}", "id -un")
check("SSH: refused while the person is not in admins", "\nserenity" not in out and "http://localhost:53000/" in out, out)
me = next(u for u in api("GET", "users") if u.get("email") == "a@b.test")
api("PUT", f"users/{me['id']}", dict(role=me["role"], is_blocked=False, auto_groups=[G["nix-admins"]])); time.sleep(8)
out = nbssh(f"serenity@{MESH}", "id -un")
check("SSH: admins run a command as serenity", "\nserenity" in out, out + sh(mal, "journalctl -u netbird -o cat --no-pager | tail -20")[1])
out = nbssh(f"serenity@{MESH}", "")
check("SSH: and get a shell", "\nshell-of-serenity" in out, out + sh(mal, "journalctl -u netbird -o cat --no-pager | tail -20")[1])
for user in ("root", "other"):
    out = nbssh(f"{user}@{MESH}", "id -un")
    check(f"SSH: not as {user}", f"\n{user}" not in out and "http://localhost:53000/" in out, out)
check("the SSH rule is not a difference on the next run", "nothing to change" in sync()[1])

# --- public sites
CZ, US = "77.75.75.172", "8.8.8.8"
def visit(host, source, extra=""):
    return sh(inet, f"curl -sS -m 20 --interface {source} {extra} -w ' code=%{{http_code}}' https://{host}/")[1]
time.sleep(5)
out = visit(f"one.{DOMAIN}", CZ, "-H 'X-Forwarded-For: 6.6.6.6' -H 'X-Real-IP: 6.6.6.6'")
check("public: a visitor gets the site, which sees their real address", f"service one.{DOMAIN} visitor={CZ} " in out, out + sh(wash, "journalctl -u netbird-proxy -u traefik -o cat --no-pager | tail -30")[1])
out = visit(f"one.{DOMAIN}", US)
check("public: another country is refused", "service" not in out and "code=403" in out, out)
out = visit("two.smoothless.test", US)
check("public: the other domain has no country rule", f"service two.smoothless.test visitor={US} " in out, out)
out = visit(f"home.{DOMAIN}", CZ, f"-k --resolve home.{DOMAIN}:443:192.168.1.6")
check("a private service is not public", "service" not in out, out)
check("nobody else can say who the visitor is", "visitor=6.6.6.6" not in sh(owner, f"curl -sSk -m 10 -H 'X-Forwarded-For: 6.6.6.6' https://home.{DOMAIN}")[1])
# Browsers send requests for any name a connection's certificate covers over that same
# connection. curl does not, so this looks at the two halves: what would go wrong, and
# that no certificate covers names from both sides.
names = lambda sni: set(re.findall(r"DNS:([^,\s]+)", sh(inet, f"echo | openssl s_client -connect 192.168.1.6:443 -servername {sni} 2>/dev/null | openssl x509 -noout -ext subjectAltName")[1]))
out = sh(inet, f"curl -sS -m 20 --interface {CZ} -H 'Host: netbird.{DOMAIN}' https://one.{DOMAIN}/oauth2/.well-known/openid-configuration")[1]
check("(a NetBird login sent over a site's connection fails)", '"issuer"' not in out, out)
check("so a site's certificate does not cover NetBird", names(f"one.{DOMAIN}") == {f"one.{DOMAIN}", f"login.{DOMAIN}", f"id.{DOMAIN}", "two.smoothless.test"}, names(f"one.{DOMAIN}"))
check("nor NetBird's a site", names(f"netbird.{DOMAIN}") == {f"netbird.{DOMAIN}"}, names(f"netbird.{DOMAIN}"))

# --- scans are noticed, and nobody can get another address banned. Each path imitates
# the end of a log line, then starts one of its own, with a character journalctl hides.
sh(wash, "systemctl start crowdsec-test; for i in $(seq 30); do curl -s http://127.0.0.1:8099 >/dev/null && break; sleep 1; done; sleep 3")
fake = " status=404 duration=1ms source=9.9.9.9 origin=backend service=s account=a"
fake = f"%7F{fake}%0A" + '{"level":"debug","msg":"response: request_id=x method=GET host=h path=/'.replace('"', "%22").replace("{", "%7B") + fake + "%22%7D"
fake = fake.replace(" ", "%20")
sh(inet, f"for i in $(seq 5); do curl -sS -m 9 --interface {CZ} https://one.{DOMAIN}/missing$i; done")
codes = sh(inet, f"for i in $(seq 15); do curl -sS -m 9 -o /dev/null -w '%{{http_code}} ' --interface {US} 'https://two.smoothless.test/missing'$i'{fake}'; done")[1]
time.sleep(8)
code, out = sh(wash, "cd /var/lib/crowdsec-test && cscli -c config.yaml decisions list -o json")
banned = {d["value"] for a in json.loads(out or "null") or [] for d in a["decisions"]} if code == 0 else out
log = sh(wash, "journalctl -u crowdsec-test -o cat --no-pager | tail -15; journalctl --all -u netbird-proxy --no-pager | grep missing | tail -4")[1]
check("scan: only the scanner is banned, whatever its URLs say", banned == {US} and codes.split() == ["404"] * 15, f"{banned} {codes}\n{log}")
sh(inet, f"for i in $(seq 15); do curl -sS -m 9 -o /dev/null --interface {CZ} https://netbird.{DOMAIN}/api/missing$i/x; done")
time.sleep(8)
out = sh(wash, "cd /var/lib/crowdsec-test && cscli -c config.yaml decisions list -o json")[1]
check("scan: also of NetBird itself, through Traefik", f'"value": "{CZ}"' in out, out[-600:] + sh(wash, "journalctl -u traefik --no-pager | tail -5")[1])
out = [sh(inet, f"curl -sS -m 9 -o /dev/null -w '%{{http_code}} %{{redirect_url}}' http://{h}.{DOMAIN}/a")[1] for h in ("one", "netbird")]
check("http is sent on to https", out == [f"301 https://{h}.{DOMAIN}/a" for h in ("one", "netbird")], out)

browse = lambda: sh(inet, f"python3 /etc/browser.py https://login.{DOMAIN}/ a@b.test Some-Password1!")[1]
check("sso: without a login there is no site", "service login" not in visit(f"login.{DOMAIN}", CZ))
out = browse()
check("sso: a member logs in and gets the site", f"service login.{DOMAIN}" in out, out + sh(wash, "journalctl -u netbird-proxy -u netbird-server -o cat --no-pager | tail -20")[1])
api("PUT", f"users/{me['id']}", dict(role=me["role"], is_blocked=False, auto_groups=[])); time.sleep(5)
out = browse()
check("sso: someone in neither group does not", "service login" not in out and "netbird.victorbuch.test" in out, out)
api("PUT", f"users/{me['id']}", dict(role=me["role"], is_blocked=False, auto_groups=[G["nix-admins"]]))
s = named("reverse-proxies/services")["nix-login"]
api("PUT", f"reverse-proxies/services/{s['id']}", {**{k: s[k] for k in ("name", "domain", "mode", "enabled", "pass_host_header")}, "targets": [{k: v for k, v in s["targets"][0].items() if k != "host"}], "auth": {}})
code, out = sync("--dry-run")
check("a login removed by hand is noticed", "~ change services nix-login" in out and "1 changes" in out, out)
code, out = sync()
check("and put back", code == 0 and "nothing to change" in sync()[1], out)

def asked(m, name):
    sh(m, f"getent ahostsv4 {name}"); time.sleep(1)
    return set(re.findall(r"query\[A+\] " + re.escape(name) + r" from (\S+)", sh(inet, "journalctl -u dnsmasq --no-pager -o cat")[1]))
check("all DNS of admins goes through mal", asked(owner, "a.example") == {"192.168.1.3"})
check("other DNS of family stays local", asked(family, "f.example") == {"192.168.1.1"})

# --- repairing changes made by hand
api("DELETE", f"policies/{named('policies')['nix-family-no-private']['id']}")
api("PUT", f"groups/{G['nix-servers']}", dict(name="nix-servers", peers=[p["id"] for p in api("GET", "peers")]))
p = named("policies")["nix-family-caddy"]; r = p["rules"][0]
api("PUT", f"policies/{p['id']}", dict(name=p["name"], enabled=True, rules=[dict(name=r["name"], enabled=True, action="accept",
    bidirectional=False, protocol="all", sources=[G["nix-family"]], destinations=[G["nix-servers"]])]))
api("POST", "policies", dict(name="by-hand", enabled=True, rules=[dict(name="x", enabled=True, action="accept",
    bidirectional=False, protocol="tcp", ports=["1"], sources=[G["by-hand"]], destinations=[G["by-hand"]])]))
time.sleep(8)
check("(the changes by hand did open mal's SSH and the LAN)", tcp(family, MESH, 22) and tcp(family, NAS, 80))
code, out = sync("--dry-run")
check("the dry run names all three", "+ create policies nix-family-no-private" in out and "~ change groups nix-servers" in out and "~ change policies nix-family-caddy" in out and 'protocol: "all" -> "tcp"' in out and "3 changes" in out)
code, out = sync()
check("they are repaired", code == 0 and "nothing to change" in sync()[1])
check("what is not ours stays, and is mentioned", "by-hand" in named("policies") and "by-hand" in named("groups") and "'by-hand' is not from Nix" in out)
time.sleep(8)
access("repaired")

# --- removing things from the config
code, out = sync(state=edited(".routes = {}"))
time.sleep(8)
check("without the exit node its route is gone", code == 0 and not api("GET", "routes") and not tcp(family, WEBSITE, 80))
sync()
check("and it comes back", "routes/nix-exit-node" in ours())

before, count = ours(), events()
def refused(label, word, **kw):
    code, out = sync(**kw)
    check(f"refused, nothing changed: {label}", code != 0 and word in out and ours() == before and events() == count, out)
refused("no records", "Service Records empty", state=edited(".nameservers.home.domains = []"))
refused("an unknown group", "'famly'", state=edited('.policies["family-dns"].rule.sources = ["famly"]'))
refused("an empty state", "lists no", state=edited(".groups = {} | .policies = {} | .networks = {} | .nameservers = {} | .routes = {}"))
fewer = '.routes = {} | del(.networks.home.resources.lan) | .policies |= with_entries(select(.key | startswith("admins")))'
sites = ".services += (reduce range(40) as $i ({}; .[\"s\\($i)\"] = {domain: \"s\\($i).victorbuch.test\", port: 8444, login: [], countries: []}))"
sync(state=edited(sites))
before, count = ours(), events()
refused("deleting the rules, however many sites there are", "of our 22 other objects", state=edited(f"{sites} | {fewer}"))
sync("--allow-deletes")
before, count = ours(), events()
refused("many deletions at once", "--allow-deletes", state=edited(fewer))
sh(mal, "echo nbp_wrong > /run/wrong")
refused("a bad token", "401", token="/run/wrong")
sh(wash, "systemctl stop netbird-server")
code, out = sync()
check("an unreachable server fails the run", code != 0 and "refused" in out)
check("the unit fails with it, and that is reported", unit() != 0 and report() == "netbird-sync failed (exit-code, status 1)", report())
sh(wash, "systemctl start netbird-server"); time.sleep(10)
check("no traceback anywhere", "Traceback" not in out)
code, out = sync("--allow-deletes", state=edited(fewer))
check("--allow-deletes lets it through", code == 0 and "policies/nix-family-dns" not in ours())
code, out = sync()
check("and the full config returns", code == 0 and ours() == before)

# --- token about to expire
check("no warning with a year left", "warning" not in out)
token("month", 20, "/run/secrets/netbird/sync_token")
code, out = sync()
check("a warning with under 30 days left", code == 0 and re.search(r"warning: .* expires in (19|20) days", out))
check("which is reported too", unit() == 0 and report() == "netbird-sync finished with warnings", report())

# --- backup and restore, as in docs/netbird-migration.md
code, out = sh(wash, """set -e
    command=$(grep -o 'command="[^"]*"' /etc/ssh/authorized_keys.d/netbird-server | cut -d'"' -f2)
    runuser -u netbird-server -- $command > /tmp/netbird.tar.gz""")
kept = ours()
api("POST", "groups", dict(name="after-the-backup"))
restored = sh(wash, """set -e
    systemctl stop netbird-server
    rm -f /var/lib/netbird/*.db*
    tar -C /var/lib/netbird -xzf /tmp/netbird.tar.gz
    chown -R netbird-server: /var/lib/netbird && chmod 700 /var/lib/netbird
    systemctl start netbird-server
    for _ in $(seq 60); do curl -sf http://127.0.0.1:8081/api/instance && break; sleep 1; done""", 120)
check("a backup restores accounts, tokens and rules", code == 0 and restored[0] == 0 and ours() == kept and "after-the-backup" not in named("groups"), (out, restored))

# --- mal goes away, and Pocket-ID with it
def until(m, cmd, limit):
    """Seconds until cmd succeeds, or None after limit."""
    start = time.time()
    while time.time() - start < limit:
        if m.execute(f"timeout 6 bash -c {shlex.quote(cmd)} >/dev/null 2>&1")[0] == 0: return round(time.time() - start)
        time.sleep(1)
def backup_login(m):
    """The dashboard's login with the backup account: password, token, API."""
    site, secret = f"https://netbird.{DOMAIN}", "v" * 50
    query = urllib.parse.urlencode(dict(client_id="netbird-dashboard", redirect_uri=f"{site}/nb-auth", response_type="code",
        scope="openid profile email offline_access", state="s", nonce="n", code_challenge_method="S256",
        code_challenge=base64.urlsafe_b64encode(hashlib.sha256(secret.encode()).digest()).decode().rstrip("=")))
    out = sh(m, f"python3 /etc/browser.py '{site}/oauth2/auth?{query}' a@b.test Some-Password1!", 120)[1]
    code = re.search(r"ended at \S+/nb-auth\?(?:\S*&)?code=([^&\s]+)", out)
    reply = code and sh(m, f"curl -sS -m 20 -d grant_type=authorization_code -d client_id=netbird-dashboard -d code={code[1]} -d code_verifier={secret} --data-urlencode redirect_uri={site}/nb-auth {site}/oauth2/token")[1]
    token = re.search(r'"id_token":\s*"([^"]+)"', reply or "")
    me = token and sh(m, f"curl -sS -m 20 -H 'Authorization: Bearer {token[1]}' {site}/api/users/current")[1]
    ok = '"a@b.test"' in (me or "")
    if not ok: print("backup login:", out, reply, me)
    return ok
def server_restarts(when):
    sh(wash, "systemctl restart netbird-server")
    seconds = until(wash, "curl -sf -m 2 http://127.0.0.1:8081/api/instance", 150)
    print(f"server restart, {when}: {seconds} s")
    check(f"the server restarts, {when}", seconds is not None, sh(wash, "journalctl -u netbird-server -o cat --no-pager | tail -20")[1])

sh(wash, "systemctl restart netbird-proxy")
until(inet, f"curl -sf -m 5 https://one.{DOMAIN} --interface {CZ}", 90)
out = visit(f"one.{DOMAIN}", CZ, "-H 'X-Forwarded-For: 6.6.6.6'")
check("a restarted proxy, on a new mesh address, still passes on the visitor's", f"visitor={CZ} " in out, out)
api("POST", "identity-providers", dict(type="pocketid", name="Pocket-ID", issuer=f"https://id.{DOMAIN}", client_id="nb", client_secret="s"))
time.sleep(2)
check("the backup account logs in beside Pocket-ID", backup_login(inet))

# A cut link is harsher than a shutdown: the proxy goes on using connections that are dead.
sh(inet, f"for i in 1 2 3; do curl -sS -m 10 https://id.{DOMAIN}/.well-known/openid-configuration; done")
sh(mal, "ip link set eth1 down"); time.sleep(1)
server_restarts("mal's link just cut")
check("the backup account logs in, mal's link cut", backup_login(inet))
sh(mal, "ip link set eth1 up; ip route replace 203.0.113.0/24 via 192.168.1.2")
check("sites return by themselves with mal's link", until(inet, f"curl -sf -m 5 https://two.smoothless.test", 120) is not None)
sh(mal, "systemctl restart netbird netbird-login", 200); time.sleep(20)
access("after NetBird restarts on mal")

mal.shutdown(); time.sleep(45)
check("the backup account logs in, mal off", backup_login(inet))
server_restarts("mal off")
check("the backup account logs in after that restart", backup_login(inet))
check("mal off: admins have no DNS, and nothing leaks", sh(owner, "getent ahostsv4 off.example")[0] != 0 and asked(owner, "off.example") == set())
sh(owner, "netbird-nb down"); time.sleep(3)
check("mal off: switching NetBird off brings DNS back", asked(owner, "down.example") == {"192.168.1.5"})
sh(owner, "netbird-nb up"); time.sleep(5)
for m in (owner, family): sh(m, "systemctl restart netbird-nb")
for m in (owner, family):
    check(f"mal off: {m.name} finds the server and reconnects", until(m, "netbird-nb status -d | grep -q 'Management: Connected'", 90) is not None, sh(m, "netbird-nb status -d")[1])
check("mal off: the backup account logs in from a device", backup_login(owner))

print("ALL PASS" if all(results) else f"{results.count(False)} FAILED", len(results))
assert all(results)
