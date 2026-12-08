# fancyss 维护待办清单

以官方 `3.0` 的 `3.5.30`（`b19e82c`）和本地 `04d6e50` 为起点。按下列顺序逐项推进，三个网络组件分别更新、验证和提交。每项完成后记录源码提交、产物校验和、实际通过的测试、待补的机型以及回退版本。 [会话交接](../guides/codex-session-handoff.md)

## 1. 逐个升级网络组件

- [x] 准备洛杉矶测试服务器。在 `/var/lib/fancyss-test` 建好三个协议的新旧版本目录，验证测试端口。Ubuntu 的 `~/.local/share/fancyss-test/` 已留存官方 3.5.30 安装包、RT-AX89X 的 3.5.29 回退包，以及 RT-AX89X 和 GS7 的原生 JSON 与 DBus 备份。

首轮在 RT-AX89X（QCA、ARMv7）进行，GS7（MTK、AArch64）用于交叉验证。RT-BE88U 承载当前开发连接。每个协议部署时启用独立端口和测试账号，保留一份已知可用配置用于比对。凭据单独保管，验证日志只留脱敏结果。

### 1.1 NaïveProxy

- [x] 更新到 `v154.0.8037.49-5`，复核上游资产、三个分发产物及校验和。旧 `arm` 按 Cortex-A9 静态 ELF、仿真启动和 ARMv7 实机解包器启动做推断。
- [x] 在洛杉矶搭建新旧服务端。六个平台的四组新旧组合均通过 H2/H3 建联，RT-AX89X 通过 fancyss 实际启动、代理转发和回退验证。测试结果和配置注意事项见 [NaïveProxy 升级验证](../reports/naiveproxy-upgrade-20261204.md)。

### 1.2 TUIC

- [x] 更新到 `v2.1.0`，启动与测速共用运行配置生成逻辑，保留现有 `relay` 节点和订阅导入格式，并核对 ARM64、ARMv7 musl 与旧 `arm` 的打包输入。
- [x] 六个平台的新旧四组 TUIC v5 组合通过 TCP 和 SOCKS5 UDP。RT-AX89X 通过 fancyss 启动、外网出口、单节点测速和回退。证书校验、错误凭据、断线重连和旧服务器构建记录见 [TUIC 升级验证](../reports/tuic-upgrade-20261204.md)。

### 1.3 Xray-core

- [x] 更新至 `v26.11.9-676eaf6`。核对 Go 工具链和三类 ARM 产物，已兼容 Hysteria2 跳端口和 Shadowsocks 原生 UDP。运行、分流和测速继续读取现有节点与缓存生成的配置。
- [x] 六个平台通过 VLESS/XHTTP、Hysteria2 单端口和跳端口、两种 Shadowsocks 的新旧四组组合。XDRIVE 通过六个平台的 TCP/UDP 和 RT-AX89X 的启动、透明代理、分流热更新与测速。 [Xray-core 升级验证](../reports/xray-core-upgrade-20261204.md)

Xray DNS 方案 3 见独立的 [DNS 启动链待办](future_todo_xray_dns_startup_refactor.md)。

### 1.4 升级后的节点适配

- [x] XDRIVE 新建和编辑支持表单与完整 JSON 互切，残缺订阅 URI 按行提示缺项。RT-AX89X 已验证保存、启动、测速、透明代理和分流规则热更新。 [表单实机回归](../reports/xray-core-upgrade-20261204.md#xdrive-表单实机回归)
- [x] XDRIVE 完整 JSON 订阅和原始配置导出。RT-AX89X 已验证下载文件重新导入，以及订阅重排、改参、重复更新后的节点 ID、主备节点和分流引用。 [订阅与导出回归](../reports/xray-core-upgrade-20261204.md#完整-json-订阅与原始配置导出)
- [x] RT-AX89X 通过非 JSON 表单验证洛杉矶自建 S3 兼容后端的保存、重新编辑、启动、单节点测速和透明分流命中。[S3 实测](../reports/xray-core-upgrade-20261204.md#rt-ax89x-的-s3-存储实测)
- [ ] 暂缓：用真实 Google Drive 账号验证 XDRIVE 存储传输。
- [x] 对齐 Hysteria2 单端口、端口范围、`mport` 和固定跳转间隔。RT-AX89X 已验证分享再导入、启动、测速和服务端实际跳端口。 [跳端口实测](../reports/xray-core-upgrade-20261204.md#hysteria2-订阅分享与跳端口实测)
- [x] 对齐 TUIC URI 的 UDP 模式、拥塞控制、SNI、ALPN、IP、布尔参数及凭据编码。RT-AX89X 通过分享再导入、TCP、UDP 和单节点测速。 [实机验证](../reports/tuic-upgrade-20261204.md#tuic-uri-分享往返与实机验证)
- [x] 评估并适配 TUIC 2.x 原生 JSON；保留旧 relay 和 Quinn 默认。RT-AX89X 已验证可选 Quiche 与配套 ECH，以及证书、密钥不匹配时的失败行为。 [实测结果](../reports/tuic-upgrade-20261204.md#tuic-2x-原生配置quiche-与-ech)
- [x] 清理 Xray 普通表单的已移除传输并显示旧节点迁移提示。XHTTP `extra` 和 FinalMask `fm` 已通过订阅、编辑、分享再导入，以及 RT-AX89X 启动和测速验证。 [实测报告](../reports/xray-core-upgrade-20261204.md#xray-普通表单xhttp-extra-与-finalmask)
- [x] NaïveProxy 特殊字符凭据已通过 RT-AX89X 订阅、分享再导入、编辑、启动和 HTTPS/QUIC 测速；覆盖冒号用户名的协议限制。 [实机回归](../reports/naiveproxy-upgrade-20261204.md#特殊字符凭据实机回归)

## 2. 对齐 Zig 工具源码与随包产物

各工具在各自上游的 `main` 分支维护。功能测试可以建临时分支。测试功能纳入 fancyss 前，先合入并推送到工具的 `main`，再在 fancyss 固定对应提交、同步分发二进制。

`binaries/` 的 Zig 工具目录只保留固定提交 `VERSION` 对应的完整架构产物和 SHA256 清单。升级时先核验新版本，再清理旧产物和旧清单；历史版本可从对应的 fancyss 提交取回。

- [x] 核对 sub-tool 和 node-tool 上游、公开 refs、逐 SHA 的 GitHub 拉取结果、历史与当前产物；独立重编并逐个核对七个平台的 full/lite/full_debug 安装包。 [源码、SHA256 与实包核验](../reports/zig-tools-source-audit-20261204.md)
- [x] 修复 sub-tool 0.1.22 的 5 项泄漏报告（30 笔分配）。0.1.23 的 25 项测试通过，测试分配器报告为零。
- [x] 已推送 sub-tool 0.1.23（`85de1d8`）、node-tool 0.1.19（`a625039`）及 fancyss `3.0` 的源码指针和打包用二进制（`8925c73`）。从 GitHub 匿名克隆 fancyss 并初始化两个子模块后，复核了 159 条 SHA256 和七个平台各自使用的两个文件。新版插件安装包随第 5 项统一发布。
- [x] 核对其余七个子模块的公开提交。六个可构建项目用 Zig 0.15.2 重编的 39 份文件全部匹配，三个批次的安装包各 158 项通过。sub-get 是占位仓库。已修复 geotool、xapi-tool 的 Make 入口遗漏 x86_64，并记录旧 arm 文件的实际 CPU 要求。[其余 Zig 工具核验](../reports/zig-tools-remaining-20261204.md)

## 3. 刷新普通规则与分流规则

- [x] 修复 `block_list` 在线和打包清单（903 条，MD5 `b3de4b4c47cdd8cb5dcb11cc2d8126c9`）。RT-AX89X 通过正式地址完成 898 → 903 的普通更新，重复更新跳过。已修正更新后误启动已关闭插件的问题。[实机与包内核验](../reports/block-list-update-20261204.md)
- [x] 刷新 `rules_ng` 的 8 份生成规则并保留 5 份手工列表。已核对各上游、计数、MD5、增删和 IP 覆盖，新包随附广告表。RT-AX89X 已验证正文下载失败时保留旧文件、普通更新成功及重复更新跳过。[普通规则核验](../reports/rules-ng-refresh-20261204.md)
- [x] 已刷新 `rules_ng2` 的 33 个域名分类和 7 个 IP 分类，保留两份 Discord 手工文本。RT-AX89X 已逐类反向核对 DAT、32 个前端预设及两种后端的域名、IP 和默认出口。21 个候选包均含相同资产，设备旧资产已备份。[分类增删、计数与实流量证据](../reports/rules-ng2-refresh-20261205.md)
- [x] RT-AX89X 已逐地址验证直连 A/AAAA、代理 A 的运行态 ipset 命中及相反集合未命中。该固件的正式 DNS 入口按回退策略过滤代理 AAAA；回环对照验证真实 AAAA 能写入 `gfwlist6`。测后已恢复原配置。[DNS 与 ipset 实测](../reports/dns-ipset-20261205.md)

## 4. 整理 GitHub Issues 与 Pull Requests

- [x] 完成 2026-12-05 开放工单盘点，以本地 `3.0@e61e0f9` 核对 236 个 issue、14 个 PR，记录复现范围、关联反馈及逐项处理建议。[分诊报告](../reports/github-triage-20261205.md) · [全部 issue 索引](../reports/fancyss-open-issues-20261205.csv)
- [x] [#33947](https://github.com/hq450/fancyss/issues/33947) / [PR #33948](https://github.com/hq450/fancyss/pull/33948) 已完成主 LAN、访客桥、直连 ACL 与普通 UDP 对照。RT-AX89X 验证 IPv4，GS7 补齐完整 IPv6 透明代理。[实机验收](../reports/lan-dns-udp-33947.md)
- [x] [PR #33914](https://github.com/hq450/fancyss/pull/33914) 已在 RT-AX89X 验证 DHCP hosts 行末句点、同行多别名及普通名称。修复版 4 组全部启动，18 次 A/AAAA 查询命中，原配置已恢复。[实测记录](../reports/chinadns-hosts-33914.md)
- [x] [PR #33937](https://github.com/hq450/fancyss/pull/33937) 已在 RT-AX89X 对照安装和 DNS 诊断的容量判断，覆盖父卷、嵌套挂载、真实不足和 dig 预留边界。[实测记录](../reports/mount-space-33937.md)
- [x] [PR #33902](https://github.com/hq450/fancyss/pull/33902) 已修复订阅专属 DNS 引导文件被重复清理，并补齐 SmartDNS 冷启动首查。RT-AX89X 对照单订阅、多订阅、关闭、已有错误缓存和引导失败后的运行状态。[实测记录](../reports/airport-dns-refresh-33902.md)
- [x] [#33946](https://github.com/hq450/fancyss/issues/33946) / [#33904](https://github.com/hq450/fancyss/issues/33904) 完成 RT-AX89X 的空闲、原样更新和单节点变更归因。QCA full/lite 均复现 310 个节点值重写，AC86U 的固件及包型差异待验证。[实测报告](../reports/skipd-subscription-writes-20261205.md)
- [x] 修复节点比较、订阅缓存 URL 哈希和 Xray 默认字段。RT-AX89X full/lite 的 310 节点原样更新均为 0 次节点 SET，仅改一个 SNI 均为 1 次，主备和分流引用保留。[修复复测](../reports/skipd-subscription-fix-20261205.md)
- [x] 修复订阅下载 UA 与同域多账号混用。RT-AX89X 已验证 curl / wget、单刷和正反序全刷、旧 ID 迁移、缓存与主备和分流引用。[实测记录](../reports/subscription-ua-accounts-20261205.md)
- [x] #33843 已修复订阅保存时缺少 jq 导致的持续等待。RT-AX89X 验证表单保留、失败回包、超时重试，TUF-BE6500 验证覆盖安装恢复断开的 jq 链接。[实测与回归](../reports/subscription-profile-jq-33843.md) RT-AX86U home 补验启动准备阶段缺 jq 时保留运行服务并提示覆盖安装。[启动检查](../reports/subscription-profile-jq-33843.md#启动准备阶段的检查)
- [x] #33832 已在 GS7 对比无混淆、SS HTTP 和 TLS 的真实 PPPoE 重拨。修复同线路回调漏检 TLS 辅助进程，同时补齐 HTTP Upgrade 握手并验证普通启动、分流、单测和批测。 [GS7 实机对照](../reports/ss-obfs-redial-gs7-33832.md)
- [x] #33955 已为 ChinaDNS-NG 国内 UDP 及 SmartDNS 国内组加入自动获取的运营商 IPv6 主备 DNS。10 台路由器核对来源，GS7 验证表单保存、PPPoE 重拨和实际 DNS 收发包。[来源与验证](../reports/isp-ipv6-dns-33955.md)
- [ ] 暂挂 #33936、#33783。已分别在 issue 回复并索取固件号、包型与重启前日志，待 RT-BE86U 同机证据。[排查记录与回复链接](../reports/be86u-reboot-tuf-model-20261205.md)
- [x] #33932 / #33862 已在安装器统一 TUF-BE6500 的三种型号拼写。实机通过 IPQ64 full/lite 离线安装、从 3.5.29 在线更新及 IPQ32/MTK 错包提示，原配置已恢复。[完整安装验收](../reports/be86u-reboot-tuf-model-20261205.md#tuf-be6500-完整安装与更新验收)
- [x] PR #33913 本地 Clash YAML 文件导入已适配为本地节点，重复项跳过。RT-AX89X full/lite 已验证正常导入、无效文件、写入失败回滚和主备、分流引用保留。[实测记录](../reports/local-clash-import-33913.md)
- [x] #33901 / PR #33944 已在 RT-AX89X 连同一洛杉矶节点做 Zig/Go 短时加压、测速、回收和断线恢复对照，保留 Zig。[实测与协议差异](../reports/anytls-zig-go-33944.md)
- [x] AnyTLS Zig 0.1.7 已修复旧内核 CA、实现空闲会话复用与回收，完成 RT-AX89X 严格 TLS 正反对照、冷热连接、上下行、短时加压和断线恢复。[实机结果](../reports/anytls-zig-session-20261205.md)
- [x] AnyTLS 0.1.8 对齐动态 padding 和 DNS/TCP/TLS 总超时，贯通五项会话设置，在 RT-AX89X 验证主启动、测速、断线恢复与订阅往返。[字段与实测数据](../reports/anytls-parity-20261205.md)
- [x] AnyTLS 4 MiB 短文件复测完成。RT-AX89X 板上隔离网、RT-BE88U 实体 LAN 和 RT-AX89X 到洛杉矶的配对测试均未稳定复现上轮降速。普通表单收回五项会话设置，既有节点与订阅继续保留显式参数。[复测数据和表单](../reports/anytls-4m-followup-20261205.md)
- [x] AnyTLS 0.1.8 已在 HND、HND v8、MTK、IPQ32、IPQ64 补测持续负载、驻留内存、FD 回收、活动及空闲断线恢复。三个工具版本均已推送上游 main。[五平台实测与曲线](../reports/anytls-platform-soak-20261205.md)
- [x] RT-AX68U 的 AnyTLS 0.1.8 小时级复测完成。32 条已校验并发流预热后，又运行 20 轮负载和空闲回收。线程栈与其它匿名页在后半小时均稳定。各轮 FD 均回到 4。[实测和曲线](../reports/anytls-hour-rt-ax68u-20261206.md)
- [ ] 传统 arm 的 AnyTLS 实机验证待有合适设备再补。

### 4.1 评估并择优吸收 HND LTS 的改进

- [x] 修复多规则代理域名汇总，覆盖正常生成、规则数和节点数裁剪。RT-AX89X 两种 DNS 后端已验证启动、新增、删除、重排及回滚的实际分流命中。[实测报告](../reports/shunt-domain-merge-20261206.md)
- [x] 收紧 fancyss 管理入口。RT-AX89X 已验证管理会话、WebSocket 逐次授权、HTTP 回退和操作前的参数检查。[实测与固件边界](../reports/admin-entry-20261206.md)
- [x] fancyss 和 Xray 在线更新按数值版本防降级，校验 HTTPS 证书与 SHA-256；同版 Xray 的提交差异单独提示。RT-AX89X 已验证正常升级、失败保留原安装与配置。[实测记录](../reports/online-update-rt-ax89x-20261206.md)
- [x] 规则整批更新与失败回滚已在 RT-AX89X 验证，覆盖广告表、空间不足、下载异常、并发和停用状态，并实测启用后重载的 ipset 命中。[实测记录](../reports/rules-batch-rt-ax89x-20261206.md)
- [x] 七平台的 full、lite、full_debug 共 21 个安装包已通过双目录可复现构建和清单核对，并在 Linux 2.6.36 客体、RT-AX68U、RT-AX89X 验证旧内核兼容性。[实测与逐包摘要](../reports/repro-packages-20261206.md)
- [x] 精简 BusyBox 的监听归属和无 cksum 时的节点身份已在 RT-AX68U、RT-AX89X 验证，覆盖端口冲突、旧身份和主备、分流引用。[实测记录](../reports/busybox-ports-identity-20261206.md)
- [x] RT-AX89X 已验证活动 WAN 选择、禁 ICMP 的 HTTP 启动检测、真实断网与 PPPoE 重拨恢复。双出口切换使用 Ubuntu 受控出口；双运营商实线切换和 USB 拨号留待有设备时补测。[实测记录](../reports/active-wan-rt-ax89x-20261206.md)
- [x] 故障切换在备用启动并通过 SOCKS 连通性检查后保存主备。RT-AX89X 验证可用只切一次、不可用保留原主备，连续失败按 60、180、300 秒退避。[切换与退避验收](../reports/failover-switch-rt-ax89x-20261206.md)
- [x] 第 9 项第一阶段已完成。定时任务和访问控制可分别或一起应用；RT-AX89X 实测新连接按新 ACL 命中、已有透明 TCP 连接持续收发，并覆盖失败回滚。[实测记录](../reports/partial-apply-rt-ax89x-20261206.md)
- [x] 第 9 项动态添加 Xray 出站。RT-AX89X 已验证管理页选择新目标后经 API 加载、DNS 和实际分流同步、原连接持续收发，以及整批添加或 DNS 提交失败时恢复上一次成功的出口。[动态出站实测](../reports/shunt-outbound-rt-ax89x-20261206.md)
- [x] RT-AX86U home 已验证兜底切换、局部应用及回滚提示、无改动时取消或冷重启，并修复 HND 详细状态与分流统计的读取。[管理页反馈与实测截图](../reports/apply-feedback-rt-ax86u-20261207.md)
- [x] RT-AX86U home 复现旧版保存兜底与第三条规则后漏执行应用，核对冷热两条路径的活动路由，修复热切换遗漏的 SOCKS 与探测出口。关闭热重载时，「保存&应用」始终完整重启已启用的插件，详细日志显示当前模式标题及说明。[逐步定位与实测](../reports/shunt-save-dispatch-rt-ax86u-20261207.md)
- [x] 修复 ChinaDNS-NG 冷启动和会话到期后经 SOCKS 转发 TCP 首查返回 SERVFAIL。RT-AX89X 对照了直接 TCP、SOCKS、强制复用和四轮 13 秒空闲。已同步七平台包内二进制并移除热更新预查。[根因、连接编号与实测](../reports/chinadns-socks-idle-rt-ax89x-20261207.md)
- [x] 第 10 项已在 RT-AX89X 验证。6 次 HTTP 状态轮询由 6 次 SET 降为 0，6 次 Shell ACL 读取由 18 次降为 0。首次并发学习 MAC 只保存一次，邻居过期后仍可读取。[逐场景实测与日志增量](../reports/status-acl-writes-rt-ax89x-20261207.md)
- [x] TX-AX6000 上用隔离的 ext4 镜像验证 USB2JFFS 延迟挂载、重复及并发回调、插件停用。已核对 DNS、实际代理响应、进程和防火墙规则。[回调顺序与实测](../reports/usb2jffs-start-tx-ax6000.md)
- [ ] 待有测试 U 盘时，在 TX-AX6000 补验真实 USB 热插拔、带盘冷启动及软件中心接管。
- [ ] 单独评估链式代理与逐规则 IPv6 出口。[推荐表与源码](../reports/hnd-lts-review-20261206.md)

## 5. 发版与回退验证

- [x] 本地候选版 3.5.31 已更新版本号和 Changelog。七个平台的 21 个安装包通过两目录重建和清单校验。RT-AX89X 的 full、lite 均从正式 3.5.30 在线升级后离线回退，节点、订阅和分流引用保留。[发版核验记录](../reports/release-3.5.31-rt-ax89x.md)
- [x] node-tool 固定提交 [`8104ca9`](https://github.com/hq450/node-tool/commit/8104ca94ae8fc293c99b786f1ac302bf119d0b0f) 已推送到上游 main。九个工具子模块统一跟踪 main，固定提交均从上游复核。
- [ ] 待发布 fancyss 3.0 后，从公开地址下载更新清单与 14 个 full/lite 包并核对摘要。
