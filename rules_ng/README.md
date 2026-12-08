# rules_ng（过渡期规则目录）

## 适用版本

- **适用范围**：`fancyss 3.3.9` ~ `3.6.0`
  - `3.3.9` ~ `3.5.9`：作为唯一规则目录使用（配合魔改 `chinadns-ng` 支持读取 `.gz` 压缩域名列表）。
  - `3.5.10` ~ `3.6.0`：与 `rules_ng2/` 并存（基础模式读 `rules_ng/`，Xray 分流模式读 `rules_ng2/`）。
  - **≥ `3.6.1`**：插件安装包与运行时已**完全停用**本目录，全面统一迁移至 `rules_ng2/`（单一 `geosite.dat` / `geoip.dat`）。
- **当前状态**：在仓库中保留用于兼容 `3.3.9` ~ `3.6.0` 旧版本的在线规则更新，并作为 `rules_ng2` 部分基础列表的上游同步来源之一。

## 三个规则目录版本对照

| 目录 | 适用 fancyss 版本 | 说明 |
| :--- | :--- | :--- |
| `rules/` | **≤ `3.3.8`** | 早期明文规则，仅作历史兼容 |
| `rules_ng/` | **`3.3.9` ~ `3.6.0`** | 适配魔改 `chinadns-ng` 的 `.gz` 压缩与明文规则；`3.6.1+` 已不再打包和读取 |
| `rules_ng2/` | **≥ `3.5.10`**（**`3.6.1+` 唯一规则源**） | 统一 `geosite.dat` / `geoip.dat` 规则资产体系，覆盖全部代理模式、Xray 分流、DNS 测试与在线更新 |

---

## 文件说明

**域名列表**

- `gfwlist.gz`：已知被墙域名，上游：[Loukky/gfwlist-by-loukky](https://github.com/Loukky/gfwlist-by-loukky)、[pexcn/daily](https://github.com/pexcn/daily)
- `chnlist.gz`：全部 `.cn` 域名与 10 万+ 条非 `.cn` 国内域名
- `rotlist.txt`：控制路由器自身流量走代理的域名
- `block_list.txt`：需要屏蔽 DNS 解析的域名（如 Adobe 激活相关域名）
- `white_list.txt` / `black_list.txt`：内置域名白名单 / 黑名单
- `adslist.gz`：广告域名列表（来源：https://anti-ad.net，当前版本未启用）
- `udplist.txt`：旧版 UDP 代理控制遗留域名列表（`3.4.13` 后已移除对应选项）

**域名列表（附加）**

- `apple_china.txt`：苹果在中国大陆的域名
- `google_china.txt`：谷歌在中国大陆的域名
- `cdn_test.txt`：CDN 测试域名，用于 fancyss DNS 解析测试

**IP 列表**

- `chnroute.txt`：中国大陆 IPv4 网段
- `chnroute6.txt`：中国大陆 IPv6 网段
- `rules.json.js`：`3.3.9` ~ `3.6.0` 在线规则更新清单
