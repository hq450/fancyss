# rules_ng2（新一代统一规则资产目录）

## 适用版本

- **适用范围**：`fancyss ≥ 3.5.10`
  - `3.5.10` ~ `3.6.0`：随 Xray 分流模式（`mode=7`）和 `geotool` 引入，与 `rules_ng/` 并存。
  - **≥ `3.6.1`**：成为 fancyss **唯一规则资产源**。所有代理模式（GFWlist / 大陆白名单 / 游戏 / 全局 / Xray 分流）、DNS 解析测试（`ss_dns_test.sh`）以及在线规则更新（`ss_rule_update.sh`）均统一使用本目录编译产出的 `geosite.dat` / `geoip.dat` 与 `meta/rule_counts.json`，不再使用或打包 `rules/` 与 `rules_ng/`。

## 三个规则目录版本对照

| 目录 | 适用 fancyss 版本 | 说明 |
| :--- | :--- | :--- |
| `rules/` | **≤ `3.3.8`** | 早期明文规则，仅作历史兼容 |
| `rules_ng/` | **`3.3.9` ~ `3.6.0`** | 过渡期 `.gz` + 明文规则，`3.6.1+` 已不再打包和读取 |
| `rules_ng2/` | **≥ `3.5.10`**（**`3.6.1+` 唯一规则源**） | 统一 `geosite.dat` / `geoip.dat` 规则资产体系，覆盖全部模式与在线更新 |

---

## 目录结构

- `site/`：规范化域名规则明文源（仓库事实源，**不打包进插件**），格式为 `domain:` / `full:` / `keyword:`
  - 包含 Xray 分流预设分类（`ai`、`openai`、`telegram`、`twitter`、`discord`、`github`、`google`、`apple`、`media`、`youtube`、`netflix`、`disney`、`max`、`primevideo`、`appletv`、`spotify`、`tiktok`、`bilibili`、`games`、`networktest`、`connectivity-check`、`cloudflare`、`social-media`、`cryptocurrency`、`bybit`、`trackerslist`、`microsoft`、`proxy`、`private` 等）
  - 包含基础模式与工具规则分类：`cn`（大陆域名）、`gfw`（GFW 列表）、`apple-cn`、`google-cn`、`block-list`（屏蔽解析）、`rotlist`（路由自身走代理）、`cdn-test`（DNS 测速）
- `ip/`：规范化 CIDR 明文源（仓库事实源，**不打包进插件**），包含 `cn`（IPv4 + IPv6）、`private`、`cloudflare`、`discord`、`netflix`、`telegram`、`twitter`
- `meta/`：元数据与统计清单
  - `assets.json`：各分类上游来源定义
  - `presets.json`：Xray 分流预设与 `site`/`ip` 资产组合定义
  - `rule_counts.json`：由 `geotool` 生成的规则计数、更新日期、IPv4 地址总数及 `.dat` MD5/大小清单（同时供前端展示与在线规则更新校验）
- `dat/`：编译后的二进制规则文件（`geosite.dat`、`geoip.dat`），运行时由 Xray 直接加载或由 `geotool batch-export` 按需导出到 `/tmp/`

> **打包说明（`3.6.1+`）**：`build.sh` 与 `scripts/update_geodata_assets.sh` 仅将 `dat/{geosite.dat,geoip.dat}` 与 `meta/*.json` 镜像到 `fancyss/ss/rules_ng2/` 打入安装包，不再随包携带明文 `site/`、`ip/` 及旧版 `rules_ng/` 文件。

## 更新与构建命令

拉取上游并重新编译 `.dat` 与元数据：

```bash
scripts/update_geodata_assets.sh
```

仅基于现有 `site/` 与 `ip/` 离线重新编译：

```bash
scripts/update_geodata_assets.sh --no-fetch
```
