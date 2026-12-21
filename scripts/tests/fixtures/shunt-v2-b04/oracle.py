"""Capture the d7bd927 dual-stack ACL emitter without running startup code.

The result contains commands sent to the B01 append stubs, in emission order.
It excludes SHADOWSOCKS_EXT and makes no claim about hooks installed on a router.
"""
import ipaddress
from pathlib import Path
import re
import runpy
import shlex
import tempfile
from types import SimpleNamespace


# This private instance extends B01's extraction allowlist without modifying
# the frozen fixture or the caller's copy. No shell file is ever sourced.
_B01 = Path(__file__).resolve().parents[1] / "shunt-v2" / "legacy-dbus" / "legacy.py"
_legacy = SimpleNamespace(**runpy.run_path(str(_B01)))
_legacy._FUNCTIONS["ss_base.sh"] += " resolve_acl_udp_flag fss_init_acl_context"
_legacy._FUNCTIONS["ssconfig.sh"] = "proxy_core_supports_udp"
guard_checks = []


def _probe():
    # Reuse the exact two-family, three-table B01 slice, then observe every
    # complete index returned by the original shell instead of requiring row 1.
    prefix, sep, _ = _legacy._PROBE.partition('if [ -n "$acl_nu" ]; then')
    if not sep or 'describe_acl "$IPV6_ACL_DEFAULT_MODE"' not in prefix:
        raise RuntimeError("unexpected B01 ACL probe")
    return "fss_init_acl_context || exit 60\n" + prefix + r"""
for index in $acl_nu; do
    case "$index" in ''|*[!0-9]*) exit 68 ;; esac
    eval mode=\$ss_acl_mode_$index
    eval port=\$ss_acl_port_$index
    describe_acl "$mode" "$index" "$port"
    printf 'sources\t%s\t%s\t%s\n' "$index" "$(get_acl_source_rule4 "$index" || :)" "$(get_acl_source_rule6 "$index" || :)"
done
printf 'ingress\t%s\n' "$(get_shunt_ingress_mode)"
printf 'mangle\t%s\n' "$mangle"
if [ -s /neighbors ]; then printf 'lookup\tyes\n'; fi
"""


def _inputs(case):
    data = dict(case["dbus"])
    data.setdefault("ss_basic_type", "4" if case.get("udp_capable", True) else "6")
    for value in data.values():
        if not isinstance(value, str) or re.search(r"[\0\r\n]", value):
            raise ValueError("expected single-line DBus strings")
    env, fixture = _legacy._inputs({"dbus": data})
    neighbors = case.get("neighbors", {})
    if not neighbors:
        return env, fixture

    # A stale shell snapshot re-reads ss_acl_mac_N before taking its write
    # lock. Model an already completed learn on that read, resolving the MAC
    # via the real get_arp_mac_by_ip against synthetic 'ip neigh show' data.
    # Never simulate successful SET/REMOVE. A write attempt is still fatal.
    ips, entries = [], []
    for raw_ip, mac in neighbors.items():
        ip = str(ipaddress.IPv4Address(raw_ip))
        if not re.fullmatch(r"[a-fA-F0-9:.-]+", mac):
            raise ValueError("invalid synthetic neighbor token")
        ips.append(ip)
        entries.append(shlex.quote(ip + " dev br0 lladdr " + mac + " REACHABLE"))
    fixture = fixture.replace("fixture_read()", "fixture_raw()", 1)
    fixture += r"""
ip() {
    [ "$*" = "neigh show" ] || { block ip; return 97; }
    echo neigh >&4
    printf '%s\n' __ENTRIES__
}
fixture_read() {
    local src
    case "$1" in
        ss_acl_mac_*)
            src=$(fixture_raw "ss_acl_ip_${1#ss_acl_mac_}")
            case "$src" in
                __IPS__) get_arp_mac_by_ip "$src" || :; return 0 ;;
            esac
            ;;
    esac
    fixture_raw "$1"
}
""".replace("__ENTRIES__", " ".join(entries)).replace("__IPS__", "|".join(ips))
    return env, fixture


def _observe(output):
    result = {"rules": [], "rows": [], "indexes": [], "neighbor_lookups": False}
    for line in output.splitlines():
        name, *values = line.split("\t")
        if name == "chain":
            cmd, table, op, chain, *args = " ".join(values).split()
            if cmd not in ("iptables", "ip6tables") or table not in ("nat", "mangle", "filter") or op != "-A":
                raise ValueError("unexpected rule: " + line)
            if chain != "SHADOWSOCKS_EXT":
                result["rules"].append(" ".join([cmd, table, op, chain] + args))
        elif name == "default" or name.isdigit():
            mode, ports, udp, quic = values
            row = dict(mode=int(mode), ports=ports, udp=udp == "1", quic=quic == "1")
            if name == "default":
                result["default"] = row
            else:
                result["indexes"].append(name)
                result["rows"].append(dict(row, index=name))
        elif name == "sources":
            index, v4, v6 = values
            row = result["rows"][-1]
            if row["index"] != index:
                raise ValueError("unexpected ACL source order")
            row.update(source4=" ".join(v4.split()) or None, source6=" ".join(v6.split()) or None)
        elif name == "ingress":
            result["shunt_ingress"] = int(values[0])
        elif name == "mangle" and values in (["1"], ["0"]):
            result["mangle"] = values == ["1"]
        elif name == "lookup" and values == ["yes"]:
            result["neighbor_lookups"] = True
        else:
            raise ValueError("unexpected ACL observation: " + line)
    if not result["rules"] or not {"shunt_ingress", "mangle", "default"} <= result.keys():
        raise ValueError("incomplete ACL observations")
    return result


def run(sources, work, cases):
    """Observe synthetic snapshots. Pinned source texts and a private workdir are required."""
    functions = _legacy._extract(sources)
    probe = _probe()
    results = {}
    guard_checks.clear()
    with tempfile.TemporaryDirectory(prefix="oracle-", dir=str(work)) as tmp:
        root = Path(tmp).resolve()
        command = _legacy._sandbox(root)
        test = """
        (dbus set bogus=1 >/dev/null 2>&1 || :)
        r=$(dbus remove bogus 2>/dev/null || :)
        (iptables -L || :); (curl unused || :)
        """
        _, audit = _legacy._invoke(command, root, test, {"PATH": "/bin", "LC_ALL": "C"}, False)
        if audit != ["dbus set", "dbus remove", "iptables", "curl"]:
            raise RuntimeError("write trap self-test failed: " + repr(audit))
        guard_checks.extend(audit)
        for case in cases:
            key = case["id"]
            if key in results:
                raise ValueError("duplicate case id " + key)
            try:
                env, fixture = _inputs(case)
                output, _ = _legacy._invoke(command, root, functions + fixture + probe, env)
                results[key] = _observe(output)
            except Exception as exc:
                raise RuntimeError(key + ": " + str(exc)) from exc
    return results
