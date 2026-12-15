# shadow-tls-zig binaries

Source project:
- [Upstream repository](https://github.com/hq450/shadow-tls-zig)
- [Pinned source tree](../../tool/shadow-tls-zig)

## 说明

本目录存放纯 Zig（Zig `0.15.2` + musl 静态链接、零 C TLS 依赖）编写的轻量级 **ShadowTLS** 客户端预编译二进制。

> [!NOTE]
> 由于目前支持 ShadowTLS 的机场与自建场景相对小众，**fancyss 主体暂不内置 ShadowTLS 协议支持**（`build.sh` 与 `fancyss/bin-*` 不会打包此二进制）。本目录仅作为独立工具分发与归档，供有需要的进阶用户自行下载、在路由器上手动搭配 Shadowsocks / Xray 使用。

## 特性概览

- **协议支持**：ShadowTLS **v3**（`strict` 严格防劫持模式 / `lossy` 模式）与 **v2**（含 post-handshake TLS 记录过滤）。
- **单进程多节点**：除单节点 CLI 外，支持 `-c config.json` 单进程同时监听多个本地端口、对接多个远端 ShadowTLS 节点。
- **极致轻量**：纯 Zig 实现，全平台体积极小，单进程多节点运行时实测路由器 VmRSS 仅 **200–600 KB**。
- **老内核兼容**：避开 `statx(2)`，自动兼容无 `getrandom(2)` / 无 `SO_REUSEPORT` 的旧内核，实测可稳定运行于 `RT-AC88U`（Linux 2.6.36）。

## 架构对照与体积（v0.1.0）

校验文件：`SHA256SUMS-v0.1.0`

| 文件名 | 适用平台 / 路由器架构 | 压缩策略 | 体积 |
| :--- | :--- | :--- | ---: |
| `shadow-tls-zig-v0.1.0-linux-aarch64` | `hnd_v8` / `ipq64` / `mtk`（64 位 ARM，如 RT-BE88U、AX86U、TX-AX6000 等） | `upx-5.0.2 --best` | ~204 KB |
| `shadow-tls-zig-v0.1.0-linux-armv7a` | `hnd`（32 位 ARMv7 软浮点，如 TUF-AX3000/3600 V2、AC86U 等） | `upx-5.0.2 --best` | ~255 KB |
| `shadow-tls-zig-v0.1.0-linux-armv7hf` | `ipq32` / `qca`（32 位 ARMv7 硬浮点，如 RT-AX89X 等） | `upx-5.0.2 --best` | ~243 KB |
| `shadow-tls-zig-v0.1.0-linux-armv5te` | `arm`（老款 32 位 ARM / Linux 2.6.36，如 RT-AC88U、RT-AC68U 等） | **未加壳**（规避 2.6.36 SMP I-cache 问题） | ~512 KB |
| `shadow-tls-zig-v0.1.0-linux-x86_64` | Linux x86_64（主机/PC 测试） | 未加壳 | ~425 KB |

## 手动使用示例

### 1. 单节点模式

在路由器上将对应架构的二进制改名为 `shadow-tls-zig` 并赋予执行权限（`chmod +x`），启动后让 Xray / Shadowsocks 客户端连接本地监听地址（例如 `127.0.0.1:1080`）：

```bash
# ShadowTLS v3（推荐 strict 严格模式）
./shadow-tls-zig -l 127.0.0.1:1080 -s example.com:443 -p YOUR_PASSWORD \
  --sni gateway.icloud.com --v3 --strict

# ShadowTLS v3 + 多 SNI 随机轮询（分号分隔）
./shadow-tls-zig client -l 127.0.0.1:1080 -s 1.2.3.4:443 -p YOUR_PASSWORD \
  --sni "gateway.icloud.com;www.microsoft.com" --v3 --strict

# ShadowTLS v2
./shadow-tls-zig -l 127.0.0.1:1080 -s 1.2.3.4:443 -p YOUR_PASSWORD \
  --sni gateway.icloud.com --v2
```

### 2. 单进程多节点模式（`-c config.json`）

```json
{
  "max_conns": 256,
  "endpoints": [
    {
      "listen": "127.0.0.1:24001",
      "server": "1.2.3.4:443",
      "password": "YOUR_PASSWORD_1",
      "sni": "gateway.icloud.com;www.microsoft.com",
      "version": 3,
      "strict": true,
      "alpn": "h2,http/1.1",
      "nodelay": true,
      "insecure": true,
      "dial_timeout": 10,
      "idle_timeout": 300
    },
    {
      "listen": "127.0.0.1:24002",
      "server": "5.6.7.8:8443",
      "password": "YOUR_PASSWORD_2",
      "sni": "itunes.apple.com",
      "version": 2,
      "insecure": true
    }
  ]
}
```

```bash
./shadow-tls-zig -c /tmp/shadow-tls.json
```

### 3. 重新构建

```bash
cd tool/shadow-tls-zig
bash ./scripts/build-release.sh
```
