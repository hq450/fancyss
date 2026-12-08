# TUIC 升级与兼容性验证

2026 年 12 月 4 日，fancyss 的 `tuic-client` 从 `v1.8.1` 更新至 `v2.1.0`。两代客户端和服务端使用 TUIC v5，本次验证使用默认 Quinn、`h3` ALPN 和公开可信证书。 [2.0 发布说明](https://github.com/Itsusinn/tuic/releases/tag/v2.0.0) · [2.1 发布说明](https://github.com/Itsusinn/tuic/releases/tag/v2.1.0)

## 六个平台实测

洛杉矶机器上的留存 `1.7.1` 服务端用于先建立基线。上游 `1.8.1` 发布附件已下架，从保留的上游 `1.8.1` 源码提交 `bba528e` 构建了同版本服务端，随后补跑对应旧服务端的两组。构建使用 Rust `1.95.0`、默认 AWS-LC 和 `jemallocator`，临时工作树把 `Cargo.lock` 中四个工作区软件包的本地版本号从 `1.8.0` 对齐到 `1.8.1`，保留第三方依赖锁定。新版服务端采用上游 `2.1.0` 的 x86_64 musl 产物。 [1.8.1 源码提交](https://github.com/Itsusinn/tuic/commit/bba528ee4efa6b0ac6297417273631acc85e9926)

下表旧端和旧服均为 `1.8.1`，新端和新服均为 `2.1.0`。每格走独立测试配置，验证客户端启动、SOCKS5 TCP、SOCKS5 UDP ASSOCIATE 和服务器侧受控回包。IPv4 主矩阵共 24 组、48 个数据面用例通过。`1.7.1` 服务端另外跑过 12 组，两代客户端的 TCP 和 UDP 均通过。

| 平台 | 测试机 | 客户端架构 | 旧端→旧服 | 旧端→新服 | 新端→新服 | 新端→旧服 |
| --- | --- | --- | --- | --- | --- | --- |
| `hnd` | RT-AX68U | ARMv7 | 通过 | 通过 | 通过 | 通过 |
| `hnd_v8` | RT-AX86U（home） | ARM64 | 通过 | 通过 | 通过 | 通过 |
| `mtk` | GS7 | ARM64 | 通过 | 通过 | 通过 | 通过 |
| `ipq32` | ZenWiFi BD4 | ARMv7 | 通过 | 通过 | 通过 | 通过 |
| `ipq64` | TUF-BE6500 | ARM64 | 通过 | 通过 | 通过 | 通过 |
| `qca` | RT-AX89X | ARMv7 | 通过 | 通过 | 通过 | 通过 |

RT-AX89X 还验证了端口不可达时在首次业务前退出、证书域名不匹配时拒绝握手、错误密码无法转发。单独重启 `2.1.0` 服务端后，同一个客户端进程恢复了 TCP 和 UDP 转发。

在 GS7 和 RT-AX89X 上另外固定服务器 IPv6 地址，仍使用证书域名完成校验。四组组合共 8 组 IPv6 入站测试也收到了 TCP 和 UDP 回包，受控目标仍是 IPv4。

## 启动与测速适配

`2.1.0` 仍能读取 `relay` 格式，但拒绝旧脚本写入的 `relay.startup_mode`。fancyss 的启动和测速共用 JSON 生成逻辑，自动为 `2.x` 写 `lazy: false`，为运行中的 `1.x` 二进制保留 `relay.startup_mode: "eager"`。已有节点和订阅仍沿用 `relay`，无需重录。正式启动继续使用动态域名解析，测速路径保留独立的地址覆盖能力。 [上游配置文档](https://rust-proxy.github.io/tuic/client/) · [配置生成](../../fancyss/scripts/ss_base.sh)

在 RT-AX89X 的 `3.5.29` 上临时替换候选二进制和对应函数，通过 fancyss 正常启动 `tuic-client` 和 `ipt2socks`。实测插件 SOCKS5 的 TCP、UDP、外网 HTTPS 出口和原生单节点测速。测速测试端点支持 Webtest 发出的 HTTP HEAD 请求。测试后恢复该路由器的原二进制、脚本、配置和停用状态。

## ARM 与打包输入

ARM64 与 ARMv7 musl 资产已核对上游 SHA256，压缩后再核对分发 MD5。`ipq64` 使用 `bin-mtk` 的 ARM64 输入，旧 `arm` 包沿用 ARMv7 输入。旧 `arm` 使用软浮点静态 ARMv7 ELF，未压缩文件在 QEMU Cortex-A9 能执行 `--version`。同一 UPX 分发文件已在实际 ARMv7 路由器启动，用户态仿真无法运行该 UPX 文件。老 BCM470x 的 Linux 2.6 启动仍属推断。 [分发校验和](../../binaries/tuic-client/v2.1.0/md5sum.txt) · [打包脚本](../../build.sh)

## TUIC URI 分享往返与实机验证

同一组 TUIC v5 链接分别交给随包的 `sub-tool` 和 RT-AX89X 的 Shell 解析函数。旧版 0.1.19 的两条路径都遗漏了 UDP 模式、禁用 SNI 和 0-RTT 开关，能识别 `congestion_control`，但会忽略连字符别名。对地址栏中的转义密码，旧 Zig 路径保留了转义文本，旧 Shell 路径可能重复解码。旧 Zig 路径还会把跳过证书验证写成 JSON 字符串。

`sub-tool` 0.1.20 和 Shell 现能生成等价的 relay 配置。样例覆盖默认值、显式 true/false、地址栏和查询参数中的凭据、IPv6、自定义 SNI、固定 IP、多项 ALPN、参数别名和别名冲突时的优先级。无效 UDP 模式、拥塞控制或布尔值均会跳过该节点。新增的 schema2 离线节点直接保存 relay JSON，修正了分享再导入时 JSON 多编码一层的问题。 [参数和 URI 示例](../tuic_usage_on_fancyss.md#tuic-v5-分享链接sub-tool-0120-起) · [上游客户端配置](https://github.com/Itsusinn/tuic/blob/v2.1.0/crates/tuic-client/src/config.rs)

在 RT-AX89X 的 fancyss 页面分享三个在线订阅节点，并将生成的链接重新导入为本地节点。逐字段比对 DBus 保存的完整 relay，然后从这些本地节点启动插件，对照普通运行与测速专用配置。最终一轮使用含百分号编码字面量、加号、空格、分隔符和中文的临时密码，三组均启用证书校验。洛杉矶受控目标确认收到各组的 TCP、UDP 和测速请求。

| UDP 模式 | 拥塞控制 | 连接场景 | TCP / UDP 回包 | 单节点测速 |
| --- | --- | --- | --- | --- |
| native | bbr | 域名动态解析，显式关闭 0-RTT | 均通过 | 167 ms |
| quic | cubic | 直接连接 IPv4，另设证书名称，开启 0-RTT 选项 | 均通过 | 168 ms |
| quic | newreno | 通过别名和查询参数导入，固定 IP、独立证书名称、关闭 SNI 发送 | 均通过 | 178 ms |

以上测速是插件的延迟结果。0-RTT 检查覆盖配置值及其开启时的建联，未测量会话恢复的早期数据。测试后恢复 RT-AX89X 的原始程序、DBus、相关 NVRAM 项和停用状态，洛杉矶临时服务、监听和本轮测试凭据已清理。

`sub-tool` 0.1.20 源码提交为 `d374c9b`，已在本地子模块提交。用 Zig 0.15.2 构建五个架构产物，核对 SHA256 和七个平台的 full/lite 包，TUIC 客户端仅随 full 包分发。新增 TUIC 专项测试通过；全套 20 个测试断言通过，命令仍因 5 个测试报告内存泄漏而返回失败。相同工具链运行修改前源码也有这 5 项报告。 [分发校验和](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/sub-tool/SHA256SUMS-v0.1.20)

## TUIC 2.x 原生配置、Quiche 与 ECH

在同一个 RT-AX89X（QCA、Linux 4.4、随包 ARMv7 客户端）和洛杉矶服务器之间，分别部署了 TUIC 2.1.0 的 Quinn 服务端和启用 ECH 的 Quiche 服务端。两个服务端使用同一张受信任证书。服务端临时生成 X25519 密钥，路由器只收到公开的二进制 ECHConfigList。 [上游客户端配置](https://github.com/Itsusinn/tuic/blob/v2.1.0/crates/tuic-client/src/config.rs) · [上游 ECH 说明](https://github.com/Itsusinn/tuic/blob/v2.1.0/docs/ech.md)

| 评估项 | 实际收益 | fancyss 的选择 |
| --- | --- | --- |
| 原生 JSON | 顶层连接参数、TLS 和后端专属参数分别保存，便于使用服务商给出的 2.x JSON。旧 `relay` 最终也由核心迁入同一运行模型。 | 支持 Web 新建、编辑和保存原生 JSON；保留已有节点及 URI 的 `relay` 布局。插件继续管理本地监听、测速端口及立即建联。 |
| Quiche | 提供另一种 QUIC 实现，可以连接 Quinn 或 Quiche 服务端；在本型号上还能提供 ECH。 | 按节点通过 `backend.mode` 选择，默认仍为 Quinn。启动和测速均为 Quiche 指定固件 CA 文件。 |
| ECH | 加密 TLS ClientHello 的内部域名。网络仍能看到目标地址和外层公开名称。 | 支持通过原生 JSON 引用路由器上的公开 ECHConfigList。使用者分发、轮换文件；高级节点导出完整 JSON，避免通过普通 URI 丢失 ECH 要求。 |

**证书与 ECH 对照。** 随包 Quiche 在 RT-AX89X 上保持证书校验时最初握手超时。固定服务端和配置，仅设置 `SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt` 后，Quiche 对两种服务端的 TCP、UDP 均通过。Quiche 客户端对配套的 Quiche 服务端成功使用 ECH；改用错误 ECH 公钥、改连未启用 ECH 的 Quinn 服务端，或改用证书不匹配的内部域名时，请求全部失败，受控目标均未收到业务流量。随包 ARMv7 Quinn 客户端启用 ECH 则明确报缺少 AWS-LC HPKE；上游 ARMv7 musl 构建选择 ring。本轮仅在 RT-AX89X 真机验证。 [发行目标参数](https://github.com/Itsusinn/tuic/blob/v2.1.0/.github/target.toml)

**同条件比较。** RT-AX89X 单独运行最终分发二进制，连接同一洛杉矶 Quinn 服务端，两个客户端后端均使用 cubic、native UDP、h3 和证书校验。按 Quinn、Quiche、Quiche、Quinn 的顺序独立启动，每次预热两次，再测五次短 HTTP GET。Quinn 的十次中位耗时为 168.5 ms（167.1–175.5 ms），两次进程 RSS 为 6180–6224 KiB；Quiche 为 177.4 ms（171.1–190.2 ms），RSS 为 7180–7204 KiB。该对照衡量短请求耗时和当时进程驻留内存，未测大流量吞吐或弱网性能。

**整机验证。** 通过 RT-AX89X 的真实 Web 页面添加四个节点，刷新页面并逐字段核对实际保存的 JSON。再次编辑 Quiche＋ECH 节点的后端超时后，其他字段全部保留；其原始 JSON 下载内容与 DBus 一致。普通旧节点仍可生成 TUIC URI。随后使用同一份已保存的旧节点分别运行 2.1.0 和 1.8.1，DBus 节点内容保持一致。

| 客户端与节点 | 洛杉矶服务端 | TCP 和 UDP 回包 | fancyss 单节点测速 |
| --- | --- | --- | --- |
| 2.1.0，旧 relay | Quinn | 通过 | 175 ms |
| 2.1.0，原生 Quinn，域名动态解析 | Quinn | 通过 | 177 ms |
| 2.1.0，原生 Quiche，固定 IP 与独立证书名称 | Quinn | 通过 | 176 ms |
| 2.1.0，原生 Quiche＋ECH，校验证书 | Quiche＋ECH | 通过 | 178 ms |
| 1.8.1，同一个旧 relay 节点 | Quinn | 通过 | 166 ms |

五组均核对普通运行及测速进程的配置和服务端请求标记。自定义 JSON 中的本地监听和转发端口保留在已保存节点内，运行时由 fancyss 替换为插件分配的本地 SOCKS 监听。

`node-tool` 0.1.18（本地子模块提交 `63aac30`）补齐了 TUIC 端点提取。在 RT-AX89X 分别核对两类节点的列表地址、端口及直连域名缓存，固定 IP 的节点也按实际拨号地址识别。11 个 Zig 测试通过，五份分发产物 SHA256 和七个平台的 full/lite 测试包均已核对。测试后已恢复 RT-AX89X 原始程序、DBus、相关 NVRAM 和停用状态；洛杉矶临时服务、监听与 ECH 测试密钥已清理。 [分发校验和](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/node-tool/SHA256SUMS-v0.1.18)
