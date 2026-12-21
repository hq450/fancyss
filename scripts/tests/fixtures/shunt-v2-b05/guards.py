#!/usr/bin/env python3
"""Offline B05 rules, reference and export guard tests. Only synthetic inputs."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


def encode(obj):
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode()


def b64(obj):
    data = obj.encode() if isinstance(obj, str) else encode(obj)
    return base64.b64encode(data).decode()


def sha(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


def equal(got, want):
    if got != want:
        raise ValueError("got {!r}, expected {!r}".format(got, want))


def node(i, ident):
    return dict(id=str(i), identity=ident, type=4)


def rule(i, target="DIRECT", **fields):
    base = dict(id=i, enabled="1", source="builtin", preset="ai", remark="示例",
                target_node_id=target, target_node_identity="")
    return dict(base, **fields)


def snapshot(rows=None, extra=None, **kw):
    db = dict(ss_basic_mode="7", ss_basic_type="4", ss_basic_shunt_ingress_mode="5",
              ss_acl_default_mode_format="2", ss_acl_default_mode="follow",
              ss_basic_shunt_rules=b64([] if rows is None else rows))
    db.update(extra or {})
    return dict(dict(source="dbus", dbus=db, ipv6_active=True, nodes=[
        node(1, "main"), node(3, "new"), node(7, "old"), node(6, "duplicate"), node(8, "duplicate")],
        mainId="1", presets=[dict(id="ai", site=["ai"], ip=[])], rulesetRev="test"), **kw)


def test(binary, root):
    cases = []
    seen = {}

    def run(name, data, status="candidate", code=None, directory=None, file=False):
        raw = data if isinstance(data, bytes) else encode(data)
        leaf = directory or root / name
        cmd = [binary, "shunt-profile-migrate", "--output-dir", str(leaf)]
        if file:
            src = root / "input file.json"
            src.write_bytes(raw)
            stat = src.stat()
            cmd.extend(["--file", str(src)])
        proc = subprocess.run(cmd, cwd=root, input=b"" if file else raw, capture_output=True, timeout=15,
                              env={"HOME": str(root), "TMPDIR": str(root), "LC_ALL": "C"})
        if file:
            equal((src.read_bytes(), src.stat().st_mtime_ns), (raw, stat.st_mtime_ns))
        receipt = json.loads(proc.stdout)
        success = status in ("candidate", "review", "existing")
        equal((name, proc.returncode, receipt["ok"], receipt["status"]), (name, int(not success), success, status))
        if code:
            codes = [m["code"] for k in ("errors", "issues") for m in receipt.get(k, [])]
            if code not in codes:
                raise ValueError(name + ": expected " + code + ", got " + repr(codes))
        cases.append(dict(case=name, status=status, checked=code))
        if not success or status == "existing":
            if directory is None:
                equal(leaf.exists(), False)
            return receipt
        equal(receipt["migrationVerified"], False)
        equal(leaf.stat().st_mode & 0o777, 0o700)
        names = {"source.json", "profiles.json", "report.json", "custom_presets.json", "resolved.json"}
        equal({f.name for f in leaf.iterdir()}, names)
        for f in leaf.iterdir():
            equal(f.stat().st_mode & 0o777, 0o600)
        blobs = {f.name: f.read_bytes() for f in leaf.iterdir()}
        equal(blobs["source.json"], raw)
        equal(receipt["sourceDigest"], sha(raw))
        equal(json.loads(blobs["report.json"]), receipt)
        p = json.loads(blobs["profiles.json"])
        equal(p["migration_meta"]["legacy_source_digest"], receipt["legacySourceDigest"])
        seen[name] = (receipt, p, json.loads(blobs["resolved.json"]))
        return p

    doc = snapshot()
    base = run("initial", doc)
    leaf = root / "initial"
    def stat_tree():
        return {p.name: (p.stat().st_ino, p.stat().st_mtime_ns, sha(p.read_bytes())) for p in leaf.iterdir()}
    before = stat_tree()
    equal(run("repeat-in-place", doc, directory=leaf, file=True), base)
    equal(stat_tree(), before)
    run("source-changed", snapshot([rule("other")]), "blocked", "OutputConflict", leaf)
    equal(stat_tree(), before)
    os.link(leaf / "source.json", root / "external-link")
    run("aliased-source", doc, "blocked", "OutputConflict", leaf)
    (root / "external-link").unlink()
    equal(stat_tree(), before)
    run("already-v2", base, "existing")
    run("existing-v2", dict(doc, existingProfiles=base), "existing")
    run("existing-v2-updated-legacy", dict(snapshot([rule("new")]), existingProfiles=base),
        "existing", "existing_source_changed")
    run("target-corrupt", dict(doc, existingProfiles=dict(base, devices=None)), "blocked", "TargetConflict")
    run("target-future", dict(doc, existingProfiles={"version": 3}), "blocked", "FutureSchema")
    run("target-null", dict(doc, existingProfiles=None), "blocked", "InvalidSnapshot")
    reorder = dict(doc, dbus=dict(reversed(list(doc["dbus"].items()))))
    equal(run("key-order", reorder), base)
    if seen["key-order"][0]["sourceDigest"] == seen["initial"][0]["sourceDigest"]:
        raise ValueError("different raw inputs have the same source digest")

    named = dict(id="user_a", label="测试", policy="proxy", domain_b64=b64("DOMAIN,Example.org\n*.docs.example.org"),
                 ip_b64=b64("192.0.2.0/24\n2001:db8::/48"))
    raw = [rule("r9", "1", target_node_identity="main", preset="user_a"),
           rule("pause", "7", enabled="0", target_node_identity="old"),
           rule("inline", "REJECT", source="custom", preset="",
                custom_b64=b64("DOMAIN-SUFFIX,news.test\nfull:video.test\nIP-CIDR:192.0.2.0/24\nGeoIP:CN")),
           rule("bypass")]
    shared = snapshot(raw, dict(ss_basic_shunt_default_node="DIRECT", ss_basic_shunt_custom_presets=b64([named])))
    tree = run("custom-and-inline", shared)["remaining_xray"]
    equal(tree["default_target"], {"kind": "direct"})
    equal([r["id"] for r in tree["rules"]], ["r9", "pause", "inline", "bypass"])
    equal([r["enabled"] for r in tree["rules"]], [True, False, True, True])
    equal([r["target"]["kind"] for r in tree["rules"]], ["node", "node", "block", "direct"])
    equal(tree["rules"][2]["custom_domains"], ["domain:news.test", "full:video.test"])
    equal(tree["rules"][2]["custom_ips"], ["192.0.2.0/24", "geoip:cn"])
    equal(json.loads((root / "custom-and-inline/custom_presets.json").read_bytes()), [named])
    equal(seen["custom-and-inline"][2]["presets"][0], dict(id="user_a", status="exact",
          domains=["full:example.org", "domain:docs.example.org"], ips=["192.0.2.0/24", "2001:db8::/48"]))
    fallback = dict(ss_basic_shunt_default_node="DIRECT")
    dormant = run("no-active-direct", snapshot([raw[1]], fallback), code="direct_without_rules")
    equal(dormant["remaining_xray"]["default_target"], {"kind": "main"})
    orig = snapshot(extra=dict(ss_basic_shunt_default_node="1", ss_basic_shunt_default_node_identity="main"))
    fixed = run("fixed-main", orig)
    equal(fixed["remaining_xray"]["default_target"]["kind"], "node")
    equal(run("switched-main", dict(orig, mainId="7")), fixed)
    equal(seen["switched-main"][2]["physicalTags"], ["proxy7", "proxy1"])
    unproven = snapshot([rule("r", "3")])
    run("no-proof", unproven, "review", "missing_source_identity")
    equal(seen["no-proof"][2]["ok"], False)
    proven = run("only-source", dict(unproven, sourceNodes=[node(3, "old")]), "review", "node_rebound")
    equal(proven["remaining_xray"]["rules"][0]["target"]["node_id"], "7")
    old_source = dict(unproven, sourceNodes=[node(3, "old")])
    old_context = seen["only-source"][0]["contextDigest"]
    unchanged = run("same-proof-existing", dict(old_source, existingProfiles=proven,
                    existingContextDigest=old_context), "existing")
    equal(unchanged["issues"], [])
    changed = run("changed-proof", dict(unproven, sourceNodes=[node(3, "new")],
                  existingProfiles=proven, existingContextDigest=old_context), "existing", "existing_context_changed")
    equal(changed["legacySourceDigest"], unchanged["legacySourceDigest"])
    if changed["contextDigest"] == old_context:
        raise ValueError("same DBus keys masked a change in node identity")
    run("missing-proof", dict(unproven, existingProfiles=proven), "existing", "existing_context_unverified")
    ordinary = snapshot(extra=dict(ss_basic_mode="5", ss_acl_default_udp="1", ss_acl_default_quic="0"))
    run("ordinary-missing-main", dict(ordinary, nodes=[]), "review", "main_unavailable")
    run("ordinary-naive-switch", dict(ordinary, nodes=[dict(node(1, "main"), type=6)]), "review", "main_capability_changed")
    naive = dict(ordinary, dbus=dict(ordinary["dbus"], ss_basic_type="6"),
                 nodes=[dict(node(1, "main"), type=6, shuntSupported=False)])
    gate = run("ordinary-naive", naive)["default_gate"]
    equal((gate["udp"], gate["quic_block"]), (False, True))
    tls = dict(ordinary, dbus=dict(ordinary["dbus"], ss_basic_type="0", ss_basic_ss_obfs="tls"),
               nodes=[dict(node(1, "main"), type=0, ss_obfs="http")])
    run("ss-obfs-changed", tls, "review", "main_capability_changed")
    run("duplicate-source", dict(unproven, sourceNodes=[node(3, "old"), node(3, "bad")]),
        "blocked", "InvalidSourceNodes")
    run("reused-without-match", snapshot([rule("r", "3", target_node_identity="gone")]), "review", "missing")
    run("multiple", snapshot([rule("r", "3", target_node_identity="duplicate")]), "review", "ambiguous")
    equal(seen["multiple"][2]["references"][0]["candidates"], ["6", "8"])
    run("exact-in-collision", snapshot([rule("r", "8", target_node_identity="duplicate")]))
    run("inactive-failure", snapshot([rule("r", "7", enabled="0", target_node_identity="gone")]), code="missing")
    equal(seen["inactive-failure"][2]["ok"], True)
    run("id-only-default", snapshot(extra=dict(ss_basic_shunt_default_node="3")), "review", "missing_source_identity")
    default_rebound = run("fixed-default-moved", snapshot(extra=dict(
        ss_basic_shunt_default_node="3", ss_basic_shunt_default_node_identity="old")),
        "review", "node_rebound")
    equal(default_rebound["remaining_xray"]["default_target"]["node_id"], "7")
    run("bad-default", snapshot(extra=dict(ss_basic_shunt_default_node="REJECT")), "blocked", "UnsupportedDefault")
    run("no-catalog", dict(source="dbus", dbus=doc["dbus"]), "review", "partial_catalog")
    run("missing-preset", snapshot([rule("r", preset="removed")]), "review", "unresolved_preset")
    run("shadowing", snapshot(extra=dict(ss_basic_shunt_custom_presets=b64([dict(named, id="ai")]))),
        "review", "preset_collision")
    run("unknown-rule", snapshot([rule("r", extended_field=5)]), "review", "unknown_rule_fields")
    run("unknown-key", snapshot(extra=dict(ss_acl_future_1="archived-value")), "review", "unknown_legacy_key")
    run("custom-unknown", snapshot(extra=dict(ss_basic_shunt_custom_presets=b64([dict(named, next_variant=1)]))),
        "review", "unknown_custom_preset_fields")
    long_list = [rule("r" + str(i)) for i in range(17)]
    equal(len(run("not-truncated", snapshot(long_list), "review", "legacy_rule_limit")["remaining_xray"]["rules"]), 17)
    acl = dict(ss_acl_mode_1="5", ss_acl_match_1="mac", ss_acl_mac_1="02:00:00:00:00:AB",
               ss_acl_port_1="all", ss_acl_name_1="客厅 NAS")
    equal(run("utf8-name", snapshot(extra=acl))["devices"][0]["name"], "客厅 NAS")
    run("device-rule-conflict", snapshot([rule("acl_1")], acl), "blocked", "duplicate_id")
    for name, value, error in (
        ("bad-outer", snapshot(extra=dict(ss_basic_shunt_rules="===")), "InvalidLegacyRules"),
        ("bad-custom", snapshot([rule("r", source="custom", preset="", custom_b64="%")]), "InvalidLegacyRules"),
        ("bad-inline-line", snapshot([rule("r", source="custom", preset="", custom_b64=b64("ok.test\nbad"))]), "InvalidLegacyRules"),
        ("bad-preset-list", snapshot(extra=dict(ss_basic_shunt_custom_presets=b64([dict(named, ip_b64="!")]))), "InvalidCustomPresets"),
        ("duplicate-id", snapshot([rule("r"), rule("r")]), "InvalidLegacyRules"),
        ("bad-acl", snapshot(extra=dict(acl, ss_acl_port_1="0100")), "InvalidPorts"),
        ("duplicate-nodes", snapshot(nodes=[node(1, "a"), node(1, "b")]), "InvalidCatalog"),
        ("duplicate-json-field", b'{"source":"demo","source":"dbus"}', "duplicate_key"),
        ("empty", b"", "empty"),
        ("extra-document", b"{}{}", "invalid_json"),
    ):
        run(name, value, "blocked" if not isinstance(value, bytes) else ("empty" if value == b"" else "corrupted"), error)

    broken = run("damaged-later-row", snapshot([rule("good"), rule("bad", source="future")]),
                 "blocked", "InvalidLegacyRules")
    equal(broken["issues"][-1]["key"], "ss_basic_shunt_rules[1]")
    for name, path in (("dotdot", root / ".." / "not-allowed"), ("public-temp", Path("/tmp/upload/not-allowed")),
                       ("not-tmp", Path("relative-name"))):
        run(name, doc, "blocked", "UnsafeOutput", path)
    victim = root / "victim"
    victim.mkdir()
    (victim / "keep").write_bytes(b"sentinel")
    link = root / "link"
    link.symlink_to(victim)
    run("symlink-parent", doc, "blocked", "UnsafeOutput", link / "leaf")
    run("symlink-leaf", doc, "blocked", "OutputConflict", link)
    run("nonempty-leaf", doc, "blocked", "OutputConflict", victim)
    equal([p.name for p in victim.iterdir()], ["keep"])
    equal((victim / "keep").read_bytes(), b"sentinel")
    (leaf / "report.json").write_bytes(b"damaged")
    run("partial-replay", doc, "blocked", "OutputConflict", leaf)
    equal((leaf / "report.json").read_bytes(), b"damaged")
    return dict(total=len(cases), cases=cases)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="fss-guard-") as tmp:
        result = test(args.binary.resolve(strict=True), Path(tmp))
    print(json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2))
