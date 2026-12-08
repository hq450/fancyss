# rules（历史规则目录）

## 适用版本

- **适用范围**：`fancyss ≤ 3.3.8`
- **当前状态**：历史兼容目录。`fancyss 3.3.9` 起已停用本目录，仅在仓库中保留用于兼容旧版本用户的在线规则更新，不再随新版本插件打包。

## 三个规则目录版本对照

| 目录 | 适用 fancyss 版本 | 说明 |
| :--- | :--- | :--- |
| `rules/` | **≤ `3.3.8`** | 早期明文规则（`cdn.txt`、`gfwlist.conf`、多来源 `chnroute_*.txt` 等），仅作历史兼容 |
| `rules_ng/` | **`3.3.9` ~ `3.6.0`** | 适配魔改 `chinadns-ng` 的 `.gz` 压缩与明文规则；`3.5.10` ~ `3.6.0` 与 `rules_ng2` 并存 |
| `rules_ng2/` | **≥ `3.5.10`**（**`3.6.1+` 唯一规则源**） | 统一 `geosite.dat` / `geoip.dat` 规则资产体系，覆盖全部代理模式、Xray 分流、DNS 测试与在线更新 |

## 主要文件

- `gfwlist.conf` / `gfwlist.txt`：被墙域名列表（dnsmasq 格式 / 明文）
- `cdn.txt` / `chnlist.txt`：中国大陆加速域名列表
- `chnroute.txt`（及 `chnroute_*.txt` 各上游来源）：中国大陆 IPv4 网段
- `apple_china.txt` / `google_china.txt` / `cdn_test.txt`：附加国内与测速域名列表
- `rules.json.js`：旧版在线规则更新清单
