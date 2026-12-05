# fancyss 四条 Codex 会话交接

接续开发从 Ubuntu 的 `/home/sadog/koolshare/fancyss` 开始。2026-12-01 核对时，当前分支为 `3.0`，代码基准为 `04d6e50`（本地领先 `origin/3.0` 一条，远端跟踪引用为 `b19e82c`），插件版本为 `3.5.30`。四条原会话均保留在 Ubuntu 上，需要复查历史决定时按下表 ID 定位。

当前最需要区分的是 **Xray 分流**和 **Xray DNS**。分流功能已进入 `3.0`，Xray DNS 新方案在独立的 `xray-dns` 分支 `3641d56`。两个分支的共同基点是 `7f3d37f`。`3.0` 后续的 `b19e82c` 和 `04d6e50` 涉及 Xray 二进制和测速配置，接手试验方案时要一并核对这些兼容性变化。

## 会话索引

| 原会话 ID | 时段（北京时间） | 问答轮次 | 工作范围 |
| --- | --- | ---: | --- |
| `019c1f09-61d7-7030-86fe-c8984e829b4f` | 2 月 2 日至 4 月 2 日 | 522 | IPv6、节点数据迁移、测速、分流规则与热更新 |
| `019d4ba6-297f-7723-a069-f79d0142c0f4` | 4 月 2 日至 4 月 14 日 | 583 | 订阅解析、节点身份、Zig 工具与启动和交互性能 |
| `019d8b7d-4d12-7301-be59-14b3338fa35f` | 4 月 14 日至 4 月 24 日 | 343 | `sadog's main work space`，订阅 profile、卡片、WebSocket 与分流交互 |
| `019dbd80-9d80-76a2-8fbd-89daf11c90dd` | 4 月 24 日至 5 月 21 日 | 242 | `fancyss project with gpt5.5`，3.5.16 至 3.5.30 收口及 Xray DNS 试验 |

时段按日志的请求和答复日期。问答轮次沿用会话清单的统计口径。下文的历史实测来自当时会话，只解释当时的结果。文中提交都可在本地 Git 查询。

## 1. IPv6、节点迁移、测速与分流

**已落地。** `63982b1`、`4038690` 扩展前端 ACL、IPv6 控制和运行时支持。`808cf90`、`e91f8fc` 将节点存储和订阅迁到 schema2，并调整 DNS 运行时。`c9495e8`、`6c58c8c` 把节点服务器域名解析和 `node_direct` 更新放到运行时。`3874acb`、`001b139`、`3f2ed27`、`a591fa4`、`4e26809` 修复测速最后一个节点遗漏、批量结果更新、任务竞态及缓存构建性能。当前入口是 [ss_webtest.sh](../../fancyss/scripts/ss_webtest.sh)、[ss_webtest_gen.sh](../../fancyss/scripts/ss_webtest_gen.sh) 和 [ss_node_shunt.sh](../../fancyss/scripts/ss_node_shunt.sh)。

**跨会话决定。** 定制规则的「保存」要立即写入 `ss_basic_shunt_custom_presets`，刷新后仍应可见。涉及正在使用的分流规则时，页面底部的「保存&应用」负责让运行态使用新配置。第 1 条会话末轮记录了 GS7 上的保存、刷新、选择和清理验证，第 2 条会话的 `5a589b0` 将持久化和无变化重启时保留 Xray 的修复提交到主线。

**接续事项。** 历史评审曾发现 GEOIP 映射和不同设备上的测速回退问题。其后已有 geodata、QCA 路由和缓存修复，接手时先按当前 [分流落地说明](../implementation/shunt-implementation-complete.md) 与 [热更新说明](../implementation/shunt-hot-reload-final.md) 重现，再判断是否仍有缺口。来源标签页与智能分流有独立待办，分别见 [节点按来源分 Tab](../todo/future_todo_node_list_source_tabs.md) 和 [智能分流规划](../todo/future_todo_smart_shunt.md)。

## 2. 订阅解析、节点身份与运行性能

**已落地。** `e8d0640`、`43cbe0f` 引入稳定节点身份和引用恢复。`21487c1`、`33f5e0a` 将节点 ID 复用、过滤和差异计算推进到 `sub-tool`，避免无变化订阅反复重写。`3f8d8fa`、`7748477` 把 `node-tool` 加进订阅链，按工具命令支持情况启用快路径。`5c9ac4d`、`0fc4501` 将分流和测速切到 JSON 缓存并退役持久化 node env 缓存。`df971fc`、`294938c` 把测速缓存和分组交给 `node-tool`。`4088290`、`db1ded6` 收口长任务日志与文件轮询。末轮提到还未提交的第二阶段轮询和 3.5.15 工作，已能在 `db1ded6` 与当前页面查到 `poll_text_file()`。

**关键决定。** 保持 schema2 的稳定身份，保留旧配置迁移、备份恢复和旧平台工具回退。配置、生成缓存与运行态分别核对。新一代分流产物成功切换之后再清理旧一代，详见 `29168c7`。维护入口为 [ss_node_common.sh](../../fancyss/scripts/ss_node_common.sh)、[ss_node_subscribe.sh](../../fancyss/scripts/ss_node_subscribe.sh)、[sub-tool 维护文档](../implementation/sub-tool-maintenance.md) 和 [node env 缓存退役说明](../implementation/node_env_cache_retirement_plan.md)。

**接续事项。** 当时 GS7 对 WebSocket 和非 WebSocket 都做过状态和更新日志验证。若继续改动公共轮询层，应把弱机型上的旧版升级、恢复、更新过程首行日志和断线回退一起回归。不要沿用旧会话的未提交清单，当前源码及打包状态从 Git 和实际产物重新取证。前后端交互边界见 [交互统一设计](../design/frontend_backend_interaction_unification.md)。

## 3. 订阅 profile、节点卡片和分流交互

**已落地。** `4512086`、`b6e62a3`、`307cd82` 实现按链接建立 profile 和有效节点视图。`e2ddcc4`、`2276238` 将 profile 配置迁至 DBus 并加固存储。`b6da007` 保持 profile ID 不进入节点的二级身份，`607c153` 是后续会话追加的身份映射修正。`b2b2919`、`e699690` 实现可切换和按来源分组的卡片视图，`b737a8c`、`6fd73e6` 修复 WebSocket 测速和命令流程。`e067b0d`、`f2b0e1f`、`53eae06` 收口调度 UI、卡片交互、日志及分流选择。`53eae06` 当时只提交源码和规则计数，之后主线已继续打包。

**关键决定。** profile 停用时，卡片、旧表格、统计、测速和可选节点应以同一个有效节点集合为准。为当时不支持 Xray 分流的 TUIC、NaiveProxy、带 obfs 的 SS 保留两层检查：账号设置中即时提示并回退，「保存&应用」最终拦截。末轮日志记录该交互已同步到 GS7 和 TUF-AX3000。后续以当前协议兼容判断为准，避免直接引用旧结论扩大限制。主要入口是 [Module_shadowsocks.asp](../../fancyss/webs/Module_shadowsocks.asp)、[ss_subscribe_profile.sh](../../fancyss/scripts/ss_subscribe_profile.sh) 和 [订阅 profile 设计](../design/subscription_profile_and_probe_v1.md)。

**接续事项。** UI 或 profile 身份变更应连测新建、编辑、删除、停用、旧配置迁移、主备节点恢复和卡片测速，并区分 HTTP、HTTPS 回退及 WS 路径。旧会话有 GS7/TUF-AX3000 的局部同步和验证记录，接手时需要补齐当前版本的跨机型回归证据。

## 4. 多平台发行收口与 Xray DNS 试验

**主线已落地。** `90b07c8`、`f58448a` 加速旧版迁移和状态启动。`441a505`、`1abb0d7`、`c33ea00` 修复分流配置持久化和当前节点路由。`4627d7f`、`f6f4be6` 修复状态检测 `serve` 与 HTTPS 下刷新回退。`ee906db`、`cfe4efc`、`7b32577` 处理 AnyTLS 密码表示、QCA 启动和内存增长。`2ce3a48`、`607c153` 强化订阅解码与节点身份映射。`c7beb62` 补齐当时的 `node-tool`、`sub-tool` 多平台产物。当前基线还包含 `b19e82c` 对新版 Xray 移除 `allowInsecure` 后的运行配置和测速生成器适配，以及 `04d6e50` 的 `tool/node-tool` 子模块指针更新。检查 [Changelog.txt](../../Changelog.txt)、[build.sh](../../build.sh) 和 [.gitmodules](../../.gitmodules) 做发布核验。

**试验分支。** `xray-dns` 的 `3641d56` 接入 DNS 方案 3，并让 dnsmasq 保留客户端入口与 ipset 填充职责。`dnsmasq` 继续监听 53，试验 DNS 助手在 7913。前后端一起新增方案选择，并覆盖机场特调。旧会话的 GS7 记录确认配置语法、监听端口、A 解析与部分 ipset 命中，可靠的 AAAA 专项验证仍缺。关于专属 DoQ，旧答复提及已接入，但保存下来的 `3641d56` 代码会对机场专属 DoT 和 `quic://` 发出不支持告警。接手以分支源码和实测为准。

**接续事项。** 在决定是否移植 `3641d56` 前，先对照 `3.0` 的 `b19e82c` 和 `04d6e50`，再补 DNS A/AAAA、IPv6 开关、国内外缓存、ipset/透明代理、机场特调协议和切回旧 DNS 方案的验证。更全面的职责拆分、启动计时和逐步替换见 [Xray DNS 启动链重构待办](../todo/future_todo_xray_dns_startup_refactor.md)。`ssLinks` 专属 API 在旧会话中未就绪，当前 `build.sh` 仍将专属登录相关功能排除在发布包外，启用前需核对 API 状态及包内容。

## 新会话如何继续

1. 先读本文件、根目录 `AGENTS.md`、`doc/README.md` 和目标模块的专题文档。用 `git status --short --branch`、`git log -5 --oneline`、`git submodule status` 核对当前工作状态。
2. 选择当前任务要改的链路，再沿上面的提交或原会话 ID 回查。旧设备状态、测试文件、运行日志和临时打包产物按现物复核。设备连接和凭据留在本地配置，写文档时只引用需要的非敏感结论。
3. 开发验证按影响面选最小范围。改 Web UI 或运行时，验证 HTTP/HTTPS、WS 与回退，以及设备上实际使用的脚本、配置。改 Zig 工具时，核对子模块源提交、`binaries/` 校验和、`fancyss/bin-*` 与各平台 `full/lite` 打包结果。`packages/` 是生成产物，只有发包任务才需要随源码更新。
4. Ubuntu CLI 用 `codex resume 01a23191-bb11-7b42-95ca-4d52ce629c38`。Windows 端打开 `ubuntu_2004` 的远程连接，再在同一远程仓库继续该 ID 的会话。两端共用 Ubuntu 上的仓库与会话记录，切换客户端前等当前一轮结束。
