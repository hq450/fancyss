# fancyss 未来规划总览（3.6.x 后期 ~ 3.7.0 & 远期架构重构）

- **整理日期**：2026-12-14
- **适用基线**：`fancyss 3.6.5`（当前开发 `3.6.6`）
- **文档定位**：将分散在 `doc/todo/`、`doc/design/` 以及近期开发讨论中的未实施计划统一收口，按版本阶段与优先级归档，方便后续迭代随时查阅与拆解。

---

## 一、3.6.x 后期 ~ 3.7.0：分流能力演进

详细拆解见：[future_todo_shunt_evolution_3_7.md](./future_todo_shunt_evolution_3_7.md)

| 优先级 | 规划项 | 核心内容与目标 | 参考详文 |
| --- | --- | --- | --- |
| **P0** | **一键路由命中诊断工具** | 输入任意域名/IP 静态模拟 DNS 选路、`chnroute` 归属、命中的分流规则与最终出站；进阶支持按需开启 30 秒 Xray 实时连接命中查看 | [分流演进规划](./future_todo_shunt_evolution_3_7.md) |
| **P0** | **BT / PT 自动直连与端口/协议维度** | 一键开关利用 Xray `sniffing` 识别 `bittorrent` 自动直连防跑爆流量；自定义分流规则补充可选目标端口（`port`）与协议（`tcp`/`udp`） | [分流演进规划](./future_todo_shunt_evolution_3_7.md) |
| **P0** | **按局域网设备（源 IP / CIDR / MAC）分流** | 利用 Xray `routing.rules[].source`，支持客厅电视 / 游戏机 / NAS 等终端固定走指定节点，或与域名预设组合分流 | [分流演进规划](./future_todo_shunt_evolution_3_7.md) |
| **P1** | **多节点分流远端域名解析核查** | 核查 `mode=7` 下 `sniffing`（`destOverride` / `routeOnly`），确保跨区规则出站把嗅探域名交给目标节点远端解析，避免跨区 CDN 绕路 | [分流演进规划](./future_todo_shunt_evolution_3_7.md) |
| **P1** | **分流策略组（自动选优 / 故障切换）** | 允许分流规则绑定节点组（`fallback` / `leastPing`），底层对接 Xray `balancers` + `observatory` / `burstObservatory`（需先核查精简版 Xray 模块与 32 位内存占用） | [分流演进规划](./future_todo_shunt_evolution_3_7.md) |
| **P1** | **远程 Rule-Set 外部规则订阅** | 自定义分流预设支持填写外部规则 URL（纯列表 / Clash `.list` / `.yaml`）并随定时任务自动更新，扩展 Emby/小众游戏/自维护规则生态 | [分流演进规划](./future_todo_shunt_evolution_3_7.md) |
| **P1** | **智能分流（一键生成规则）** | 按节点地区/关键字自动归类节点池并一键生成推荐的分流规则组合，降低新手配置门槛 | [智能分流规划](./future_todo_smart_shunt.md) |
| **P2** | **分流入口模式细化分层** | 当前已落地「大陆白名单引流 / 全量引流」2 档；后续可按需细化宽松/严格白名单与按需引流边界 | [入口模式分层草案](./future_todo_shunt_ingress_modes.md) |

---

## 二、3.6.x 后期 ~ 3.7.0：工具链瘦身、订阅安全与前端体验

| 优先级 | 规划项 | 核心内容与目标 | 参考详文 |
| --- | --- | --- | --- |
| **P1** | **自研 Zig 工具多合一合并瘦身** | 将 `node-tool`、`sub-tool`、`webtest-tool`、`status-tool`、`geotool` 等按 BusyBox multi-call 方式从源码合并为单一多入口二进制（配合软链分发），共用 Zig stdlib 与基础代码进一步压缩安装包与 `/jffs` 占用（3.6.2 瘦身阶段已讨论暂缓，留待后续集中实施） | 3.6.2 瘦身评估（待独立立项） |
| **P1** | **外部 DNS 插件（AGH 等）协作接口预适配** | 不内置 AdGuard Home，通过「仅提供 `127.0.0.1:7913` 后端、不接管 `dnsmasq`」模式、`dnsmasq.postconf` 非破坏式共存、`/koolshare/ss/postscripts/P*` 生命周期钩子与 `/tmp/fancyss_dns.state` 状态契约，为极客玩家及未来软件中心 AGH/MosDNS/Unbound 插件提供标准低侵入对接能力 | [外部 DNS 协作规划](./future_todo_external_dns_interop.md) |
| **P2** | **节点列表按来源分 Tab** | 前端节点管理按「手动节点 / 各订阅机场」拆 Tab 浏览，提升数百节点时的管理效率 | [节点列表分 Tab](./future_todo_node_list_source_tabs.md) |
| **P2** | **虚拟节点全挂兜底指向备用虚拟节点（`fallback_mode: 'group'`）** | 针对「主节点/主订阅组优先 + 全挂后回退至按独立策略（如最低延迟/综合优选）调度的备用虚拟节点」场景（#34034）：后续重编定制版 Xray 核心时，可在 `Router.PickRoute` / `GetPrincipleTarget` 增加有界深度（如 `maxDepth=4`）的 `fallbackTag → bal_*` 级联解析（不改动既有 4 套调度器与双轨探活核心），配套在 `node-tool` 增加 `fallback_mode: "group"`、环路校验、递归激活备用组入共享 `burstObservatory` 探活池，以及单成员组配置外部兜底时保留探活能力 | [#34034](https://github.com/hq450/fancyss/issues/34034) |
| **P2** | **SSEP 订阅会话加密** | 面向订阅拉取链路的会话加密协议草案（当前仅规划，尚未实施） | [SSEP 落地计划](./future_todo_subscription_session_encryption.md) |

---

## 三、远期大版本重构（不背历史兼容包袱，如 4.0）

| 优先级 | 规划项 | 核心内容与目标 | 参考详文 |
| --- | --- | --- | --- |
| **长期架构** | **全协议统一「前端 JSON 表单 + 后端 Outbound JSON 直出」** | 推广 `XDRIVE`（`ss-xdrive.js`）已验证的解耦模式：节点底层统一存「轻量顶层索引（`engine`/`protocol`/`name`/`server`/`port`/`mode`）+ 原生 `outbound` JSON（去 Base64 外壳、裁剪默认值）」；协议字段增删改全部收口到前端声明式 JSON-Path 表单引擎，`node-tool` 与 Shell 脚本不再硬编码协议字段拼装模板、无需因协议小改频繁交叉编译 | [Outbound JSON 重构笔记](../design/node_outbound_json_refactor_note.md) |
| **长期架构** | **结合 Xray DNS 的启动链重构** | 在引入更完整 `xray dns` 能力时统一收敛 DNS 与启动链结构，进一步降低多进程耦合 | [Xray DNS 启动链重构](./future_todo_xray_dns_startup_refactor.md) |

---

## 四、明确暂不引入（Non-Goals）

- **FakeIP 模式**：在梅林路由器上容易出现重启/切模式后客户端残留 `198.18.x.x` 缓存断网、游戏联机 / P2P / STUN 兼容问题，且与现有 SmartDNS / ChinaDNS-NG 双引擎体系冲突。fancyss 继续坚持 **Real-IP + `chnlist` 纯 DNS + 纯 BGP `chnroute` + Xray `sniffing`** 的高稳定路线。
- **内置 AdGuard Home**：不将 AGH 等重型第三方 DNS 套件捆绑进 fancyss，改由外部插件/玩家按 [外部 DNS 协作规划](./future_todo_external_dns_interop.md) 通过标准后端端口与生命周期钩子对接。
- **虚拟节点任意多层嵌套（`members` 嵌套虚拟节点）**：Xray 的 `Balancer` 并非物理 `outbound.Handler`，支持任意嵌套需要重写四套调度器的聚合健康/延迟模型与双轨快轨状态耦合，并打破现有 Schema v2 成员结构与降级兼容，复杂度和风险远高于收益；高阶「主组优先 + 备用组独立选优」需求后续以低侵入的 `fallback_mode: 'group'` 方案替代评估（见上表 #34034）。

---

## 五、历史 `doc/todo/future_todo_*.md` 状态盘点

| 文档 | 当前状态 | 说明 |
| --- | --- | --- |
| [future_todo_shunt_evolution_3_7.md](./future_todo_shunt_evolution_3_7.md) | 待办（规划中） | 3.6.x 后期 ~ 3.7.0 分流演进主规划 |
| [future_todo_external_dns_interop.md](./future_todo_external_dns_interop.md) | 待办（规划中） | 外部 DNS 插件（AGH / MosDNS / Unbound）通用接口与协作契约 |
| [../design/node_outbound_json_refactor_note.md](../design/node_outbound_json_refactor_note.md) | 待办（远期大重构） | XDRIVE 式统一 Outbound JSON 节点数据模型重构笔记 |
| [future_todo_smart_shunt.md](./future_todo_smart_shunt.md) | 待办（规划中） | 一键智能生成分流规则 |
| [future_todo_shunt_ingress_modes.md](./future_todo_shunt_ingress_modes.md) | 部分落地 | 已落地大陆白名单引流与全量引流 2 档，其余分层待评估 |
| [future_todo_node_list_source_tabs.md](./future_todo_node_list_source_tabs.md) | 待办（规划中） | 节点列表按来源分 Tab |
| [future_todo_subscription_session_encryption.md](./future_todo_subscription_session_encryption.md) | 待办（规划中） | SSEP 订阅会话加密 |
| [future_todo_xray_dns_startup_refactor.md](./future_todo_xray_dns_startup_refactor.md) | 待办（远期） | 结合 Xray DNS 重构启动链 |
| [future_todo_remove_preresolve.md](./future_todo_remove_preresolve.md) | 已完成收口 | `3.6.3` 已补齐机场专属 DNS 分组 `ignlist` 写入、XDRIVE/Hysteria/WireGuard JSON 域名提取、分流模式 DNS 预启动并清理残留预解析空壳 |
| [future_todo_node_tool.md](./future_todo_node_tool.md) | 已基本落地 | `node-tool` 已演进至 v0.1.33，覆盖列表/分流/测速/缓存/链式校验/全协议域名提取 |
| [future_todo_node_identity.md](./future_todo_node_identity.md) | 已基本落地 | `schema2` + 节点身份与分流/链式引用对齐已上线 |
| [future_todo_status_tool_evolution.md](./future_todo_status_tool_evolution.md) | 已基本落地 | `status-tool` 已演进至 v0.1.6，覆盖国内外 IPv4/IPv6 探测 |
| [future_todo_zig_tools.md](./future_todo_zig_tools.md) | 已基本落地 | `geotool`/`xapi-tool`/`node-tool`/`sub-tool`/`webtest-tool`/`status-tool` 均已落地 |
| [future_todo_subscription_and_qrcode.md](./future_todo_subscription_and_qrcode.md) | 已基本落地 | 全协议订阅（含 Clash YAML / SOCKS5 / XDRIVE）与二维码分享已落地 |
