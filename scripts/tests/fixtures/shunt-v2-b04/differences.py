"""B04 kernel-only comparison against the 3.6.12 design, §§2 and 5.3.

Keep the old evaluated modes, source predicates, UDP port coupling and QUIC
flags. Change only first-source ownership and destination priority. A proxy
verdict means kernel interception, before any Xray rule or final outbound.
None means no demonstrated change of action within this model.
"""

import ipaddress
import re


_SOURCE = re.compile(
    r"(?:-s ([0-9.]+(?:/[0-9]+)?))?"
    r"(?: ?-m mac --mac-source ((?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}))?"
)
_ACTIONS = {"REDIRECT": "proxy", "TPROXY": "proxy", "RETURN": "direct",
            "FALLTHROUGH": "direct", "REJECT": "reject"}


def _first_source(report, query):
    """Only accept the selectors emitted by get_acl_source_rule{4,6}."""
    family = query["family"]
    for row in report["rows"]:
        source = row["source" + str(family)]
        if not source:
            continue
        match = _SOURCE.fullmatch(source)
        if not match:
            raise ValueError("unrecognized source")
        network, mac = match.groups()
        if network:
            ip = ipaddress.ip_address(query["ip"])
            if family != 4 or ip.version != 4:
                raise ValueError("incompatible source")
            if ip not in ipaddress.ip_network(network, strict=False):
                continue
        if mac:
            if not query.get("mac"):
                raise ValueError("missing MAC evidence")
            if query["mac"].lower() != mac.lower():
                continue
        return "acl_" + row["index"], row
    return "default", report["default"]


def _port_selected(ports, port):
    if ports == "all":
        return True
    selected = False
    for part in ports.split(","):
        if not re.fullmatch(r"[0-9]+(?::[0-9]+)?", part):
            raise ValueError("unrecognized multiport expression")
        bounds = part.split(":")
        low, high = int(bounds[0]), int(bounds[-1])
        if not 1 <= low <= high <= 65535:
            raise ValueError("invalid multiport range")
        selected |= low <= port <= high
    return selected


def compare(report, query, actual):
    """Describe a witnessed legacy action that the two policy changes alter."""
    family, network, port = query["family"], query["network"], query["port"]
    legacy = _ACTIONS.get(actual["terminal"])
    if family not in (4, 6) or network not in ("tcp", "udp") or not legacy:
        return None
    suffix = "6" if family == 6 else ""
    destinations = query["sets"]
    if "ignlist" + suffix in destinations:
        return None  # system exemptions precede both models
    try:
        owner, row = _first_source(report, query)
        selected = _port_selected(row["ports"], port)
    except (KeyError, ValueError):
        return None  # unsupported syntax or incomplete evidence

    mode = row["action_mode"]
    if mode == 7:
        mode = report["shunt_ingress"]
        if mode not in (2, 5):
            return None
    if mode not in (1, 2, 3, 5, 6):
        return None  # mode 0 already terminates both versions

    def changed(reason, planned):
        if planned == legacy:
            return None
        return {"reason": reason, "legacy_action": legacy, "planned_action": planned,
                "legacy_device": actual["device_id"], "planned_device": owner}

    # UDP 443 blocking precedes port selection, including with UDP disabled.
    # Otherwise a port miss could previously reach a later source or default.
    udp443 = network == "udp" and port == 443
    block = udp443 and row["quic"]
    if not block and not selected:
        if (owner == "default" or owner == actual["device_id"] or
                (network == "udp" and not row["udp"])):
            return None
        reason = "udp443_fallthrough" if udp443 else network + "_port_fallthrough"
        return changed(reason, "direct")
    if owner != actual["device_id"] or (network == "udp" and not block and not row["udp"]):
        return None

    # For the old CHN/GAM/SHU2 and HOM chains, black preceded white.
    # The old HOM chain also tested black before GFWList.
    white = "white_list" + suffix in destinations
    black = "black_list" + suffix in destinations
    gfw = "gfwlist" + suffix in destinations
    if black and white and mode in (2, 3, 6):
        return changed("white_before_black", "direct")
    if mode == 6 and gfw and black:
        return changed("home_gfw_before_black", "direct")
    # HOM mangle and filter already have explicit TPROXY and REJECT tails.
    # Only the old TCP chain falls through on a destination outside all sets.
    if (mode == 6 and network == "tcp" and not (black or white or gfw)
            and actual["chain"] == "SHADOWSOCKS" + suffix + "_HOM"
            and actual["terminal"] == "FALLTHROUGH"):
        return changed("home_tcp_tail", "proxy")
    return None


if __name__ == "__main__":
    # Run with python3 -B differences.py. No router, DBus or CLI is needed.
    mac = "02:00:00:00:00:0a"
    row = dict(index="2", action_mode=2, ports="80,1000:1002", udp=True, quic=False,
               source4="-s 192.0.2.0/24 -m mac --mac-source " + mac,
               source6="-m mac --mac-source " + mac)
    report = dict(rows=[row], default=dict(row, action_mode=6, ports="all"), shunt_ingress=2)
    packet = dict(family=4, ip="192.0.2.9", mac=mac.upper(), network="tcp", port=443, sets=[])
    later = dict(device_id="acl_10", chain="SHADOWSOCKS_GLO", terminal="REDIRECT")
    assert compare(report, packet, later)["reason"] == "tcp_port_fallthrough"
    assert compare(report, dict(packet, port=1002), later) is None
    udp = dict(packet, network="udp")
    later["terminal"] = "TPROXY"
    assert compare(report, udp, later)["reason"] == "udp443_fallthrough"
    assert compare(report, dict(udp, port=3478), later)["reason"] == "udp_port_fallthrough"
    row.update(quic=True, udp=False)
    deny = dict(device_id="acl_2", chain="SHADOWSOCKS6_CHN", terminal="REJECT")
    v6 = dict(udp, family=6, ip="2001:db8::9", sets=["black_list6", "white_list6"])
    assert compare(report, v6, deny)["reason"] == "white_before_black"
    assert compare(report, dict(v6, sets=["black_list", "white_list"]), deny) is None
    home = dict(device_id="default", chain="SHADOWSOCKS_HOM", terminal="FALLTHROUGH")
    miss = dict(packet, ip="198.51.100.9")
    assert compare(report, miss, home)["planned_action"] == "proxy"
    assert compare(report, dict(miss, network="udp"), dict(home, terminal="TPROXY")) is None
    assert compare(report, dict(miss, sets=["black_list", "gfwlist"]),
                   dict(home, terminal="REDIRECT"))["reason"] == "home_gfw_before_black"
