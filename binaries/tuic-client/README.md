# tuic-client 编译与获取说明

本目录用于管理 fancyss 使用的 [Itsusinn/tuic](https://github.com/Itsusinn/tuic) 客户端二进制（`arm64` 与 `armv7` 静态 musl 构建），提供三种获取/编译方式：

| 脚本 | 方案 | 说明 | 默认输出目录 |
| :--- | :--- | :--- | :--- |
| `get_latest.sh` | 官方原版 | 直接拉取 GitHub Releases 官方 `musl` 产物并用 UPX 压缩 | `v<ver>/` |
| `make_latest_lite.sh` | **方案 B（Lite）** | 源码裁剪编译：移除 Quiche/BoringSSL 后端 + 开启体积优化编译参数，保留全部 CLI、配置格式与转发特性 | `v<ver>-lite/` |
| `make_latest_minimal.sh` | **方案 C（Minimal）** | 源码深度裁剪编译：在方案 B 基础上移除 fancyss 未使用的 CLI/多格式解析/时间库/转发/上游代理，仅保留纯 JSON 配置与 SOCKS5 入口 | `v<ver>-minimal/` |

---

## 为什么做源码裁剪？

自 TUIC `v2.x` 起，官方预编译产物同时打包了两套 QUIC/TLS 实现（`quinn + rustls + aws-lc-rs` 与 `quiche + BoringSSL`），且未开启 `panic = "abort"` / `debug = 0`（保留了约 1.2 MB 的 `.eh_frame` 展开表），导致 `v2.2.0` 官方版 UPX 压缩后体积达到 **2.54 MiB（arm64） / 2.15 MiB（armv7）**。

而在 `v2.2.0` 中，`armv7` 也已全面切换至 `aws-lc-rs`，因此单独保留 **Quinn + rustls + aws-lc-rs** 即可在 `arm64` 和 `armv7` 双平台完整支持：

- TUIC v5 协议、TCP 与 UDP（`native` / `quic`）代理
- 拥塞控制（`cubic` / `new_reno` / `bbr`）、`0-RTT`、`lazy` 懒连接、自动重连
- ECH（Encrypted Client Hello）与后量子 TLS（X25519MLKEM768）
- `{"relay": {...}}` 旧版 JSON 与 `2.x` 原生 JSON 配置格式

---

## 三种方案功能对比

| 能力项 | 官方原版 (`get_latest.sh`) | Lite 方案 B (`make_latest_lite.sh`) | Minimal 方案 C (`make_latest_minimal.sh`) | fancyss 是否使用 |
| :--- | :---: | :---: | :---: | :---: |
| Quinn + rustls + aws-lc-rs（ECH / 后量子 TLS） | ✅ | ✅ | ✅ | ✅ 核心使用 |
| Quiche + BoringSSL 第二后端（`backend.mode = "quiche"`） | ✅ | ❌ 已移除 | ❌ 已移除 | ❌ 未使用 |
| 旧版 `{"relay":{...}}` 与 2.x 原生 JSON 配置 | ✅ | ✅ | ✅ | ✅ 核心使用 |
| JSON5 / TOML / YAML 配置文件 | ✅ | ✅ | ❌ 仅保留标准 JSON | ❌ 仅生成 JSON |
| 完整 `clap` 命令行参数 | ✅ | ✅ | 精简 `-c/--config`、`-V/--version`、`-h/--help` | ✅ 完全满足 |
| 本地 SOCKS5 代理（含 TCP/UDP、鉴权） | ✅ | ✅ | ✅ | ✅ 核心使用 |
| `tcp_forward` / `udp_forward` 端口转发 | ✅ | ✅ | ❌ 已移除 | ❌ 未使用 |
| `proxy` 上游代理链（SOCKS5 中转） | ✅ | ✅ | ❌ 已移除 | ❌ 未使用 |
| 日志本地时间戳（`chrono` / `time`） | ✅ | ✅ | 精简无时间戳输出 | ❌ 运行日志重定向至 `/dev/null` |
| `panic = "abort"` + 无 `.eh_frame` 展开表 | ❌ | ✅ | ✅ | ✅ 仅缩减体积 |

---

## 实测体积与内存对比（v2.2.0）

构建环境：`rustc 1.100.1`、`zig 0.15.2`、`upx-5.0.2`（arm64）、`upx-4.2.4`（armv7）；运行测试平台：`RT-BE88U`（`arm64`，华硕梅林固件）。

| 版本 / 方案 | `arm64` 原始体积 | `arm64` UPX 后 | 较官方 v2.2.0 | `armv7` 原始体积 | `armv7` UPX 后 | 较官方 v2.2.0 | 空载 RSS（RT-BE88U） |
| :--- | ---: | ---: | :---: | ---: | ---: | :---: | :---: |
| 官方 `v2.1.0` | - | `2,538,308 B` (2.42 MiB) | -4.7% | - | `2,015,368 B` (1.92 MiB) | -10.7% | - |
| 官方 `v2.2.0` | `7,421,616 B` (7.08 MiB) | `2,663,804 B` (2.54 MiB) | 基准 | `6,607,148 B` (6.30 MiB) | `2,257,160 B` (2.15 MiB) | 基准 | - |
| **Lite `v2.2.0-lite`（方案 B）** | `4,136,296 B` (3.94 MiB) | **`1,505,468 B` (1.44 MiB)** | **-43.5%** | `3,932,084 B` (3.75 MiB) | **`1,415,976 B` (1.35 MiB)** | **-37.3%** | `3,700 kB` |
| **Minimal `v2.2.0-minimal`（方案 C）** | `3,302,872 B` (3.15 MiB) | **`1,219,104 B` (1.16 MiB)** | **-54.2%** | `3,039,508 B` (2.90 MiB) | **`1,126,836 B` (1.07 MiB)** | **-50.1%** | `2,440 kB` |

> **说明**：Minimal（方案 C）不仅比官方 `v2.2.0` 缩小了 **50%–54%**（节省 1.1–1.4 MiB），体积甚至比历史版本 `v1.7.1` / `v1.8.1` 更小，同时提供完整的 `v2.2.0` 特性与更低的内存占用。

---

## 编译环境要求

执行 `make_latest_lite.sh` 或 `make_latest_minimal.sh` 需要以下工具：

1. **Rust 工具链**（`rustc >= 1.85`，推荐通过 `rustup update stable` 使用最新稳定版）
   - 脚本会自动执行 `rustup target add aarch64-unknown-linux-musl armv7-unknown-linux-musleabi`
2. **Zig**（`>= 0.13`，用于提供 `zig cc` / `zig c++` / `zig ar` 静态 musl 交叉编译链接器）
   - 脚本会自动搜索 `PATH`、`${HOME}/.local/zig`、`/tmp/zig`，也可通过 `ZIG_BIN=/path/to/zig` 指定
3. **基础构建工具**：`git`、`cmake`、`python3`、`curl`、`md5sum`
4. **UPX**：`upx-5.0.2`（用于 `arm64`）与 `upx-4.2.4`（用于 `armv7`，避免新版 UPX 对旧内核 ARM32 的兼容性问题）

---

## 使用方法

### 1. 编译指定版本（不修改 `latest.txt`）

```bash
cd binaries/tuic-client

# 方案 B（Lite），产物输出到 v2.2.0-lite/
TAG=v2.2.0 ./make_latest_lite.sh

# 方案 C（Minimal），产物输出到 v2.2.0-minimal/
TAG=v2.2.0 ./make_latest_minimal.sh
```

省略 `TAG` 时会自动查询 GitHub Releases 最新版本。

### 2. 编译并直接更新 `latest.txt`

```bash
# 例如使用方案 C 编译 v2.2.0 并将 latest.txt 指向 v2.2.0-minimal：
TAG=v2.2.0 APPLY_LATEST=1 ./make_latest_minimal.sh
```

### 3. 常用环境变量

| 变量 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `TAG` | 自动获取最新 release | 指定上游 Git tag，例如 `v2.2.0` |
| `OUT_DIR` | `v<ver>-lite` / `v<ver>-minimal` | 输出子目录名 |
| `APPLY_LATEST` | `0` | 设为 `1` 时将 `OUT_DIR` 写入 `latest.txt` |
| `KEEP_WORK` | `0` | 设为 `1` 时保留 `/tmp/tuic-build-*` 临时编译目录便于调试 |
| `ZIG_BIN` | 自动探测 | 指定 `zig` 可执行文件路径 |
| `UPX5` / `UPX4` | `upx-5.0.2` / `upx-4.2.4` | 指定 UPX 可执行文件名或路径 |

---

## 同步到 fancyss 插件目录

确认版本并更新 `latest.txt` 后，将对应架构二进制同步到 `fancyss/bin-*`：

- `arm64`（`tuic-client_arm64`）→ `fancyss/bin-hnd_v8/tuic-client`、`fancyss/bin-mtk/tuic-client`（以及 `bin-ipq64` 如有）
- `armv7`（`tuic-client_armv7`）→ `fancyss/bin-arm/tuic-client`、`fancyss/bin-hnd/tuic-client`、`fancyss/bin-ipq32/tuic-client`、`fancyss/bin-qca/tuic-client`

---

## 后续升级维护说明

- **`make_latest_lite.sh`（方案 B）**：只修改 `Cargo.toml` 特性与 profile 配置并移除 `quiche` 分支，补丁侵入性极低，通常可直接兼容上游小版本更新。
- **`make_latest_minimal.sh`（方案 C）**：额外替换了 `tuic-client/src/main.rs`、`config.rs`、`plugin.rs`、`connection/mod.rs` 中的 CLI、配置加载与转发逻辑。上游若大改 `Config` 字段或 `connection` 接口，需同步调整脚本内的内嵌补丁；脚本每次执行前都会重新拉取指定 tag 源码，不会污染主仓库。
