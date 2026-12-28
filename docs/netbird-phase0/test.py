# PROTOTYPE, throwaway: see default.nix. Each check() names the T-row it answers.
import json, shlex, time
D1, D2, RANGE = "victorbuch.test", "smoothless.test", "10.77.0.0/16"
WASH, MAL, MALLAN, NAS, WEBSITE = "192.168.1.6", "192.168.1.3", "192.168.2.3", "192.168.2.4", "203.0.113.80"
ADMIN, PW = "backup@victorbuch.test", "Phase0-Password!"
def sh(m, cmd, t=30):
    c, o = m.execute(f"timeout {t} bash -c {shlex.quote(cmd)} 2>&1")
    return o.strip()
def show(m, cmd, t=30):
    print(f"[{m.name}] $ {cmd}\n{sh(m, cmd, t)}\n")
def api(method, path, body=None, auth=True):
    a = f"-H 'Authorization: Token {PAT}'" if auth else ""
    d = f"-H 'Content-Type: application/json' -d {shlex.quote(json.dumps(body))}" if body is not None else ""
    o = sh(wash, f"curl -sS -w '\\n%{{http_code}}' -X {method} {a} {d} http://127.0.0.1:8081/api/{path}")
    txt, _, code = o.rpartition("\n")
    if not code.startswith("2"):
        print(f"API {method} {path} -> {code} {txt}")
    try: return json.loads(txt)
    except Exception: return txt
def wait(m, cmd, n=60):
    for i in range(n):
        if m.execute(f"timeout 10 bash -c {shlex.quote(cmd)} >/dev/null 2>&1")[0] == 0: return i
        time.sleep(1)
    print(f"GAVE UP [{m.name}] {cmd}"); return None
def nb(m, args, t=60): return sh(m, f"netbird-nb {args}", t)
def group(name): return next(g["id"] for g in api("GET", "groups") if g["name"] == name)
def rule(name, src, dst=None, res=None, proto="all", ports=None, action="accept", bi=False):
    r = dict(name=name, enabled=True, action=action, bidirectional=bi, protocol=proto, sources=src)
    if dst: r["destinations"] = dst
    if res: r["destinationResource"] = res
    if ports: r["ports"] = ports
    return api("POST", "policies", dict(name=name, description="", enabled=True, rules=[r]))

results = []
def check(label, ok):
    results.append((label, bool(ok))); print("PASS" if ok else "FAIL", label)

start_all()
wait(wash, "curl -sf http://127.0.0.1:8081/api/instance")
r = api("POST", "setup", dict(email=ADMIN, password=PW, name="Backup", create_pat=True, pat_expire_in=365), auth=False)
PAT = r["personal_access_token"]
print("setup ok; PAT returned:", bool(PAT))
acc = api("GET", "accounts")[0]
s = acc["settings"]; s["network_range"] = RANGE
print("range ->", api("PUT", f"accounts/{acc['id']}", dict(settings=s))["settings"].get("network_range"))
for p in api("GET", "policies"):
    print("deleting default policy:", p["name"]); api("DELETE", f"policies/{p['id']}")
G = {n: api("POST", "groups", dict(name=n))["id"] for n in ("admins", "family", "servers")}
KEY = {n: api("POST", "setup-keys", dict(name=n, type="reusable", expires_in=86400, auto_groups=[G[n]], usage_limit=0))["key"] for n in G}
rule("admins-all", [G["admins"]], [G["servers"]])
rule("family-caddy", [G["family"]], [G["servers"]], proto="tcp", ports=["443"])
rule("family-dns", [G["family"]], [G["servers"]], proto="udp", ports=["53"])
for m, g in ((mal, "servers"), (owner, "admins"), (family, "family")):
    for _ in range(6):  # a client that dialled before the server was up can fail its first try
        print(m.name, nb(m, f"up --management-url https://netbird.{D1} --setup-key {KEY[g]}"))
        if "Management: Connected" in nb(m, "status -d"): break
        time.sleep(5)
time.sleep(5)
P = {p["name"]: p for p in api("GET", "peers")}
print({n: p["ip"] for n, p in P.items()})
api("POST", "dns/nameservers", dict(name="home", description="", enabled=True, primary=False, search_domains_enabled=False,
    nameservers=[dict(ip=P["mal"]["ip"], ns_type="udp", port=53)], groups=[G["admins"], G["family"]], domains=[D1, D2]))
o = sh(wash, "netbird-server --config /etc/netbird/config.yaml token create --name phase0 || netbird-server --config /etc/netbird/config.yaml admin token create --name phase0")
print(o[-600:])

import re
tok = re.search(r"Token: (nbx_\S+)", o).group(1)
wash.execute(f"echo NB_PROXY_TOKEN={tok} > /run/proxy.env; systemctl start netbird-proxy")
wait(wash, "ss -ltn | grep -q 127.0.0.1:8443", 40); time.sleep(5)
for d in (D1, D2):
    check(f"T2 {d} validated as a custom domain", api("POST", "reverse-proxies/domains", dict(domain=d, target_cluster=f"netbird.{D1}")).get("validated"))
def service(host, target_type="peer", tid=None, skip=True, **kw):
    t = dict(target_id=tid or P["mal"]["id"], target_type=target_type, protocol="https", port=8444, enabled=True, options=dict(skip_tls_verify=skip))
    return api("POST", "reverse-proxies/services", dict(name=host.replace(".", "-"), domain=host, mode="http", enabled=True, pass_host_header=True, rewrite_redirects=False, targets=[t], **kw))

def body(m, host, extra="", path="/"): return sh(m, f"curl -sS -m 15 {extra} https://{host}{path}")
S = {h: service(h) for h in (f"app.{D1}", f"shop.{D2}", f"id.{D1}")}
time.sleep(8)
SPOOF = "-H 'X-Forwarded-For: 6.6.6.6' -H 'X-Real-IP: 6.6.6.6'"
check("T1 proxy reaches Caddy, right site", "site=one" in body(inet, f"app.{D1}"))
check("T2 second domain through the same proxy", "site=two" in body(inet, f"shop.{D2}"))
check("T6 visitor address reaches Caddy, forged header ignored", "client=192.168.1.2 " in body(inet, f"app.{D1}", SPOOF))
wash.execute("systemctl restart netbird-proxy"); time.sleep(12)
check("T6 still true after a proxy restart", "client=192.168.1.2 " in body(inet, f"app.{D1}", SPOOF))

R = {n: api("POST", "groups", dict(name=n))["id"] for n in ("res-lan", "res-caddy", "res-private")}
net = api("POST", "networks", dict(name="home", description=""))["id"]
api("POST", f"networks/{net}/routers", dict(peer=P["mal"]["id"], metric=100, masquerade=True, enabled=True))
for n, a, g in (("lan", "192.168.2.0/24", ["res-lan", "res-private"]), ("caddy", f"{MALLAN}/32", ["res-caddy"]), ("containers", "172.16.0.0/12", ["res-private"])):
    api("POST", f"networks/{net}/resources", dict(name=n, description="", address=a, enabled=True, groups=[R[x] for x in g]))
rule("admins-lan", [G["admins"]], [R["res-lan"], R["res-caddy"]])
rule("family-caddy-lan", [G["family"]], [R["res-caddy"]], proto="tcp", ports=["443"])
api("POST", "routes", dict(network_id="exit", description="exit node", enabled=True, peer=P["mal"]["id"], network="0.0.0.0/0",
    metric=9999, masquerade=True, groups=[G["admins"], G["family"]], keep_route=True))
time.sleep(12)
for m in (owner, family): m.execute("netbird-nb networks select exit")
time.sleep(5)
def tcp(m, host, port): return any(m.execute(f"timeout 6 nc -z -w 4 {host} {port}")[0] == 0 for _ in range(2))
CT = "172.18.0.2"
check("T4 without a drop policy family DOES reach the LAN and containers", tcp(family, NAS, 80) and tcp(family, CT, 80))
rule("family-no-private", [G["family"]], [R["res-private"]], action="drop")
time.sleep(8)
def t4(when):
    mip = P["mal"]["ip"]
    check(f"T4 family uses the exit node, {when}", tcp(family, WEBSITE, 80))
    check(f"T4 family opens services, {when}", "site=one" in body(family, f"app.{D1}"))
    bad = [n for n, h, p in (("nas", NAS, 80), ("container", CT, 80), ("ssh mesh", mip, 22), ("ssh lan", MALLAN, 22), ("proxy port", mip, 8444), ("proxy port lan", MALLAN, 8444)) if tcp(family, h, p)]
    check(f"T4 family reaches nothing else {bad or ''}, {when}", not bad)
    check(f"T4 admin reaches LAN and SSH, {when}", tcp(owner, NAS, 80) and tcp(owner, mip, 22))
t4("fresh")
show(family, "netbird-nb networks list")
mal.execute("systemctl restart netbird-nb"); time.sleep(20)
t4("after NetBird restarts on mal")

import base64, hashlib, html
def login(m, label):
    """Full browser login of the backup admin: auth page -> password form -> code -> token -> API."""
    v = "v" * 50; ch = base64.urlsafe_b64encode(hashlib.sha256(v.encode()).digest()).decode().rstrip("=")
    B = f"https://netbird.{D1}"; m.execute("rm -f /tmp/jar")
    c = "curl -sS -m 20 -b /tmp/jar -c /tmp/jar"
    q = f"client_id=netbird-dashboard&redirect_uri={B}/nb-auth&response_type=code&scope=openid+profile+email+offline_access&state=s&nonce=n&code_challenge={ch}&code_challenge_method=S256"
    pg = sh(m, f"{c} -L -w '\\nURL=%{{url_effective}} %{{http_code}}' '{B}/oauth2/auth?{q}'")
    links = [html.unescape(x) for x in re.findall(r'href="([^"]*/auth/[^"]*)"', pg)]
    print(f"[{label}] login choices:", [l.split("?")[0] for l in links] or "straight to password form", pg.rpartition("URL=")[2][:120])
    if links:
        loc = next(l for l in links if "/local" in l)
        pg = sh(m, f"{c} -L -w '\\nURL=%{{url_effective}} %{{http_code}}' '{B if loc.startswith('/') else ''}{loc}'")
    url = pg.rpartition("URL=")[2].split(" ")[0]
    r = sh(m, f"{c} -o /tmp/out -w '%{{http_code}} %{{redirect_url}}' --data-urlencode login={ADMIN} --data-urlencode 'password={PW}' '{url}'")
    for _ in range(4):
        code = re.search(r"nb-auth\?.*?code=([^&\s]+)", r)
        if code: break
        nxt = r.split(" ", 1)[1] if " " in r else ""
        if not nxt: break
        r = sh(m, f"{c} -o /tmp/out -w '%{{http_code}} %{{redirect_url}}' '{nxt}'")
    if not code: print(f"[{label}] FAILED, last:", r, sh(m, "sed 's/<[^>]*>//g' /tmp/out | grep -v '^ *$' | head -20")); return False
    t = json.loads(sh(m, f"{c} -d grant_type=authorization_code -d client_id=netbird-dashboard -d code={code.group(1)} -d code_verifier={v} --data-urlencode redirect_uri={B}/nb-auth {B}/oauth2/token"))
    me = sh(m, f"{c} -H 'Authorization: Bearer {t.get('id_token') or t.get('access_token')}' {B}/api/users/current")
    print(f"[{label}] logged in:", {k: json.loads(me).get(k) for k in ("email", "role", "status")}); return True

api("POST", "identity-providers", dict(type="pocketid", name="Pocket-ID", issuer=f"https://id.{D1}", client_id="nb", client_secret="s"))
time.sleep(2)
check("T5 backup admin logs in beside Pocket-ID", login(inet, "mal on"))
def until(m, cmd, limit):
    """Seconds until cmd succeeds, or None after limit."""
    t = time.time()
    while time.time() - t < limit:
        if m.execute(f"timeout 6 bash -c {shlex.quote(cmd)} >/dev/null 2>&1")[0] == 0: return time.time() - t
        time.sleep(1)
def restart_server(when):
    wash.execute("systemctl restart netbird-server"); s = until(wash, "curl -sf -m 2 http://127.0.0.1:8081/api/instance", 90)
    print(f"server restart, {when}: {'STILL DOWN after 90s' if s is None else f'{s:.0f}s'}")
    check(f"T5 server restarts, {when}", s is not None)

# A cut link is harsher than a shutdown: the proxy keeps using connections that are already dead.
print("warm:", sh(inet, f"for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{{http_code}} ' https://id.{D1}/.well-known/openid-configuration; done"))
mal.execute("ip link set eth1 down"); time.sleep(1)
restart_server("mal's link just cut"); restart_server("mal's link still cut")
check("T5 backup admin logs in with mal's link cut", login(inet, "link cut"))
mal.execute("ip link set eth1 up; ip route replace 203.0.113.0/24 via 192.168.1.2")
check("T5 sites return by themselves with mal's link", until(inet, f"curl -sf -m 5 https://app.{D1}", 120) is not None)

# T8: all DNS of admins goes through mal; family keeps its local resolver.
def ask(m, name):
    """Does the name resolve, and which machines asked the public resolver for it?"""
    ok = m.execute(f"timeout 15 getent ahostsv4 {name}")[0] == 0; time.sleep(1)
    who = set(re.findall(r"query\[A+\] " + re.escape(name) + r" from (\S+)", sh(inet, "journalctl -u dnsmasq --no-pager -o cat")))
    print(f"{m.name} asks {name}: {'answer' if ok else 'NO ANSWER'}, seen from {who or 'nobody'}"); return ok, who
api("POST", "dns/nameservers", dict(name="all-dns", description="", enabled=True, primary=True, search_domains_enabled=False,
    nameservers=[dict(ip=P["mal"]["ip"], ns_type="udp", port=53)], groups=[G["admins"]], domains=[]))
time.sleep(12)
check("T8 admin lookups go only to mal", ask(owner, "on.example") == (True, {MAL}))
check("T8 family lookups stay local", ask(family, "fam.example") == (True, {"192.168.1.1"}))

mal.shutdown(); time.sleep(45)
check("T5 backup admin logs in with mal off", login(inet, "mal off"))
restart_server("mal off")
check("T5 backup admin logs in after a server restart with mal off", login(inet, "mal off, server restarted"))
check("T8 mal off: no DNS for admins, and no leak", ask(owner, "off.example") == (False, set()))
nb(owner, "down"); time.sleep(3)
check("T8 mal off: 'netbird down' brings DNS back", ask(owner, "down.example")[0])
nb(owner, "up"); time.sleep(5)
for m in (owner, family): m.execute("systemctl restart netbird-nb")
time.sleep(40)
for m in (owner, family):
    check(f"T3 {m.name} finds the server with mal off", WASH in sh(m, f"getent hosts netbird.{D1}"))
    check(f"T3 {m.name} reconnects with mal off", "Management: Connected" in nb(m, "status -d"))
check("T3 backup admin logs in from a mesh device with mal off", login(owner, "mesh device"))

print("\nSUMMARY"); [print("PASS" if ok else "FAIL", l) for l, ok in results]
assert all(ok for _, ok in results)
