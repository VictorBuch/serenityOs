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
import urllib.error
import urllib.request

PREFIX = "nix-"
SELF = "self"

# Order of creation; deletion runs backwards. Policies come before routes, so
# the drop policy is in place before the exit node opens the home network.
KINDS = ["groups", "networks", "routers", "resources", "policies", "nameservers", "routes"]
PATHS = {"nameservers": "dns/nameservers"}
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
}
RULE = {
    "name": "", "description": "", "enabled": True, "action": "accept", "bidirectional": False,
    "protocol": "all", "ports": [], "port_ranges": [], "sources": [], "destinations": [],
    "sourceResource": None, "destinationResource": None, "authorized_groups": {},
}
GROUP_FIELDS = ("groups", "sources", "destinations", "peer_groups", "access_control_groups")


class Refused(Exception):
    pass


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
            if kind not in CHILDREN:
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

    def view(self, kind, obj):
        """The object as the state would write it, with names instead of ids."""
        def group_list(value):
            ids = [g["id"] if isinstance(g, dict) else g for g in value or []]
            return sorted(self.group_names.get(i, i) for i in ids)

        def pick(source, defaults):
            out = {}
            for field, default in defaults.items():
                value = source.get(field)
                if field in GROUP_FIELDS:
                    value = group_list(value)
                elif field == "peer":
                    value = self.peer_names.get(value, value)
                elif field == "rules":
                    value = [pick(r, RULE) for r in value or []]
                elif field == "nameservers":
                    value = sorted(f"{n['ip']}:{n['port']}" for n in value or [])
                    value = [v.replace(f"{self.peer_ip}:", SELF + ":") for v in value]
                elif field == "authorized_groups":
                    value = {self.group_names.get(g, g): sorted(users) for g, users in (value or {}).items()}
                elif field == "address":
                    value = (value or "").removesuffix("/32")
                elif field in ("ports", "domains"):
                    value = sorted(value or [])
                # NetBird leaves out or nulls what is empty; the state writes it out.
                out[field] = type(default)() if value is None and default is not None else value
            return out

        view = pick(obj, DEFAULTS[kind])
        if kind == "groups":
            view["peers"] = sorted(self.peer_names.get(p["id"], p["name"]) for p in obj.get("peers") or [])
        return view

    # --- state -> names ---------------------------------------------------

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
                rule = {**RULE, "name": full, **view.pop("rule")}
                view["rules"] = [{f: self.prefixed(f, v) for f, v in rule.items()}]
            if kind == "resources":
                view["address"] = view["address"].removesuffix("/32")
            out[full] = {f: self.prefixed(f, v) for f, v in view.items()}
        if kind == "policies":
            return dict(sorted(out.items(), key=lambda p: (p[1]["rules"][0]["action"] != "drop", p[0])))
        return out

    @staticmethod
    def prefixed(field, value):
        if field in GROUP_FIELDS:
            return sorted(PREFIX + g for g in value)
        if field in ("ports", "domains", "nameservers"):
            return sorted(value)
        if field == "authorized_groups":  # {group: [accounts on the machine]}
            return {PREFIX + g: sorted(users) for g, users in value.items()}
        return value

    # --- names -> request body --------------------------------------------

    def body(self, kind, name, view, live):
        def fill(source):
            out = {}
            for field, value in source.items():
                if field in GROUP_FIELDS:
                    value = [self.group_ids[g] for g in value]
                elif field == "authorized_groups":
                    value = {self.group_ids[g]: users for g, users in value.items()}
                elif field == "peer" and value == SELF:
                    value = self.self_id
                elif field == "peers":
                    value = [self.self_id for _ in value]
                elif field == "rules":
                    value = [fill(r) for r in value]
                elif field == "nameservers":
                    pairs = [v.replace(SELF + ":", f"{self.peer_ip}:").rsplit(":", 1) for v in value]
                    value = [{"ip": ip, "ns_type": "udp", "port": int(port)} for ip, port in pairs]
                # The server rejects some fields when they are sent but empty.
                if value not in (None, {}, "") or field == "description":
                    out[field] = value
            for a, b in (("peer", "peer_groups"), ("network", "domains")):
                if kind in ("routers", "routes") and out.get(a) and not out.get(b):
                    out.pop(b, None)
            for field in ("ports", "port_ranges"):
                if not out.get(field):
                    out.pop(field, None)
            return out

        out = fill(view)
        if kind != "routers":
            out[LABELS.get(kind, "name")] = name.rpartition("/")[2]
        if kind == "groups" and live:
            out["resources"] = live.get("resources") or []  # else the update empties it
        return out

    # --- plan -------------------------------------------------------------

    def plan(self):
        creates, updates, deletes, owned = [], [], [], 0
        for kind in KINDS:
            wanted = self.wanted(kind)
            seen = set()
            for name, obj in self.live[kind]:
                child = name.rpartition("/")[2]
                if not (child.startswith(PREFIX) or kind == "routers"):
                    continue
                owned += 1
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
        if not self.self_id:
            self.problems.append(
                f"no peer has the address {self.peer_ip}" if self.peer_ip else "mal has not joined yet (no --peer-ip)"
            )
        if len(deletes) > max(3, owned // 4) and not allow_deletes:
            self.problems.append(
                f"it would delete {len(deletes)} of our {owned} objects; pass --allow-deletes if that is right"
            )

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
