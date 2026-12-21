#!/usr/bin/env python3
"""Exercise classification reuse independently from live DNS caches and ipsets.
Run with the same BIN_DIR as shunt-joint.py. No network or DBus access.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

SCRIPTS = Path(__file__).resolve().parents[2]/"fancyss/scripts"
RUN = r"""
. "$1/ss_dns_chinadns.sh" || exit 1
. "$1/ss_dns_joint.sh" || exit 1
fss_joint_owner=1
fss_joint_previous="$2"
fss_dns_joint "$3" "$4/base" "$4/ondemand" "$4/map" "$5" "$6" "$7"
"""


def exercise(tmp, bins, engine):
    core = bins/("chinadns-ng" if engine == "china" else "smartdns")
    results = []

    def build(label, previous="", want="miss", **changes):
        root = tmp/label
        od = root/"ondemand"
        od.mkdir(parents=True)
        prefix = "id"+str(len(results))
        sets = dict(white_list=prefix+"w", ignlist=prefix+"i", gfwlist=prefix+"g", shunt_od_dyn=prefix+"d")
        six = dict(white_list=prefix+"w6", ignlist6=prefix+"i6", gfwlist=prefix+"g6", shunt_od_dyn6=prefix+"d6")
        (root/"map").write_text(json.dumps(dict(v4=dict(sets=sets), v6=dict(sets=six))))
        (od/"receipt.json").write_text(json.dumps(dict(ok=True, sets=[dict(name="shunt_od_dyn6")],
                                                  rulesetRev=changes.get("rev","a"), filterOnDemandAAAA=False)))
        (od/"regular.tokens").write_text(changes.get("regular","domain:both.test\nfull:only.test\n"))
        (od/"shunt_ondemand_domains.txt").write_text(changes.get("suffix","both.test\nod.test\n"))
        (od/"shunt_ondemand_full.txt").write_text(changes.get("exact","one.test\n"))
        (root/"gfw").write_text(changes.get("gfw","proxy.test\nunder.white.test\n"))
        (root/"chn").write_text(changes.get("chn","local.proxy.test\n"))
        (root/"white").write_text(changes.get("white","white.test\n"))
        if engine == "china":
            base = (f"proxy-group gfw\nchnlist-file {root}/chn\ngfwlist-file {root}/gfw\n"
                    f"group white\ngroup-dnl {root}/white\ngroup-ipset {prefix}w\n")
        else:
            base = (f"domain-set -name chnlist -file {root}/chn\ndomain-set -name gfwlist -file {root}/gfw\n"
                    f"domain-set -name white_list -file {root}/white\ncache-file {root}/smart.cache\n")
        (root/"base").write_text(base)
        result = subprocess.run(["busybox", "sh", "-c", RUN, "check", SCRIPTS, previous, engine, root, core,
                                 changes.get("six", "1"), changes.get("up","tcp://127.0.0.1#14141")],
                                capture_output=True, timeout=10)
        if want == "reject":
            assert result.returncode and not (root/"joint.index").exists()
            assert (root/"base").read_text() == base
            results.append(label)
            return
        assert result.returncode == 0, (label, result.stderr[:100])
        assert (root/"joint.status").read_text().strip() == want, label
        config = (root/"base").read_text()
        assert prefix+"g" in config and (not previous or str(previous)+"/" not in config)
        if changes.get("six") == "0":
            assert prefix+"g6" not in config
        results.append(label)
        return root

    def lists(root):
        return {f.name:f.read_bytes() for f in next(root.glob("joint-*")).iterdir()}

    first = build("initial")
    second = build("remap", first, "hit")
    assert lists(first) == lists(second)
    changed = dict(gfw="different.test\n", chn="other.test\n", regular="domain:different.test\n",
                   suffix="new.test\n", exact="new.test\n", white="proxy.test\n", rev="b", six="0",
                   up="tcp://127.0.0.1#14142")
    for field, value in changed.items():
        cold = build(field, second, **{field:value})
        warm = build(field+"-repeat", cold, "hit", **{field:value})
        assert lists(cold) == lists(warm)
    assert b"under.white.test" not in lists(first)["regular.list"]
    build("invalid", first, "reject", regular="bad host!\ninvalid?domain\n")
    for problem in ("truncated", "missing", "symlink", "index", "extra"):
        previous = build(problem+"-source", first, "hit")
        f = next(previous.glob("joint-*"))/"regular.list"
        if problem == "truncated":
            f.write_text("wrong.test\n")
        if problem in ("missing","symlink"):
            f.unlink()
            if problem == "symlink":
                f.symlink_to(first/"gfw")
        if problem == "index":
            (previous/"joint.index").write_text("corrupted\n")
        if problem == "extra":
            (f.parent/"joint.full").write_text("extra.test\n")
        recovered = build(problem, previous)
        assert lists(recovered) == lists(first)
    return results


if __name__ == "__main__":
    assert __debug__
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as folder:
        for name in ("china","smart"):
            print(name, *exercise(Path(folder)/name, Path(sys.argv[1]).resolve(), name))
