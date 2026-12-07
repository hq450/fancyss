# GS7 上的 Shadowsocks 混淆与 PPPoE 重拨

GS7（MTK，Linux 5.4.281）用普通 SS、HTTP 混淆和 TLS 混淆三种节点连接洛杉矶的受控服务。测试从本地 `3.0@c2d871d` 开始。自 3.5.29 起，SS HTTP 混淆使用 Xray 的 TCP HTTP header。普通模式的 SS TLS 混淆仍使用随包的 `obfs-local`，Xray 的 Shadowsocks 出站指向它的本地监听端口。[原问题 #33832](https://github.com/hq450/fancyss/issues/33832) · [版本记录](../../Changelog.txt)

| SS 节点 | 普通启动 | 分流面板 | 测速生成的配置 |
|---|---|---|---|
| 无混淆 | Xray 直连服务端 | 支持 | 无辅助进程 |
| HTTP 混淆 | Xray 原生 HTTP header | 支持 | 无辅助进程 |
| TLS 混淆 | Xray 转发到本机 obfs-local | 当前拒绝此类节点 | 需要独立的 wt-obfs |

## 重拨与辅助进程退出

在 GS7 上先停再启 WAN0 拨号，确认 PPP 接口消失并取得新的接口索引。随后等待固件自行触发 WAN/NAT 回调，从活动的 23456 SOCKS 入口向洛杉矶测试源站发送 TLS 校验通过的 HTTPS 请求。三个协议入口仅转发到受控源站。

| 版本与节点 | PPP 接口索引 | 重拨前 / 后 | 观测 |
|---|---|---|---|
| 基线，无混淆 | 65 → 130 | 204 / 204 | Xray 恢复，未启动混淆辅助进程 |
| 基线，TLS 混淆 | 130 → 132 | 204 / 204 | 固件回调后 Xray 和 obfs-local 均已启动 |
| 修复版，TLS 混淆 | 132 → 134 | 204 / 204 | 辅助进程在 Xray 配置指定的端口就绪 |
| HTTP 混淆，原模板对 Xray HTTP 服务端 | 134 → 136 | 204 / 204 | 原生 HTTP header 对照，未启动 obfs-local |
| HTTP 混淆，新模板对 simple-obfs 服务端 | 136 → 138 | 204 / 204 | 使用正式包内的 Xray 原生配置，未启动 obfs-local |

真实重拨这几轮均恢复。为了单独验证工单所述的「Xray 还在、辅助进程已经退出」，保持 PPP、地址、DNS 和已保存的 WAN 上下文不变，只结束测试节点对应的 obfs-local。此组将 DNS 显式选为当时实际运行的 SmartDNS，以免专属 DNS 临时切换导致完整重建，掩盖辅助进程缺失。

- 在基线版本，结束 obfs-local 后 Xray PID 32529 和 SOCKS 监听仍在。同线路 NAT 回调返回 0，日志显示只重新加载了防火墙，之后 HTTPS 仍然失败。
- 修复后同样的回调检查 Xray 实际配置中的本地 SS 端口、辅助进程 PID 文件、可执行文件及监听归属。辅助缺失时走完整重建，HTTPS 恢复 204。健康时再次触发 NAT 回调，Xray PID 6518 和辅助 PID 6438 都保持不变。
- 用另一个进程占用丢失的辅助端口时，回调同样重建配置。无关监听保留，Xray 使用新的 obfs-local 端口，HTTPS 返回 204。该检查在事件或配置应用时运行。[就绪检查回归](../../scripts/tests/partial-apply.sh)

## HTTP 握手与生成器

上游 simple-obfs 校验 HTTP/1.1 请求中的 `Upgrade: websocket`。原模板只有 `Connection: keep-alive`。在同一 GS7、端口、服务端及凭据上，原模板的请求超时，仅改为 `Connection: Upgrade` 并加上 `Upgrade: websocket` 后，HTTPS 返回 204。洛杉矶回环上的独立 Xray 客户端得到相同结果。底层继续使用 TCP 的 HTTP 伪装。[上游服务端校验](https://github.com/shadowsocks/simple-obfs/blob/master/src/obfs_http.c#L181-L206)

- 普通启动和测速的 Shell 回退共用同一个 HTTP 模板。GS7 用 Shell 回退生成的出站单独建联，HTTPS 返回 204。
- 分流和测速的原生生成器由 node-tool 0.1.22 提供。使用实际分流配置时，只将测试目标的连接送入插件的透明入口，`fss_qa_http_ip` 命中 HTTP 节点 `proxy1460`，该出站累计增加 3,065 字节，HTTPS 返回 204。
- 插件单节点测速为 347 ms。为保留用户已有的测速记录和订阅节点，批测在 GS7 私有挂载、独立 skipd 中走包内批测入口，仅放入三个测试节点。无混淆、HTTP、TLS 分别返回 351、354、357 ms。
- 将 0.1.21 真实生成的旧缓存交给新版测速和分流准备入口，两份都重建为 `20261207_ss_http_upgrade`，含新请求头。空 Host、非空 Host 和旧缓存拒绝行为有独立回归。[模板与缓存回归](../../scripts/tests/ss-http-obfs.sh)

## 源码、产物与恢复

node-tool 固定源码为 `8104ca9`，Zig 0.15.2 的 16 项测试通过。五种 Linux 架构独立构建两次，逐文件 SHA-256 一致。七个分发目录和 21 个安装包已逐个核对架构映射、node-tool 摘要和包内脚本。GS7 实测使用 MTK full，SHA-256 为 `a4561435168a83e237e3eab54dcf96dddda72c192540083e8ed6babf0fd55247`。[分发摘要](../../binaries/node-tool/SHA256SUMS-v0.1.22)

测后恢复 GS7 原插件、255 个节点、模式 7 的分流配置和先前的活动日志。插件 DBus、包内原文件、挂载、持久 WAN 设置与测前一致。PPPoE 已连通，国内和国外状态探测均通过。洛杉矶临时服务和凭据已清理。
