# fancyss HND LTS 借鉴评估

2026-12-06 对照本地准备发版的 `3.0@0aa3492`（3.5.30）与 astralmagic 的默认分支 `lts@886a4f1`（3.6.7）。共同祖先为 `b19e82c`。LTS 的 `v3.6.7` 标签后还有 5 次规则刷新。其预编译发布范围是 HND 和 HND v8。以下排序综合用户影响、本地现有能力、移植范围和能否单独验收。分流用例在 Ubuntu 临时目录运行，其余按固定提交的代码、测试与分发数据核对。[LTS 源码快照][tree] · [版本记录][changes] · [本地维护清单](../todo/fancyss-maintenance-checklist.md)

**建议第一项处理多规则代理域名汇总。** 当前候选分支可以离线复现错误，修复范围小，也能直接补充正在准备的发布回归。新功能中，优先考虑按改动类型局部重载。链式代理和逐规则 IPv6 出口适合独立开发、分开验收。

## 按推荐程度排序

| 优先级 | 借鉴项 | 本地差异和用户收益 | 建议采用方式与验收点 |
|---|---|---|---|
| 1 · 优先修复 | 多条分流规则的代理域名汇总 | 本地每条规则复用并清空同一个代理域名临时文件。触发规则数量裁剪时，重建又会纳入直连、拒绝目标。结果会影响后续 DNS 黑名单输入。下表有两组对照。 | 每条规则使用独立输出，仅合并有效代理目标。裁剪后从保留规则重建。用两条代理、一条直连、一条拒绝验证普通、裁剪和热重载路径。[LTS 汇总代码][merge] · [本地实现](../../fancyss/scripts/ss_node_shunt.sh) |
| 2 · 优先审查 | 管理入口收紧操作权限 | 本地打包并运行 WebSocket 管理脚本。LTS 在入口增加来源约束、收窄可调用操作，也补了页面输出和备份处理的防御性检查。 | 先逐项列出现有 UI 所需操作，按操作校验参数，并核对 HTTP 回退与 WebSocket 的权限一致性。LTS 仍有按脚本名模式兼容的分支，LAN 来源也不足以代替管理会话授权。[LTS 管理入口][ws] · [本地入口](../../fancyss/ss/websocket) |
| 3 · 优先移植 | 插件和 Xray 在线更新防降级、校验证书 | 本地插件按“版本不同”进入更新，Xray 有主动降级分支。候选版遇到滞后的在线清单时可能退回旧版。 | 常规更新只接受更高版本，显式离线回退继续可用。Xray 分开核对版本号、提交后缀和产物摘要。对同版本不同构建单独定义策略。覆盖旧 CA 固件上的 HTTPS 下载。[LTS 插件更新][update] · [Xray 比较][xray] · [本地更新器](../../fancyss/scripts/ss_update.sh) |
| 4 · 优先移植 | 规则整批校验和失败回滚 | 本地逐份替换正文和清单，后续某份失败时可能混用新旧规则。LTS 先暂存所选文件，再备份、替换和更新清单。 | 保留本地广告表随包及在线更新、插件停用时仅更新文件的行为。验收中途下载失败、提交阶段空间不足、两个更新同时触发。LTS 的多文件依次替换与出错回滚还需要单测断电恢复。[LTS 更新脚本][rules] · [本地更新脚本](../../fancyss/scripts/ss_rule_update.sh) |
| 5 · 优先用于发版 | 可复现打包、旧内核 CI | LTS 在 GNU tar 路径统一顺序、时间戳和所有者，用 `gzip -n` 生成包。CI 核对包清单与包内文件，另以 QEMU 和缺失系统调用的模拟环境检查 Zig 工具。本地已有 SHA256 和实机记录，以及可复用的回归脚本。 | 固定同一源码与规则快照，两次干净构建对比哈希。将检查扩展到七平台 full/lite 及现有 debug 包。QEMU 作快速回归，保留 HND 4.1 和 QCA 实机验收。[打包][build] · [发布检查][ci] · [旧内核检查][zigci] · [本地测试](../../scripts/tests) |
| 6 · 高 | 精简 BusyBox、监听端口归属 | 本地启动检测依赖 `netstat -nlp` 的进程名。身份校验路径在缺 `cksum` 时采用截短 MD5。LTS 可按监听 socket inode 匹配 PID，并为旧 shell 提供与原身份算法兼容的计算。 | 做成共用检测函数。覆盖监听属于其它进程、IPv4/IPv6、缺 applet。用同一节点核对 Shell 与 node-tool 的身份及主备引用。[端口归属][port] · [BusyBox 用例][busy] · [本地启动检测](../../fancyss/scripts/ss_base.sh) |
| 7 · 高 | 活动 WAN、禁 ping 启动和重拨恢复 | 本地主启动仍有直接读取 `wan0_dns`、`wan0_ipaddr` 的路径。LTS 根据活动接口选择公网地址和 ISP DNS，在 ICMP 不通时走该接口做 HTTP 探测，还为 NAT 重载和 USB2JFFS 挂载补齐运行上下文。 | [RT-AX89X 已验收活动 WAN、探测和重拨恢复](active-wan-rt-ax89x-20261206.md)。受控第二出口覆盖线路切换，仍可补测双运营商实线、USB 拨号及 post-mount 幂等启动。[WAN 选择][wan] · [探测用例][probe] · [重拨用例][dual] |
| 8 · 高 | 故障切换成功后保存主备，失败退避 | 本地有先写入当前、备用 ID 再异步重启的路径。LTS 在恢复运行后才提交节点状态，并对连续失败加锁、退避。 | 先做“切换成功后写库”。重启期间保留阻断（Fail-Closed）作为单独策略验收，确保管理入口、直连 ACL、IPv4/IPv6 和用户手动停用行为可预期。[切换实现][switch] · [退避逻辑][backoff] · [本地切换](../../fancyss/scripts/ss_status_main.sh) |
| 9 · 高，分期 | 按改动类型局部重载、动态增加 Xray 出站 | 本地已有 Xray 分流热更新。遇到运行中尚未加载的目标会要求完整重建。LTS 把保存、定时任务、ACL、防火墙、DNS 等改动分流处理，并可通过 Xray API 增加出站。 | 先落地容易隔离的配置项，再做出站热添加。验证查询或改定时任务不打断连接、增加目标后 DNS 同步、失败能恢复旧状态。[分类用例][reload] · [出站热添加][hot] · [本地热更新](../../fancyss/scripts/ss_shunt_hot_reload.sh) |
| 10 · 高，专项 | 减少状态查询和 ACL 的 DBus 写入 | 本地已修复订阅原样更新的节点写放大。状态页轮询、公共脚本加载、ACL 的 MAC 补全属于另外的写入路径。LTS 将只读场景和持久化操作区分开。 | 复用既有 DBus 计量方法，对空闲、打开状态页、读取 ACL 分别统计 SET 和 `ksdb/log` 增量，确认必要的首次学习仍能保存。[LTS 回归项][p2] · [本地订阅写放大验收](skipd-subscription-fix-20261205.md) |
| 11 · 中，优先考虑的新协议配置 | Xray 前置代理、Clash `dialer-proxy` | LTS 支持节点绑定前置、按分流分支覆盖、订阅更新后按身份重绑，且把依赖带到测速和故障切换。本地普通节点表单和 Clash 导入尚未贯通该功能。 | 先支持一个前置节点，验收同域多账号、前置删除或换 ID、循环引用、单测与批测。再考虑多跳和逐规则覆盖，继续使用本地新版 sub-tool/node-tool。[绑定实现][chain] · [链路与导入用例][chaintest] |
| 12 · 中，单独立项 | 全局及逐规则 IPv6 出口 | 主线已经有 A/AAAA 和 IPv6 ipset 分流。LTS 增加跟随、独立出口、拦截回落 IPv4、直连等选择，并维护规则专属出口和兜底。 | 先验证全局策略和 DNS 的一致性，再开放逐规则覆盖。用 GS7 验证完整 IPv6 转发，用 RT-AX89X 验证固件能力不足时的回退。保留显式 DIRECT/REJECT。[IPv6 测试][v6] · [本地实测边界](dns-ipset-20261205.md) |
| 13 · 中，按需拆分 | 游戏和 AI 细分类、规则自动化 | 两份预设清单实数为本地 32、LTS 40。多出的 8 项为 `claude`、`gemini`、`ai-other`、`steam`、`nintendo`、`xbox`、`playstation`、`games-other`。LTS 还有每日生成规则、同步包内副本及验证的流程。 | 先做常用平台分类，保留已有预设 ID 和手工条目，核对文本、DAT 与前端计数。AWS 中国 28 个补充网段已被本地 IPv4 集完整覆盖，可用作防退化样本。多源 GFWList 与第三方公共服务域名需检查误分流和异常增删。[预设][presets] · [规则工作流][rulesci] · [AWS 样本][aws] |
| 14 · 中低 | SmartDNS 组件更新与候选版本筛选 | LTS 固定至 Release48.5，含包内版本和运行检查。本地版本目录为 v47.1。本地另有专属 DNS 冷启动首查修复。 | 独立评估组件，测试单订阅、多订阅、关闭专属 DNS 和冷启动首查，再做多架构替换。[LTS 版本清单][smart] · [本地 DNS 基线](airport-dns-refresh-33902.md) |
| 15 · 可选 | WebRTC 常见端口处理 | LTS 提供常见 STUN/TURN 端口或更广的 UDP 范围，可拦截或经节点转发。广泛限制 UDP 会影响游戏、QUIC 和通话，端口匹配也无法覆盖所有 WebRTC 路径。 | 若有明确需求，默认关闭，界面写明处理范围。用浏览器通话、游戏和 IPv6 分别验证。[LTS 功能用例][webrtc] |

## 分流对照的实际输出

从两边相应提交取 `fss_shunt_prepare_runtime`、域名生成和重建函数。在临时目录提供四条自定义域名规则，顺序为 `a.example → 节点 24`、`b.example → 节点 34`、`local.example → DIRECT`、`deny.example → REJECT`。节点查询和固件环境用固定输入代替。对照读取生成的“应交给代理 DNS 的域名”文件，未联系设备或改变防火墙。

| 条件 | 本地 3.0 实际输出 | LTS 实际输出 | 正确集合 |
|---|---|---|---|
| 使用正常规则上限 16 | `deny.example` | `a.example`、`b.example` | 两个代理域名 |
| 临时把上限设为 3，触发裁剪重建 | `a.example`、`b.example`、`local.example` | `a.example`、`b.example` | 两个代理域名 |

第一种情况丢了两条代理域名。第二种情况多收了一条直连域名。实机验收应进一步核对 ChinaDNS-NG、SmartDNS 和活动分流规则的实际命中。[LTS 重建实现][rebuild] · [LTS 回归用例][mergetest]

后续已修复排名第 1 项，并在 RT-AX89X 验证两种 DNS 后端和透明分流。[修复与实测](shunt-domain-merge-20261206.md)

排名第 2 项已完成插件管理入口的修改和 RT-AX89X 验收。固件通用 API 以及历史静态文件的访问控制由软件中心维护。[操作清单与实测](admin-entry-20261206.md)

排名第 3 项已完成，两种更新器均在 RT-AX89X 验证了版本判断、HTTPS 与 SHA-256 校验以及下载失败后的状态。[在线更新验收](online-update-rt-ax89x-20261206.md)

排名第 4 项已完成。RT-AX89X 实测了规则整批切换、真实空间不足回滚、并发互斥和启用后的运行态命中。[规则整批验收](rules-batch-rt-ax89x-20261206.md)

排名第 5 项已完成。七平台 21 个包和在线更新清单双构建一致；2.6.36 整机模拟及 HND、QCA 实机验证了包内 Zig 工具。[可复现打包与旧内核验收](repro-packages-20261206.md)

排名第 6 项已完成。RT-AX68U 和 RT-AX89X 验证了四种监听类型、端口被占用、无 cksum 的身份对齐与引用恢复。[BusyBox 实测](busybox-ports-identity-20261206.md)

排名第 8 项的主备延迟写入与失败退避已在 RT-AX89X 验收。重启期间阻断流量（Fail-Closed）仍作为独立策略评估。[故障切换实测](failover-switch-rt-ax89x-20261206.md)

排名第 9 项已完成定时任务与访问控制的局部应用、Xray 出站热添加及失败回滚。RT-AX89X 已验证页面保存、DNS 应答、新连接实际出口与原连接连续性。[局部应用实测](partial-apply-rt-ax89x-20261206.md) · [动态出站实测](shunt-outbound-rt-ax89x-20261206.md)

排名第 10 项已在 RT-AX89X 验证。空闲、状态页轮询、网页及 Shell 读取已保存的 ACL 都是零写入。8 个读取者并发首次学习同一 MAC 只写一次。[DBus 与 JFFS 对照](status-acl-writes-rt-ax89x-20261207.md)

## 已有成果与发布边界

- 本地已有 TUIC 2.1.0、NaïveProxy 154、同提交 Xray 核心、XDRIVE 表单和 Zig AnyTLS 0.1.8 多平台及小时级验证。LTS 的 TUIC 1.8.11、可选 Go AnyTLS、子模块来源和 HND 专用发布矩阵均不适合整体替换本地方案。[本地 TUIC](tuic-upgrade-20261204.md) · [AnyTLS 长测](anytls-hour-rt-ax68u-20261206.md) · [LTS 版本记录][changes]
- DHCP hosts、嵌套挂载空间判断、专属 DNS、TUF-BE6500 别名、订阅 UA、本地 Clash YAML 导入已有本地修复和实机记录。适合挑补漏用例，例如特殊 UA 或首次同步状态。继续沿用本地 YAML 导入为本地节点、重复项跳过的语义。[本地维护清单](../todo/fancyss-maintenance-checklist.md) · [LTS 回归用例][p1]
- 规则更新要保留用户已经选定的广告表分发方式和停用状态。LTS 的在线批处理列表省略广告表，重启判断使用测试跳过标记。本地更新器会检查插件是否启用。移植时应分别覆盖这两个场景。[LTS 更新脚本][rules] · [本地规则验收](rules-ng-refresh-20261204.md)

[tree]: https://github.com/astralmagic/fancyss_hnd_LTS/tree/886a4f1fe711ada576008e18a37add121bce2267
[changes]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/Changelog.txt
[merge]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_node_shunt.sh#L1534-L1545
[rebuild]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_node_shunt.sh#L1341-L1364
[mergetest]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_fail_closed_failover.py
[ws]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/ss/websocket
[update]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_update.sh
[xray]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_xray.sh#L74-L91
[rules]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_rule_update.sh
[build]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/build.sh#L619-L655
[ci]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/.github/workflows/build-release.yml
[zigci]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/.github/workflows/build-zig-tools.yml
[port]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_base.sh#L1145-L1203
[busy]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_ax86u_shell_compat.py
[wan]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_base.sh#L754-L985
[probe]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_ipv4_startup_probe.py
[dual]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_dualwan_usb_compat.py
[switch]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/ss/ssconfig.sh#L10226-L10300
[backoff]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_status_main.sh
[reload]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_partial_reload.py
[hot]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_shunt_hot_reload.sh
[p2]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_p2_regressions.py
[chain]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/fancyss/scripts/ss_node_common.sh#L4988-L5035
[chaintest]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_chain_proxy.py
[v6]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_ipv6_outbound.py
[presets]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/rules_ng2/meta/presets.json
[rulesci]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/.github/workflows/update-rules.yml
[aws]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/rules_ng/chnroute_aws_cn.txt
[smart]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/binaries/smartdns/latest.txt
[webrtc]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_webrtc_block.py
[p1]: https://github.com/astralmagic/fancyss_hnd_LTS/blob/886a4f1fe711ada576008e18a37add121bce2267/tests/test_p1_regressions.py
