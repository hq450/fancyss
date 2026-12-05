# fancyss 开放 issue 与 PR 分诊

2026-12-05（北京时间），GitHub 公开列表有 **236 个开放 issue、14 个开放 PR**。13 个 PR 以 `3.0` 为目标，1 个以 `master` 为目标。核对基准为本地 `3.0@e61e0f9`，比远端 `3.0@ea3c059` 多 12 个提交。两边的插件版本号都是 `3.5.30`，对照故障时需要安装包来源或脚本哈希。逐项索引列出标题、原帖提及的版本和机型、证据、处理建议及关联编号。型号和版本可以包含作者用于对照的设备或旧包，空缺记为「未明确」。[236 项可筛选索引](fancyss-open-issues-20261205.csv) · [GitHub Issues](https://github.com/hq450/fancyss/issues) · [GitHub PR](https://github.com/hq450/fancyss/pulls)

## 先处理哪几项

| 顺序 | 工单 | 当前证据 | 建议动作 |
| --- | --- | --- | --- |
| 1 | [#33947](https://github.com/hq450/fancyss/issues/33947) / [PR #33948](https://github.com/hq450/fancyss/pull/33948)，LAN DNS 与 UDP 代理 | 报告来自 RT-BE88U lite。本地 IPv4/IPv6 规则生成仍有两套路径同时处理 LAN DNS 的条件。原帖所述整网 DNS 超时本轮未实机复现。 | 首先验证补丁后的 DNS 可用性。用备用机分别覆盖 DNS 劫持开关、默认主机与显式直连 ACL、主 LAN 与访客桥、IPv4 和具备全局地址的 IPv6。确认普通 UDP 策略不变后再合。 |
| 2 | [PR #33914](https://github.com/hq450/fancyss/pull/33914)，DHCP 主机名末尾句点 | 当前脚本会遗留最后一个别名的句点。RT-AX89X 上的随包 ChinaDNS-NG 读取该 hosts 返回 1，去掉句点返回 0。 | 适合作为首个小修合入。保留补丁中复制、清洗和引用路径统一的改动。 |
| 3 | [PR #33937](https://github.com/hq450/fancyss/pull/33937) 与 [#33932](https://github.com/hq450/fancyss/issues/33932) / [#33862](https://github.com/hq450/fancyss/issues/33862)，两种安装误拒 | 前者因嵌套挂载把剩余容量读成两行。后者因 IPQ64 机型拼写进入不支持分支。二者可分别复现。 | 先合可用空间修复，再单独改机型归一化。正确包与错误平台提示两边都验证。 |
| 4 | [#33946](https://github.com/hq450/fancyss/issues/33946) / [#33904](https://github.com/hq450/fancyss/issues/33904)，skipd 日志增长 | AX88U 报告 JFFS 接近耗尽，AC86U 报告与软件中心、固件及 full/lite 组合有关。尚无本地写入量或增长归因。 | 优先取证。对比空闲、订阅内容相同、仅改一个节点三种情况下的 DBus 写入次数与字节，并比较有效数据量和 skipd 日志增量。 |
| 5 | [PR #33902](https://github.com/hq450/fancyss/pull/33902) / [PR #33810](https://github.com/hq450/fancyss/pull/33810)，专属 DNS 与下载 UA | 一个刷新函数会清掉刚写出的专属 DNS 主机文件。两条 Shell 下载路径均会拆分带空格的 UA。各自有独立复现。 | 分两次处理。DNS 补丁可直接进入集成验证。UA 补丁需移植并补齐 wget。 |
| 6 | [#33949](https://github.com/hq450/fancyss/issues/33949) / [#33775](https://github.com/hq450/fancyss/issues/33775)，同域多账号订阅 | 同一批次、路径不同的两个 URL 共用域名来源标记，第二项在下载前被跳过。完全相同的 URL 另有去重分支。 | 改动涉及身份迁移。验收时还要验证原节点 ID、手工节点、主备和分流引用。另列 [#33845](https://github.com/hq450/fancyss/issues/33845) 的分组覆盖，待确认同因。 |
| 7 | [#33936](https://github.com/hq450/fancyss/issues/33936) / [#33783](https://github.com/hq450/fancyss/issues/33783)，BE86U 整机重启。[#33900](https://github.com/hq450/fancyss/issues/33900)，老内核 node-tool | 两份 BE86U 反馈触发条件不同，OOM 是报告者推测。既有 AX89X 直连兜底测试正常。node-tool 一项有 AC86U Linux 4.1.27 的 syscall 日志。 | 对应设备和日志一旦齐备即优先排查。三个场景单列，不用不同机型的一次成功代替验证。 |
| 8 | [#33901](https://github.com/hq450/fancyss/issues/33901) / [PR #33944](https://github.com/hq450/fancyss/pull/33944)，AnyTLS 稳定性 | 当前 Zig 实现用固定大小的 worker 池。候选同时更换运行时、修改包构建、故障切换与测速清理。作者的 CI 有记录，本轮未做候选长期连接实测。 | 用同一组普通业务连接比较旧、新实现的持续连通性、RSS、重连与退出清理，再决定六个现代平台的切换。旧 arm 单独跟踪。 |

P0 表示优先保护整网可用性、存储或启动，证据不足时先取证。P1 是影响安装、订阅、连接、策略或主要交互的故障。P2 是一般兼容性、具体环境或功能评估。P3 是答疑、第三方发布和缺少描述的反馈。「核销」表示已有代码或测试覆盖了问题的一部分，应按原条件核对后再决定是否关闭。236 个 issue 按主项各记一次，其中 P0 为 5 项、P1 为 75 项、P2 为 118 项、P3 为 28 项、核销为 10 项。同组表示可以共用对照实验，只有证据对应时才判断为重复。

## 当前分支的最小验证

以下脚本测试使用 `e61e0f9` 的实际函数或表达式。测试输入、文件和命令替身放在临时目录，路由器仅用于解析 hosts、检查脚本语法及读取环境。三份小补丁另在工作树外的副本做了前后对照。

| 项目 | 输入与观察 |
| --- | --- |
| #33914 | hosts 一行放两个以点结尾的别名。原清洗只去掉中间的点。补丁去掉两处。RT-AX89X 的 ChinaDNS-NG 与仓库 QCA 文件 MD5 一致，用仅解析参数的 `--hosts <临时文件> --version` 验证：末尾句点被拒绝，合法名称通过。 |
| #33937 | 给当前安装脚本的容量表达式提供一条 `/jffs` 和一条其下的子挂载记录，每条均有 60000 KB 空闲。原数值比较拒绝，补丁仅取主挂载，结果 60000。 |
| #33932 / #33862 | 运行 IPQ64、Linux 5.4 的机型选择分支。`TUF_6500` 通过，`TUF-BE6500`、`TUF_BE6500` 都拒绝。现有测试机同时上报 productid 为 `TUF-BE6500`、odmpid 为 `TUF_6500`，安装器优先使用后者，这解释了同型号反馈会有差异。 |
| #33902 | 用测试来源、节点域名和专属 DNS 主机执行 `refresh_node_direct_domain_file`。加载专属配置后文件存在，随后重复刷新使其消失。应用 PR 后文件保留。这里验证了文件生命周期，尚未重跑报告者的机场服务。 |
| #33810 | 对 `download_by_curl` 和 `download_by_wget` 捕获最终 argv，测试 UA 为 `ClashX Pro (test)`。两者都产生 3 个参数。故障范围是 Shell 下载路径，不能据此将所有订阅 404 归为同一个 bug。 |
| #33949 / #33775 | 同域 `/sub/a` 和 `/sub/b` 依次进入当前批次的来源去重逻辑，第二次返回失败且来源列表只写一条。此用例覆盖同批跳过，未验证节点覆盖。 |
| #33909 | 给当前 `detect_running_status3` 输入已监听但进程列为 `-` 的 netstat 样本，检查会进入失败分支。复现的是判断条件。报告中该固件何时不打印进程名仍需现场确认。 |

**未复现与已有覆盖**

- [#33953](https://github.com/hq450/fancyss/issues/33953) 截图报 `ss_node_subscribe.sh:4242` 语法错误，设备为 RT-AX86U、软件中心 1.9.66。[#33836](https://github.com/hq450/fancyss/issues/33836) 是另一份 `ssconfig.sh` 缺少 `fi` 的旧报告。将当前构建生成的 hnd_v8 full、hnd full/lite 两份脚本分别送到 RT-AX86U 和 RT-AX89X 的 `/bin/sh -n`，12 次检查均通过。仓库现存 3.5.30 hnd_v8 full 发布包的订阅脚本在 RT-AX86U 上也通过。仍需比对故障设备的实际文件和安装链路。
- [#33822](https://github.com/hq450/fancyss/issues/33822) / [#33787](https://github.com/hq450/fancyss/issues/33787) 的最小测速文件含当前节点、timeout、被后续 failed 覆盖的旧成绩、已删除节点和一个 28 ms 有效节点。现行选取函数返回 28 ms 节点。仍需调查实际批次写入、读取时序和切换过程。
- [#33940](https://github.com/hq450/fancyss/issues/33940) 的上下行均为空场景已有 RT-AX89X 启动和测速记录。仅一项留空仍会报错。[#33917](https://github.com/hq450/fancyss/issues/33917)、[#33941](https://github.com/hq450/fancyss/issues/33941) 对应本地已验证的 TUIC 2.1.0、Xray 26.11.9。当前 sub-tool 指针 `b970e99f` 也已从 GitHub 拉取成功，覆盖 [#33910](https://github.com/hq450/fancyss/issues/33910) 的现行提交可达性问题。[Xray 测试](xray-core-upgrade-20261204.md) · [TUIC 测试](tuic-upgrade-20261204.md)
- [#33809](https://github.com/hq450/fancyss/issues/33809) / [#33825](https://github.com/hq450/fancyss/issues/33825) 的 Naïve 普通启动路径已经直接读取协议密码，本地新版有非空特殊字符凭据的实机回归。[#33899](https://github.com/hq450/fancyss/issues/33899) 还报告核心崩溃和 status-tool 误报，[#33926](https://github.com/hq450/fancyss/issues/33926) 关注长时间后崩溃，这两类仍应保留。旧 ARM 的 Waiting、测速和 AnyTLS 套接字问题同样缺原硬件验证。[Naïve 实测](naiveproxy-upgrade-20261204.md)

## 14 个开放 PR 的取舍

将每个 PR 的完整 diff 对本地基线执行 `git apply --check`，6 个通过，8 个有上下文差异或目标目录已变。表中的「可套用」只表示文本检查通过。「需移植」指当前快照，GitHub 的合并状态可能随两端提交变化。

| PR | 范围 / 适用对象 | 补丁检查 | 分诊决定 |
| --- | --- | --- | --- |
| [#33914](https://github.com/hq450/fancyss/pull/33914) | 各平台的 ChinaDNS-NG hosts 清洗 | 可套用。补丁对照通过 | **优先合入**。使用最新提交 `cf129eb1`，其中已统一 hosts 文件路径。 |
| [#33937](https://github.com/hq450/fancyss/pull/33937) | 安装空间检测、DNS 诊断。有嵌套挂载的设备 | 可套用。补丁对照通过 | **优先合入**。安装与诊断共用相同挂载点口径，验收再覆盖 /data 与空间真正不足的情况。 |
| [#33902](https://github.com/hq450/fancyss/pull/33902) | SmartDNS 订阅专属 DNS 引导 | 可套用。补丁对照通过 | **优先合入**。集成前补多订阅来源及关闭专属 DNS 的回归。 |
| [#33948](https://github.com/hq450/fancyss/pull/33948) | IPv4/IPv6 DNS 与 UDP 代理。关联 #33947 | 可套用。代码核对 | **最高优先验证**。检查补丁按桥豁免的范围和原 ACL 策略是否一致，再合入。 |
| [#33810](https://github.com/hq450/fancyss/pull/33810) | Shell 订阅下载、所有使用该回退的包型 | 需移植。curl/wget 都复现 | **采纳并补齐**。原 PR 只改 curl。同时处理 wget 的直连、代理和重试调用。 |
| [#33909](https://github.com/hq450/fancyss/pull/33909) | 进程启动判定。报告来自 BE88U | 可套用。判断函数复现 | **改写后采纳**。候选允许仅有同名 PID 或仅有目标端口即通过，可能误认其他实例。应核对期望进程及它拥有的监听端口。 |
| [#33913](https://github.com/hq450/fancyss/pull/33913) | 本地 Clash YAML 上传。关联 #33887、#33830 | 前端需移植 | **首选新增功能**。现有 sub-tool 0.1.24 已从测试 YAML 识别并解析出 1 个 Trojan 节点。复用原导入事务，限定本次上传文件，处理重复导入和写入失败后的配置清理，分别验 full/lite。 |
| [#33944](https://github.com/hq450/fancyss/pull/33944) | AnyTLS Go 运行时。6 个现代平台，旧 arm 继续用 Zig | 构建脚本等需移植 | **值得单独试验**。固定源码、核对 3 种现代架构产物，再测大文件、并发、内存和重连。把故障转移、锁、进程清理的改动独立审查。[#33892](https://github.com/hq450/fancyss/issues/33892) 的旧 ARM 套接字报错仍单列。 |
| [#33942](https://github.com/hq450/fancyss/pull/33942) | 与 merlin-box 同开时的 AnyTLS TCP 路由 | 可套用。代码核对 | **暂缓原补丁**。它改写另一插件的链，并宽泛放行 TCP。先取得两插件共存样本，明确谁管理哪些流量，再评估更窄的兼容方案。 |
| [#33925](https://github.com/hq450/fancyss/pull/33925) | Naïve 懒加载后的字段映射 | 需移植 | **已有替代修复**。核销普通启动空密码，再单查共享变量的其他调用者及旧数据。与 #33805 共同回复。 |
| [#33805](https://github.com/hq450/fancyss/pull/33805) | Naïve 字段映射及解码。与 #33925 重叠 | 需移植 | **已有替代修复**。协议字段已有独立读取路径。用旧 schema 样本确认迁移后再归档。 |
| [#33560](https://github.com/hq450/fancyss/pull/33560) | ACL 的 IPv4 CIDR 输入长度 | 需移植。原目标已有 | **可核销**。当前页面的 IPv4 ACL 输入框已有 `maxlength="18"`，足以容纳最长 IPv4 CIDR 文本。 |
| [#33485](https://github.com/hq450/fancyss/pull/33485) | 回国模式与 ACL 全局选项 | 需移植。旧界面已变 | **暂缓**。当前页面已停用模式 6 选项，先决定是否恢复完整模式，再谈 ACL。关联 [#33890](https://github.com/hq450/fancyss/issues/33890)。 |
| [#32801](https://github.com/hq450/fancyss/pull/32801) | 旧 master 的规则定时任务与 ARM 下载脚本 | 目标 master。3.0 目录不同 | **留在旧分支评估**。3.0 已有 rules_ng/rules_ng2 的源与清单流程。若需要自动化，基于现行校验与手工条目保留策略单独设计。 |

YAML 导入可以独立交付，新增 Mihomo 核心是另一项协议、体积与维护决策。[#33954](https://github.com/hq450/fancyss/issues/33954) 建议先补具体缺失协议。按 LAN 客户端选不同节点也有独立价值，现有第三方发布帖可提供需求样本，下一步先确认规则优先级、默认出口、节点身份和故障转移行为。[#33950](https://github.com/hq450/fancyss/issues/33950)
