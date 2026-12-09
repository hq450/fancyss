# fancyss 3.5.5+ 下的 TUIC 使用指南

本文适用于：

- `fancyss 3.5.5` 及以上版本
- `tuic-client 1.7.1` 及以上版本
- 其它支持tuic协议的服务器端如singbox等仅供参考
- 服务端使用 `Itsusinn/tuic` 分支的 `tuic-server 1.7.1` 及以上版本

不适用于：

- `fancyss 3.5.4` 及以下版本
- 老的 `tuic 1.0.0` 配置格式

`fancyss 3.5.5+` 已按 `tuic 1.7.1+` 的配置格式适配，旧版 TUIC 示例不能直接套用。

## 一、先说结论

在 `fancyss 3.5.5+` 中使用 TUIC，最重要的几点是：

1. 服务端和客户端的 `alpn` 必须一致，推荐都使用 `["h3"]`
2. 如果服务端使用真实证书，服务端必须设置 `self_sign: false`
3. 如果服务端使用自签证书，客户端必须额外加 `skip_cert_verify: true`，否则会报证书不受信任
4. 客户端用 `relay.server` 填写服务器和端口。单独指定证书域名时填写 `relay.sni`

推荐写法：

- `relay.server = "example.com:443"`

这样做的原因是：

- 使用域名作为 `relay.server` 时，客户端默认用该名称进行 TLS 证书校验
- 在本次 URI 适配版本中，`relay.ip` 留空即按服务器域名动态解析；显式填写时，启动和测速都使用该拨号地址

## 二、fancyss 对 TUIC 节点的处理方式

在 fancyss 中，TUIC 节点最终写入运行文件 `/koolshare/ss/tuic.json`。

需要注意：

1. 现有 `{"relay":{...}}` 节点和订阅可继续使用。随包的 `2.2.0`（Minimal 精简构建）也接受在 TUIC 节点 JSON 编辑框粘贴的原生配置，连接参数放在顶层，TLS 和 QUIC 后端参数分别放进 `tls` 和 `backend`。
2. fancyss 在运行和测速时各自生成本地 SOCKS 监听地址，替换整段 `local`，并为启动检查使用立即建联。2.x 使用顶层 `lazy: false`，旧节点配 1.x 客户端仍生成 `relay.startup_mode: "eager"`。这些改写只作用于运行文件。
3. 服务器、TLS 名称和显式拨号 IP 都会保留。填写 `ip` 可以固定拨号地址，省略时跟随 DNS。普通启动使用插件指定的日志级别，测速沿用节点日志级别或客户端默认值。

### 2.x 原生 JSON 与 ECH

`fancyss 3.6.2+` 随包内置 `tuic-client 2.2.0` Minimal 裁剪构建：移除了 Quiche / BoringSSL 第二后端（体积由 2.54 MiB 降至 1.16 MiB），统一使用 **Quinn + rustls + aws-lc-rs**（在 `v2.2.0` 中 `arm64` 与 `armv7` 均原生支持 ECH 与后量子 TLS）。需要和服务商的 2.x 示例直接互用，或需要分别调整后端参数时，可使用原生布局：

```json
{
  "server": "relay.example.com:443",
  "uuid": "42345678-abcd-4123-8123-123456789abc",
  "password": "replace-with-your-password",
  "udp_relay_mode": "native",
  "tls": {"sni": "relay.example.com", "alpn": ["h3"]},
  "backend": {
    "mode": "quinn",
    "quinn": {"congestion_control": {"controller": "bbr"}}
  }
}
```

- **后端说明。** 随包精简版仅启用默认 `quinn` 后端，不再支持 `backend.mode = "quiche"`、JSON5/TOML/YAML 配置文件、`tcp_forward`/`udp_forward` 或 `proxy` 上游链；如需完整双后端能力，可参考 `binaries/tuic-client/README.md` 自行使用官方包或 `make_latest_lite.sh` 替换。
- **启用 ECH。** 在路由器持久化位置放置服务商给的二进制 **ECHConfigList**，例如 `/koolshare/configs/fancyss/provider.ech`，把该绝对路径填入 `tls.ech_config_list`。证书应对内部域名 `tls.sni` 有效；`v2.2.0` 下 `arm64` 与 `armv7` 均可直接通过 Quinn + `aws-lc-rs` 完成 ECH 握手。更换服务端 ECH 密钥时需同步更新客户端文件。
- **分享和回退。** 普通 relay 节点沿用 TUIC URI。原生节点及带额外后端或 TLS 参数的 relay 节点从分享窗口导出原始 JSON，以保留配置。迁移到另一台路由器时需另行放置引用的公开 ECHConfigList。1.x 客户端可继续使用旧 relay 节点，原生布局需配 2.x 客户端。

[上游 ECH 配置说明](https://github.com/Itsusinn/tuic/blob/v2.2.0/docs/ech.md) · [RT-AX89X 对照实测](reports/tuic-upgrade-20261204.md#tuic-2x-原生配置quiche-与-ech)

### TUIC v5 分享链接（sub-tool 0.1.20 起）

从「订阅管理」导入 TUIC 链接，或在已保存节点的分享窗口复制链接。示例使用保留的测试域名和虚构凭据。

```text
tuic://42345678-abcd-4123-8123-123456789abc:p%2B%40%25@example.com:443/?udp_relay_mode=quic&congestion_control=cubic&alpn=h3&zero_rtt_handshake=0#Test
```

| URI 参数 | 导入和分享行为 |
| --- | --- |
| `udp_relay_mode` | 接受 `native`（QUIC 数据报）或 `quic`（QUIC 流）。省略时由客户端使用默认值。 |
| `congestion_control` | 当前 2.2.0 客户端支持 `bbr`、`bbr3`、`cubic` 和 `newreno`。导入时也识别 `new_reno`，分享时写成 `newreno`。 |
| `sni`、`ip`、`alpn` | 独立保存 TLS 名称、固定拨号 IP 和有序的 ALPN 列表。多个 ALPN 用逗号分隔。 |
| `disable_sni`、`zero_rtt_handshake`、`allow_insecure` | 显式关闭的参数也会进入分享链接。未填写的开关沿用客户端默认值。订阅配置启用强制跳过证书验证时，按该配置处理。 |

在线订阅和离线导入都接受 `udp-relay-mode`、`congestion-controller`、`reduce-rtt` 等别名。地址栏和查询参数中的凭据均按 URI 百分号编码解码一次，例如示例密码还原为 `p+@%`。链接只承载节点连接参数，fancyss 在本机分配 SOCKS 监听地址。 [实机验证记录](reports/tuic-upgrade-20261204.md#tuic-uri-分享往返与实机验证)

## 三、服务端配置：使用真实证书

这是推荐方案。

适用场景：

- 你已经有域名
- 你已经签发了有效证书（比如 Let's Encrypt）
- 希望客户端正常校验证书

### 1. 服务端示例

文件：`/root/tuic.json`

```json5
{
  log_level: "info",
  server: "[::]:443",
  users: {
    "00000000-0000-0000-0000-000000000000": "password"
  },
  tls: {
    self_sign: false,
    hostname: "example.com",
    certificate: "/path/to/cert/xxx.crt",
    private_key: "/path/to/cert/xxx.key",
    alpn: ["h3"]
  }
}
```

### 2. 关键说明

- `self_sign` 必须是 `false`
  - 如果写成 `true`，`tuic-server 1.7.1` 会直接生成自签证书
  - 你填写的 `certificate` 和 `private_key` 不会按“指定证书模式”工作
- `hostname` 应与证书中的域名一致
- `alpn` 必须显式写 `["h3"]`
  - 如果服务端 `alpn = []`，而客户端写了 `["h3"]`
  - 会报错：
    - `peer doesn't support any known protocol`

### 3. 启动服务端

```bash
./tuic-server-x86_64-linux -c /root/tuic.json
```

## 四、客户端配置：对应真实证书服务端

这是 fancyss 节点里建议填写的内容。

```json
{
  "relay": {
    "server": "example.com:443",
    "uuid": "00000000-0000-0000-0000-000000000000",
    "password": "password",
    "ip": "1.2.3.4",
    "alpn": ["h3"],
    "congestion_control": "bbr"
  }
}
```

说明：

- `server` 建议填域名，不建议直接填 IP
- `relay.ip` 用于固定拨号地址。希望跟随 DNS 更新时留空
- `alpn` 建议显式填 `["h3"]`
- `skip_cert_verify` 在“真实证书”场景下不要开启

## 五、服务端配置：使用自签证书

适用场景：

- 临时测试
- 不想申请公开证书
- 纯内网或实验环境

### 1. 服务端示例

```json5
{
  log_level: "info",
  server: "[::]:443",
  users: {
    "00000000-0000-0000-0000-000000000000": "password"
  },
  tls: {
    self_sign: true,
    hostname: "example.com",
    alpn: ["h3"]
  }
}
```

### 2. 关键说明

- `self_sign: true` 表示由服务端自动生成自签证书
- 此时证书不是公开 CA 签发，客户端默认不会信任
- 所以客户端如果不额外处理，会报：
  - `invalid peer certificate: UnknownIssuer`

## 六、客户端配置：对应自签证书服务端

### 1. 推荐测试写法

```json
{
  "relay": {
    "server": "example.com:443",
    "uuid": "00000000-0000-0000-0000-000000000000",
    "password": "password",
    "ip": "1.2.3.4",
    "alpn": ["h3"],
    "congestion_control": "bbr",
    "skip_cert_verify": true
  }
}
```

### 2. `skip_cert_verify: true` 的使用场景

这一项我已经实测验证过：

- 自签证书服务端
- `alpn = ["h3"]`
- 客户端不加 `skip_cert_verify`
  - 握手失败
  - 错误为：
    - `invalid peer certificate: UnknownIssuer`
- 客户端加 `skip_cert_verify: true`
  - 握手成功
  - 可正常通过本地 socks5 访问外网

因此：

- `skip_cert_verify: true` 只建议用于：
  - 自签证书
  - 临时测试
  - 你明确知道自己在跳过证书校验
- 如果服务端使用真实证书，不建议开启它

### 3. 注意

`skip_cert_verify: true` 只能跳过“证书校验”问题，不能解决下面这些错误：

- 服务端和客户端 `alpn` 不一致
- `uuid` / `password` 错误
- 服务端端口、防火墙、UDP 未放行
- `server` / `ip` / `hostname` 配置错误

例如：

- 服务端 `alpn = []`
- 客户端 `alpn = ["h3"]`

此时即使加了 `skip_cert_verify: true`，依然会因为 ALPN 不匹配而握手失败。

## 七、推荐的节点填写方式

### 推荐方案 A：真实证书

服务端：

- `self_sign: false`
- `certificate` / `private_key` 正确
- `alpn: ["h3"]`

客户端：

```json
{
  "relay": {
    "server": "你的域名:端口",
    "uuid": "你的UUID",
    "password": "你的密码",
    "ip": "服务器IP",
    "alpn": ["h3"],
    "congestion_control": "bbr"
  }
}
```

### 推荐方案 B：自签证书测试

服务端：

- `self_sign: true`
- `alpn: ["h3"]`

客户端：

```json
{
  "relay": {
    "server": "你的域名:端口",
    "uuid": "你的UUID",
    "password": "你的密码",
    "ip": "服务器IP",
    "alpn": ["h3"],
    "congestion_control": "bbr",
    "skip_cert_verify": true
  }
}
```

## 八、常见错误与排查

### 1. `peer doesn't support any known protocol`

通常是 `ALPN` 不匹配。

检查：

- 服务端 `tls.alpn`
- 客户端 `relay.alpn`

建议统一为：

```json
["h3"]
```

### 2. `invalid peer certificate: UnknownIssuer`

通常是：

- 服务端使用了自签证书
- 客户端没有加 `skip_cert_verify: true`

### 3. 节点能启动，但无法联网

检查：

1. VPS 防火墙是否放行对应 UDP 端口
2. 服务端是否真的在监听 UDP
3. `relay.server` 的域名能否在路由器上正确解析
4. `uuid` 和 `password` 是否与服务端一致

## 九、fancyss 3.5.5+ 的 TUIC 使用建议

1. 使用 TUIC 1.7.1+ 时，不要再沿用 TUIC 1.0.0 的旧示例
2. 优先使用真实证书，`self_sign: false`
3. 服务端和客户端都显式写 `alpn: ["h3"]`
4. 节点的 `relay.server` 填写证书对应的域名和端口
5. 只有在自签证书测试时才建议开启：
   - `skip_cert_verify: true`

## 十、一个已验证通过的真实证书示例

服务端：

```json5
{
  log_level: "info",
  server: "[::]:443",
  users: {
    "00000000-0000-0000-0000-000000000000": "password"
  },
  tls: {
    self_sign: false,
    hostname: "example.com",
    certificate: "/path/to/cert/xxx.crt",
    private_key: "/path/to/cert/xxx.key",
    alpn: ["h3"]
  }
}
```

fancyss 节点：

```json
{
  "relay": {
    "server": "example.com:443",
    "uuid": "00000000-0000-0000-0000-000000000000",
    "password": "password",
    "ip": "1.2.3.4",
    "alpn": ["h3"],
    "congestion_control": "bbr"
  }
}
```

这个组合已经实测可在 fancyss 中正常工作。
