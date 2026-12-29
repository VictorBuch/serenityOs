"""Checks ../sync.py without a server, while netbird-sync is built: sync.py SCRIPT STATE

STATE is the real one. This NetBird only remembers what it is sent, so whether the real
one agrees is for test.py.
"""

import contextlib
import copy
import importlib.util
import io
import itertools
import json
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
        domains = {s["domain"].partition(".")[2] for s in STATE.get("services", {}).values()}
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
        self.writes += 1
        if method == "POST":
            kind, id = path, f"id{next(self.ids)}"
        else:
            kind, _, id = path.rpartition("/")
        if method == "DELETE":
            del self.objects[kind][id]
            return None
        made = {**copy.deepcopy(body), "id": id}
        if "peers" in made:
            made["peers"] = [{"id": p, "name": p} for p in made["peers"]]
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
print("netbird-sync: all checks passed")
