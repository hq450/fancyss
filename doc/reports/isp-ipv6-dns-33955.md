# 国内 DNS 组自动使用运营商 IPv6 DNS

2026-12-07 对 10 台路由器分别核对固件配置、租约字段、IPv6 默认路由、解析器文件和 dnsmasq 配置。只有 GS7 更改了 fancyss 配置并重拨。[需求 #33955](https://github.com/hq450/fancyss/issues/33955)

## 固件从哪里取得地址

在 GS7 固件源码 `6a6bc1ac322` 中，`rc/udhcpc.c` 的 odhcp6c 回调先读取 DHCPv6 提供的 `RDNSS`，缺少时读取路由通告的 `RA_DNS`，写入 `ipv6_get_dns`。开启自动获取时，`rc/wan.c` 再把这些值写进解析器配置。关闭自动获取时，固件另读用户填写的 `ipv6_dns1` 至 `ipv6_dns3`。支持逐 WAN 命名的固件通过 `shared/misc.c` 将 WAN1 的变量映射到 `ipv61_*`。

GS7 上，`wan0_dns` 和 PPP 的 resolv.conf 当时只有 IPv4；`/tmp/resolv.dnsmasq` 同时列出两个 IPv4 和两个 IPv6；`/tmp/resolv.conf` 指向本机。fancyss 启动后 dnsmasq 还会使用 `no-resolv`，将请求交给 `127.0.0.1#7913`。把系统 resolv.conf 用作国内组的上游来源可能引入本机回环。

| 实机 | 自动取得的 IPv6 DNS | 现场观察 |
| --- | ---: | --- |
| GS7、RT-AX86U home | 各 2 条 | 都使用 PPPoE，两台路由拿到了同一对递归服务器，主备顺序相反。 |
| TUF-BE6500 | 1 条 | WAN 接上级路由，收到的是上级通告的地址。当时无 IPv6 默认路由，只核对取值。 |
| RT-BE88U、RT-AX89X | 0 条 | 自动获取已开启，ppp0 上有 odhcp6c 和 IPv6 默认路由，采样时租约中无 DNS。 |
| RT-AX68U、TUF-BE3600_V2、TX-AX6000、ZenWiFi BD4、RT-AX86U office | 0 条 | IPv6 已关闭，其中 RT-AX68U 为 AiMesh 节点。 |

## 表单和回退

ChinaDNS-NG 的国内 UDP 上游、SmartDNS 的 chn 组都可选“运营商 IPv6 主用 DNS”和“运营商 IPv6 备用 DNS”。保存逻辑槽位，应用和 WAN 重拨时重新取值。已有的活动 WAN 主备、固定地址及默认勾选保持原语义。

优先读对应 WAN 的自动 IPv6 租约；同一 WAN 的自动 DNS 列表若含 IPv6，也参与去重。未指定接口的链路本地地址、回环、多播和 IPv4 映射地址不进入这两个槽位。只有一个地址时，备用复用主用；两个都缺失时，暂用对应的普通 WAN DNS 槽位，仍为空时沿用插件的公共 DNS 兜底。ChinaDNS-NG 和 SmartDNS 的运营商下拉选项只展示当前取到的地址。已保存的槽位遇到租约暂缺时继续保留，运行时沿用上述兜底。

![GS7 上保存后回显的运营商 IPv6 主用 DNS](isp-ipv6-dns-gs7-33955.png)

RT-BE88U 和 RT-AX86U office 的三个 ChinaDNS-NG 国内 UDP 选择框及 SmartDNS 国内组都只显示两条已取得的 IPv4 DNS。GS7 同样四处均显示两条 IPv4 和两条 IPv6。用 full、lite 页面另外验证了单条 IPv6、租约丢失和恢复、请求失败及迟到响应，已选槽位保留。

![RT-BE88U 只有两条 IPv4 DNS 时的运营商列表](isp-dns-options-be88u.png)

## GS7 验证方法

用共享浏览器的“保存&应用”分别为 ChinaDNS-NG 选主用、SmartDNS 选备用，国内组仅启用这个上游，重新打开页面核对选择。测试期间在临时副本中关闭会强制使用 SmartDNS 的订阅专属规则，以便两种后端分别运行。

在国内白名单中加入测试用的通配域名后，每次通过 GS7 的 dnsmasq 查询一个全新名称的 A 记录，核对返回值、实际运行的后端、生成配置和 ppp0 上同一 DNS 事务的出站请求与回包。重拨由固件重新建立 PPPoE 会话，等待 WAN/NAT 回调和解析链路就绪。

| 最终 MTK full 包 | PPP 接口索引 | 重拨前与重拨后的实际上游 | 解析结果 |
| --- | --- | --- | --- |
| ChinaDNS-NG，主用 | 142 → 144 | `240e:56:4000:8000::69` | 两次均收到匹配事务 ID 的应答，返回 1 条 A 记录。 |
| SmartDNS，备用 | 144 → 146 | `240e:56:4000::218` | 两次均收到匹配事务 ID 的应答，返回 1 条 A 记录。 |

最终两轮重拨中，IPv4 WAN 先恢复，约 14 秒和 13 秒后才观测到 IPv6 DNS。两次租约的地址和顺序都与拨号前一致。一次在切换 DNS 后端期间提前发出的诊断查询仍触达两台服务器，当时目标后端尚未启动。表中结果均在目标进程、dnsmasq 本地转发和应用操作完成后采集。

`scripts/tests/active-wan.sh` 用可变的租约验证了 IPv4 和 IPv6 走不同 WAN、地址顺序与去重、单地址、空租约、关闭自动获取以及 SmartDNS 从 IPv4 回退恢复到新 IPv6 地址时的缓存更新。MTK full、lite 均构建并核对包内脚本，实机运行的是 full。

测完恢复 GS7 的原插件、订阅专属 DNS 配置、日志和运行模式。与测前快照逐键核对，插件 DBus 无差异，255 个节点及分流配置保留。持久 WAN 设置摘要一致，原代理和 DNS 状态探测均通过，临时挂载及测试进程已清理。

## 五台启用 IPv6 的路由器直接查询上游

12 月 7 日 21:22 起，在每台路由器上重新读取自动 DNS 租约，用固件的 `nslookup 域名 IPv6服务器地址` 分别查询 `www.qq.com` 和 `dns.alidns.com`。只统计应答名称下的 A、AAAA，排除输出开头的 DNS 服务器地址。两台没有租约 DNS 的设备用 GS7 的地址做单独的连通性对照。

| 路由器 | 查询服务器 | 本机结果 |
| --- | --- | --- |
| GS7 | 自动主用 `240e:56:4000:8000::69`、备用 `240e:56:4000::218` | 两个上游查询两个域名均成功，每次返回 2 个 IPv4 和 2 个 IPv6 地址。 |
| RT-AX86U home | 自动取得同一对服务器，主备顺序相反 | 四次查询均成功，每次返回 2 个 IPv4 和 2 个 IPv6 地址。 |
| TUF-BE6500 | 上级路由通告的 1 个 IPv6 地址 | 两个域名均超时。当时 IPv6 默认路由为空，内核查询到该服务器的路由返回 `Network unreachable`。 |
| RT-BE88U | 自动租约中无 DNS，手动指定 GS7 的两个地址做对照 | 四次查询均成功，每次返回 2 个 IPv4 和 2 个 IPv6 地址。 |
| RT-AX89X | 自动租约中无 DNS，同样指定 GS7 的两个地址做对照 | 四次查询在 22 秒观察窗口内均未返回。另用 dnsclient 分别请求 A、AAAA，两个地址均无应答。改用公共 IPv6 DNS `2400:3200::1`，nslookup 成功返回 `dns.alidns.com` 的两类地址。 |

查询上游能取得 AAAA，只说明该上游能够提供 IPv6 记录。仅开启 IPv4 代理时，代理域名仍需过滤 AAAA，否则终端连接返回的 IPv6 地址时可能绕过代理。直连域名可按自身策略保留 AAAA。以上查询均为只读操作，全程使用路由器原有配置。

在 GS7 已登录的管理页中，分别用新构建的 MTK full、lite 包内脚本和表单定义预览提示。点击 ChinaDNS-NG 三行中国 DNS、「过滤 AAAA 记录」、SmartDNS「选择 chn 组 DNS」和「开启 IPv6 代理」，确认提示实际显示。预览仅在测试浏览器标签页中生效。

![SmartDNS 国内组关于上游传输与代理域名 AAAA 的提示](isp-ipv6-dns-aaaa-hint.png)
