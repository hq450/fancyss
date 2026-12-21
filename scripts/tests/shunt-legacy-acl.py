#!/usr/bin/env python3
"""Compare the 3.6.11 shell ACL emitter with node-tool shunt-legacy-acl.

Only pinned, synthetic inputs are passed to the isolated ash process. The
model and rule strings are data; no output of node-tool is ever executed.
"""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from types import SimpleNamespace

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
KIT = HERE / "fixtures/shunt-v2-b04"
b01 = SimpleNamespace(**runpy.run_path(str(HERE / "shunt-backend-baseline.py")))
oracle = SimpleNamespace(**runpy.run_path(str(KIT / "oracle.py")))
make_cases = runpy.run_path(str(KIT / "cases.py"))["make_cases"]
compare = runpy.run_path(str(KIT / "differences.py"))["compare"]
pins = b01.read_json(b01.FIXTURES / "baseline.json")
config_hash = "e743fe1c13df17e5734af9422cecd6647f92ab3975c8c2c650d3d77901cad0dc"
TABLES = ("nat", "mangle", "filter")


def canonical(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def digest(obj):
    return hashlib.sha256(canonical(obj)).hexdigest()


def equal(key, got, want):
    if canonical(got) != canonical(want):
        raise ValueError("{}: got {!r}, expected {!r}".format(key, got, want))


def pinned_sources():
    sources = b01.release_sources(None, pins)
    data = subprocess.check_output(
        ["git", "--no-replace-objects", "-C", str(b01.ROOT), "show",
         pins["release"] + ":fancyss/ss/ssconfig.sh"],
        env=dict(os.environ, GIT_ALLOW_PROTOCOL="", GIT_OPTIONAL_LOCKS="0"), timeout=30)
    equal("ssconfig.sh", b01.sha(data), config_hash)
    sources["ssconfig.sh"] = data.decode()
    return sources


def group_rules(lines):
    # Different chains can be filled in any interleaving. Never reorder the
    # rules within one chain or deduplicate repeated matches.
    groups = defaultdict(list)
    for line in lines:
        cmd, table, op, chain, *words = line.split()
        equal("append", op, "-A")
        groups[cmd, table, chain].append(words)
    return groups


def render(report):
    """Spell the Zig selectors as the 3.6.11 batch writer would."""
    groups = defaultdict(list)
    owners = defaultdict(list)
    rows = {r["index"]: r for r in report["rows"] + [report["default"]]}
    for family, cmd, suffix in ((4, "iptables", ""), (6, "ip6tables", "6")):
        base = "SHADOWSOCKS" + suffix
        for table in TABLES:
            proto = "tcp" if table == "nat" else "udp"
            proxy = {
                "nat": ["REDIRECT", "--to-ports", "3333"],
                "mangle": ["TPROXY", "--on-port", "3333", "--tproxy-mark", "0x07"],
                "filter": ["REJECT", "--reject-with", "icmp" + suffix + "-port-unreachable"],
            }[table]
            for policy in report["policies"]:
                dst = groups[cmd, table, base + "_" + policy["chain"]]
                for match in policy["first_match"]:
                    dst.append(["-p", proto, "-m", "set", "--match-set", match["set"] + suffix,
                                "dst", "-j"] + (proxy if match["forward"] else ["RETURN"]))
                if policy[proto + "_tail"]:
                    dst.append(["-p", proto, "-j"] + proxy)
        for item in report["entries"]:
            if item["family"] != family:
                continue
            index, table = item["index"], item["table"]
            rule = (rows[index]["source" + str(family)] or "").split()
            if index and not rule:
                raise ValueError("device rule with no source")
            rule += ["-p", "tcp" if table == "nat" else "udp"]
            action = item["action"]
            if item["ports"] != "all":
                if table == "nat" or (table == "mangle" and action != "RETURN"):
                    rule += ["-m", "multiport"]
                rule += ["--dport", item["ports"]]
            rule += [{"goto": "-g", "jump": "-j"}[item["jump"]],
                     "RETURN" if action == "RETURN" else base + "_" + action]
            groups[cmd, table, base].append(rule)
            owners[cmd, table, base].append("acl_" + index if index else "default")
    return groups, owners


def check_emitter(key, result, snapshot):
    for field in ("neighbor_lookups", "shunt_ingress", "mangle"):
        equal(key + "/" + field, result[field], snapshot[field])
    equal(key + "/indexes", [r["index"] for r in result["rows"]], snapshot["indexes"])
    for actual, expected in zip(result["rows"] + [result["default"]], snapshot["rows"] + [snapshot["default"]]):
        equal(key + "/row/" + actual["index"], {k: actual[k] for k in expected}, expected)
    old = group_rules(snapshot["rules"])
    generated, owners = render(result)
    equal(key + "/chains", sorted(generated), sorted(old))
    for chain, rules in old.items():
        path = key + "/" + "/".join(chain)
        equal(path + "/count", len(generated[chain]), len(rules))
        for i, row in enumerate(rules):
            equal(path + "/" + str(i), generated[chain][i], row)
    return old, owners


def trace(groups, owners, query):
    # Walk the captured ash rules. A -g branch never resumes at the next
    # device. The only -j to a custom chain is the final default TCP rule.
    cmd, root = ("iptables", "SHADOWSOCKS") if query["family"] == 4 else ("ip6tables", "SHADOWSOCKS6")

    def visit(table):
        owner, chain = "default", root
        for _ in range(2):
            key = cmd, table, chain
            for pos, rule in enumerate(groups[key]):
                if not oracle._legacy._matches(rule, query):
                    continue
                op = "-g" if "-g" in rule else "-j"
                dest = rule[rule.index(op) + 1]
                if chain == root:
                    owner = owners[key][pos]
                if dest in ("REDIRECT", "TPROXY", "REJECT", "RETURN"):
                    return dict(device_id=owner, chain=chain, terminal=dest)
                if op == "-j" and pos != len(groups[key]) - 1:
                    raise ValueError("unexpected non-terminal jump")
                chain = dest
                break
            else:
                return dict(device_id=owner, chain=chain, terminal="FALLTHROUGH")
        raise ValueError("unexpected ACL chain depth")

    if query["network"] == "tcp":
        return {"nat": visit("nat")}
    stages = {"mangle": visit("mangle")}
    if query["port"] == 443 and stages["mangle"]["terminal"] != "TPROXY":
        stages["filter"] = visit("filter")
    return stages


def snapshot(case):
    doc = {"dbus": case["dbus"], "ipv6_active": True}
    if "udp_capable" in case or "ss_basic_type" not in doc["dbus"]:
        doc["udp_capable"] = case.get("udp_capable", True)
    if "neighbors" in case:
        doc["neighbors"] = case["neighbors"]
    return doc


def invoke(binary, work, doc, use_file=False, error=None):
    payload = doc if isinstance(doc, bytes) else canonical(doc)
    path = work / "snapshot file.json"
    if use_file:
        path.write_bytes(payload)
        before = path.stat()
    cmd = [binary, "shunt-legacy-acl"] + (["--file", str(path)] if use_file else ["--stdin"])
    child = subprocess.run(cmd, input=b"" if use_file else payload, cwd=work,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           env={"PATH": "/usr/bin:/bin", "HOME": str(work), "LC_ALL": "C"}, timeout=20)
    if child.returncode != (1 if error else 0):
        raise ValueError("node-tool exited {}: {}".format(child.returncode, (child.stderr or child.stdout)[:300]))
    out = json.loads(child.stdout, object_pairs_hook=b01.unique)
    equal("ok", out["ok"], error is None)
    if error:
        equal("error", out["errors"][0]["code"], error)
        if "rows" in out or "entries" in out:
            raise ValueError("invalid input produced a partial ACL")
    if use_file:
        after = path.stat()
        if (after.st_ino, after.st_mtime_ns) != (before.st_ino, before.st_mtime_ns) or path.read_bytes() != payload:
            raise ValueError("CLI rewrote its input")
        path.unlink()
    if list(work.iterdir()):
        raise ValueError("CLI produced unexpected files")
    return out


def guard_cases(binary, work, results):
    base = {"ss_basic_mode": "7", "ss_basic_type": "4", "ss_acl_default_mode_format": "2"}
    invalid = [
        (b"", "empty"), (b"\xff", "invalid_utf8"), (b'{"dbus":{},"dbus":{}}', "duplicate_key"),
        (b"{}{}", "invalid_json"), ([], "invalid_snapshot"), ({}, "invalid_snapshot"),
        ({"dbus": base, "output": "unexpected"}, "invalid_snapshot"),
        ({"dbus": base, "udp_capable": False}, "conflicting_capability"),
        ({"dbus": {"ss_basic_mode": "7"}}, "missing_capability"),
        ({"dbus": base, "neighbors": {"192.0.2.1": "bogus"}}, "invalid_snapshot"),
        ({"dbus": base, "runtime_mode": 4}, "invalid_mode"),
        ({"dbus": base, "ipv6_active": "1"}, "invalid_snapshot"),
    ]
    for changes, expected in [
        ({"ss_basic_mode": "0"}, "invalid_mode"), ({"ss_basic_mode": "9"}, "invalid_mode"),
        ({"ss_basic_type": "06"}, "unknown_node_type"), ({"ss_basic_type": "99"}, "unknown_node_type"),
        ({"ss_basic_udpall": "on"}, "invalid_flag"),
        ({"ss_acl_default_ports": "80:80"}, "invalid_ports"),
        ({"ss_acl_default_ports": "080"}, "invalid_ports"),
        ({"ss_acl_default_ports": "0100"}, "invalid_ports"),
        ({"ss_acl_mode_1": "2", "ss_acl_port_1": "all", "ss_acl_ip_1": "192.0.2.0/024"}, "ambiguous_address"),
        ({"ss_acl_default_ports": "1:2:3"}, "invalid_ports"),
        ({"ss_acl_default_ports": "80;echo"}, "invalid_ports"),
        ({"ss_acl_default_ports": "0,65536"}, "invalid_ports"),
        ({"ss_acl_default_ports": ",".join(map(str, range(1, 17)))}, "invalid_ports"),
        ({"ss_acl_mode_1": "4", "ss_acl_port_1": "all", "ss_acl_ip_1": "192.0.2.1"}, "invalid_mode"),
    ]:
        invalid.append(({"dbus": dict(base, **changes)}, expected))
    for bad, code in invalid:
        invoke(binary, work, bad, error=code)
    by_id = {r["id"]: r["acl"] for r in results}
    for case, required in {
        "L01": "default_zero_ignored", "L17": "no_source", "K09": "dynamic_mac",
        "K12": "incomplete", "K19": "mode_seven_fallback", "K31": "home_tcp_tail",
        "K35": "incompatible_ip", "K36": "incompatible_mac", "K39": "cold_start_mode_change",
        "K42": "unknown_match", "K43": "cidr_mac_cleanup", "K13": "legacy_format_overwrite",
    }.items():
        if required not in [i["reason"] for i in by_id[case]["review"]]:
            raise ValueError(case + ": missing " + required)
    equal("CIDR cleanup", [by_id[k]["default"]["mode"] for k in ("K43", "K44")], [0, 7])
    equal("format injection", [by_id[k]["default"]["udp"] for k in ("K13", "K45")], [False, True])
    equal("K39 cold", by_id["K39"]["cold_start_mode"], 2)
    equal("K39 raw", by_id["K39"]["main_mode"], 3)
    cold = invoke(binary, work, {"dbus": dict(base, ss_basic_type="6", ss_basic_mode="3",
        ss_acl_default_mode="follow", ss_acl_default_ports="80", ss_acl_default_udp="1",
        ss_acl_default_quic="0"), "runtime_mode": 2, "ipv6_active": False})
    equal("cold-start effective default", cold["default"], by_id["K40"]["default"])
    equal("disabled ipv6", cold["ipv6_active"], False)
    if any(e["hooked"] for e in cold["entries"] if e["family"] == 6):
        raise ValueError("IPv6 was disabled, hooks must be inactive")
    unknown = invoke(binary, work, {"dbus": base})
    equal("unconfirmed ipv6", unknown["ipv6_active"], None)
    for item in unknown["entries"]:
        if item["family"] == 6 and item["table"] != "mangle":
            equal("unknown IPv6 state", item["hooked"], None)
    deferred = invoke(binary, work, {"dbus": dict(base, ss_basic_proxy_ipv6="1"), "ipv6_active": False})
    equal("deferred IPv6", deferred["ipv6_requested"], True)
    if "ipv6_state_changed" not in {r["reason"] for r in deferred["review"]}:
        raise ValueError("configured IPv6 differs from running IPv6")
    return Counter(code for _, code in invalid)


def observe(binary, work, cases, captured):
    results = []
    changes, traffic, paths = Counter(), Counter(), Counter()
    frozen = {c["id"]: c["expected"] for c in b01.read_json(b01.FIXTURES / "legacy-dbus/cases.json")}
    for case in cases:
        key, doc = case["id"], snapshot(case)
        acl = invoke(binary, work, doc)
        equal(key + "/file", invoke(binary, work, doc, use_file=True), acl)
        equal(key + "/read-only", acl["migration_verified"], False)
        old = captured[key]
        for item in acl["entries"]:
            equal(key + "/hooked", item["hooked"], item["table"] != "mangle" or old["mangle"])
        groups, owners = check_emitter(key, acl, old)
        probes = []
        for i, query in enumerate(case["queries"]):
            packet = {k: v for k, v in query.items() if k != "expected"}
            stages = trace(groups, owners, packet)
            last = list(stages.values())[-1]
            equal(key + "/query/" + str(i), last, query["expected"])
            if key in frozen:
                # B01 had at most one numbered ACL. Its source columns describe
                # that row even for probes ending at the default host.
                expected = frozen[key]
                row = acl["rows"][0] if acl["rows"] else {}
                selected = acl["default"] if last["device_id"] == "default" else row
                meta = {k: selected[k] for k in ("mode", "ports", "udp", "quic")}
                meta.update(source4=row.get("source4"), source6=row.get("source6"),
                            default_mode=acl["default"]["mode"], shunt_ingress=acl["shunt_ingress"],
                            needs_dynamic_evidence=acl["neighbor_lookups"])
                equal(key + "/B01", meta, {k: expected[k] for k in meta})
            diff = compare(acl, packet, last)
            if diff:
                changes[diff["reason"]] += 1
            traffic[str(packet["family"]) + "/" + packet["network"]] += 1
            # Keep B01 chain provenance even if the PREROUTING hook is absent.
            # For UDP 443 the FORWARD filter still runs in that case.
            path = [t for t in stages if t != "mangle" or acl["mangle"]]
            paths["+".join(path) or "unhooked"] += 1
            probes.append(dict(query=packet, stages=stages, hooked_tables=path,
                               terminal=last["terminal"] if path else "UNHOOKED", difference=diff))
        results.append(dict(id=key, title=case["title"], input_sha256=digest(doc),
                            shell_rule_count=len(old["rules"]), shell_sha256=digest(old),
                            acl=acl, probes=probes))
    equal("expected action changes", changes, {
        "home_tcp_tail": 5, "white_before_black": 25, "home_gfw_before_black": 6,
        "tcp_port_fallthrough": 10, "udp_port_fallthrough": 5, "udp443_fallthrough": 2,
    })
    negative = guard_cases(binary, work, results)
    return dict(suite="B04", release=pins["release"], scripts=dict(pins["legacyScripts"],
                **{"ssconfig.sh": config_hash}), guard_checks=oracle.guard_checks,
                snapshots=len(results), b01=sum(r["id"].startswith("L") for r in results),
                rules=sum(r["shell_rule_count"] for r in results), packets=sum(traffic.values()),
                traffic=traffic, hooked_paths=paths, changes=changes,
                different_actions=sum(changes.values()), invalid_inputs=negative, results=results)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, nargs="+", help="one or more local node-tool binaries or QEMU wrappers")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    cases = make_cases()
    equal("B01 IDs", [c["id"] for c in cases if c["id"].startswith("L")],
          ["L%02d" % i for i in range(1, 22)])
    sources = pinned_sources()
    with tempfile.TemporaryDirectory(prefix="fancyss-b04-") as tmp:
        work = Path(tmp)
        captured = oracle.run(sources, work, cases)
        equal("ash repeat", digest(oracle.run(sources, work, cases)), digest(captured))
        report = None
        for binary in args.binary:
            current = observe(binary.resolve(), work, cases, captured)
            if report:
                equal("cross-platform", digest(current), digest(report))
            report = current
    if args.json:
        print(json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2))
    else:
        print("B04: {snapshots} snapshots, {rules} rules, {packets} packets, {different_actions} design deltas".format(**report))
        print("identical targets:", len(args.binary))


if __name__ == "__main__":
    main()
