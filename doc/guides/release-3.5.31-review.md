# fancyss 3.5.31 独立代码审核交接

审核对象是维护者准备在 `3.0` 发布的七平台插件。请从实际差异和候选包出发，判断是否存在需要阻挡发布的问题。内部记录归纳了作者侧的验证，供定位和复现；请在结论中分别标注自己复核的证据、引用的实机记录、仍缺的覆盖。[内部变更与实测索引](../reports/release-3.5.31-internal.md) · [用户更新日志](../../Changelog.txt)

## 取得正确的候选

- 源码基线 `04d6e504924cd8db6a49ae515a89d13968f08ed4`；**固定审核提交 `4e5a6b6bb7f16244d3e72c6adced277b42186342`**。功能与二进制冻结于 `860dca0`，`0b9e5af` 为已完成双构建与回归的快照。之后的提交只调整发布文档及用户日志，最新日志逐项列出关联 issue、PR 和 HND LTS 借鉴内容。
- 用户升级及回退基线为正式 **`b19e82cb6a05e08990a96905353921819d44d134` 的 packages/**。它与 `04d6e50` 的差异仅为 node-tool 的源码指针。后者已与 3.5.30 正式包所带 0.1.16 对齐。开发期间另有很多标为 3.5.30 的中间包，不能仅凭版本字符串认作正式包。
- 审核候选在维护者本地。使用含上述对象的 checkout；只有公开 GitHub 仓库的审核者需先取得本地提交。可由维护者在写入交接后的本地 `3.0` 执行 `git bundle create /tmp/fancyss-3531-review.bundle refs/heads/3.0 ^b19e82c`。接收方在已有正式基线历史的克隆中执行 `git bundle verify /path/to/fancyss-3531-review.bundle`，然后 `git fetch /path/to/fancyss-3531-review.bundle refs/heads/3.0:refs/heads/review-3531`。该增量包包含已跟踪的主仓库变更和 gitlink；工具源码按固定提交初始化，本地忽略的 debug 包可复建。未给第三方发送仓库或文件。

在仓库根目录可先只读核对对象和入口。在独立审核用的 checkout 检出固定提交后，使用 `git submodule update --init --recursive` 取得精确版本。在线子模块的 main 后续可能继续前移。

```bash
base=04d6e504924cd8db6a49ae515a89d13968f08ed4
candidate=4e5a6b6bb7f16244d3e72c6adced277b42186342
git merge-base --is-ancestor "$base" "$candidate"
git diff --stat b19e82c "$base"
git log --reverse --topo-order --oneline "$base..$candidate"
git diff --submodule=short "$base" "$candidate" -- tool .gitmodules
git diff --name-status "$base" "$candidate" -- fancyss/scripts fancyss/ss/ssconfig.sh fancyss/webs fancyss/res fancyss/install.sh
git -C tool/node-tool log --oneline e5dba0a..8104ca9
git -C tool/sub-tool log --oneline b7dbfc0..e9be23e
```

## 建议的审核顺序

| 优先核对 | 源码入口 | 需要独立回答的问题与对应证据 |
| --- | --- | --- |
| 安装、在线升级、规则回滚 | [安装器](../../fancyss/install.sh)、[公共更新逻辑](../../fancyss/scripts/ss_update_common.sh)、[插件](../../fancyss/scripts/ss_update.sh)、[Xray](../../fancyss/scripts/ss_xray.sh)、[规则](../../fancyss/scripts/ss_rule_update.sh) | 下载、摘要或空间检查失败时旧安装何时仍可用？共用锁、临时目录、外置二进制链接、规则提交与恢复如何收尾？旧客户端仍能读 MD5，新客户端检查 SHA256；同版/降级和 full/lite 的边界分别核对。[更新](../reports/online-update-rt-ax89x-20261206.md) · [规则回滚](../reports/rules-batch-rt-ax89x-20261206.md) |
| 订阅身份、编辑和导入 | [订阅调度](../../fancyss/scripts/ss_node_subscribe.sh)、[本地导入](../../fancyss/scripts/ss_local_import.sh)、[公共节点字段](../../fancyss/scripts/ss_node_common.sh)、[XDRIVE 表单](../../fancyss/res/ss-xdrive.js) | 同域两账号、改顺序/单改 SNI、完整 JSON 中未知字段或大整数、导入失败，是否保住节点、主备、规则目标及缓存归属？对比 sub-tool 和 Shell，检查记录比较与实际保存值是否同义。[账号与引用](../reports/subscription-ua-accounts-20261205.md) · [写入次数](../reports/skipd-subscription-fix-20261205.md) |
| 热重载、分流、DNS 生效时序 | [保存入口](../../fancyss/scripts/ss_config.sh)、[局部应用](../../fancyss/scripts/ss_partial_apply.sh)、[动态出站](../../fancyss/scripts/ss_shunt_hot_reload.sh)、[分流](../../fancyss/scripts/ss_node_shunt.sh)、[Web 页面](../../fancyss/webs/Module_shadowsocks.asp) | 沿“提交 → 已保存规则 → Xray 活动规则与 DNS → 实际出口”走一遍。关注热开关关闭、显式重启、多规则裁剪、并发/中途失败、存量连接及 PID、日志与页面报告是否符合实际操作。[保存对照](../reports/shunt-save-dispatch-rt-ax86u-20261207.md) · [动态出站与回滚](../reports/shunt-outbound-rt-ax89x-20261206.md) |
| LAN、WAN、DNS 与恢复 | [启动脚本](../../fancyss/ss/ssconfig.sh)、[WAN](../../fancyss/scripts/ss_wan.sh)、[DNS](../../fancyss/scripts/ss_base_dns.sh)、[故障切换](../../fancyss/scripts/ss_failover.sh)、[ChinaDNS-NG 补丁](../../binaries/chinadns-ng/README.md) | 对照主 LAN、访客和直连 ACL 的 IPv4/IPv6 DNS 与普通 UDP；检查专属上游未就绪、TCP 空闲后首查、运营商 IPv6 DNS 未获取、仅 IPv4 代理过滤 AAAA、重拨与备用失败时的回退。QCA 与 MTK 的 IPv6 策略路由能力不同。[LAN/UDP](../reports/lan-dns-udp-33947.md) · [IPv6 DNS](../reports/isp-ipv6-dns-33955.md) |
| 管理端授权和数据处理 | [管理页脚本](../../fancyss/res/ss-admin.js)、[管理入口](../../fancyss/scripts/ss_admin.sh)、[动作策略](../../fancyss/scripts/ss_admin_policy.sh)、[视图](../../fancyss/scripts/ss_admin_views.sh)、[WebSocket](../../fancyss/ss/websocket) | 从调用点检查会话授权、允许的视图/字段、失效处理、读取回退与临时文件清理；复核导入诊断和日志是否意外包含订阅或存储凭据。记录插件自身与固件通用 API 的职责边界。[授权实测与限制](../reports/admin-entry-20261206.md) |
| 代理生成器、Zig 与发行文件 | [运行配置](../../fancyss/scripts/ss_base.sh)、[测速](../../fancyss/scripts/ss_webtest_gen.sh)、[固定源码目录](../../tool)、[架构映射](../../build.sh)、[分发目录](../../binaries) | 对照同一节点的启动、分流、单测、批测产物；重点查 HY2 跳端口、SS UDP/混淆、TUIC 原生/relay、证书与 AnyTLS 空闲回收。进入子模块检查源码差异，再按架构比对实际包内文件。留意 IPQ64 复用 MTK 输入、传统 arm 无 xapi-tool、lite 裁剪、x86_64 主机产物。[工具版本与分发矩阵](../reports/release-3.5.31-internal.md) |
| 规则来源与构建 | [规则刷新入口](../../scripts/update_geodata_assets.sh)、[DAT 编译器](../../scripts/geodata)、[打包检查](../../scripts/tests/repro-packages.py) | 逐分类核对手工条目、文本类型、IPv4/IPv6 前缀与 DAT 导出数量；再比较归档、包内标记、网页包型和索引。发布索引仅覆盖 14 个 full/lite；另外 7 个 debug 在独立清单中。[规则清单](../reports/rules-ng2-refresh-20261205.md) · [发行摘要](../reports/release-3.5.31.sha256) |

## 可独立复跑的检查

在固定快照上运行。主机使用 Bash、常用 GNU 工具、BusyBox、jq、Python 3、Node.js；工具单测使用 Zig 0.15.2。完整重建还需可用的子模块、构建脚本指定的 Go 工具链和模块缓存或其下载来源。运行这组主机检查不需要路由器、订阅账号或节点凭据。

```bash
# 从仓库根目录运行。任一测试失败即停止。
set -e
for test in scripts/tests/*.sh; do
    case "${test##*/}" in arm26-smoke.sh|repro-build.sh) continue ;; esac
    bash "$test"
done
for test in scripts/tests/*.js; do node "$test"; done
(cd tool/sub-tool && zig test src/main.zig -lc)
(cd tool/node-tool && zig test src/main.zig -lc)
(cd scripts/geodata && go test -count=1 ./...)
```

```bash
# 构建脚本在指定临时目录建立 a、b 两个独立检出。保留输出供核对。
set -e
candidate=4e5a6b6bb7f16244d3e72c6adced277b42186342
work=$(mktemp -d)
bash scripts/tests/repro-build.sh "$work" "$candidate"
cmp "$work"/repro-*/SHA256SUMS doc/reports/release-3.5.31.sha256
cmp "$work"/repro-*/a/fancyss/packages/version.json.js packages/version.json.js
(cd "$work"/repro-*/a/fancyss/packages && sha256sum -c ../../../SHA256SUMS)
```

交接前的结果为 25 个主机用例脚本通过、sub-tool 28 项和 node-tool 16 项通过、geodata 单测通过。两次构建的 21 个包均匹配固定摘要，版本为 3.5.31。Linux 2.6 整机仿真单列，需 ARM 内核构建目录与传统 arm full 包；恢复现场、HTTPS 管理页和正式升级也应分别判断证据。[旧内核命令与配置](../reports/repro-packages-20261206.md) · [真实旧包的升级与回退](../reports/release-3.5.31-rt-ax89x.md)

## 审核输出

请给出“可发布”“需修复后发布”或“证据不足”的结论。每个影响结论的问题请附优先级、候选提交中的文件及行号、受影响的设备或包型、触发条件、可观察结果以及建议补的最小回归。单列本次实际执行的检查、与既有报告不一致的结果和未覆盖场景。线上 3.5.31 清单及 14 个正式包的公开下载复核留到发布之后。本次授权为本地发版准备，发布、设备变更及对外传送由维护者安排。
