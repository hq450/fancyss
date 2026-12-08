# Xray-core 升级、兼容性与 XDRIVE 验证

2026 年 12 月 4 日，fancyss 的 Xray-core 从 `v26.6.1-94ffd50` 更新至 `v26.11.9-676eaf6`。测试服务端采用两个对应的上游发布版。候选 ARM64、ARMv7 和 ARMv5 文件来自 `v26.11.9` 官方资产，按发布 SHA256 核对后进行 UPX 压缩。仓库的自编译脚本已改用 Go `1.27.3`。 [旧版发布](https://github.com/XTLS/Xray-core/releases/tag/v26.6.1) · [新版发布](https://github.com/XTLS/Xray-core/releases/tag/v26.11.9) · [新版模块要求](https://github.com/XTLS/Xray-core/blob/v26.11.9/go.mod)

## 四组新旧组合

每格包含 VLESS/XHTTP、Shadowsocks AEAD、Shadowsocks 2022、Hysteria2 单端口和 Hysteria2 跳端口五个场景。服务器确认了全部 240 个 TCP 或 UDP 受控请求。跳端口场景还验证了跳转后请求成功，并用服务器的端口重定向计数确认多个目标端口实际收到了流量。新版两组以最终压缩字节重新跑完。

| 平台 | 测试设备 | 旧端→旧服 | 旧端→新服 | 新端→新服 | 新端→旧服 | XDRIVE 新端→新服 |
| --- | --- | --- | --- | --- | --- | --- |
| `hnd` | RT-AX68U | 通过 | 通过 | 通过 | 通过 | TCP、UDP 通过 |
| `hnd_v8` | RT-AX86U（home） | 通过 | 通过 | 通过 | 通过 | TCP、UDP 通过 |
| `mtk` | GS7 | 通过 | 通过 | 通过 | 通过 | TCP、UDP 通过 |
| `ipq32` | ZenWiFi BD4 | 通过 | 通过 | 通过 | 通过 | TCP、UDP 通过 |
| `ipq64` | TUF-BE6500 | 通过 | 通过 | 通过 | 通过 | TCP、UDP 通过 |
| `qca` | RT-AX89X | 通过 | 通过 | 通过 | 通过 | TCP、UDP 通过 |

旧 `arm` 使用官方静态 `GOARM=5` 文件。未压缩产物通过了 ARM926 用户态仿真的 `version` 检查，压缩文件通过 UPX 完整性检查和 ARMv7 实机启动。Linux 2.6 真机启动仍属推断。 [分发校验和](../../binaries/xray/v26.11.9-676eaf6/md5sum.txt)

## Hysteria2 和 Shadowsocks 迁移

- Hysteria2 旧 JSON 的 `finalmask.quicParams.udpHop` 会在运行时转换为 `finalmask.udp` 内的 `udphop`。多端口节点使用首个端口建连，已有的其他 UDP mask 保留。运行、分流和测速消费的 JSON 共用这项转换，因此已有节点和 `node-tool` 生成的旧产物均可继续使用。上下行速度同时留空时走 BBR，填写时仍检查数字和上下行配对。 [新版 UDPHop 配置](https://github.com/XTLS/Xray-core/blob/v26.11.9/infra/conf/transport_finalmask.go) · [fancyss 配置转换](../../fancyss/scripts/ss_base.sh)
- Shadowsocks 出站生成的旧 `uot` 和 `uotVersion` 会在运行时移除。关闭旧 UoT 后，两种 Shadowsocks 的原生 UDP 在四组都通过。额外让老客户端主动使用 UoT 时，两套测试服务器都通过 TCP、未收到 UDP 回包。使用新版时，对端需要开放原生 UDP。TLS obfs 的本地辅助程序只有 TCP，fancyss 将其按 TCP 节点处理。 [新版 Shadowsocks 配置](https://github.com/XTLS/Xray-core/blob/v26.11.9/infra/conf/shadowsocks.go)

## 在 fancyss 添加 XDRIVE 节点

新建或修改 Xray 节点时，在原有表单的「传输协议」选择 **XDRIVE**。服务器地址、端口、UUID、VLESS `encryption` 和 TLS 继续在原位置填写。首次选择 XDRIVE 时，底层传输安全默认使用 TLS。手动选择关闭后，切换编辑方式或重新打开节点都会保留该选择。已有 JSON 节点仍按原配置回填。传输协议下面会展开 Mux、XUDP 并发和存储后端。并发数、Region、HTTP 方法使用常规短输入框，存储服务和开关使用常规下拉框。URL、目录、Bucket、凭据等按内容伸缩，输入内容区宽度为 152 至 438 像素，超长值仍完整保存。选择 S3、Google Drive、template 或 local 后填写对应参数，使用原来的添加、修改或保存按钮提交。

勾选原有的「使用json配置」即可在 Xray JSON 文本框查看或粘贴完整配置，取消勾选后回填同一组字段。已有 XDRIVE 节点、订阅和原始 JSON 导入的节点都能在这个表单编辑。所有 XDRIVE 专用控件都在浏览器中编辑同一份草稿。节点用已有的 `xray_json` 一次保存完整配置，包含 `mux` 和 `streamSettings.xdriveSettings`。表单只改动编辑过的配置路径，保留其它出站、路由、未知字段和大整数。启动、测速、分流和订阅导出沿用同一份配置。[表单实现](../../fancyss/res/ss-xdrive.js)

在线订阅和离线链接导入遇到 `type=xdrive` 时，会显示行号和缺失项（UUID、地址/端口、`encryption`、`xdriveSettings`、`mux`），并提示用表单或完整客户端 JSON 添加节点。即使链接带齐这些键，当前也会明确提示无法无损导入该 URI 扩展。混合订阅继续处理其余可识别节点；全部被跳过的来源按订阅失败处理，保留现有节点。该提示不会回显链接或凭据。 [订阅入口](../../fancyss/scripts/ss_node_subscribe.sh)

洛杉矶服务器的 HTTPS `template` 和自建 S3 兼容存储均已通过 RT-AX89X 端到端验证。Google Drive 的真实账号测试仍待进行。所用旧版核心不支持本次的 XDRIVE 配置。 [XDRIVE 上游说明](https://github.com/XTLS/Xray-core/pull/7352)

### 独立解析器与订阅安全校验

`sub-tool 0.1.24` 在默认及 fancyss 输出格式下都会跳过 VLESS/XDRIVE URI。缺少字段时只提示行号和字段名；带齐字段的 URI 也会提示使用完整客户端 JSON。混合订阅的普通节点继续输出。只有 XDRIVE 链接时，解析命令返回失败并保留原输出文件。完整 JSON 仍走 Shell 导入入口。[解析器源码](../../tool/sub-tool/src/main.zig) · [回归测试](../../scripts/tests/xdrive-subscription.sh)

完整 JSON 的前端和订阅校验均接受 `tls`、`none`、空字符串、`null` 和省略的 security，原值原样保留。其它值（包括 `reality`）会阻止整批导入。RT-AX89X 上用两节点订阅复验了旧缓存重新校验、数组中第二个节点不合法、Base64 订阅倒序和整批 URI 被跳过。原节点 ID、主备节点和分流引用均保留，测试结束后已恢复配置。[订阅入口](../../fancyss/scripts/ss_node_subscribe.sh)

## RT-AX89X 整机验证

在该路由器的 fancyss `3.5.29` 上临时载入新版二进制和本次脚本。Shadowsocks 2022、Hysteria2 跳端口、XDRIVE 分别通过真实启动、SOCKS5 TCP/UDP 和单节点测速。Hysteria2 使用空带宽的 BBR 配置，跨过运行配置中的 30 秒跳转间隔后仍能转发，服务端确认了不同目标端口的命中。XDRIVE 也通过了分流模式启动和 TCP/UDP 转发。在实机提供的 Web 页面上确认了示例按钮和 JSON 校验逻辑。

通过透明入口成功请求受控目标，验证了分流规则新增、回退和保持 Xray 进程 PID 不变。实机的 `xapi-tool` 添加规则返回 `Unexpected` 时，热更新改走 Xray 内置 `adrules`，保留既有规则直到新规则写入。测试后恢复了原二进制、脚本和配置，洛杉矶测试监听和跳端口规则已清除。 [热更新实现](../../fancyss/scripts/ss_shunt_hot_reload.sh)

### XDRIVE 表单实机回归

在 RT-AX89X 的 Web 页面用表单新建 HTTPS template 节点，切换到完整 JSON 加入第二个出站、顶层 routing、TLS ALPN 和模板重试参数，再切回表单保存。刷新页面后，从「使用 JSON 配置」切回表单，只改动 Mux 并发数，再次保存。逐字段比对路由器 DBus 中的实际配置，包含额外加入的 64 位整数，值保持完整。

同一个保存的节点在普通模式下实际启动，SOCKS5 TCP、UDP 请求均收到受控服务端的预期响应。两轮插件单节点测速分别为 **1119 毫秒、1065 毫秒**。切换分流模式后，TCP、UDP 和透明代理通过。添加并回退分流规则期间 Xray PID 保持不变。另以仓库打包脚本在临时目录生成 QCA full 和 lite 包，均包含 XDRIVE 页面入口、表单资源、订阅脚本和对应的 Xray 二进制。

2026-12-05 在 RT-AX89X 的独立测试页面复验了统一后的编辑流程。通过原添加和修改按钮写入测试节点并重新加载，核对了节点 ID、1,610 字符的 VLESS encryption、第二个出站、顶层路由、存储扩展和 64 位整数。主面板保存请求也使用相同的完整 JSON。full 和 lite 页面分别验证了四种存储后端切换、导出草稿、普通 Xray 表单及普通 Xray JSON。测试结束后恢复了测试机节点数据。

随后在 RT-AX89X 的共享 Chrome 中，分别验证 full 和 lite 页面在 ASUSWRT、ROG、TS、TUF 四种皮肤下的表现。JSON 示例按钮保持单行，与页面常用按钮等高（26 CSS 像素）。XHTTP extra 与 FinalMask fm 弹窗可以确认、取消和清空，非法对象留在弹窗内供修正。编辑面板已移除草稿导出，节点分享页保留原始 JSON 下载。

实机新增并修改一个含多项 template 存储参数的节点，重新打开后保留了手选的关闭状态。读取 DBus 节点记录，使用随包 node-tool 分别生成测速和分流出站，两者的 `xdriveSettings` 和 `mux` 均与单一 `xray_json` 字段中的内容一致。

![四种皮肤下的 JSON 编辑弹窗](xray-json-editor-skins.png)

### XDRIVE 表单填写提示

随包核心的 Mux 和 XUDP 并发在 XDRIVE 下均接受 0–32767 的整数。Mux 留空或填 0–128 时按 128 运行，XUDP 留空或填 0 时沿用 Mux。S3 的 Region 留空使用 `us-east-1`，Path style 留空等同开启。Google Drive 使用文件夹 ID 和三项 OAuth 凭据。模板四个操作的 HTTP 方法留空均使用 GET，列表正则的第一个捕获组提取对象名，OAuth2 需要完整的 Token URL。[Mux 实现](https://github.com/XTLS/Xray-core/blob/v26.11.9/app/proxyman/outbound/handler.go) · [配置默认值](https://github.com/XTLS/Xray-core/blob/v26.11.9/infra/conf/transport_method.go) · [S3](https://github.com/XTLS/Xray-core/blob/v26.11.9/transport/internet/xdrive/s3.go) · [Google Drive](https://github.com/XTLS/Xray-core/blob/v26.11.9/transport/internet/xdrive/drive.go) · [模板](https://github.com/XTLS/Xray-core/blob/v26.11.9/transport/internet/xdrive/template.go)

RT-BE88U 的实际页面已验证四种后端的必填与留空提示、OAuth2 提示切换、错误输入阻止保存，以及合法配置通过保存前校验。测试在浏览器中拦截了保存请求，路由器的运行节点和服务进程保持原状。[表单回归](../../scripts/tests/xdrive-form.js)

### RT-AX89X 的 S3 存储实测

2026-12-05 在 RT-AX89X（QCA、ARMv7）上临时加载 QCA full 构建中的 XDRIVE 表单和 Xray `26.11.9-676eaf6`。存储使用洛杉矶服务器上的 HTTPS S3 兼容服务（rclone），采用路径式寻址和长期访问密钥，Session Token 留空。

| 验证项 | 实机结果 |
| --- | --- |
| 表单保存与重新编辑 | 全程使用非 JSON 表单。刷新后重新打开节点，核对两项 S3 凭据、Endpoint、Region、Bucket、存储前缀、TLS、ALPN 和 Mux。把 Mux 并发从 128 改为 129，保存并刷新后读回 129，再改回 128。最终节点配置与洛杉矶客户端配置一致。 |
| 启动与测速 | 普通模式启动成功。经插件 SOCKS 入口发出 HTTPS 请求，外部站点回报洛杉矶出口 IPv4。fancyss 单节点 Web 延迟为 **496 毫秒**。 |
| 分流命中与对照 | 在分流模式下，将一个精确域名指向 S3 节点，默认出口设为直连。使用匹配和未匹配的 HTTP 主机名向同一目标 IP 和端口各发一个请求。透明入口各记录一次转发，服务端分别观察到洛杉矶出口和原 WAN 出口。 |

测后已移除临时节点，还原 fancyss `3.5.29`、Xray `26.5.9` 和插件关闭状态。原有 105 个节点、主备引用、355 项相关 DBus 键、14 项 NVRAM 设置、备份文件、防火墙、ipset 和策略路由均与测试前一致，本机 DNS 查询成功。

### 完整 JSON 订阅与原始配置导出

在「订阅管理」新增订阅 URL。订阅可以返回一份完整 Xray 客户端配置，也可以返回由多份配置组成的 JSON 数组，支持明文和 Base64。每份配置的第一个出站须为 VLESS/XDRIVE，其余出站、路由和扩展字段保存在同一个节点中。节点名称依次取顶层 `remarks`、第一个出站的 `tag`、地址和端口。有多个节点时，为每份配置填写可区分且稳定的 `remarks`，便于在主备和分流列表中辨认。

在节点的分享窗口点击 **导出原始 JSON** 可下载已保存的配置。文件带有该节点的存储凭据。重新导入时，在「订阅管理 → 链接 / JSON 导入」选择文件或粘贴内容，点击 **解析并保存为节点**。也可以直接把下载的文件用作订阅响应。导入会去掉字符串之外的排版空白，保留字符串内容和数值精度。 [页面实现](../../fancyss/webs/Module_shadowsocks.asp) · [订阅实现](../../fancyss/scripts/ss_node_subscribe.sh)

| RT-AX89X 验证项 | 结果 |
| --- | --- |
| 浏览器文件往返 | 在实机 Web 页面下载节点 JSON，用文件选择框重新导入为本地节点，再以该文件作为在线订阅内容。下载文件与两次导入后 DBus 中的配置逐字节一致，覆盖第二个出站、顶层路由、TLS、存储字段、中文、转义字符和 64 位整数。 |
| 订阅身份 | 同一订阅的两个节点分别设为主节点、备用节点，两条分流规则分别引用这两个节点，分流默认目标引用主节点。原样更新、倒序并修改两个节点参数、再次原样更新后，ID 始终为 235 和 236。核对主备、分流默认目标、两条规则的 ID 和身份值，均对应更新后的节点。 |
| 分流停用时更新 | 在普通模式下更新被分流规则引用的节点参数，已保存规则及默认目标也会同步身份值，供下次切回分流模式使用。 |
| 错误订阅 | 在两个有效配置之间插入残缺配置，插件明确提示第 2 项有误，保留两节点及已有引用。 |

此次实机测试使用独立订阅和合成凭据，结束后恢复了 RT-AX89X 原配置。

### Hysteria2 订阅、分享与跳端口实测

`sub-tool` 0.1.18 可以解析单端口，但会跳过地址中含端口范围的节点；遇到 `mport` 时只取地址里的端口。原 Shell 解析器识别范围和 `mport`，但会把 `%2C` 当作端口文本保存。两条路径原先都忽略自定义跳转间隔。

更新后，两条路径都接受单端口、逗号分隔的列表和闭区间。非空 `mport` 优先于地址中的端口，经过 URL 解码后再校验。分享采用 Hysteria2 官方的地址多端口写法。固定间隔通过查询扩展 `hopInterval=7s` 分享，导入也接受整数秒和键名 `hop-interval`、`hop_interval`。未填写时沿用 30 秒，最小值 5 秒。单端口会保留显式间隔，运行时只在多端口节点生成跳转配置。 [官方 URI 格式](https://v2.hysteria.network/docs/developers/URI-Scheme/) · [上游端口跳转说明](https://v2.hysteria.network/docs/advanced/Port-Hopping/)

用同一组链接、相同的节点模式运行 `sub-tool` 0.1.19 和路由器 Shell，核对节点类型、名称、模式及所有输出的 `hy2_*` 字段，三组一致。附加样例覆盖 IPv6、缺省 443、端口边界、倒序区间、空列表项及过短间隔。旧解析缓存会在下次同步时重建。

RT-AX89X 从在线订阅导入三个节点，用真实 Web 分享窗口生成链接，再从订阅管理页重新导入为本地节点。读取 DBus 核对端口、间隔与密码后，分别启动三个重新导入的节点。核对了普通模式和插件单节点测速实际使用的 Xray 配置，并通过 SOCKS5 发起 TCP、UDP 请求。对两个跳端口节点，在同一个 Xray 进程内跨过指定间隔后继续请求；测速单独进行，洛杉矶端口计数在测速开始前读取。

| 输入形式 | 重新导入后的端口 | 保存的固定间隔 | 最终构建的单节点测速 | 洛杉矶服务端取证 |
| --- | --- | --- | --- | --- |
| 单端口 | `26449` | 9 秒 | 175 ms | 服务端收到 TCP、UDP 和测速请求，跳转规则计数无增长 |
| 地址中的范围 | `26460-26464` | 7 秒 | 166 ms | UDP 重定向计数增量为 26460 × 1、26461 × 2 |
| `mport=26460%2C26462-26464` | `26460,26462-26464` | 8 秒 | 174 ms | UDP 重定向计数增量为 26460 × 2、26463 × 2、26464 × 1 |

测试结束后，逐项核对 RT-AX89X 的原始程序、DBus、相关 NVRAM 项和停用状态。洛杉矶临时监听和测试专用 NAT 链已清理，原有服务保持运行。

用 Zig 0.15.2 构建 `sub-tool` 0.1.19（`cf5e55a`）和 `node-tool` 0.1.17（`db35f61`）。两个工具都已核对五份架构产物的 SHA256，并逐包检查七个路由器平台的 full、lite 测试包。工具源码提交保存在本地子模块。Hysteria2 专项 Zig 测试通过，`node-tool` 的 10 个测试通过。`sub-tool` 的 19 个测试断言通过，全套命令仍因 5 个测试报告泄漏而返回失败；用修改前的源码复测，同样有 5 个测试报告泄漏。 [sub-tool 校验和](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/sub-tool/SHA256SUMS-v0.1.19) · [node-tool 校验和](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/node-tool/SHA256SUMS-v0.1.17)

### Xray 普通表单、XHTTP extra 与 FinalMask

用同一组最小配置分别执行 `v26.6.1`、`v26.11.9` 的 `xray run -test`。两个版本均拒绝旧 HTTP 传输名 `h2`、`h3`、`http` 及旧 `quic`，也均拒绝旧 `xtls` 安全层和 VLESS 的 origin、direct、splice 系列 flow（含各自的 `-udp443` 形式）。这些限制在本次二进制升级之前已经存在。TCP/RAW、mKCP、XHTTP 均保留；WebSocket、gRPC、HTTPUpgrade 有弃用告警，配置校验仍通过。新版 mKCP 的配置构建器忽略旧 header 和 seed。 [传输枚举](https://github.com/XTLS/Xray-core/blob/v26.11.9/infra/conf/transport_internet.go) · [mKCP 构建器](https://github.com/XTLS/Xray-core/blob/v26.11.9/infra/conf/transport_method.go) · [VLESS flow 校验](https://github.com/XTLS/Xray-core/blob/v26.11.9/infra/conf/vless.go)

新建节点只显示可选的传输；已保存的旧值显示「已移除，需迁移」，保留原值直到用户修改。旧节点需先和服务商确认新的传输、路径、TLS 和流控，再编辑或替换。旧 QUIC 常见迁移目标为 XHTTP stream-one 配 HTTP/3；使用 HTTP/3 时可在完整 JSON 中指定 ALPN h3。普通 HTTP/2 的 TLS ALPN h2 仍然有效。待迁移节点会单独标记测速失败，有效节点仍可使用同一套测速缓存。

在 Xray 普通表单，选择 `xhttp` 后点击传输协议旁的 **XHTTP extra** 填写可选 JSON 对象。**FinalMask fm** 仍使用自己的「编辑 JSON」按钮。「确定」应用本次编辑，「取消」保留打开前的值，清空后确定可移除该项。VLESS 和标准 VMess AEAD URI 按查询参数导入和导出；两者在 Xray 配置中分别写入 `streamSettings.xhttpSettings.extra` 和 `streamSettings.finalmask`。插件保留嵌套及扩展字段，具体生效项由 Xray 核心决定。 [上游分享字段测试](https://github.com/XTLS/libXray/blob/main/share/share_fields_test.go)

**RT-AX89X 实机回归。** 在线订阅同时包含 XHTTP、TCP 和一个旧 QUIC 节点。在真实 Web 页面核对新建选项和账号页、编辑页的迁移提示，修改 XHTTP header 与 fm 的嵌套值，再分享并离线导入。逐字段核对 DBus、普通启动配置、原生测速生成器和 Shell 回退生成器的出站配置。覆盖独立下载连接 `downloadSettings`、`xmux`、TCP mask、QUIC 参数、空数组、`null`、`false`、特殊字符及大整数 `9007199254740993`。

| 从分享链接重新导入的节点 | 插件启动 | 插件单节点测速 | 洛杉矶受控目标 |
| --- | --- | --- | --- |
| VLESS / XHTTP，含 extra 和 fm | 通过 | 610 ms | 收到 TCP、UDP 和测速请求 |
| VLESS / TCP，含 fm | 通过 | 608 ms | 收到 TCP、UDP 和测速请求 |

旧 QUIC 节点保持原值，未进入公共出站缓存，单独测速返回失败。测试后恢复 RT-AX89X 的原始程序、DBus、相关 NVRAM 和停用状态，清理了洛杉矶临时服务和监听。

`sub-tool` 0.1.21（`5ab29df`）与 `node-tool` 0.1.19（`a625039`）均为本地子模块提交。核验了五个架构的分发校验和及七个平台的 full/lite 包。`node-tool` 的 13 项测试通过；`sub-tool` 的 Xray 专项通过，完整测试的 21 项断言通过，命令仍因 5 项既有内存泄漏报告返回失败。修改前的 0.1.20 已复现相同报告。 [sub-tool 校验和](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/sub-tool/SHA256SUMS-v0.1.21) · [node-tool 校验和](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/node-tool/SHA256SUMS-v0.1.19)
