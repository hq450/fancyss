"""Exercise d7bd927 ACL, SHU and route selectors without loading startup code.

The shell emits its actual rules. The small packet walker below handles only
the forms present in these synthetic cases, not arbitrary netfilter rules.
Linux user/network/PID namespaces and chroot are required. Fail closed.
"""
import base64
import ipaddress
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile


CASES = Path(__file__).with_name("cases.json")
guard_checks = []
_SYSTEM = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"}
_FUNCTIONS = {
    "ss_common_util.sh": "fss_valid_ip4",
    "ss_base.sh": """
        get_runtime_proxy_mode normalize_acl_default_mode_raw resolve_acl_default_mode
        is_legacy_acl_default_follow_profile resolve_acl_default_udp_raw
        resolve_acl_default_ports_raw resolve_acl_ports normalize_acl_match_mode
        get_acl_match_mode get_acl_host_ip acl_is_cidr_rule is_valid_acl_mac
        normalize_acl_mac get_arp_mac_by_ip resolve_acl_mac is_valid_acl_source
        get_acl_ip_mark is_acl_rule_complete get_acl_rule_label
        list_acl_rule_indexes get_acl_rule_indexes
    """,
    "ss_iptables.sh": """
        get_action_chain_for_family get_action_chain get_action_chain6 get_mode_name
        factor get_jump_mode acl_proxy_supports_udp note_acl_udp_unsupported_once
        note_acl_quic_forced_once get_acl_udp_flag get_acl_quic_flag
        get_acl_source_rule4 get_acl_source_rule6 apply_acl_udp_rule_family
        apply_acl_udp_rule apply_acl_udp_rule6 apply_acl_quic_filter_rule_family
        apply_acl_quic_filter_rule apply_acl_quic_filter_rule6 append_acl_desc_list
        resolve_ipv6_default_acl apply_quic_block lan_access_control
        get_shunt_ingress_mode init_shunt_chain fss_ipt_init_mode_chains
        append_default_acl4 append_client_acl6
    """,
    "ss_node_shunt.sh": """
        fss_shunt_mode_selected fss_shunt_effective_mode fss_shunt_rule_backend
        fss_shunt_rules_json fss_shunt_rules_json_resolved fss_shunt_resolve_target_id
        fss_shunt_target_is_direct fss_shunt_target_is_reject fss_shunt_target_is_special
        fss_shunt_target_is_proxy_node fss_shunt_target_outbound_tag
        fss_shunt_get_active_rule_count fss_shunt_get_configured_default_target
        fss_shunt_get_effective_default_target fss_shunt_get_current_node_id
        fss_shunt_resolve_default_node_id fss_shunt_get_default_node_id
        fss_shunt_custom_domain_to_tokens fss_shunt_emit_routing_rules_json
    """,
}


def _extract(sources):
    parts = []
    for filename, names in _FUNCTIONS.items():
        for name in names.split():
            pattern = r"^" + re.escape(name) + r"\(\)[ \t]*\{[ \t]*\n.*?^\}$"
            found = re.findall(pattern, sources[filename], re.M | re.S)
            if len(found) != 1:
                raise ValueError("expected one function {} in {}".format(name, filename))
            parts.append(found[0])
    for key in ("RULES_DBUS_KEY", "DEFAULT_NODE_DBUS_KEY", "DEFAULT_NODE_IDENTITY_DBUS_KEY",
                "DIRECT_TARGET", "REJECT_TARGET"):
        pattern = r'^FSS_SHUNT_' + key + r'="[A-Za-z0-9_]+"$'
        parts.append(re.search(pattern, sources["ss_node_shunt.sh"], re.M).group())
    return "\n".join(parts) + "\n"


def _tool(name):
    path = shutil.which(name, path=_SYSTEM["PATH"])
    if not path:
        raise RuntimeError("missing offline fixture dependency: " + name)
    return path


def _sandbox(root):
    # Copy only host tools and their loaders. No bind mounts, sockets, /proc,
    # device files, network interfaces, inherited PATH or router filesystem.
    (root / "bin").mkdir()
    (root / "dev").mkdir()
    (root / "dev/null").touch()
    for tool, dest in (("busybox", "ash"), ("jq", "jq"), ("base64", "base64")):
        path = _tool(tool)
        shutil.copy(path, root / "bin" / dest)
        info = subprocess.run([_tool("ldd"), path], env=_SYSTEM, cwd=root,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if info.returncode and "not a dynamic executable" not in info.stdout:
            raise RuntimeError(info.stdout)
        for lib in re.findall(r"(?:^|\s)(/[^\s]+)\s+\(0x", info.stdout, re.M):
            target = root / lib[1:]
            target.parent.mkdir(parents=True, exist_ok=True)
            if not target.exists():
                shutil.copy(lib, target)
    for applet in ("awk", "grep", "sed", "sort", "tr"):
        (root / "bin" / applet).symlink_to("ash")
    return [_tool("unshare"), "--user", "--map-root-user", "--net", "--ipc", "--pid", "--fork",
            _tool("chroot"), str(root), "/bin/ash", "-s"]


# fd 3 survives command substitution and redirects. A caller that swallows
# an error still leaves a record visible to the parent outside the shell.
_STUBS = r"""
exec 3>/audit
exec 4>/neighbors
block() { printf '%s\n' "$1" >&3; return 97; }
dbus() {
    case "$1:$2" in
      get:ss_*) [ "$#" = 2 ] && fixture_read "$2" || block 'dbus get' ;;
      list:ss_acl_mode_) fixture_list ;;
      *) block "dbus $1" ;;
    esac
}
nvram() { block nvram; }
ip() { [ "$*" = "neigh show" ] && echo neigh >&4 || block ip; }
arp() { [ "$*" = "-n" ] && echo arp >&4 || block arp; }
iptables() { block iptables; }
ip6tables() { block ip6tables; }
ipset() { block ipset; }
service() { block service; }
curl() { block curl; }
wget() { block wget; }
kill() { block kill; }
flock() { block flock; }
echo_date() { :; }
proxy_core_supports_udp() { [ "$udp_capable" = 1 ]; }
fss_pick_jq_bin() { echo /bin/jq; }
fss_b64_decode() { printf '%s' "$1" | base64 -d; }
fss_get_current_node_id() { echo 1; }
fss_shunt_node_supported() { case "$1" in 1|3|7) return 0 ;; *) return 1 ;; esac; }
fss_find_node_id_by_identity() {
    case "$1" in main) echo 1 ;; new) echo 3 ;; old) echo 7 ;; *) return 1 ;; esac
}
ensure_chain_with_cmd() { :; }
append_if_not_exists_with_cmd() { printf 'chain\t%s\n' "$*"; }
append_if_not_exists() { append_if_not_exists_with_cmd iptables "$@"; }
append_if_not_exists6() { append_if_not_exists_with_cmd ip6tables "$@"; }
fss_ipt_exec() {
    local cmd="$1"
    [ "$2" = "-t" ] || { block fss_ipt_exec; return 1; }
    shift 2
    append_if_not_exists_with_cmd "$cmd" "$@"
}
FSS_NODE_READONLY=1
ss_basic_shunt_rule_backend=text
"""

_PROBE = r"""
# Capture complete startup rule order for each family. No iptables executable
# is installed here. Hooks and policy routing are assumed available.
fss_ipt_init_mode_chains 4 3333 || exit 61
fss_ipt_init_mode_chains 6 3333 || exit 62
lan_access_control || exit 63
apply_quic_block || exit 64
append_default_acl4 || exit 65
resolve_ipv6_default_acl || exit 66
ipv6_ports="$IPV6_ACL_DEFAULT_PORTS"
[ "$ipv6_ports" != all ] || ipv6_ports=""
append_client_acl6 || exit 67

describe_acl() {
    local mode="$1" index="$2" ports udp quic
    ports=$(resolve_acl_ports "$3" "$mode")
    udp=$(get_acl_udp_flag "$index" "$mode")
    quic=$(get_acl_quic_flag "$index" "$mode" "$udp")
    printf '%s\t%s\t%s\t%s\t%s\n' "${index:-default}" "$mode" "$ports" "$udp" "$quic"
}
describe_acl "$IPV6_ACL_DEFAULT_MODE" "" "$(resolve_acl_default_ports_raw)"
if [ -n "$acl_nu" ]; then
    [ "$acl_nu" = 1 ] || exit 68
    describe_acl "$ss_acl_mode_1" 1 "$ss_acl_port_1"
    printf 'source4\t%s\n' "$(get_acl_source_rule4 1 || :)"
    printf 'source6\t%s\n' "$(get_acl_source_rule6 1 || :)"
fi
printf 'ingress\t%s\n' "$(get_shunt_ingress_mode)"
printf 'current\t%s\n' "$(fss_shunt_get_current_node_id)"
printf 'fallback\t%s\n' "$(fss_shunt_target_outbound_tag "$(fss_shunt_get_effective_default_target)")"

# Fixture adapter for one custom exact-domain rule. Keep the original
# identity resolution, domain tokenization and Xray route emitter.
FSS_SHUNT_RUNTIME_ACTIVE_FILE=/active
: >/active
: >/probe.ips
: >/probe.geoips
fss_shunt_rules_json_resolved | jq -r '.[] | select(.enabled=="1") |
  [.id,.target_node_id,.custom_b64] | join(" ")' |
while read -r id target custom; do
    [ "$id" = probe ] || exit 69
    fss_b64_decode "$custom" | fss_shunt_custom_domain_to_tokens >/probe.domains || exit 70
    printf '%s|%s|/probe.domains|custom||\n' "$id" "$target" >/active
done
printf 'route\t%s\n' "$(fss_shunt_emit_routing_rules_json)"
if [ -s /neighbors ]; then printf 'lookup\tyes\n'; fi
"""


def _inputs(case):
    data = dict(case["dbus"])
    rules = []
    for rule in case.get("rules", []):
        item = rule.copy()
        item["custom_b64"] = base64.b64encode(item.pop("text").encode()).decode()
        rules.append(item)
    data["ss_basic_shunt_rules"] = base64.b64encode(json.dumps(rules).encode()).decode()
    if any(not re.fullmatch(r"ss_(?:acl|basic)_[a-z0-9_]+", key) for key in data):
        raise ValueError("invalid DBus key")
    reads = "fixture_read() { case \"$1\" in\n"
    listing = "fixture_list() {\n:\n"
    for key, value in data.items():
        reads += "{} ) printf '%s' {} ;;\n".format(key, shlex.quote(value))
        if key.startswith("ss_acl_mode_"):
            listing += "printf '%s\\n' {}\n".format(shlex.quote(key + "=" + value))
    data.update(PATH="/bin", LC_ALL="C", udp_capable="1" if case.get("udp_capable", True) else "0")
    return data, reads + "*) return 0 ;; esac\n}\n" + listing + "}\n"


def _protected(root):
    # Only the disposable rule emitter outputs and audit sinks may change.
    allowed = {"audit", "neighbors", "dev/null", "active", "probe.domains",
               "probe.ips", "probe.geoips"}
    state = {}
    for path in root.rglob("*"):
        name = path.relative_to(root).as_posix()
        if name in allowed and not path.is_symlink() and path.is_file():
            continue
        info = path.lstat()
        state[name] = (info.st_ino, info.st_mode, info.st_size, info.st_mtime_ns, info.st_ctime_ns)
    return state


def _invoke(command, root, script, env, check_write=True):
    before = _protected(root)
    proc = subprocess.run(command, cwd=root, env=env, input=_STUBS + script, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=15)
    if before != _protected(root):
        raise RuntimeError("unexpected write in legacy sandbox")
    log = (root / "audit").read_text().splitlines()
    if log and check_write:
        raise RuntimeError("forbidden fixture side effects: " + ", ".join(log))
    if proc.returncode or proc.stderr:
        raise RuntimeError("legacy fixture rc={}: {}".format(proc.returncode, proc.stderr[:500]))
    return proc.stdout, log


def _matches(rule, q):
    # Interpret only selectors emitted for these cases. Unknown options must
    # never silently turn a selective rule into a catch-all.
    tokens = iter(rule)
    for flag in tokens:
        arg = next(tokens)
        if flag in ("-g", "-j"):
            return True
        if flag == "-m" and arg in ("mac", "multiport", "set"):
            continue
        if flag == "-p":
            hit = q["network"] == arg
        elif flag == "-s":
            hit = ipaddress.ip_address(q["ip"]) in ipaddress.ip_network(arg, strict=False)
        elif flag == "--mac-source":
            hit = q["mac"].lower() == arg.lower()
        elif flag == "--match-set" and next(tokens) == "dst":
            hit = arg in q["sets"]
        elif flag == "--dport":
            hit = any(int(p.split(":")[0]) <= q["port"] <= int(p.split(":")[-1])
                      for p in arg.split(","))
        else:
            raise ValueError("unhandled match " + flag)
        if not hit:
            return False
    raise ValueError("missing verdict")


def _observe(output, case):
    query = case["query"]
    family = query["family"]
    command = {4: "iptables", 6: "ip6tables"}[family]
    root = {4: "SHADOWSOCKS", 6: "SHADOWSOCKS6"}[family]
    chains, meta = {}, {}
    for line in output.splitlines():
        name, value = line.split("\t", 1)
        if name != "chain":
            meta[name] = value
            continue
        cmd, table, op, chain, *args = value.split()
        if cmd == command and chain != "SHADOWSOCKS_EXT":
            if op != "-A":
                raise ValueError("unsupported rule operation " + op)
            chains.setdefault((table, chain), []).append(args)
    # Follow the actual -g/-j targets, including implicit end-of-chain RETURN.
    # In this fixture the only -j to a subchain is the final default branch.
    def visit(table):
        selected, chain = "default", root
        for _ in range(3):
            rows = chains[table, chain]
            for row in rows:
                if not _matches(row, query):
                    continue
                if chain == root and ("-s" in row or "--mac-source" in row):
                    selected = "1"
                op = row.index("-g" if "-g" in row else "-j")
                action = row[op + 1]
                if action in ("REDIRECT", "TPROXY", "RETURN", "REJECT"):
                    return selected, chain, action, row
                chain = action
                break
            else:
                return selected, chain, "FALLTHROUGH", []
        raise ValueError("unexpected chain nesting")

    if query["network"] == "tcp":
        selected, chain, action, row = visit("nat")
    else:
        selected, chain, action, row = visit("mangle")
        if query["port"] == 443 and action in ("RETURN", "FALLTHROUGH"):
            selected, chain, action, row = visit("filter")
    mode, ports, udp, quic = meta[selected].split("\t")
    inbound = rule_id = port = None
    outbound = "reject" if action == "REJECT" else "direct"
    if action in ("REDIRECT", "TPROXY"):
        port = int(row[row.index("--on-port" if action == "TPROXY" else "--to-ports") + 1])
        shunt = case["dbus"]["ss_basic_mode"] == "7"
        inbound = "tproxy-in" if shunt else "redir-in"
        rule_id = "fss_default"
        outbound = meta["fallback"] if shunt else "proxy" + meta["current"]
        if shunt and meta["route"]:
            route = json.loads(meta["route"])
            if "full:" + query["domain"] in route["domain"]:
                rule_id = route["ruleTag"]
                outbound = route["outboundTag"]
    return {
        "device_id": "acl_1" if selected == "1" else "default",
        "source4": meta.get("source4") or None, "source6": meta.get("source6") or None,
        "default_mode": int(meta["default"].split("\t")[0]),
        "mode": int(mode), "ports": ports, "udp": udp == "1", "quic": quic == "1",
        "shunt_ingress": int(meta["ingress"]), "chain": chain, "terminal": action,
        "inbound": inbound, "inbound_port": port,
        "rule_id": rule_id, "logical_rule_id": "probe" if rule_id == "fss_probe_domain" else rule_id,
        "outbound": outbound, "needs_dynamic_evidence": meta.get("lookup") == "yes",
    }


def run(sources, work):
    """Return observed outcomes only. The parent verifies frozen expected data."""
    cases = json.loads(CASES.read_text(encoding="utf-8"))
    functions = _extract(sources)
    results = {}
    guard_checks.clear()
    with tempfile.TemporaryDirectory(prefix="legacy-", dir=str(work)) as tmp:
        root = Path(tmp).resolve()
        command = _sandbox(root)
        test = """
        (dbus set bogus=1 >/dev/null 2>&1 || :)
        r=$(dbus remove bogus 2>/dev/null || :)
        (iptables -L || :); (curl unused || :)
        """
        _, audit = _invoke(command, root, test, {"PATH": "/bin", "LC_ALL": "C"}, False)
        if audit != ["dbus set", "dbus remove", "iptables", "curl"]:
            raise RuntimeError("legacy write trap self-test failed: " + repr(audit))
        guard_checks.extend(audit)
        for case in cases:
            env, fixture = _inputs(case)
            try:
                output, _ = _invoke(command, root, functions + fixture + _PROBE, env)
                results[case["id"]] = _observe(output, case)
            except Exception as exc:
                raise RuntimeError(case["id"] + ": " + str(exc)) from exc
    return results
