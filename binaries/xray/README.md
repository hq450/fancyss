# Xray-core 源码定制、裁剪与编译说明

本目录用于管理 fancyss 使用的 [XTLS/Xray-core](https://github.com/XTLS/Xray-core) 二进制（`arm64`、`armv7`、`armv5` 纯静态 Go 构建），以及针对上游源码的模块化补丁集，提供四种获取/编译方式：

| 脚本 | 方案 | 说明 | 默认输出目录 |
| :--- | :--- | :--- | :--- |
| `get_latest.sh` | 官方预编译 | 直接拉取 GitHub Releases 官方 zip 并 UPX 压缩（不含 fancyss 定制特性） | `v<ver>/` |
| `make_latest.sh` | 完整源码编译 | 从源码全量编译官方全部模块（与上游 release 一致，不含 fancyss 定制特性） | `v<ver>-<sha>/` |
| `make_latest_lite.sh` | **方案 B（Lite · fancyss 主力版本）** | 从 `patch/<ver>-<sha>/` 应用 fancyss 源码补丁集：**在保留全部客户端代理协议（含 WireGuard / MASQUE）、内置 `app/dns` 与 `observatory/burstObservatory` 的前提下裁剪路由器无关模块，并集成虚拟节点双轨探活/调度/日志与透明代理增强** | `v<ver>-<sha>-lite/` |
| `make_latest_minimal.sh` | **方案 C（Minimal，保留 DNS）** | 极限体积裁剪实验方案：在裁剪基线基础上进一步移除 `proxy/wireguard`、`proxy/masque`、`transport/internet/masque` 与 `proxy/tun`，保留内置 `app/dns` | `v<ver>-<sha>-minimal/` |

---

## 一、为什么 fancyss 需要对 Xray-core 源码进行裁剪与定制？

fancyss 的主力 Xray 二进制（`make_latest_lite.sh` 产出）并非单纯做体积瘦身，而是出于以下四类面向路由器透明代理场景的实际工程需求，对上游 Xray-core 源码做了可控、可审计的模块化定制：

1. **路由器闪存/内存受限下的精准体积裁剪**
   随着 Xray-core `v26.x` 不断引入嵌入式 Lua 引擎（`gopher-lua` / `gopher-luar`）、Linux 内核 TUN 管理（`vishvananda/netlink`）、UPnP/NAT-PMP 端口映射（`libp2p/go-nat` + `goupnp`）、TOML/YAML 解析器、服务端入站及大量离线密钥生成 CLI 工具，`v26.11.9-676eaf6` 完整版 `xray_arm64` 原始体积已达 **31.44 MiB**，UPX 极限压缩后仍需 **7.72 MiB**。在 fancyss 路由器透明代理客户端场景中，这些服务端/桌面端模块完全不会被调用，但因 Go 的静态注册链会被整包编入。裁剪后可稳定缩减 **21%–22%（约 1.65 MiB）** UPX 体积，且对客户端协议与传输层零妥协。
2. **虚拟节点（Virtual Node）双轨探活、调度与可观测性**
   fancyss 3.7+ 将故障转移与节点优选统一下沉到 Xray 原生虚拟节点（Balancer + BurstObservatory），而上游原生实现存在明显局限：
   - `selector` 仅支持前缀匹配，会导致 `proxy1` 误命中 `proxy14`；
   - 缺少按序主备（`failover`）原生策略，且 `leastPing` / `leastLoad` 缺少滞回容差、切换冷却期与单出口防跳 IP 约束，在延迟接近的同地区节点间容易频繁抖动切换；
   - 仅靠慢速周期轮询无法兼顾“当前主出口故障秒级让位”与“备用池低开销定期体检”，也缺乏国内 WAN 断网预检（本机断网时容易盲目轮询误切）；
   - 缺少按需立即复测 RPC（`ProbeNow`）、手动锁定/解锁出口以及面向排障的内存环形调度事件日志。
3. **透明代理 `routeOnly: false` 模式下的直连与 TPROXY QUIC 回包修复**
   为了避免路由器本地 DNS 拿到 CDN 漂移 IP，fancyss 在透明代理 `dokodemo-door` 入站默认开启 `sniffing` 并采用 `routeOnly: false`（将嗅探到的域名还原交由远端代理服务器就近解析）。但该模式在上游源码中有两处路由器透明代理痛点：
   - **直连回落重新解析问题**：命中 `freedom` 直连的流量若已被嗅探改写为域名，上游会再次触发本地 DNS 解析，既增加延迟、可能引发 DNS 环路，也会破坏局域网客户端自定义 `hosts` 或优选 IP；
   - **TPROXY UDP/QUIC 回包源 IP 漂移问题**：TPROXY UDP（如 HTTP/3 QUIC）经远端重新解析后，远端可能通过 `b.UDP` 返回解析到的新区域 IP，若 `dokodemo` 按 `b.UDP` 伪造源 IP 回写给局域网客户端，客户端会因四元组源 IP 不匹配而丢弃回包。
4. **内核能力标识与防误替换校验**
   部分用户习惯手动从上游 GitHub Release 下载原版 `xray` 替换路由器内核。由于原版内核不包含 fancyss 虚拟节点双轨扩展，fancyss 在编译期通过 `-ldflags` 向 `core.intro` 注入能力标记 `[fancyss-vnode:v2]`，启动脚本在检测到启用虚拟节点却缺失该标记时会给出清晰日志告警并中止启动，避免静默异常。

---

## 二、源码修改清单与 Patch 文件索引

所有针对 Xray-core 源码的修改均以标准 Unified Diff（`git apply` 格式）拆分存放在：

```text
binaries/xray/patch/
├── v26.11.9-676eaf6/                         # 旧版补丁集（历史归档）
├── v26.12.22-cb0b20e/                        # 上一版补丁集（历史归档）
└── v26.12.31-b1ed35b/                        # 当前主力补丁集（适配 v26.12.31 session/Outbound 接口重构）
    ├── 01-lite-trim.patch                    # 1. Option B (Lite) 体积裁剪与基础模块保留
    ├── 02-vnode-dualtrack-observatory.patch  # 2. 虚拟节点双轨探活、调度策略、事件日志与 gRPC 扩展（软链复用）
    ├── 03-transparent-freedom-origip.patch   # 3. 透明代理 freedom 直连保留原始目的 IP（软链复用）
    ├── 04-tproxy-udp-sniff-reply-pin.patch   # 4. TPROXY UDP/QUIC 嗅探覆盖回包源 IP 锁定
    ├── 05-handler-add-outbound-json.patch    # 5. HandlerService JSON 出站直注与轻量标签枚举（软链复用）
    ├── 06-observatory-hot-update-and-startup-probe.patch # 6. Observatory 热更新 RPC 与首测容错重试（软链复用）
    ├── 07-transparent-sniff-preserve-ipv6.patch # 7. 透明代理 routeOnly=false 时保留 IPv6 原目标地址（软链复用）
    ├── 08-transparent-sniff-preserve-cn-domain.patch # 8. 透明代理 routeOnly=false 时对 .cn 域名保原 IP（软链复用）
    ├── 09-proxy-mieru-outbound.patch          # 9. 原生内嵌 Mieru 客户端出站协议（TCP/UDP/端口范围/链式拨号）
    └── 10-transparent-sniff-web-ports-only.patch # 10. 透明代理目标域名覆写仅限 Web/CDN 端口，且排除域名保留 routeOnly 分流（软链复用）
```

各补丁按文件名词典序依次应用（除 `07`/`08`/`10` 共同维护 `app/dispatcher/default.go` 的 `shouldRouteOnlyForSniff` 外，其余补丁修改文件集合零重叠）：

### 1. `01-lite-trim.patch` — Option B (Lite) 体积裁剪

- **修改目的**：剔除路由器客户端场景未使用的重型依赖，显式保留全部客户端协议、内置 DNS 与 `observatory/burstObservatory`。
- **核心改动位置**：
  - `main/distro/all/all.go`：移除 `app/log/command`、`app/dns/fakedns`、`app/metrics`、`app/reverse`、`proxy/loopback`、`proxy/vless/inbound`、`proxy/vmess/inbound`、`main/toml`、`main/yaml`；显式注册 `app/observatory/burst`。
  - `infra/conf/api.go`：保留 `reflectionservice`、`handlerservice`、`statsservice`、`routingservice`、`observatoryservice`，移除 `loggerservice`。
  - `infra/conf/{fakedns,reverse,metrics,loopback,tun}.go`、`infra/conf/{vless,vmess,xray}.go`、`infra/conf/serial/loader.go`：移除已裁剪模块与服务端入站配置引用，配置加载仅保留 JSON（去掉 `go-toml` / `gopkg.in/yaml`）。
  - `proxy/tun/tun_{linux,default}.go`、`proxy/wireguard/tun_{linux,default}.go`：删除 Linux 内核 TUN 实现并放开 `tun_default.go` 构建标签，彻底切断 `vishvananda/netlink` 依赖（WireGuard 用户态 netstack 完整保留）。
  - `common/lua/*`、`common/geodata/lua.go`、`common/log/lua.go`、`app/dns/{lua,script}.go`、`app/router/{lua,script,*_test}.go`、`transport/internet/finalmask/noise/{lua,script}.go`：移除 `gopher-lua` / `gopher-luar` 并提供最小编译桩（`common/lua/stub.go` 等）。
  - `transport/internet/finalmask/realm/portmap.go`：移除 UPnP / NAT-PMP（`libp2p/go-nat`、`goupnp`）。
  - `main/commands/all/*`：仅保留 `run`、`version` 与 fancyss 使用的 `api` 子命令（`ado`/`rmo`/`lso`/`adrules`/`rmrules`/`lsrules`/`statsquery`/`stats`），移除 `base64`/`convert`/`lua`/`tls`/`uuid`/`x25519`/`wg` 等离线工具命令及冗余 API。

### 2. `02-vnode-dualtrack-observatory.patch` — 虚拟节点双轨探活、调度与日志

- **修改目的**：实现 fancyss 虚拟节点的「快轨主动让位 + 慢轨竞争取代」双轨探测调度体系、原生 `failover` 策略、精确出站选择器、调度事件日志与立即复测能力。
- **核心改动位置**：
  - **精确选择器与热更新安全**：
    - `app/router/balancing.go`、`app/router/router.go`、`app/proxyman/outbound/outbound.go`：支持 `=tag` 精确匹配语义（避免前缀碰撞），安全处理动态删除出站后的 Balancer 状态与手动锁定目标（`SetOverrideTarget`）。
  - **双轨探活引擎（慢轨 + 快轨）**：
    - `app/observatory/burst/burstobserver.go`、`app/observatory/burst/ping.go`、`app/observatory/burst/healthping.go`：所有探活强制校验 HTTP 2xx 状态码（拒绝 302/403/502 劫持页或代理报错）；慢轨采用分层错峰调度与并发上限控制；支持真实时间戳、`1+2` 质量采样窗口与慢速恢复追踪。
    - `app/observatory/burst/fasttrack.go`（新增）：基于 Keep-Alive 热连接的单主出口高频快轨主动让位引擎，支持连续失败 2s 快速复测确认（Plan B）、窗口失败率与高延迟触发让位、国内 WAN 断网预检（断网时暂停让位避免误切）以及空闲唤醒机制。
  - **双轨调度策略与配置解析**：
    - `app/router/strategy_dualtrack.go`（新增）：统一承载双轨容差、冷却期、主出口粘滞保护、全挂兜底与手动锁定/恢复自动调度。
    - `app/router/strategy_failover.go`（新增）：原生按成员列表严格顺序选择首个可用节点的 `failover` 策略。
    - `app/router/strategy_leastping.go`、`app/router/strategy_leastload.go`：接入双轨模型，其中 `leastLoad` 固定为单出口综合评分（平均延迟 + 抖动 + 失败率惩罚），兼顾优选与防跳 IP。
    - `app/router/config.go`、`infra/conf/router.go`、`infra/conf/router_strategy.go`：新增双轨快慢轨参数与 `failover` 策略的 JSON/Protobuf 配置字段。
  - **调度事件日志与 Observatory gRPC 扩展**：
    - `app/router/vnode_eventlog.go`（新增）：按虚拟节点维护内存环形缓冲调度日志（记录初选、主动让位、竞争取代、容差/冷却拦截、断网预检、手动锁定与解除恢复），支持关闭/标准/详细档位与节流，不写闪存。
    - `app/observatory/command/command.go`、`app/observatory/command/command_grpc.pb.go`：使 `GetOutboundStatus` 对空状态安全，并增量扩展 `ProbeNow` gRPC 接口供前端「立即复测」调用。
  - **单元测试**：
    - `app/observatory/burst/fasttrack_test.go`（新增）、`app/router/strategy_dualtrack_test.go`（新增）：覆盖错峰分布、快轨 Plan B 复测与国内断网预检、高延迟冷热区分、综合评分与容差滞回、手动锁/解锁日志及环形轮转等场景（均通过 `go test -race`）。

### 3. `03-transparent-freedom-origip.patch` — 透明代理 `freedom` 直连保留原始 IP

- **修改目的**：在透明代理 `dokodemo-door` + `routeOnly: false` 下，命中 `freedom` 直连的流量直接拨号客户端原始目标 IP（`ob.OriginalTarget`），避免对嗅探得到的域名做多余路由器本地 DNS 解析、防止 DNS 环路并保留局域网客户端自定义 hosts / 优选 IP。
- **核心改动位置**：
  - `proxy/freedom/freedom.go`：当 `ob.OriginalTarget` 为 IP 地址、`ob.Target` 被嗅探改写为域名、且 `freedom` 使用默认 `AsIs` 策略且未配置显式 `DestinationOverride` 时，恢复使用 `ob.OriginalTarget` 发起直连。
  - `proxy/freedom/freedom_fancyss_test.go`（新增）：验证 `dokodemo` 嗅探直连保留原 IP，且非透明代理（如 SOCKS 域名请求）或显式 `USE_IP` 策略不受影响。

### 4. `04-tproxy-udp-sniff-reply-pin.patch` — TPROXY UDP/QUIC 嗅探覆盖回包源 IP 锁定

- **修改目的**：在 TPROXY UDP/QUIC + `routeOnly: false` 下，远端代理服务器就近解析域名后可能将新 IP 写入回包 `b.UDP`，导致回包源 IP 变化而被客户端丢弃；对被嗅探覆盖的 UDP 会话固定使用绑定客户端原始目的 IP 的 `w.conn` 回写。
- **核心改动位置**：
  - `proxy/dokodemo/dokodemo.go`：在 `PacketWriter` 中保存会话 `outbound` 引用，仅当 `ob.OriginalTarget` 为 IP 且 `ob.Target` 为域名时忽略远端改写的 `b.UDP`、固定经 `w.conn` 回写；普通未被嗅探改写的 Full-Cone UDP（如 STUN/游戏）完全保持按 `b.UDP` 回写。
  - `proxy/dokodemo/dokodemo_fancyss_test.go`（新增）：同时覆盖嗅探覆盖 QUIC 回包锁定与非嗅探 Full-Cone UDP 放行两条路径。

### 5. `05-handler-add-outbound-json.patch` — HandlerService 热重载 JSON 出站直注与轻量标签枚举

- **修改目的**：消除热重载新增/替换出站时拉起 6 MB UPX `xray api ado` 子进程的高额耗时（ARM64 ~1.1s、ARMv7 ~1.7s、ARMv5 ~3.4s）与 +20 MB 内存峰值，同时避免 `ListOutbounds` 每次序列化全部节点凭据。
- **核心改动位置**：
  - `app/proxyman/command/add_outbound_json.go`（新增）、`app/proxyman/command/command_grpc.pb.go`：增量注册 `AddOutboundJSON`（接收 `serial.TypedMessage` 中的原始 Xray `{"outbounds":[...]}` JSON，在常驻 Xray 进程内直接解码并注册）与 `ListOutboundTags`（仅返回出站 `Tag`，不序列化凭据）。
  - `infra/conf/serial/handler_json_init.go`（新增）：通过 `init()` 注入 `DecodeOutboundsJSON` 钩子，复用 Xray 自身 JSON/Flat 配置构建器且不引入包循环依赖。
  - `app/proxyman/command/add_outbound_json_test.go`、`add_outbound_json_server_test.go`（新增）：覆盖批量解码、空列表/非法协议整批回拒、重复 tag 报错透传与服务描述符校验。

### 6. `06-observatory-hot-update-and-startup-probe.patch` — Observatory 热更新 RPC 与首测稳健性

- **修改目的**：解决两个痛点：（1）启动瞬间 DNS/本地 sidecar 尚未就绪或冷 TLS/REALITY 握手偏慢导致虚拟节点首测大量误报离线；（2）节点↔虚拟节点、虚拟节点↔虚拟节点切换时因 `burstObservatory` 无法热更新而强制触发冷重启。
- **核心改动位置**：
  - `app/observatory/burst/healthping.go`、`burstobserver.go`、`fasttrack.go`、`infra/conf/observatory.go`：允许空 `subjectSelector` 的空闲 `burstObservatory` 零协程待机；启动首测增加 2s 稳定延迟、强制 >=5s 冷握手超时及 1 次 1.5s 瞬态重试，并消除首测与慢轨 `t=0` 碰撞；新增 `Observer.UpdateConfig` 与 `HealthPing.UpdateSettings` 原子热更新（探活 URL 不变时保留已有健康 RTT 缓存，仅对新增成员 300ms 后首测；URL 变更时清空缓存重测；切回单节点时优雅暂停）。
  - `app/observatory/command/update_config.go`（新增）、`command_grpc.pb.go`、`infra/conf/serial/observatory_json_init.go`（新增）：注册 `/xray.core.app.observatory.command.ObservatoryService/UpdateConfig` gRPC RPC，在进程内直接解析 `{"burstObservatory": ...}` JSON 完成热更新。
  - `app/observatory/burst/hotupdate_test.go`、`app/observatory/command/update_config*_test.go`（新增）：覆盖冷首测延迟/重试、空闲↔活跃↔改成员↔换 URL↔停用全周期与 RPC 解码校验（全量 `-race` 通过）。

### 7. `07-transparent-sniff-preserve-ipv6.patch` — 透明代理 `routeOnly: false` 时保留 IPv6 原始目标地址

- **修改目的**：在透明代理 `dokodemo-door`/`tunnel` 启用 `routeOnly: false`（供 IPv4 享受远端 CDN 解析）时，若同样把客户端发起的 IPv6 目标地址覆写为域名，主流双栈代理服务端（Hysteria2 / TUIC / 默认 IPv4 优先的 Xray/sing-box/机场节点）收到域名后通常会优先 IPv4 出站，导致开启 IPv6 代理后双栈网站仍全部退回 IPv4。
- **核心改动位置**：
  - `app/dispatcher/default.go`：新增 `shouldRouteOnlyForSniff()`，当透明入口（`dokodemo-door`/`tunnel`）原始目标为 IPv6（且非 FakeDNS）时，嗅探域名仅写入 `ob.RouteTarget` 用于分流路由匹配，保留 `ob.Target` 为原始 IPv6 地址；IPv4（含被 `net.IPAddress` 归一化的 IPv4-mapped IPv6）继续覆写 `ob.Target` 以保持远端 CDN 选路。
  - `app/dispatcher/dispatcher_fancyss_test.go`（新增）：覆盖 `dokodemo-door`/`tunnel` IPv6 TCP/UDP、IPv4、IPv4-mapped IPv6、`socks` 非透明入站、FakeDNS 与显式 `routeOnly: true` 场景。

### 8. `08-transparent-sniff-preserve-cn-domain.patch` — 透明代理 `routeOnly: false` 时对 `.cn` 域名保原 IP

- **修改目的**：在透明代理 `dokodemo-door`/`tunnel` 启用 `routeOnly: false` 时，部分进入代理通道的 `.cn` 域名（典型如国产安卓机 Google Play / GMS 依赖的 `services.googleapis.cn`，以及 `gfw.txt` 中的 `googleapis.cn`、`bloomberg.cn` 等）已由本地可信 DNS 解析为海外 IP；若嗅探后将发往远端节点的协议目标覆写为 `*.cn` 域名，会命中大量机场及自建面板（3X-UI / X-UI / XrayR / V2bX）服务端默认防回国规则 `domain: ["geosite:cn"] -> block` 而被直接切断，导致 Google Play 无法下载/更新。
- **核心改动位置**：
  - `app/dispatcher/default.go`：扩展 `shouldRouteOnlyForSniff()`，新增 `isCNDomain()` 判断；当透明入口（`dokodemo-door`/`tunnel`）在非 FakeDNS 下嗅探到 `.cn` 后缀域名且原始目标为 IP 时，仅写入 `ob.RouteTarget` 供本地 Xray 分流匹配，保留 `ob.Target` 为原始海外 IP 发往代理服务端；非 `.cn` 海外域名继续覆写 `ob.Target` 享受远端 CDN 就近解析。
  - `app/dispatcher/dispatcher_fancyss_test.go`：新增 `TestSniffPreservesCNDomainOnDokodemo`，覆盖大小写与末尾点、IPv4/UDP/IPv4-mapped IPv6、非透明 `socks`、FakeDNS 及非 `.cn` 域名放行。

### 9. `09-proxy-mieru-outbound.patch` — 原生内嵌 Mieru 客户端出站协议

- **修改目的**：直接将上游 [enfein/mieru](https://github.com/enfein/mieru) 官方客户端 SDK（`github.com/enfein/mieru/v3/apis/client`，`v3.41.0`）内嵌为 Xray-core 原生 `"mieru"` 出站协议，使 fancyss 的 `full` 与 `lite` 双包型均可以极低体积代价（UPX 约 +210 KB）零旁路进程支持 Mieru 协议，并无缝复用 Xray 高级分流、虚拟节点双轨调度、热重载与链式代理（前置/落地）。
- **核心改动位置**：
  - `go.mod`、`go.sum`：仅新增 `github.com/enfein/mieru/v3 v3.41.0` 及传递依赖 `github.com/google/btree v1.1.3`，零改动其它上游依赖。
  - `proxy/mieru/config.proto`、`proxy/mieru/config.pb.go`、`proxy/mieru/client.go`（新增）：实现标准 `proxy.Outbound`（惰性启动避免 `xray -test` 产生残留协程、`Close()` 干净释放资源支持热重载、完整 TCP 与 UDP Associate 代理并启用 `UDPAssociateReadFromFQDN` 兼容嗅探 QUIC 域名回包、自定义 `xrayDialer` / `xrayPacketDialer` / `xrayDNSResolver` 完整支持 `sockopt.mark` 与 `dialerProxy` 链式拨号）。
  - `infra/conf/mieru.go`、`infra/conf/xray.go`、`core/creators.go`：注册 `"mieru"` 出站 JSON 配置解析与核心构造器，支持单端口（`port`）、端口范围（`portRange`）、TCP/UDP、多路复用等级（`multiplexing`）、握手模式（`handshakeMode`）、UDP `mtu` 及 `trafficPattern`。
  - `proxy/mieru/client_test.go`（新增）：基于进程内真实 `enfein/mieru/v3/apis/server` 的 `-race` 单元测试，覆盖 TCP 标准/0-RTT 握手、UDP 端口范围、IPv4/FQDN UDP 转发、TCP/UDP 链式 `dialerProxy` 转发与 10 项非法配置校验。

### 10. `10-transparent-sniff-web-ports-only.patch` — 透明代理目标覆写仅限 Web/CDN 端口与排除域名 `routeOnly` 保留

- **修改目的**：解决在透明代理开启目标域名覆写（`routeOnly: false`）时，非 Web 端口（如 KakaoTalk LOCO `995`、IMAPS `993`、SMTPS `465/587`、APNs `5223`、FCM `5228`、MQTT `8883`、游戏语音与 IM 专用端口）因直连动态 IP 并携带泛用 SNI（如 `kakao.com`）被改写为根域名后连接失败的问题；同时确保 `domainsExcluded` 命中的域名在透明入站下保留 `ob.RouteTarget`（不破坏本地 Xray 域名分流规则），仅保留原始目标 IP 不做覆写。
- **核心改动位置**：
  - `app/dispatcher/default.go`：新增 `isWebCDNPort()` 与 `shouldKeepExcludedDomainForRouteOnly()`；透明入站（`dokodemo-door`/`tunnel`）在非 FakeDNS 下仅对 Web/CDN 端口（`80, 443, 8080, 8443, 8880` 及 Cloudflare 备用端口 `2052, 2053, 2082, 2083, 2086, 2087, 2095, 2096`）执行 `ob.Target` 域名覆写，其它端口自动降级为 `routeOnly`；命中 `domainsExcluded` 的域名在透明入站同样降级为 `routeOnly`（非透明 `socks` 入站与 FakeDNS 保持上游行为不变）。
  - `app/dispatcher/dispatcher_fancyss_test.go`：新增 `TestSniffPreservesNonWebPortOnDokodemo` 与 `TestSniffPreservesExcludedDomainForRouteOnlyOnDokodemo`。

### 11. 编译期能力标记（`make_latest_lite.sh`）

除了上述源码 `.patch` 文件外，`make_latest_lite.sh` 在 `go build -ldflags` 中注入：

```text
-X github.com/xtls/xray-core/core.build=${COMMITHASH}
-X 'github.com/xtls/xray-core/core.intro=A unified platform for anti-censorship. [fancyss-vnode:v2]'
```

使 `xray version` 同时输出精确提交哈希与 `[fancyss-vnode:v2]` 能力标记，供 fancyss 启动校验与在线更新识别。

---

## 三、三种构建方案功能对比

| 能力项 | 完整版 (`make_latest.sh`) | Lite 方案 B (`make_latest_lite.sh`) | Minimal+DNS 方案 C (`make_latest_minimal.sh`) | fancyss 是否使用 |
| :--- | :---: | :---: | :---: | :---: |
| VLESS（XTLS / Vision / REALITY / Encryption）出站 | ✅ | ✅ | ✅ | ✅ 核心使用 |
| VMess / Trojan / Shadowsocks（含 2022）/ Hysteria2（含 Salamander）出站 | ✅ | ✅ | ✅ | ✅ 核心使用 |
| **Mieru 原生客户端出站（TCP / UDP / 端口范围 / 链式拨号）** | ❌ 上游无 | ✅ **增强定制** | ❌ 上游无 | ✅ 核心使用 |
| 传输层：RAW(TCP) / UDP / WS / HTTPUpgrade / gRPC / XHTTP / XDRIVE(S3等) / mKCP / FinalMask | ✅ | ✅ | ✅ | ✅ 核心使用 |
| SOCKS / HTTP / Dokodemo-door / Freedom / Blackhole | ✅ | ✅ | ✅ | ✅ 核心使用 |
| 内置 DNS 模块（`app/dns`、`proxy/dns`、DoH/DoT/UDP） | ✅ | ✅ | ✅ | ✅ 显式保留 |
| GeoSite / GeoIP（`app/geodata`）与路由分流（`app/router`） | ✅ | ✅ | ✅ | ✅ 核心使用 |
| Xray API（`ado`/`rmo`/`lso`/`adrules`/`rmrules`/`lsrules`/`statsquery`/`stats`/`observatoryservice`） | ✅ | ✅ | ⚠️ 仅基础 API | ✅ 热重载、统计与探活 |
| Observatory / BurstObservatory 与 **fancyss 虚拟节点双轨调度 + 日志** | ⚠️ 仅上游原版 | ✅ **增强定制** | ❌ 已移除 | ✅ 虚拟节点核心使用 |
| **透明代理 `routeOnly: false` 直连保原 IP + TPROXY QUIC 回包修复** | ❌ 上游无 | ✅ **增强定制** | ❌ 上游无 | ✅ 透明代理核心使用 |
| WireGuard 用户态出站（`proxy/wireguard` netstack） | ✅ | ✅ | ❌ 已移除 | ✅ 原生支持 |
| MASQUE 客户端出站与传输（`proxy/masque` + `transport/internet/masque`） | ✅ | ✅ | ❌ 已移除 | 自定义 JSON 可选 |
| 内核 TUN 与 `vishvananda/netlink`（`proxy/tun`、`wireguard` kernel-tun） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 路由器用 iptables/TPROXY |
| 嵌入式 Lua 脚本引擎（`gopher-lua` / `gopher-luar`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |
| TOML / YAML 配置解析（`go-toml` / `ghodss/yaml`） | ✅ | ❌ 仅保留 JSON | ❌ 仅保留 JSON | ❌ 仅使用 JSON |
| UPnP / NAT-PMP 自动端口映射（`libp2p/go-nat` / `goupnp`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |
| 服务端入站（`vless/inbound`、`vmess/inbound`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 客户端模式 |
| 未使用 App（`reverse`、`metrics`、`fakedns`、`loopback`、`log/command`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |
| 离线工具 CLI（`uuid`/`x25519`/`wg`/`tls`/`mldsa65`/`mlkem768`/`vlessenc`/`convert`/`base64`）与冗余 API | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |

---

## 四、实测体积对比

构建环境：`go1.27.3`（`CGO_ENABLED=0 -trimpath -ldflags="-s -w -buildid="`）；UPX 策略与 `make_latest.sh` 保持一致（`arm64` / `armv7` 使用 `upx-5.0.2 --lzma --ultra-brute`，`armv5` 使用 `upx-4.2.4 --lzma --ultra-brute`）。

| 版本 / 方案 | `arm64` RAW | `arm64` UPX | 较完整版 | `armv7` UPX | 较完整版 | `armv5` UPX | 较完整版 |
| :--- | ---: | ---: | :---: | ---: | :---: | ---: | :---: |
| 完整版 `v26.11.9-676eaf6` | `32,964,732 B` (31.44 MiB) | `8,098,840 B` (7.72 MiB) | 基准 | `8,078,836 B` (7.70 MiB) | 基准 | `8,092,416 B` (7.72 MiB) | 基准 |
| Lite `v26.11.9-676eaf6-lite`（方案 B） | `26,280,060 B` (25.06 MiB) | `6,374,460 B` (6.08 MiB) | -21.3% (-1.64 MiB) | `6,315,384 B` (6.02 MiB) | -21.8% (-1.68 MiB) | `6,325,472 B` (6.03 MiB) | -21.8% (-1.69 MiB) |
| Lite `v26.12.22-cb0b20e-lite`（含 Mieru） | `28,311,676 B` (27.00 MiB) | `6,807,284 B` (6.49 MiB) | -15.9% (-1.23 MiB) | `6,735,608 B` (6.42 MiB) | -16.6% (-1.28 MiB) | `6,747,140 B` (6.43 MiB) | -16.6% (-1.28 MiB) |
| **Lite `v26.12.31-b1ed35b-lite`（当前主力，含 Mieru）** | `28,442,748 B` (27.13 MiB) | **`6,841,880 B` (6.52 MiB)** | -15.5% (-1.20 MiB) | **`6,771,068 B` (6.46 MiB)** | -16.2% (-1.25 MiB) | **`6,782,412 B` (6.47 MiB)** | -16.2% (-1.25 MiB) |
| Minimal `v26.11.9-676eaf6-minimal`（方案 C，仅裁剪基线） | `25,100,412 B` (23.94 MiB) | `6,079,416 B` (5.80 MiB) | -24.9% (-1.93 MiB) | `6,036,592 B` (5.76 MiB) | -25.3% (-1.95 MiB) | `6,045,776 B` (5.77 MiB) | -25.3% (-1.95 MiB) |

> **说明**：`make_latest_lite.sh` 集成了完整的虚拟节点双轨探活/调度/日志、透明代理修复以及原生 **Mieru** 客户端出站协议（集成 Mieru 仅增加约 **210 KB** UPX 体积），相较上游完整版仍大幅瘦身约 **1.23–1.28 MiB**，是 fancyss 唯一完整支持 3.7+ 全部特性的推荐构建方案。

---

## 五、测试与实机验证

- **Go `-race` 单元测试（全通过）**：通过 `RUN_TESTS=1` 自动执行 `./app/observatory/burst`、`./app/observatory/command`、`./app/proxyman/command`、`./app/router`、`./app/dispatcher`、`./proxy/freedom`、`./proxy/dokodemo`、`./proxy/mieru` 下的全部 fancyss 定制单元测试。
- **二进制依赖审计**：构建期自动扫描 `xray_arm64`，确保 `vishvananda/netlink`、`gopher-lua`、`gopher-luar`、`go-toml`、`gopkg.in/yaml`、`libp2p/go-nat`、`goupnp` 已彻底剔除，且 `app/dns`、`app/observatory/burst`、`proxy/mieru` 与 `[fancyss-vnode:v2]` 完整保留。
- **路由器实机验证**：在 `GS7`、`RT-BE92U`、`RT-BE88U`（`arm64`）上完成以下验证：
  - `xray version` 正常输出提交哈希 `676eaf6` 及 `[fancyss-vnode:v2]` 能力标记；
  - 实机透明代理分流（`routeOnly: false`）下直连/代理/QUIC 连通性正常；
  - 虚拟节点双轨探活、手动锁定/解除锁定、立即复测及调度日志运行正常；
  - `xray api lso` / `statsquery` 及全协议（VLESS REALITY、XDRIVE S3、Hysteria2、VMess、Trojan、SS-2022、WireGuard、内置 DNS）配置 `-test` 全部通过。

---

## 六、使用方法

### 1. 编译指定版本（默认自动匹配 `patch/<ver>-<sha>/`）

```bash
cd binaries/xray

# 方案 B（Lite，推荐），自动加载 patch/v26.11.9-676eaf6/，输出到 v26.11.9-676eaf6-lite/
./make_latest_lite.sh v26.11.9

# 编译前同时运行全部 fancyss Go -race 单元测试
RUN_TESTS=1 ./make_latest_lite.sh v26.11.9

# 快速校验补丁应用 + 单元测试 + arm64 编译与依赖审计（不跑 UPX，不覆盖已有输出目录）
SKIP_FETCH=1 RUN_TESTS=1 CHECK_ONLY=1 ./make_latest_lite.sh v26.11.9
```

省略版本参数时自动编译上游最新 tag；传入 `--main` 可编译 `main` 分支最新提交。

### 2. 编译并更新 `latest_2.txt`

```bash
APPLY_LATEST=1 RUN_TESTS=1 ./make_latest_lite.sh v26.11.9
```

### 3. 常用环境变量

| 变量 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `PATCH_DIR` | 空（自动匹配） | 手动指定补丁目录（绝对路径或 `patch/` 下的目录名），用于升级前跨版本试跑验证 |
| `RUN_TESTS` | `0` | 设为 `1` 时在编译前运行全部 fancyss Go `-race` 单元测试 |
| `CHECK_ONLY` | `0` | 设为 `1` 时仅执行补丁校验、可选单测、`arm64` 编译与依赖审计，不执行 UPX 且不改写输出目录 |
| `APPLY_LATEST` | `0` | 设为 `1` 时更新 `latest_2.txt`（或 `--main` 时更新 `latest_2_main.txt`） |
| `SKIP_FETCH` | `0` | 设为 `1` 时跳过 `git fetch`，直接使用 `.build_xray/Xray-core` 本地已有 tag |
| `GO_VERSION` | `1.27.3` | `.build_xray/` 下自动准备的 Go 工具链版本 |
| `KEEP_WORK` | `0` | 设为 `1` 时保留 `/tmp/xray-build-lite.*` 临时目录便于排查或导出新补丁 |

---

## 七、上游 Xray-core 升级与 Patch 维护流程

`make_latest_lite.sh` 始终通过 `git archive` 在 `/tmp/xray-build-lite.*` 临时目录打补丁编译，**不会修改 `.build_xray/Xray-core` 仓库状态**，并按 `patch/<VERSIONTAG>-<7位短提交哈希>/` 自动查找补丁目录（原生支持实体目录与软链接）。

当上游发布新版本（假设为 `v26.12.0`，短哈希为 `abcdef0`）时，按以下步骤维护补丁：

### 步骤 1：用上一版本补丁集跨版本试跑

```bash
cd binaries/xray
PATCH_DIR=v26.11.9-676eaf6 RUN_TESTS=1 CHECK_ONLY=1 ./make_latest_lite.sh v26.12.0
```

### 步骤 2：根据试跑结果选择软链接或新建补丁目录

- **情况 A：所有补丁无冲突通过，且 Go `-race` 单测与依赖审计全部通过**
  无需复制补丁文件，直接建立指向最新兼容版本的相对软链接即可：
  ```bash
  cd binaries/xray/patch
  ln -s v26.11.9-676eaf6 v26.12.0-abcdef0
  ```
  此后直接执行 `RUN_TESTS=1 ./make_latest_lite.sh v26.12.0` 即可默认命中该软链接完成构建。

- **情况 B：上游改动导致某个 `.patch` 冲突或单测/编译失败**
  1. 新建独立目录 `binaries/xray/patch/v26.12.0-abcdef0/`；
  2. 基于 `v26.12.0` 干净源码树逐个适配冲突补丁，并用 `git diff --no-renames` 导出更新后的 `.patch` 文件放入新目录；
  3. 未发生变化的 `.patch` 文件既可直接复制到新目录，也可在目录内创建相对软链接指向上一版本对应文件（脚本使用 `find -L` 会自动跟随目录及单个补丁文件的软链接）；
  4. 执行 `SKIP_FETCH=1 RUN_TESTS=1 CHECK_ONLY=1 ./make_latest_lite.sh v26.12.0` 验证全绿后，再运行完整编译与 UPX 压缩。

---

## 八、同步到 fancyss 插件目录

确认新版本编译通过并更新 `latest_2.txt` 后，同步对应架构二进制：

- `xray_arm64` → `fancyss/bin-hnd_v8/xray`、`fancyss/bin-mtk/xray`（及 `bin-ipq64` 如有）
- `xray_armv7` → `fancyss/bin-hnd/xray`、`fancyss/bin-ipq32/xray`、`fancyss/bin-qca/xray`
- `xray_armv5` → `fancyss/bin-arm/xray`
