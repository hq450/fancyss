# Xray-core 编译与裁剪说明

本目录用于管理 fancyss 使用的 [XTLS/Xray-core](https://github.com/XTLS/Xray-core) 二进制（`arm64`、`armv7`、`armv5` 纯静态 Go 构建），提供四种获取/编译方式：

| 脚本 | 方案 | 说明 | 默认输出目录 |
| :--- | :--- | :--- | :--- |
| `get_latest.sh` | 官方预编译 | 直接拉取 GitHub Releases 官方 zip 并 UPX 压缩 | `v<ver>/` |
| `make_latest.sh` | 完整源码编译 | 从源码全量编译官方全部模块（与上游 release 一致） | `v<ver>-<sha>/` |
| `make_latest_lite.sh` | **方案 B（Lite）** | 源码裁剪编译：**保留全部客户端代理协议（含 WireGuard / MASQUE）与内置 `app/dns`**，仅裁剪路由器透明代理场景用不到的服务端、内核 TUN、Lua、TOML/YAML、UPnP 与工具子命令 | `v<ver>-<sha>-lite/` |
| `make_latest_minimal.sh` | **方案 C（Minimal，保留 DNS）** | 源码深度裁剪编译：在方案 B 基础上进一步移除 `proxy/wireguard`、`proxy/masque`、`transport/internet/masque` 与 `proxy/tun`，**保留内置 `app/dns` 与全部 fancyss 协议/传输层** | `v<ver>-<sha>-minimal/` |

---

## 为什么做源码裁剪？

随着 Xray-core `v26.x` 不断引入新特性（嵌入式 Lua 引擎 `gopher-lua` / `gopher-luar`、Linux 内核 TUN 管理 `vishvananda/netlink`、UPnP/NAT-PMP 端口映射 `libp2p/go-nat` + `goupnp`、TOML/YAML 解析器、MASQUE/WireGuard、大量服务端与离线密钥生成 CLI 工具等），`v26.11.9-676eaf6` 完整版 `xray_arm64` 原始体积已达 **31.44 MiB**，UPX 极限压缩后仍需 **7.72 MiB**。

在 fancyss 路由器客户端场景中，上述服务端/桌面端模块完全不会被调用，但因 Go `infra/conf` 与 `main/distro/all` 静态注册链将其全部编译进二进制（不仅增加 `.text`，还会成倍膨胀 `.gopclntab` 和反射类型表）。在隔离临时工作目录中通过精确补丁切断未使用模块的编译依赖后，可稳定缩减 **22%–25%（约 1.7–1.95 MiB）** 压缩体积，同时零影响现有所有客户端能力。

---

## 三种构建方案功能对比

| 能力项 | 完整版 (`make_latest.sh`) | Lite 方案 B (`make_latest_lite.sh`) | Minimal+DNS 方案 C (`make_latest_minimal.sh`) | fancyss 是否使用 |
| :--- | :---: | :---: | :---: | :---: |
| VLESS（XTLS / Vision / REALITY / Encryption）出站 | ✅ | ✅ | ✅ | ✅ 核心使用 |
| VMess / Trojan / Shadowsocks（含 2022）/ Hysteria2（含 Salamander）出站 | ✅ | ✅ | ✅ | ✅ 核心使用 |
| 传输层：RAW(TCP) / UDP / WS / HTTPUpgrade / gRPC / XHTTP / XDRIVE(S3等) / mKCP / FinalMask | ✅ | ✅ | ✅ | ✅ 核心使用 |
| SOCKS / HTTP / Dokodemo-door / Freedom / Blackhole | ✅ | ✅ | ✅ | ✅ 核心使用 |
| 内置 DNS 模块（`app/dns`、`proxy/dns`、DoH/DoT/UDP） | ✅ | ✅ | ✅ | ✅ 显式保留 |
| GeoSite / GeoIP（`app/geodata`）与路由分流（`app/router`） | ✅ | ✅ | ✅ | ✅ 核心使用 |
| Xray API（`ado`/`rmo`/`lso`/`adrules`/`rmrules`/`lsrules`/`statsquery`/`stats`） | ✅ | ✅ | ✅ | ✅ 热重载与分流统计使用 |
| WireGuard 用户态出站（`proxy/wireguard` netstack） | ✅ | ✅ | ❌ 已移除 | 自定义 JSON 可选 |
| MASQUE 客户端出站与传输（`proxy/masque` + `transport/internet/masque`） | ✅ | ✅ | ❌ 已移除 | 自定义 JSON 可选 |
| 内核 TUN 与 `vishvananda/netlink`（`proxy/tun`、`wireguard` kernel-tun） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 路由器用 iptables/TPROXY |
| 嵌入式 Lua 脚本引擎（`gopher-lua` / `gopher-luar`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |
| TOML / YAML 配置解析（`go-toml` / `ghodss/yaml`） | ✅ | ❌ 仅保留 JSON | ❌ 仅保留 JSON | ❌ 仅使用 JSON |
| UPnP / NAT-PMP 自动端口映射（`libp2p/go-nat` / `goupnp`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |
| 服务端入站（`vless/inbound`、`vmess/inbound`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 客户端模式 |
| 未使用 App（`reverse`、`metrics`、`observatory`、`fakedns`、`loopback`、`log/command`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |
| 离线工具 CLI（`uuid`/`x25519`/`wg`/`tls`/`mldsa65`/`mlkem768`/`vlessenc`/`convert`/`base64`）与冗余 API | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |

---

## 实测体积对比（`v26.11.9-676eaf6`）

构建环境：`go1.27.3`（`CGO_ENABLED=0 -trimpath -ldflags="-s -w -buildid="`）；UPX 策略与 `make_latest.sh` 保持一致（`arm64` / `armv7` 使用 `upx-5.0.2 --lzma --ultra-brute`，`armv5` 使用 `upx-4.2.4 --lzma --ultra-brute`）。

| 版本 / 方案 | `arm64` RAW | `arm64` UPX | 较完整版 | `armv7` RAW | `armv7` UPX | 较完整版 | `armv5` RAW | `armv5` UPX | 较完整版 |
| :--- | ---: | ---: | :---: | ---: | ---: | :---: | ---: | ---: | :---: |
| 完整版 `v26.11.9-676eaf6` | `32,964,732 B` (31.44 MiB) | `8,098,840 B` (7.72 MiB) | 基准 | - | `8,078,836 B` (7.70 MiB) | 基准 | - | `8,092,416 B` (7.72 MiB) | 基准 |
| **Lite `v26.11.9-676eaf6-lite`（方案 B）** | `26,083,452 B` (24.88 MiB) | **`6,325,828 B` (6.03 MiB)** | **-21.9% (-1.69 MiB)** | `26,673,276 B` (25.44 MiB) | **`6,266,468 B` (5.98 MiB)** | **-22.4% (-1.73 MiB)** | `26,738,812 B` (25.50 MiB) | **`6,276,296 B` (5.99 MiB)** | **-22.4% (-1.73 MiB)** |
| **Minimal `v26.11.9-676eaf6-minimal`（方案 C，保 DNS）** | `25,100,412 B` (23.94 MiB) | **`6,079,416 B` (5.80 MiB)** | **-24.9% (-1.93 MiB)** | `25,690,236 B` (24.50 MiB) | **`6,036,592 B` (5.76 MiB)** | **-25.3% (-1.95 MiB)** | `25,755,772 B` (24.56 MiB) | **`6,045,776 B` (5.77 MiB)** | **-25.3% (-1.95 MiB)** |

> **选型参考**：方案 B（Lite）与方案 C（Minimal+DNS）仅相差约 **230–244 KB（0.23 MiB）**。若希望保留对用户自定义 JSON 中 `wireguard` / `masque` 出站的零妥协兼容，选 **方案 B（Lite）**；若追求极限压缩且确定不需要 WireGuard / MASQUE，选 **方案 C（Minimal+DNS）**。

---

## RT-BE88U 实机验证记录（`v26.11.9-676eaf6`）

在 `RT-BE88U`（`arm64`，华硕梅林固件）上对 `lite` 与 `minimal` 两个产物均完成了以下验证：

- `xray version`：正常输出 `Xray 26.11.9 (Xray, Penetrates Everything.) 676eaf6 (go1.27.3 linux/arm64)`（编译期经 `-X core.build=${COMMITHASH}` 注入提交哈希，与 `ss_xray.sh` 在线更新校验完全兼容）
- `env xray.location.asset=/koolshare/ss/rules_ng2 xray run -config=/koolshare/ss/xray.json -test`：实机生产分流配置（含 VLESS REALITY、XDRIVE S3、Shadowsocks、Hysteria2 等）均返回 `Configuration OK.`
- `xray api lso --server=127.0.0.1:10085` 与 `xray api statsquery --server=127.0.0.1:10085`：均正常读取当前运行态出站与流量统计
- 合成全协议配置 `-test`（含内置 `"dns"` DoH+UDP、`dns` 出站、VLESS REALITY、VLESS XDRIVE S3、Hysteria2、VMess、Trojan、SS-2022、SOCKS/HTTP/dokodemo）：两者均返回 `Configuration OK.`
- WireGuard 用户态出站 `-test`：`lite` 返回 `Configuration OK.`；`minimal` 清晰报错 `WireGuard is disabled in this build`

---

## 使用方法

### 1. 编译指定版本（默认不修改 `latest_2.txt`）

```bash
cd binaries/xray

# 方案 B（Lite），输出到 v26.11.9-676eaf6-lite/
./make_latest_lite.sh v26.11.9

# 方案 C（Minimal，保留 DNS），输出到 v26.11.9-676eaf6-minimal/
./make_latest_minimal.sh v26.11.9
```

省略版本参数时自动编译上游最新 tag；传入 `--main` 可编译 `main` 分支最新提交。

### 2. 编译并更新 `latest_2.txt`

```bash
APPLY_LATEST=1 ./make_latest_lite.sh v26.11.9
# 或
APPLY_LATEST=1 ./make_latest_minimal.sh v26.11.9
```

### 3. 常用环境变量

| 变量 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `APPLY_LATEST` | `0` | 设为 `1` 时更新 `latest_2.txt`（或 `--main` 时更新 `latest_2_main.txt`） |
| `SKIP_FETCH` | `0` | 设为 `1` 时跳过 `git fetch`，直接使用 `.build_xray/Xray-core` 本地已有 tag |
| `GO_VERSION` | `1.27.3` | `.build_xray/` 下自动准备的 Go 工具链版本 |
| `KEEP_WORK` | `0` | 设为 `1` 时保留 `/tmp/xray-build-*` 临时目录便于排查 |

---

## 同步到 fancyss 插件目录

确认选定方案并更新 `latest_2.txt` 后，同步对应架构二进制：

- `xray_arm64` → `fancyss/bin-hnd_v8/xray`、`fancyss/bin-mtk/xray`（及 `bin-ipq64` 如有）
- `xray_armv7` → `fancyss/bin-hnd/xray`、`fancyss/bin-ipq32/xray`、`fancyss/bin-qca/xray`
- `xray_armv5` → `fancyss/bin-arm/xray`

---

## 后续升级维护说明

- 两个裁剪脚本均通过 `git archive` 在 `/tmp/xray-build-*` 临时目录打补丁编译，**不会修改 `.build_xray/Xray-core` 仓库状态**。
- 脚本内置依赖审计（构建完成后自动检查 `xray_arm64` 二进制确认目标依赖已被彻底剔除且 `app/dns` 完整保留），若上游大改 `infra/conf` 或 `main/distro/all` 结构导致补丁未命中，脚本会直接报错中断而非静默产出膨胀或残缺的二进制。
