"""Checks ../sync.py without a server, while netbird-sync is built: sync.py SCRIPT STATE

STATE is the real one, so nothing here may depend on what it lists. This NetBird only
remembers what it is sent, and whether the real one agrees is for test.py.
"""

import contextlib
import copy
import datetime
import importlib.util
import io
import itertools
import json
import re
import sys
import tempfile
from unittest import mock

script, state_file = sys.argv[1:]
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("netbird_sync", script)
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)
with open(state_file) as f:
    STATE = json.load(f)
IP = "10.77.0.5"


class NetBird:
    def __init__(self):
        self.ids, self.objects, self.calls, self.writes = itertools.count(), {}, 0, 0
        self.log, self.fail_at = [], None  # (method, kind, name); the write that fails
        domains = {"site.test"} | {s["domain"].partition(".")[2] for s in STATE.get("services", {}).values()}
        self.fixed = {
            "peers": [{"id": "mal", "ip": IP, "name": "mal"}],
            "accounts": [{"settings": {"network_range": STATE["account"]["range"]}}],
            "reverse-proxies/domains": [{"domain": d, "validated": True} for d in domains],
            "users": [{"id": "bot", "is_current": True}],
            "users/bot/tokens": [],
        }

    def __call__(self, method, path, body=None):
        self.calls += 1
        if method == "GET":
            return copy.deepcopy(self.fixed.get(path) or list(self.objects.get(path, {}).values()))
        if self.writes == self.fail_at:
            raise sync.Refused("the connection broke")
        self.writes += 1
        known = {id for objects in self.objects.values() for id in objects}
        if unknown := set(re.findall(r'"(id\d+)"', json.dumps([path.split("/"), body]))) - known:
            raise sync.Refused(f"{method} {path} names {unknown}, which do not exist")
        if '"self' in json.dumps(body):
            raise sync.Refused(f"{method} {path} says 'self', which only the state does")
        for part in [body or {}, *(body or {}).get("rules", [])]:
            login = part.get("auth", {}).get("bearer_auth", {}).get("distribution_groups", [])
            groups = [*login, *part.get("authorized_groups", {}), *(g for f in sync.GROUP_FIELDS for g in part.get(f, []))]
            if wrong := set(groups) - self.objects.get("groups", {}).keys():
                raise sync.Refused(f"{method} {path} has groups that are no ids: {wrong}")
        if method == "POST":
            kind, id = path, f"id{next(self.ids)}"
        else:
            kind, _, id = path.rpartition("/")
        name = (body or self.objects[kind][id]).get("name", "")
        self.log.append((method, kind.rpartition("/")[2], name))
        if method == "DELETE":
            del self.objects[kind][id]
            if f'"{id}"' in json.dumps(self.objects) or self.objects.get(f"{path}/resources"):
                raise sync.Refused(f"{path} is still in use")
            return None
        made = {**copy.deepcopy(body), "id": id}
        if "peers" in made:
            made["peers"] = [{"id": p, "name": p} for p in made["peers"]]
        if kind == "groups":
            made.setdefault("resources", [])
        self.objects.setdefault(kind, {})[id] = made
        return copy.deepcopy(made)


def run(netbird, state, *args):
    """The whole program: (what it refused, what it printed)."""
    with tempfile.NamedTemporaryFile("w") as f, contextlib.redirect_stdout(io.StringIO()) as out:
        json.dump(state, f)
        f.flush()
        argv = ["netbird-sync", "--state", f.name, "--token-file", "/dev/null", "--peer-ip", IP, *args]
        with mock.patch.object(sync, "Api", lambda url, token: netbird), mock.patch.object(sys, "argv", argv):
            try:
                sync.main()
            except sync.Refused as e:
                return str(e), out.getvalue()
    return None, out.getvalue()


def changed(path, value):
    state = copy.deepcopy(STATE)
    *parents, last = path.split("/")
    at = state
    for key in parents:
        at = at.setdefault(key, {})
    at[last] = value
    return state


used = NetBird()
refused, out = run(used, STATE)
assert refused is None and used.writes > 0, (refused, out)
before = used.writes
refused, out = run(used, STATE)
assert refused is None and "nothing to change" in out and used.writes == before, (refused, out)

rule = {"sources": ["admins"], "destinations": ["servers"]}
for state, word in [
    (changed("polices", {}), "polices"),
    (changed("account/rnge", ""), "rnge"),
    (changed("groups/admins/pers", []), "pers"),
    (changed("networks/home/reources", {}), "reources"),
    (changed("networks/home/resources/x", {"adress": ""}), "adress"),
    (changed("policies/x", {"rul": rule}), "rul"),
    (changed("policies/x", {"rule": {**rule, "destinatons": []}}), "destinatons"),
    (changed("policies/x", {"rule": {**rule, "sources": ["famly"]}}), "famly"),
    (changed("policies/x", {"rule": {**rule, "authorized_groups": {"famly": []}}}), "famly"),
    (changed("networks/home/resources/x", {"groups": ["famly"]}), "famly"),
    (changed("nameservers/x", {"primary": True, "groups": ["famly"]}), "famly"),
    (changed("routes/x", {"skip_auto_aply": True}), "skip_auto_aply"),
    (changed("routes/x", {"groups": ["famly"]}), "famly"),
    (changed("services/x", {"domain": "a.b", "login": ["famly"]}), "famly"),
    (changed("account/ipv6Groups", ["famly"]), "famly"),
]:
    for netbird in (NetBird(), used):  # nothing there yet, and in use
        before = netbird.writes
        refused, out = run(netbird, state)
        assert refused and f"'{word}'" in refused, (word, refused, out[-300:])
        refused, out = run(netbird, state, "--dry-run")
        assert refused is None and "would refuse: " in out and f"'{word}'" in out, (word, refused, out[-300:])
        assert netbird.writes == before, word


def synced(netbird, state, *args):
    refused, out = run(netbird, state, *args)
    assert refused is None, (refused, out)
    return out


def settled(netbird, state=STATE):
    assert "nothing to change" in synced(netbird, state)


def refuses(netbird, state, word):
    before = netbird.writes
    refused, out = run(netbird, state)
    assert refused and word in refused and netbird.writes == before, (word, refused, out[-300:])


def with_extra(kind, entries, state=STATE):
    state = copy.deepcopy(state)
    state[kind] = {**state.get(kind, {}), **entries}
    return state


# --- changes made by hand
# Objects that are not ours, which must survive everything below.
hand = used("POST", "groups", {"name": "by-hand"})["id"]
used("POST", "policies", {"name": "by-hand", "enabled": True, "rules": [{"sources": [hand], "destinations": [hand]}]})
used("POST", "networks", {"name": "by-hand"})
used("POST", "routes", {"network_id": "by-hand", "groups": [hand]})
used("POST", "dns/nameservers", {"name": "by-hand", "groups": [hand]})
assert "policy 'by-hand' is not from Nix" in synced(used, STATE)
settled(used)
good = copy.deepcopy(used.objects)


def other(value):
    """Some other value of the same type."""
    if isinstance(value, bool):
        return not value
    if isinstance(value, int):
        return value + 1
    if isinstance(value, str):
        return value + "x"
    if isinstance(value, dict):
        return {**value, hand: ["x"]}
    return {"id": "x", "type": "host"} if value is None else [*value, hand]


def repaired(path, id, what, edit):
    """One object edited by hand is one change, after which all is exactly as before."""
    used.objects = copy.deepcopy(good)
    edit(used.objects[path][id])
    out = synced(used, STATE)
    assert "~ change " in out and "1 changes made" in out, (path, what, out)
    assert used.objects == good, (path, what, used.objects[path][id], good[path][id])


def edits(kind, obj):
    """(what, edit) for every field the sync looks after."""
    def set_to(at, field, value):
        return field, lambda o: at(o).__setitem__(field, value)

    if kind == "services":
        yield "port", lambda o: o["targets"][0].update(port=1)
        yield "target", lambda o: o["targets"].append(o["targets"][0])
        yield "login", lambda o: o.update(auth={"bearer_auth": {"enabled": True, "distribution_groups": [hand]}})
        yield "password", lambda o: o["auth"].update(password_auth={"enabled": True, "password": "x"})
        yield "countries", lambda o: o.update(access_restrictions={"allowed_countries": ["XX"]})
        yield "blocked", lambda o: o["access_restrictions"].update(blocked_countries=["XX"])
        yield set_to(lambda o: o, "enabled", False)
        return
    if kind == "groups" and obj.get("peers"):  # else its members are not ours to say
        yield "peers", lambda o: o["peers"].append({"id": "x", "name": "x"})
    for field, default in sync.DEFAULTS[kind].items():
        if field == "rules":
            for f, d in sync.RULE.items():
                yield set_to(lambda o: o["rules"][0], f, other(obj["rules"][0].get(f, d)))
        elif field == "nameservers":
            yield field, lambda o: o["nameservers"].append({"ip": "9.9.9.9", "ns_type": "udp", "port": 53})
        else:
            yield set_to(lambda o: o, field, other(obj.get(field, default)))


tried = set()
for path, objects in good.items():
    kind = path.rpartition("/")[2]
    for id, obj in objects.items():
        if "by-hand" in (obj.get("name"), obj.get("network_id")):
            continue
        for what, edit in edits(kind, obj):
            repaired(path, id, what, edit)
            tried.add(kind)

        # Deleted by hand. The new object has a new id, so whatever named it changes too.
        used.objects = copy.deepcopy(good)
        del used.objects[path][id]
        for child in sync.CHILDREN:
            used.objects.pop(f"{path}/{id}/{child}", None)
        assert "+ create " in synced(used, STATE), (path, obj)
        settled(used)
assert {"groups", "networks", "policies", "nameservers"} <= tried, tried

# A device that joined a group, and what NetBird itself notes in one.
used.objects = copy.deepcopy(good)
for group in used.objects["groups"].values():
    group["resources"] = [{"id": "x", "type": "host"}]
    if "peers" not in group:
        group["peers"] = [{"id": "phone", "name": "phone"}]
noted = copy.deepcopy(used.objects)
settled(used)
for id, group in noted["groups"].items():
    if group["peers"] == [{"id": "mal", "name": "mal"}]:
        used.objects["groups"][id]["peers"] = []
synced(used, STATE)
assert used.objects == noted

# Two objects with one name: the second goes.
used.objects = copy.deepcopy(good)
twin = next(o for o in good["policies"].values() if o["name"].startswith("nix-"))
used("POST", "policies", {k: v for k, v in twin.items() if k != "id"})
assert f"- delete policies {twin['name']}" in synced(used, STATE)
assert used.objects == good

# The same lists in another order.
def backwards(value):
    if isinstance(value, dict):
        return {k: backwards(v) for k, v in value.items()}
    return [backwards(v) for v in reversed(value)] if isinstance(value, list) else value


used.objects = backwards(good)
settled(used)
used.objects = copy.deepcopy(good)

# Two nameservers, one of them mal, are in the same order on both sides.
two = {"primary": True, "nameservers": ["self:53", "9.9.9.9:53"], "groups": []}
synced(used, changed("nameservers/x", two))
settled(used, changed("nameservers/x", two))

# --- order: the drop policy closes what the exit node and the other rules would open
fresh = NetBird()
synced(fresh, STATE)
drops = {f"nix-{n}" for n, p in STATE["policies"].items() if p["rule"].get("action") == "drop"}
order = [("drop" if name in drops else kind) for _, kind, name in fresh.log]
if drops:
    last = max(i for i, k in enumerate(order) if k == "drop")
    assert not {"policies", "routes"} & set(order[:last]), order

# --- stopping halfway, at every single write: the next run carries on
for n in range(fresh.writes):
    halfway = NetBird()
    halfway.fail_at = n
    refused, out = run(halfway, STATE)
    assert refused and f"after {n} of {fresh.writes} changes" in refused, (n, refused)
    halfway.fail_at = None
    synced(halfway, STATE)
    assert halfway.writes == fresh.writes, n  # nothing done twice
    settled(halfway)

# --- one more of everything, then not: users go before what they use
more = changed("groups/x", {})
more["networks"]["x"] = {
    "routers": {"x": {"peer": "self"}},
    "resources": {"x": {"address": "10.9.9.9", "groups": ["x"]}},
}
x = {"sources": ["x"], "destinations": ["x"]}
more = with_extra("policies", {"x": {"rule": {**x, "action": "drop"}}}, more)
more = with_extra("nameservers", {"x": {"domains": ["x.test"], "nameservers": ["self:53"], "groups": ["x"]}}, more)
more = with_extra("routes", {"x": {"peer": "self", "network": "0.0.0.0/0", "groups": ["x"]}}, more)
more = with_extra("services", {"x": {"domain": "x.site.test", "port": 1, "login": ["x"], "countries": ["DK"]}}, more)
less = {"routes": {}, "services": {}, **STATE}  # a kind left out is not looked at
used.objects = copy.deepcopy(good)
synced(used, more)
settled(used, more)
used.log.clear()
synced(used, less, "--allow-deletes")
assert {k: v for k, v in used.objects.items() if v} == good, "something was left behind"
gone = [kind for _, kind, _ in used.log]
assert gone.index("routes") < gone.index("policies") < gone.index("groups"), gone

# --- too many deletions at once, counted apart for sites and for everything else
size = sum(map(len, good.values()))
sites = {f"x{i}": {"domain": f"x{i}.site.test", "port": 1} for i in range(4 * size)}
rules = {f"x{i}": {"rule": rule} for i in range(size)}


def few(entries, n):
    return dict(list(entries.items())[n:])


full = with_extra("services", sites, with_extra("policies", rules))
used.objects = copy.deepcopy(good)
synced(used, full)
for state, word in [
    (with_extra("services", sites), "other objects"),  # however many sites there are
    (with_extra("policies", rules, less), "public sites"),
]:
    refuses(used, state, word)
    assert word in synced(used, state, "--dry-run")
synced(used, with_extra("services", few(sites, 3), with_extra("policies", few(rules, 3))))
synced(used, less, "--allow-deletes")
assert {k: v for k, v in used.objects.items() if v} == good

# --- a network that is not ready
used.objects = copy.deepcopy(good)
fixed = copy.deepcopy(used.fixed)
settings = fixed["accounts"][0]["settings"]
for change, state, word in [
    ({"accounts": [{"settings": {**settings, "network_range": "100.64.0.0/10"}}]}, STATE, "address range"),
    ({"accounts": [{"settings": {**settings, "ipv6_enabled_groups": [hand]}}]}, STATE, "IPv6 is on for by-hand"),
    ({"peers": [{"id": "phone", "ip": "10.77.0.9", "name": "phone"}]}, STATE, "no peer has the address"),
    (
        {"reverse-proxies/domains": [{"domain": "site.test", "validated": False}]},
        with_extra("services", {"x": sites["x0"]}),
        "site.test is not a validated",
    ),
    ({}, changed("nameservers/x", {"nameservers": ["self:53"], "groups": []}), "Service Records empty"),
    *(({}, changed(kind, {}), f"lists no {kind}") for kind in ("networks", "policies", "nameservers")),
]:
    used.fixed = {**fixed, **change}
    refuses(used, state, word)

# --- the token
for days, warns in [((365,), False), ((365, 20), True), ((365, -5), False)]:
    now = datetime.datetime.now(datetime.timezone.utc)
    tokens = [{"expiration_date": (now + datetime.timedelta(days=d, hours=1)).isoformat()} for d in days]
    used.fixed = {**fixed, "users/bot/tokens": tokens}
    assert ("warning: " in synced(used, STATE)) == warns, days
assert used.objects == good
print("netbird-sync: all checks passed")
