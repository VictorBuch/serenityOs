"""Makes NetBird match the state generated from Nix (see ../netbird.nix).

    sync.py --state FILE --token-file FILE --peer-ip IP [--dry-run] [--allow-deletes]

On mal, `sudo netbird-sync` fills in the first three.

Prints its plan, then applies it. Ours is whatever carries PREFIX in its name;
nothing else is changed. "self" in the state is the peer at --peer-ip, i.e. mal.
A run that refuses, or cannot reach NetBird, has changed nothing. One that
fails halfway stops there, and the next run carries on.
"""

import argparse
import datetime
import ipaddress
import json
import sys
import typing
import urllib.error
import urllib.request

PREFIX = "nix-"
SELF = "self"

# Order of creation; deletion runs backwards. Policies come before routes, so
# the drop policy is in place before the exit node opens the home network.
KINDS = ["groups", "networks", "routers", "resources", "policies", "nameservers", "routes", "services"]
PATHS = {"nameservers": "dns/nameservers", "services": "reverse-proxies/services"}
CHILDREN = ("routers", "resources")  # live inside a network
LABELS = {"routes": "network_id"}  # the field holding the name, if not "name"

# A field missing from the state means this value, so edits by hand show up.
DEFAULTS = {
    "groups": {},
    "networks": {"description": ""},
    "routers": {"peer": "", "peer_groups": [], "metric": 100, "masquerade": True, "enabled": True},
    "resources": {"description": "", "address": "", "enabled": True, "groups": []},
    "policies": {"description": "", "enabled": True, "source_posture_checks": [], "rules": []},
    "nameservers": {
        "description": "", "enabled": True, "primary": False, "domains": [],
        "search_domains_enabled": False, "nameservers": [], "groups": [],
    },
    "routes": {
        "description": "", "enabled": True, "peer": "", "peer_groups": [], "network": "",
        "domains": [], "metric": 9999, "masquerade": True, "groups": [], "keep_route": True,
        "access_control_groups": [], "skip_auto_apply": False,
    },
    # Not NetBird's own fields, which nest deeply: see service_view and service_body.
    "services": {"domain": "", "port": 0, "login": [], "countries": [], "other": []},
}
RULE = {
    "name": "", "description": "", "enabled": True, "action": "accept", "bidirectional": False,
    "protocol": "all", "ports": [], "port_ranges": [], "sources": [], "destinations": [],
    "sourceResource": None, "destinationResource": None, "authorized_groups": {},
}
GROUP_FIELDS = ("groups", "sources", "destinations", "peer_groups", "access_control_groups", "login")


class Field(typing.NamedTuple):
    """How a field differs between the state, NetBird and the form they are compared in, which
    has names instead of ids. Each gets the Sync and a value. `write` undoes `read`."""
    want: typing.Callable = lambda sync, value: value  # state -> compared
    read: typing.Callable = lambda sync, value: value  # NetBird -> compared
    write: typing.Callable = lambda sync, value: value  # compared -> NetBird


IN_ORDER = Field(want=lambda sync, v: sorted(v), read=lambda sync, v: sorted(v or []))
# A field that is not here is the same everywhere.
FIELDS = {
    **dict.fromkeys(GROUP_FIELDS, Field(
        want=lambda sync, v: sorted(PREFIX + g for g in v),
        read=lambda sync, v: sorted(sync.group_name(g["id"] if isinstance(g, dict) else g) for g in v or []),
        write=lambda sync, v: [sync.group_ids[g] for g in v],
    )),
    "authorized_groups": Field(  # {group: [accounts on the machine]}
        want=lambda sync, v: {PREFIX + g: sorted(users) for g, users in v.items()},
        read=lambda sync, v: {sync.group_name(g): sorted(users) for g, users in (v or {}).items()},
        write=lambda sync, v: {sync.group_ids[g]: users for g, users in v.items()},
    ),
    "peer": Field(
        read=lambda sync, v: sync.peer_names.get(v, v),
        write=lambda sync, v: sync.self_id if v == SELF else v,
    ),
    "peers": Field(
        read=lambda sync, v: sorted(sync.peer_names.get(p["id"], p["name"]) for p in v or []),
        write=lambda sync, v: [sync.self_id for _ in v],  # the state can name no other
    ),
    "nameservers": Field(
        want=lambda sync, v: sorted(v),
        read=lambda sync, v: sorted(
            f"{SELF if n['ip'] == sync.peer_ip else n['ip']}:{n['port']}" for n in v or []
        ),
        write=lambda sync, v: [
            {"ip": ip, "ns_type": "udp", "port": int(port)}
            for ip, port in (n.replace(SELF + ":", f"{sync.peer_ip}:").rsplit(":", 1) for n in v)
        ],
    ),
    "rules": Field(
        want=lambda sync, v: [sync.want(r) for r in v],
        read=lambda sync, v: [sync.pick(r, RULE) for r in v or []],
        write=lambda sync, v: [sync.fill(r) for r in v],
    ),
    "address": Field(
        want=lambda sync, v: v.removesuffix("/32"),
        read=lambda sync, v: (v or "").removesuffix("/32"),
    ),
    "ports": IN_ORDER,
    "domains": IN_ORDER,
    "countries": IN_ORDER,
}


class Refused(Exception):
    pass


def unknown_names(state):
    """Fields and groups in the state that do not exist. Nix checks this too (state.nix), but not
    a state made by hand. NetBird would ignore the field, or the run would stop halfway."""
    problems = []

    def fields(where, given, known):
        problems.extend(f"{where} has an unknown field '{f}'" for f in given if f not in known)

    def groups(where, names):
        if state.get("groups"):  # none at all is refused elsewhere
            problems.extend(f"{where} names an unknown group '{g}'" for g in names if g not in state["groups"])

    def entry(kind, where, given):
        known = {
            "groups": {"peers"},
            "networks": {*DEFAULTS["networks"], *CHILDREN},
            "policies": DEFAULTS["policies"].keys() - {"rules"} | {"rule"},
            "services": DEFAULTS["services"].keys() - {"other"},
        }.get(kind, DEFAULTS[kind])
        fields(where, given, known)
        if "rule" in given:
            fields(where, given["rule"], RULE)
        for part in (given, given.get("rule", {})):
            for field in GROUP_FIELDS:
                groups(where, part.get(field) or [])
            groups(where, part.get("authorized_groups") or {})

    fields("the state", state, {"url", "account", *KINDS} - set(CHILDREN))
    fields("account", state["account"], ("range", "ipv6Groups"))
    groups("account", state["account"].get("ipv6Groups", []))
    for kind in KINDS:
        for name, given in state.get(kind, {}).items():
            entry(kind, f"{kind} {name}", given)
            if kind == "networks":
                for child in CHILDREN:
                    for n, g in given.get(child, {}).items():
                        entry(child, f"{child} {name}/{n}", g)
    return problems


def service_body(domain, port, login, countries, peer):
    """One public site: every path goes to Caddy on mal, which picks the service by name."""
    body = {
        "domain": domain, "mode": "http", "enabled": True, "pass_host_header": True, "rewrite_redirects": False,
        # Dialled by address, inside the mesh's own encryption, so no certificate can match.
        "targets": [{"target_type": "peer", "target_id": peer, "protocol": "https", "port": port,
                     "enabled": True, "options": {"skip_tls_verify": True}}],
        "auth": {}, "access_restrictions": {},
    }
    if login:
        body["auth"]["bearer_auth"] = {"enabled": True, "distribution_groups": login}
    if countries:
        body["access_restrictions"]["allowed_countries"] = countries
    return body


def differences(live, wanted, path=""):
    """Where live differs from wanted. Missing, empty and default all count as the same."""
    harmless = (None, False, "", 0, [], {}, "inherit")
    if isinstance(live, dict) and isinstance(wanted, dict):
        return [d for k in sorted(live.keys() | wanted.keys())
                for d in differences(live.get(k), wanted.get(k), f"{path}.{k}".lstrip("."))]
    if isinstance(live, list) and isinstance(wanted, list) and len(live) == len(wanted):
        return [d for i, (a, b) in enumerate(zip(live, wanted)) for d in differences(a, b, f"{path}[{i}]")]
    if live == wanted or (wanted in harmless and not any_set(live, harmless)):
        return []
    return [path]


def any_set(value, harmless):
    if isinstance(value, dict):
        return any(any_set(v, harmless) for v in value.values())
    return value not in harmless


class Api:
    def __init__(self, url, token):
        self.url, self.token = url.rstrip("/") + "/api/", token

    def __call__(self, method, path, body=None):
        request = urllib.request.Request(
            self.url + path,
            method=method,
            data=None if body is None else json.dumps(body).encode(),
            headers={"Authorization": f"Token {self.token}", "Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                text = response.read()
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace").strip()
            raise Refused(f"{method} {path}: {e.code} {detail}") from None
        except OSError as e:
            raise Refused(f"cannot reach {self.url}: {e}") from None
        return json.loads(text) if text else None


class Sync:
    def __init__(self, api, state, peer_ip):
        self.api, self.state, self.peer_ip = api, state, peer_ip
        self.problems = []
        self.read()

    # --- NetBird -> names -------------------------------------------------

    def read(self):
        peers = self.api("GET", "peers")
        self.self_id = next((p["id"] for p in peers if p["ip"] == self.peer_ip), None)
        self.peer_names = {p["id"]: p["name"] for p in peers}
        if self.self_id:
            self.peer_names[self.self_id] = SELF

        # live[kind] lists (name, object); a child's name is "network/child".
        self.live = {}
        for kind in KINDS:
            if kind == "services" and kind not in self.state:  # the token may not be allowed to look
                self.live[kind] = []
            elif kind not in CHILDREN:
                label = LABELS.get(kind, "name")
                found = self.api("GET", PATHS.get(kind, kind)) or []
                self.live[kind] = [(o[label], o) for o in found]
        for kind in CHILDREN:
            self.live[kind] = [
                (f"{net}/{o.get('name', 'router')}", {**o, "network": parent["id"]})
                for net, parent in self.live["networks"]
                if net.startswith(PREFIX)
                for o in self.api("GET", f"networks/{parent['id']}/{kind}") or []
            ]
        self.group_ids = {name: o["id"] for name, o in self.live["groups"]}
        self.group_names = {o["id"]: name for name, o in self.live["groups"]}

    def group_name(self, id):
        return self.group_names.get(id, id)

    def pick(self, source, defaults):
        out = {}
        for field, default in defaults.items():
            value = FIELDS.get(field, Field()).read(self, source.get(field))
            # NetBird leaves out or nulls what is empty; the state writes it out.
            out[field] = type(default)() if value is None and default is not None else value
        return out

    def view(self, kind, obj):
        """The object as the state would write it, with names instead of ids."""
        if kind == "services":
            return self.service_view(obj)
        view = self.pick(obj, DEFAULTS[kind])
        if kind == "groups":  # no default: members the state does not list are not a difference
            view["peers"] = FIELDS["peers"].read(self, obj.get("peers"))
        return view

    def service_view(self, obj):
        port = (obj.get("targets") or [{}])[0].get("port", 0)
        login = ((obj.get("auth") or {}).get("bearer_auth") or {}).get("distribution_groups") or []
        countries = (obj.get("access_restrictions") or {}).get("allowed_countries") or []
        expected = service_body(obj["domain"], port, login, countries, self.self_id)
        # The server's own business, not settings.
        ignore = ("id", "name", "meta", "proxy_cluster", "port_auto_assigned", "terminated")
        live = {k: v for k, v in obj.items() if k not in ignore}
        live["targets"] = [{k: v for k, v in t.items() if k != "host"} for t in live.get("targets") or []]
        return {
            "domain": obj["domain"], "port": port, "login": FIELDS["login"].read(self, login),
            "countries": FIELDS["countries"].read(self, countries), "other": differences(live, expected),
        }

    # --- state -> names ---------------------------------------------------

    def want(self, source):
        return {f: FIELDS.get(f, Field()).want(self, v) for f, v in source.items()}

    def wanted(self, kind):
        """What the state asks for: {name: view}, in the order to apply it."""
        out = {}
        entries = self.state.get(kind, {})
        if kind in CHILDREN:
            entries = {
                f"{net}/{name}": child
                for net, parent in self.state["networks"].items()
                for name, child in parent.get(kind, {}).items()
            }
        for name, given in entries.items():
            net, _, child = name.rpartition("/")
            if kind == "routers":
                full = f"{PREFIX}{net}/router"
            elif net:
                full = f"{PREFIX}{net}/{PREFIX}{child}"
            else:
                full = PREFIX + name
            view = dict(DEFAULTS[kind])
            view.update({k: v for k, v in given.items() if k not in CHILDREN or kind != "networks"})
            if kind == "policies":
                view["rules"] = [{**RULE, "name": full, **view.pop("rule")}]
            out[full] = self.want(view)
        if kind == "policies":
            return dict(sorted(out.items(), key=lambda p: (p[1]["rules"][0]["action"] != "drop", p[0])))
        return out

    # --- names -> request body --------------------------------------------

    def fill(self, source):
        out = {}
        for field, value in source.items():
            value = FIELDS.get(field, Field()).write(self, value)
            # The server rejects some fields when they are sent but empty.
            if value not in (None, {}, "") or field == "description":
                out[field] = value
        for field in ("ports", "port_ranges"):
            if not out.get(field):
                out.pop(field, None)
        return out

    def body(self, kind, name, view, live):
        if kind == "services":
            login = FIELDS["login"].write(self, view["login"])
            return {"name": name, **service_body(view["domain"], view["port"], login, view["countries"], self.self_id)}

        out = self.fill(view)
        for a, b in (("peer", "peer_groups"), ("network", "domains")):
            if kind in ("routers", "routes") and out.get(a) and not out.get(b):
                out.pop(b, None)
        if kind != "routers":
            out[LABELS.get(kind, "name")] = name.rpartition("/")[2]
        if kind == "groups" and live:
            out["resources"] = live.get("resources") or []  # else the update empties it
        return out

    # --- plan -------------------------------------------------------------

    def plan(self):
        creates, updates, deletes, owned = [], [], [], []
        for kind in KINDS:
            wanted = self.wanted(kind)
            seen = set()
            for name, obj in self.live[kind]:
                child = name.rpartition("/")[2]
                if not (child.startswith(PREFIX) or kind == "routers"):
                    continue
                owned.append(kind)
                if name not in wanted or name in seen:
                    deletes.append((kind, name, obj, None))
                    continue
                seen.add(name)
                view = self.view(kind, obj)
                diff = {f: (view[f], v) for f, v in wanted[name].items() if view[f] != v}
                if diff:
                    updates.append((kind, name, obj, diff))
            creates += [(kind, n, None, v) for n, v in wanted.items() if n not in seen]
        # Kind order for both; within a kind, new objects first.
        changes = sorted(creates + updates, key=lambda c: KINDS.index(c[0]))
        return changes, deletes[::-1], owned

    def check(self, deletes, owned, allow_deletes):
        for kind in ("groups", "networks", "policies", "nameservers"):
            if not self.state.get(kind):
                self.problems.append(f"the state lists no {kind}")
        for name, ns in self.state.get("nameservers", {}).items():
            if not ns.get("primary") and not ns.get("domains"):
                self.problems.append(f"nameserver group {name} covers no domains; are the Service Records empty?")

        account = self.state["account"]
        net = ipaddress.ip_network(account["range"])
        settings = self.api("GET", "accounts")[0]["settings"]
        if settings.get("network_range") != str(net):
            self.problems.append(f"NetBird's address range is {settings.get('network_range')}, not {net}")
        allowed = {PREFIX + g for g in account["ipv6Groups"]}
        ipv6 = {self.group_names.get(g, g) for g in settings.get("ipv6_enabled_groups") or []}
        if ipv6 - allowed:
            self.problems.append(
                f"IPv6 is on for {', '.join(sorted(ipv6 - allowed))}. The drop policy covers only IPv4, "
                "so switch it off for them in the dashboard's network settings"
            )
        if self.state.get("services"):
            self.check_domains()
        if not self.self_id:
            self.problems.append(
                f"no peer has the address {self.peer_ip}"
                if self.peer_ip
                else "mal has no mesh address: NetBird is not connected here, or mal has not joined yet (no --peer-ip)"
            )
        # Counted apart: many public sites must not make room for deleting all access rules.
        for what, ours in (("public sites", lambda k: k == "services"), ("other objects", lambda k: k != "services")):
            gone, total = sum(ours(d[0]) for d in deletes), sum(map(ours, owned))
            if gone > max(3, total // 4) and not allow_deletes:
                self.problems.append(f"it would delete {gone} of our {total} {what}; pass --allow-deletes if that is right")

    def check_domains(self):
        """Services need their domain set up in the dashboard, which takes a DNS record."""
        valid = [d["domain"] for d in self.api("GET", "reverse-proxies/domains") or [] if d["validated"]]
        missing = {s["domain"].partition(".")[2] for s in self.state["services"].values()} - set(valid)
        for domain in sorted(missing):
            self.problems.append(f"{domain} is not a validated custom domain in the dashboard's reverse proxy settings")

    def notes(self):
        for name, policy in self.live["policies"]:
            if not name.startswith(PREFIX) and policy["enabled"]:
                print(f"note: policy '{name}' is not from Nix and stays as it is")

    def token_expiry(self):
        # users/current refuses service users.
        user = next(u["id"] for u in self.api("GET", "users") if u.get("is_current"))
        now = datetime.datetime.now(datetime.timezone.utc)
        # The API does not say which token this is, so the first to expire counts.
        days = [
            (datetime.datetime.fromisoformat(t["expiration_date"]) - now).days
            for t in self.api("GET", f"users/{user}/tokens")
        ]
        left = min((d for d in days if d >= 0), default=None)
        if left is not None and left < 30:
            # ntfy-job.sh sends lines that contain "warning".
            print(f"warning: a NetBird API token of the sync expires in {left} days; replace it and delete the old one")

    # --- apply ------------------------------------------------------------

    def path(self, kind, name, live):
        if kind in CHILDREN:
            net = live["network"] if live else self.network_ids[name.partition("/")[0]]
            base = f"networks/{net}/{kind}"
        else:
            base = PATHS.get(kind, kind)
        return f"{base}/{live['id']}" if live else base

    def apply(self, changes, deletes):
        self.network_ids = {name: o["id"] for name, o in self.live["networks"]}
        done = 0
        try:
            for kind, name, live, _ in changes:
                body = self.body(kind, name, self.wanted(kind)[name], live)
                made = self.api("PUT" if live else "POST", self.path(kind, name, live), body)
                if kind == "groups":
                    self.group_ids[name] = made["id"]
                if kind == "networks":
                    self.network_ids[name] = made["id"]
                done += 1
            for kind, name, live, _ in deletes:
                self.api("DELETE", self.path(kind, name, live))
                done += 1
        except Refused as e:
            raise Refused(f"stopped at {kind} {name}, after {done} of {len(changes) + len(deletes)} changes: {e}")


def show(changes, deletes):
    def text(value):
        return json.dumps(value, ensure_ascii=False)

    for kind, name, live, detail in changes:
        print(f"{'~ change' if live else '+ create'} {kind} {name}")
        if live and "rules" in detail and len(detail["rules"][0]) == 1:
            (old,), (new,) = detail.pop("rules")
            detail |= {f: (old[f], new[f]) for f in new if old[f] != new[f]}
        for field, value in detail.items():
            if live:
                print(f"      {field}: {text(value[0])} -> {text(value[1])}")
            elif field == "rules":
                r = value[0]
                ports = " " + ",".join(r["ports"]) if r["ports"] else ""
                print(f"      {r['action']} {r['protocol']}{ports}: {', '.join(r['sources'])} -> {', '.join(r['destinations'])}")
                for group, users in r["authorized_groups"].items():
                    print(f"      {group} log in as: {', '.join(users) or 'anyone'}")
            elif value != DEFAULTS[kind].get(field):
                print(f"      {field}: {text(value)}")
    for kind, name, _, _ in deletes:
        print(f"- delete {kind} {name}")


def main():
    parser = argparse.ArgumentParser(prog="netbird-sync")
    parser.add_argument("--state", required=True)
    parser.add_argument("--token-file", required=True)
    parser.add_argument("--peer-ip", help="mal's address on the mesh")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--allow-deletes", action="store_true")
    args = parser.parse_args()

    with open(args.state) as f:
        state = json.load(f)
    if unknown := unknown_names(state):
        if not args.dry_run:
            raise Refused("; ".join(unknown))
        for problem in unknown:
            print(f"would refuse: {problem}")
        print("dry run: no plan, since the state has unknown names")
        return
    try:
        with open(args.token_file) as f:
            api = Api(state["url"], f.read().strip())
    except OSError as e:
        raise Refused(f"no token ({e}); by hand, run it with sudo") from None

    sync = Sync(api, state, args.peer_ip)
    changes, deletes, owned = sync.plan()
    sync.check(deletes, owned, args.allow_deletes)
    show(changes, deletes)
    sync.notes()
    sync.token_expiry()
    total = len(changes) + len(deletes)
    if args.dry_run:
        for problem in sync.problems:
            print(f"would refuse: {problem}")
        print(f"dry run: {total} changes, none made")
        return
    if sync.problems:
        raise Refused("; ".join(sync.problems))
    sync.apply(changes, deletes)
    print(f"{total} changes made" if total else "nothing to change")


if __name__ == "__main__":
    try:
        main()
    except Refused as e:
        sys.stdout.flush()
        sys.exit(f"refused: {e}")
