"""Independent 3.6.11 ACL packet expectations for B04.

The L cases keep B01's input and the three ACL observations verbatim. The K
cases describe explicit packets and expected final chains. Helpers only pack
the fixtures and spell out family-specific names. No production resolver,
packet walker or generated rules supply the expected values.

Like B01, these assertions start at the ACL chain, even when mangle would not
be hooked. A UDP 443 packet returned by mangle is observed at filter. Sets
and neighbors are synthetic evidence, never a claim about a live client.
"""
import json
from pathlib import Path


_LEGACY = Path(__file__).resolve().parents[1] / "shunt-v2/legacy-dbus/cases.json"
_IP = "192.0.2.9"
_OTHER = "192.0.2.12"
_MAC = "02:00:00:00:00:09"
_OTHER_MAC = "02:00:00:00:00:12"
_V4 = (4,)
_V6 = (6,)


def _defaults(main=7, mode="follow", *, fmt=2, ports="all", udp=1, quic=0, **extra):
    values = dict(ss_basic_mode=main, ss_acl_default_mode=mode, ss_acl_default_mode_format=fmt,
                  ss_acl_default_ports=ports, ss_acl_default_udp=udp, ss_acl_default_quic=quic)
    values.update(extra)
    return {key: str(value) for key, value in values.items() if value is not None}


def _row(index, mode, match, *, ip=None, mac=None, port="all", udp=1, quic=0):
    values = dict(mode=mode, match=match, ip=ip, mac=mac, port=port, udp=udp, quic=quic)
    return {"ss_acl_{}_{}".format(key, index): str(value)
            for key, value in values.items() if value is not None}


def _packets(device, chain, *, tcp=None, udp=None, port=3478, sets=(),
             families=(4, 6), ip=_IP, mac=_MAC):
    """One observed device/chain. Pass terminal verdicts explicitly per protocol."""
    packets = []
    for family in families:
        suffix = "6" if family == 6 else ""
        name = "SHADOWSOCKS" + suffix + ("_" + chain if chain else "")
        for network, terminal in (("tcp", tcp), ("udp", udp)):
            if terminal is None:
                continue
            packets.append(dict(
                family=family, ip="2001:db8:1::9" if family == 6 else ip, mac=mac,
                network=network, port=port, sets=[s + suffix for s in sets],
                expected=dict(device_id=device, chain=name, terminal=terminal),
            ))
    return packets


def _case(code, title, dbus, *groups, **context):
    return dict(id=code, title=title, dbus=dbus,
                queries=[q for group in groups for q in group], **context)


def _legacy_cases():
    for old in json.loads(_LEGACY.read_text(encoding="utf-8")):
        expected = {k: old["expected"][k] for k in ("device_id", "chain", "terminal")}
        context = {k: old[k] for k in ("udp_capable", "neighbors") if k in old}
        yield _case(old["id"], old["title"], old["dbus"],
                    [dict(old["query"], expected=expected)], **context)


def _source_cases():
    # DBus iteration order is deliberately 10, 2. Numeric order must win.
    yield _case("K01", "稀疏索引按数字排序，网段端口未命中继续匹配 MAC",
                {**_defaults(mode=0),
                 **_row(10, 5, "mac", mac=_MAC),
                 **_row(2, 2, "ip", ip="192.0.2.0/24", port="80,1000:1002")},
                *(_packets("acl_2", "CHN", tcp="REDIRECT", udp="TPROXY", port=p, families=_V4)
                  for p in (80, 1000, 1001, 1002)),
                *(_packets("acl_10", "GLO", tcp="REDIRECT", udp="TPROXY", port=p)
                  for p in (999, 1003)),
                _packets("acl_10", "GLO", tcp="REDIRECT", udp="TPROXY", port=80, families=_V6),
                _packets("default", "", tcp="RETURN", udp="RETURN", mac=_OTHER_MAC))

    yield _case("K02", "联合匹配在前，单 IP 和仅 MAC 分别承接部分命中",
                {**_defaults(mode=0),
                 **_row(1, 7, "ip_mac", ip=_IP, mac=_MAC),
                 **_row(2, 2, "ip", ip=_IP),
                 **_row(3, 5, "mac", mac=_MAC)},
                _packets("acl_1", "SHU", tcp="REDIRECT", udp="TPROXY", families=_V4),
                _packets("acl_2", "CHN", tcp="REDIRECT", udp="TPROXY", families=_V4, mac=_OTHER_MAC),
                _packets("acl_3", "GLO", tcp="REDIRECT", udp="TPROXY", ip=_OTHER),
                _packets("default", "", tcp="RETURN", udp="RETURN", ip=_OTHER, mac=_OTHER_MAC))

    yield _case("K03", "显式 IP 的已存 MAC 仅作提示，直连忽略端口且不接管 IPv6",
                {**_defaults(), **_row(1, 0, "ip", ip=_IP, mac=_MAC, port="22", quic=1)},
                _packets("acl_1", "", tcp="RETURN", udp="RETURN", port=443, families=_V4,
                         mac=_OTHER_MAC),
                _packets("default", "SHU", tcp="REDIRECT", udp="TPROXY", ip=_OTHER))

    yield _case("K04", "缺匹配方式的单 IP 无邻居时用 IP，IPv6 留给默认",
                {**_defaults(mode=0), **_row(1, 5, None, ip=_IP)},
                _packets("acl_1", "GLO", tcp="REDIRECT", udp="TPROXY", families=_V4),
                _packets("default", "", tcp="RETURN", udp="RETURN", ip=_OTHER),
                neighbors={})

    yield _case("K05", "缺匹配方式有已存 MAC 时只看 MAC，邻居变更不覆盖",
                {**_defaults(mode=0), **_row(1, 5, None, ip=_IP, mac=_MAC)},
                _packets("acl_1", "GLO", tcp="REDIRECT", udp="TPROXY", ip=_OTHER),
                _packets("default", "", tcp="RETURN", udp="RETURN", mac=_OTHER_MAC),
                neighbors={_IP: _OTHER_MAC})

    yield _case("K06", "缺匹配方式且只有 MAC 的行不完整，空表忽略默认 0",
                {**_defaults(mode=0), **_row(1, 5, None, mac=_MAC)},
                _packets("default", "SHU", tcp="REDIRECT", udp="TPROXY"))

    yield _case("K07", "缺匹配方式且有 CIDR 时保留网段，已存 MAC 对双栈均无效",
                {**_defaults(mode=0), **_row(1, 5, None, ip="192.0.2.8/30", mac=_MAC)},
                _packets("acl_1", "GLO", tcp="REDIRECT", udp="TPROXY", families=_V4, mac=_OTHER_MAC),
                _packets("default", "", tcp="RETURN", udp="RETURN", ip=_OTHER))

    yield _case("K08", "仅 MAC 方式有 IP 无可用邻居，行完整但两族没有设备规则",
                {**_defaults(mode=0), **_row(1, 5, "mac", ip=_IP)},
                _packets("default", "", tcp="RETURN", udp="RETURN"), neighbors={})

    for code, match in (("K09", "mac"), ("K10", None)):
        title = "仅 MAC" if match else "缺匹配方式"
        yield _case(code, title + "从邻居快照得到 MAC 后允许 IPv4 地址变化",
                    {**_defaults(mode=0), **_row(1, 5, match, ip=_IP)},
                    _packets("acl_1", "GLO", tcp="REDIRECT", udp="TPROXY", ip=_OTHER),
                    _packets("default", "", tcp="RETURN", udp="RETURN", mac=_OTHER_MAC),
                    neighbors={_IP: _MAC})

    yield _case("K11", "联合匹配通过邻居补齐 MAC，仍限原 IPv4 和原 MAC",
                {**_defaults(mode=0), **_row(1, 5, "ip_mac", ip=_IP)},
                _packets("acl_1", "GLO", tcp="REDIRECT", udp="TPROXY", families=_V4),
                _packets("default", "", tcp="RETURN", udp="RETURN", ip=_OTHER),
                _packets("default", "", tcp="RETURN", udp="RETURN", families=_V4, mac=_OTHER_MAC),
                neighbors={_IP: _MAC})

    yield _case("K12", "直连与游戏即使强制全端口，缺少端口字段仍不构成有效行",
                {**_defaults(mode=0), **_row(1, 0, "ip", ip=_IP, port=None),
                 **_row(2, 3, "mac", mac=_MAC, port=None)},
                _packets("default", "SHU", tcp="REDIRECT", udp="TPROXY"))


def _gate_cases():
    yield _case("K13", "跟随缺格式时忽略已存全端口与 UDP，应用五个旧端口",
                _defaults(main=1, fmt=None),
                *(_packets("default", "GFW", tcp="REDIRECT", port=p, sets=("gfwlist",))
                  for p in (22, 80, 443, 8080, 8443)),
                _packets("default", "", tcp="FALLTHROUGH", udp="RETURN", sets=("gfwlist",)),
                _packets("default", "", udp="RETURN", port=80, sets=("gfwlist",)),
                _packets("default", "GFW", udp="REJECT", port=443, sets=("gfwlist",)))

    yield _case("K14", "默认值 2 格式 2 跟随主模式，复数端口优先，UDP 同端口",
                _defaults(main=5, mode=2, ports="80", ss_acl_default_port="22"),
                _packets("default", "GLO", tcp="REDIRECT", udp="TPROXY", port=80),
                _packets("default", "", tcp="FALLTHROUGH", udp="FALLTHROUGH", port=22),
                _packets("default", "", tcp="FALLTHROUGH", udp="RETURN", port=443))

    yield _case("K15", "默认直连而空表仍用主模式，缺格式不覆盖 0 所附端口与 UDP",
                _defaults(main=5, mode=0, fmt=None, ports="22"),
                _packets("default", "GLO", tcp="REDIRECT", udp="TPROXY", port=22),
                _packets("default", "", tcp="FALLTHROUGH", udp="FALLTHROUGH", port=80))

    yield _case("K16", "格式 2 且未存两种端口键，GFW 采用 80 和 443",
                _defaults(main=1, ports=None),
                *(_packets("default", "GFW", tcp="REDIRECT", udp="TPROXY", port=p, sets=("router",))
                  for p in (80, 443)),
                _packets("default", "", tcp="FALLTHROUGH", udp="FALLTHROUGH", port=22,
                         sets=("router",)))

    yield _case("K17", "默认 UDP 缺键不继承 udpall，设备 UDP 和 QUIC 缺键继承全局",
                {**_defaults(main=5, udp=None, ss_basic_udpall=1, ss_basic_block_quic=0),
                 **_row(1, 2, "mac", mac=_MAC, udp=None, quic=None)},
                _packets("acl_1", "CHN", tcp="REDIRECT", udp="TPROXY", port=443),
                _packets("acl_1", "CHN", udp="TPROXY"),
                _packets("default", "", udp="RETURN", mac=_OTHER_MAC),
                _packets("default", "GLO", udp="REJECT", port=443, mac=_OTHER_MAC))

    yield _case("K18", "默认 UDP 和 QUIC 缺键，udpall 开启时仍关闭默认 UDP",
                _defaults(main=2, udp=None, quic=None, ss_basic_udpall=1, ss_basic_block_quic=0),
                _packets("default", "", udp="RETURN"),
                _packets("default", "CHN", udp="REJECT", port=443))

    yield _case("K19", "主模式 3 下设备模式 7 仅动作链回退，设备端口和 UDP 保持原值",
                {**_defaults(main=3, mode=0),
                 **_row(1, 7, "mac", mac=_MAC, port="80", udp=0, quic=0)},
                _packets("acl_1", "GAM", tcp="REDIRECT", port=80),
                _packets("acl_1", "", udp="RETURN", port=80),
                _packets("default", "", tcp="RETURN"),
                _packets("acl_1", "", udp="RETURN"),
                _packets("acl_1", "GAM", udp="REJECT", port=443))

    yield _case("K20", "主模式游戏且默认跟随，旧格式端口和 UDP 均由游戏模式覆盖",
                _defaults(main=3, fmt=None, ports="80", udp=0),
                _packets("default", "GAM", tcp="REDIRECT", udp="TPROXY", port=65535),
                _packets("default", "GAM", udp="TPROXY", port=443))

    yield _case("K21", "设备不屏蔽 QUIC 且未含 443，默认主机先在 mangle 接管",
                {**_defaults(main=5), **_row(1, 2, "mac", mac=_MAC, port="80")},
                _packets("acl_1", "CHN", tcp="REDIRECT", udp="TPROXY", port=80),
                _packets("default", "GLO", tcp="REDIRECT", udp="TPROXY", port=443))

    yield _case("K22", "设备屏蔽 QUIC 不受端口限制，非 443 仍可落到默认主机",
                {**_defaults(main=5), **_row(1, 2, "mac", mac=_MAC, port="80", quic=1)},
                _packets("acl_1", "CHN", udp="REJECT", port=443),
                _packets("acl_1", "CHN", udp="RETURN", port=443, sets=("chnroute",)),
                _packets("default", "GLO", tcp="REDIRECT", port=443),
                _packets("default", "GLO", udp="TPROXY"))

    yield _case("K23", "设备关闭 UDP 后对所有端口直连，443 强制走过滤",
                {**_defaults(main=5), **_row(1, 2, "mac", mac=_MAC, port="80", udp=0)},
                _packets("acl_1", "", udp="RETURN"),
                _packets("acl_1", "CHN", udp="REJECT", port=443),
                _packets("default", "GLO", tcp="REDIRECT"),
                _packets("default", "GLO", udp="TPROXY", mac=_OTHER_MAC))

    for code, title, node in (("K24", "NaïveProxy", dict(ss_basic_type=6)),
                              ("K25", "SS TLS 混淆", dict(ss_basic_type=0, ss_basic_ss_obfs="tls"))):
        yield _case(code, title + " 核心不支持 UDP，游戏设备与默认主机强制过滤 QUIC",
                    {**_defaults(main=2, **node), **_row(1, 3, "mac", mac=_MAC, port="80")},
                    _packets("acl_1", "GAM", tcp="REDIRECT"),
                    _packets("acl_1", "", udp="RETURN"),
                    _packets("acl_1", "GAM", udp="REJECT", port=443),
                    _packets("default", "", udp="RETURN", mac=_OTHER_MAC),
                    _packets("default", "CHN", udp="REJECT", port=443, mac=_OTHER_MAC),
                    udp_capable=False)

    yield _case("K26", "SS HTTP 混淆支持 UDP，默认未设 QUIC 仍过滤 443",
                _defaults(main=2, ss_basic_type=0, ss_basic_ss_obfs="http", quic=None,
                          ss_basic_block_quic=0),
                _packets("default", "CHN", udp="TPROXY"),
                _packets("default", "CHN", udp="REJECT", port=443))


def _mode_cases():
    # Each row freezes nat (TCP), mangle (ordinary UDP), then filter (UDP 443).
    # The same destination evidence is used for the three observations.
    overlap = [
        (("black_list", "white_list", "chnroute"), "REDIRECT", "TPROXY", "REJECT"),
        (("chnroute",), "RETURN", "RETURN", "RETURN"),
        (("white_list",), "RETURN", "RETURN", "RETURN"),
        ((), "REDIRECT", "TPROXY", "REJECT"),
    ]
    white_first = [
        (("black_list", "white_list"), "RETURN", "RETURN", "RETURN"),
        (("chnroute",), "REDIRECT", "TPROXY", "REJECT"),
        ((), "REDIRECT", "TPROXY", "REJECT"),
    ]
    modes = (
        ("K27", "GFW 先白后黑，未命中则到达链尾", 1, "GFW", {}, [
            (("black_list", "white_list"), "RETURN", "RETURN", "RETURN"),
            (("black_list",), "REDIRECT", "TPROXY", "REJECT"),
            (("gfwlist",), "REDIRECT", "TPROXY", "REJECT"),
            (("router",), "REDIRECT", "TPROXY", "REJECT"),
            ((), "FALLTHROUGH", "FALLTHROUGH", "FALLTHROUGH"),
        ]),
        ("K28", "大陆白名单先黑后白", 2, "CHN", {}, overlap),
        ("K29", "游戏先黑后白", 3, "GAM", {}, overlap),
        ("K30", "全局白名单优先", 5, "GLO", {}, white_first),
        ("K31", "回国先黑后白，TCP 链尾与 UDP 代理、过滤不同", 6, "HOM", {}, [
            (("black_list", "gfwlist"), "REDIRECT", "TPROXY", "REJECT"),
            (("black_list", "white_list", "gfwlist"), "REDIRECT", "TPROXY", "REJECT"),
            (("gfwlist",), "RETURN", "RETURN", "RETURN"),
            (("white_list",), "RETURN", "RETURN", "RETURN"),
            (("chnroute",), "FALLTHROUGH", "TPROXY", "REJECT"),
            ((), "FALLTHROUGH", "TPROXY", "REJECT"),
        ]),
        ("K32", "SHU 入口 2 先黑后白", 7, "SHU", dict(ss_basic_shunt_ingress_mode=2), overlap),
        ("K33", "SHU 入口 5 白名单优先", 7, "SHU", dict(ss_basic_shunt_ingress_mode=5), white_first),
    )
    for code, title, main, chain, settings, matrix in modes:
        queries = []
        for sets, tcp, udp, quic in matrix:
            queries += _packets("default", chain, tcp=tcp, udp=udp, sets=sets)
            queries += _packets("default", chain, udp=quic, port=443, sets=sets)
        yield _case(code, title, _defaults(main=main, quic=1, **settings), queries)


def _boundary_cases():
    yield _case("K34", "IPv4 /32 仍属网段，保留的 MAC 不触发 IPv6",
                {**_defaults(mode=0), **_row(2, 2, None, ip=_IP + "/32", mac=_MAC)},
                _packets("acl_2", "CHN", tcp="REDIRECT", udp="TPROXY", families=_V4, mac=_OTHER_MAC),
                _packets("default", "", tcp="RETURN", udp="RETURN", families=_V6))
    yield _case("K35", "旧脚本接受 /0，v2 不应把它当成合法设备网段",
                {**_defaults(mode=0), **_row(1, 5, "ip", ip="0.0.0.0/0")},
                _packets("acl_1", "GLO", tcp="REDIRECT", families=_V4),
                _packets("default", "", tcp="RETURN", families=_V6))
    yield _case("K36", "旧 MAC 格式检查会接受组播，迁移须标记",
                {**_defaults(mode=0), **_row(1, 2, "mac", mac="01:00:5E:00:00:01")},
                _packets("default", "", tcp="RETURN", udp="RETURN"))
    yield _case("K37", "设备 7 回退主 GFW，未命中子链不得继续匹配后续设备",
                {**_defaults(main=1), **_row(1, 7, "mac", mac=_MAC),
                 **_row(9, 5, "mac", mac=_MAC)},
                _packets("acl_1", "GFW", tcp="FALLTHROUGH", udp="FALLTHROUGH"),
                _packets("acl_1", "GFW", tcp="REDIRECT", udp="TPROXY", sets=("gfwlist",)))
    yield _case("K38", "设备 UDP 关闭且 QUIC 开启，国内放行、其余拒绝",
                {**_defaults(main=5), **_row(4, 2, "mac", mac=_MAC, udp=0, quic=1, port="80")},
                _packets("acl_4", "CHN", udp="RETURN", port=443, sets=("chnroute",)),
                _packets("acl_4", "CHN", udp="REJECT", port=443),
                _packets("acl_4", "", udp="RETURN", port=50000))
    yield _case("K39", "无 UDP 能力的游戏主模式，仅对照重挂时的原值",
                _defaults(main=3, ports="80", ss_basic_type=6),
                _packets("default", "GAM", tcp="REDIRECT"),
                _packets("default", "", udp="RETURN"),
                _packets("default", "GAM", udp="REJECT", port=443), udp_capable=False)
    yield _case("K40", "同一档案按完整启动已降为模式 2 的运行快照",
                _defaults(main=2, ports="80", ss_basic_type=6),
                _packets("default", "CHN", tcp="REDIRECT", port=80),
                _packets("default", "", tcp="FALLTHROUGH", udp="RETURN"),
                _packets("default", "CHN", udp="REJECT", port=443), udp_capable=False)
    yield _case("K41", "复数端口键为空，旧单数键接管，UDP443 的两张表命中不同设备",
                {**_defaults(main=5, ports="", ss_acl_default_port="443", quic=1),
                 **_row(4, 2, "mac", mac=_MAC, udp=1, quic=0, port="80")},
                _packets("acl_4", "", udp="RETURN", port=443),
                _packets("default", "GLO", udp="REJECT", port=443, mac=_OTHER_MAC),
                _packets("default", "GLO", tcp="REDIRECT", port=443))
    yield _case("K42", "未识别的旧匹配方式回到自动选择，显式 IP 不借用 MAC",
                {**_defaults(mode=0), **_row(1, 2, "unknown", ip=_IP, mac=_MAC),
                 **_row(2, 5, "ip", ip=_OTHER, mac=_OTHER_MAC)},
                _packets("acl_1", "CHN", tcp="REDIRECT", ip=_OTHER),
                _packets("default", "", tcp="RETURN", ip=_IP, mac=_OTHER_MAC))


    yield _case("K43", "MAC 方式误存 CIDR，原行仍完整但两族均不发规则",
                {**_defaults(mode=0), **_row(1, 5, "mac", ip="192.0.2.0/24", mac=_MAC)},
                _packets("default", "", tcp="RETURN", udp="RETURN"))
    yield _case("K44", "配对快照，CIDR 行旧 MAC 已清理并重读，默认 0 不再生效",
                {**_defaults(mode=0), **_row(1, 5, "mac", ip="192.0.2.0/24")},
                _packets("default", "SHU", tcp="REDIRECT", udp="TPROXY"))
    yield _case("K45", "与 K13 相同的旧数据，安装器补 format=2 后的快照",
                _defaults(main=1, fmt=2),
                _packets("default", "GFW", tcp="REDIRECT", udp="TPROXY", sets=("gfwlist",)),
                _packets("default", "GFW", udp="TPROXY", port=443, sets=("gfwlist",)))



def make_cases():
    """Return a fresh suite, including the original frozen L01 through L21."""
    return [*_legacy_cases(), *_source_cases(), *_gate_cases(), *_mode_cases(), *_boundary_cases()]
