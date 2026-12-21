#!/usr/bin/env python3
"""B01 Demo snapshots -> B05 offline export -> B06 plan and replay checks.

Run with python3 -BS demo.py /absolute/path/to/node-tool. No installed
configuration, network or live rule data is used.
"""
import argparse
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import runpy
import subprocess
import tempfile
from types import SimpleNamespace


HERE = Path(__file__).resolve().parent
M = SimpleNamespace(**runpy.run_path(str(HERE / "matrix.py")))
CASES = {c["id"]: c for c in json.loads((M.FIX / "demo-v1/cases.json").read_bytes())}
expect = M.expect


def export(binary, source, reject=False):
    """Pass original bytes and the receipt straight from the private export."""
    raw = json.dumps(source, ensure_ascii=False, separators=(",", ":")).encode()
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="fss-b06-demo-") as work:
        leaf = Path(work) / "candidate"
        run = subprocess.run([binary, "shunt-profile-migrate", "--stdin", "--output-dir", leaf],
                             input=raw, cwd=work, env={"HOME": work, "TMPDIR": work, "LC_ALL": "C"},
                             capture_output=True, timeout=25)
        expect("export status", run.returncode, int(reject))
        receipt = json.loads(run.stdout)
        expect("export ok", receipt["ok"], not reject)
        if reject:
            expect("no files on rejection", leaf.exists(), False)
            return receipt["errors"][0]["code"]
        expect("export type", receipt["status"], "candidate")
        expect("export report", receipt, json.loads((leaf / "report.json").read_bytes()))
        original = (leaf / "source.json").read_bytes()
        expect("untouched source", original, raw)
        expect("original digest", receipt["sourceDigest"], "sha256:" + sha256(raw).hexdigest())
        saved = json.loads((leaf / "profiles.json").read_bytes())
        prior = leaf / "applied_profiles.json"
        expect("applied export", prior.exists(), "appliedProfiles" in source)
        applied = json.loads(prior.read_bytes()) if prior.exists() else None
        return dict(sourceJson=original.decode(), report=receipt), saved, applied


def check(binary, work, key, doc, expected):
    plan = M.materialize(binary, work, key, doc)
    receipt, proof = doc["migration"]["report"], plan["migration"]
    expect(key + " replay", (proof["source"], proof["matches"], proof["migrationVerified"]),
           ("demo", True, False))
    for field in ("sourceDigest", "legacySourceDigest", "contextDigest", "issues"):
        expect(key + " " + field, proof[field], receipt[field])
    expect(key + " revision", plan["profileRev"], expected["savedRev"])
    expect(key + " default", plan["defaultAclMode"], expected["fallback"])
    cards = doc["profiles"]["devices"]
    sequence = "|".join("{}:{}:{}:{}:{}".format(d["id"], d["mode"], str(d["enabled"]).lower(),
                                                  d["ipv6_mode"], d["outbound_policy"]) for d in cards)
    expect(key + " preserved cards", sequence, expected["saved"])
    expect(key + " plan IDs", [d["deviceId"] for d in plan["devices"]], [d["id"] for d in cards])
    expect(key + " plan modes", [d["mode"] for d in plan["devices"]], [d["mode"] for d in cards])
    expect(key + " rule order and status",
           "|".join(r["id"] + ":" + str(r["enabled"]).lower() for d in cards for r in d["rules"]),
           expected["preservedRules"])
    # The caller supplies only B01 evidence. The walker consumes actual plan
    # entries and routing trees, never the profile's desired outcome.
    probe = CASES[key.split("_")[0]]["input"]["query"]
    got = M.path(plan, probe)
    want = (expected["device"], expected["inbound"], expected["rule"], M.frozen_tag(expected["outbound"]))
    expect(key + " emitted path", got, want)
    if expected["slot"] is not None:
        ports = [row["port"] for row in plan["listeners"] if row["inboundTag"] == got[1]]
        expect(key + " dedicated listener", ports, [expected["slot"]])
    return [plan["profileRev"], *got]


def compare(binary, work):
    paths, rejected, docs = {}, {}, {}
    for key, case in CASES.items():
        src = case["input"]
        doc = M.request(src)
        source = dict(source="demo", profiles=doc["profiles"])
        if "applied" in src:
            prior = M.request(src["applied"])["profiles"]
            source.update(appliedProfiles=prior, savedRev=source["profiles"]["rev"],
                          appliedRev=prior["rev"], runtimeState="draft_pending")
        if key == "D08":
            rejected[key] = export(binary, source, reject=True)
            continue
        proof, saved, applied = export(binary, source)
        docs[key] = dict(doc, profiles=saved, migration=proof)
        paths[key] = check(binary, work, key, docs[key], case["expected"])
        if key != "D05":
            continue
        # D05 is a pending edit of D04. Check the same request twice, including
        # the old active TV slot that must not be counted as a live draft tree.
        expect("D05 applied input", prior, M.request(CASES["D04"]["input"])["profiles"])
        expect("D05 packet", src["query"], CASES["D04"]["input"]["query"])
        expect("D05 retained applied", applied, docs["D04"]["profiles"])
        docs["D05_applied"] = dict(doc, profiles=applied, migration=dict(proof, applied=True))
        paths["D05_applied"] = check(binary, work, "D05_applied", docs["D05_applied"], CASES["D04"]["expected"])
        expect("distinct active vs saved", paths["D05"][-1] != paths["D05_applied"][-1], True)

        # A v2 snapshot is preserved verbatim by migration. B02 fills optional
        # fields for compilation only. Replaying after in-place normalization
        # would reject this legitimate receipt (or accept an altered original).
        sparse = deepcopy(saved)
        del sparse["devices"][0]["name"]
        del sparse["devices"][1]["mac_hint"]
        del sparse["remaining_xray"]["rules"][0]["preset_id"]
        sparse["devices"][0]["mac"] = "02:00:00:00:03:ab"
        proof, copied, active = export(binary, dict(source, profiles=sparse))
        expect("preserve v2", copied, sparse)
        expect("convert v1 independently", active, applied)
        docs["D05_mixed"] = dict(doc, profiles=copied, migration=proof)
        paths["D05_mixed"] = check(binary, work, "D05_mixed", docs["D05_mixed"], case["expected"])
        paths["D05_mixed_applied"] = check(binary, work, "D05_mixed_applied",
                                            dict(doc, profiles=active, migration=dict(proof, applied=True)),
                                            CASES["D04"]["expected"])

    def guard(name, key, change):
        doc = deepcopy(docs[key])
        change(doc)
        failed = M.materialize(binary, work, name, doc, ok=False)
        codes = [e["code"] for e in failed["errors"]]
        expect(name + " blocked by migration", "migration_mismatch" in codes, True)
        expect(name + " not matched", (failed["migration"] or {}).get("matches", False), False)
        rejected[name] = "migration_mismatch"

    guard("swap-saved", "D05", lambda d: d["migration"].update(applied=True))
    guard("swap-applied", "D05_applied", lambda d: d["migration"].update(applied=False))
    guard("no-applied", "D01", lambda d: d["migration"].update(applied=True))
    guard("wrong-type", "D05", lambda d: d["migration"].update(applied="1"))
    guard("malformed-source", "D05", lambda d: d["migration"].update(sourceJson="{"))
    guard("changed-bytes", "D05", lambda d: d["migration"].update(sourceJson=d["migration"]["sourceJson"] + " "))
    guard("receipt-changed", "D05", lambda d: d["migration"]["report"].update(migrationVerified=True))
    guard("candidate-changed", "D05", lambda d: d["profiles"].update(default_acl_mode="follow"))
    guard("sparse-filled", "D05_mixed", lambda d: d["profiles"]["devices"][0].update(name=""))
    return dict(ok=True, total=len(paths) + len(rejected), paths=paths, rejected=rejected)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="fss-b06-demo-plans-") as tmp:
        print(json.dumps(compare(args.binary.resolve(strict=True), Path(tmp)), sort_keys=True, separators=(",", ":")))
