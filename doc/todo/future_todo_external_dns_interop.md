# 外部 DNS 插件（AdGuard Home / MosDNS / Unbound）协作接口预适配规划

- **创建日期**：2026-12-14
- **目标版本**：`fancyss 3.6.x` 后期 ~ `3.7.0`
- **背景来源**：`#33965`（AdGuard Home 上游指向 `127.0.0.1:7913` 引发的重启期本机 DNS 循环断档）以及未来软件中心可能上架 AdGuard Home 等第三方 DNS 插件的生态协作需求。

---

## 一、定位与边界

- **明确不内置 AdGuard Home**：fancyss 保持轻量与职责单一，不捆绑 AGH、MosDNS、Unbound 等重型第三方 DNS 组件，也不在代码里硬编码适配某一款具体第三方软件。
- **协作分工**：由第三方 DNS 插件或极客玩家主动对接 fancyss；fancyss 只负责提供**稳定、低侵入、不互相覆盖**的通用 DNS 后端契约与预留接口。

---

## 二、当前共存时的 4 个真实冲突点

1. **`/jffs/scripts/dnsmasq.postconf` 独占覆盖**：
   - 当前 `ssconfig.sh` 启动时直接 `rm -rf /jffs/scripts/dnsmasq.postconf` 并软链自身脚本，关闭时直接 `rm -f` 删除，会直接破坏 AGH / Diversion / Unbound 等写入的 `dnsmasq.postconf` 逻辑。
2. **重启间隙循环依赖断档（`#33965` 场景）**：
   - 当链路为 `AGH (53) → fancyss (127.0.0.1:7913)` 时，fancyss 每次重启/升级先停掉 `7913`，若 AGH 无兜底上游或未联动切换，重启窗口内路由器本机与客户端 DNS 会短暂断档。
3. **前端缓存与 `ipset` 生命周期脱节**：
   - fancyss 重启时会重建 `gfwlist` / `ignlist` ipset；若前置 AGH 缓存了域名记录，客户端命中 AGH 缓存后不再穿透到 `127.0.0.1:7913`，对应域名在 TTL 到期前不会补录进 ipset（`gfwlist` 模式下尤为明显）。
4. **`dnsmasq` 转发目标硬编码**：
   - `dnsmasq.postconf` 当前写死 `server=127.0.0.1#7913`，若用户希望采用 `dnsmasq (53) → AGH (5353) → fancyss (7913)` 中间层拓扑，无法无痛接入且会被 fancyss 重启覆盖。

---

## 三、fancyss 侧拟提供的 3 项轻量接口（通用契约）

### 1. DNS 接入模式扩展：「外部 DNS 接管（仅提供 `127.0.0.1:7913` 后端）」
- 现有两种模式为「默认 `dnsmasq → 7913`」与「替换 `dnsmasq`（占用 53）」，新增面向进阶玩家 / 第三方插件的第三档（DBus 开关或高级选项）：
  - fancyss 照常运行 SmartDNS / ChinaDNS-NG 并稳定监听 `127.0.0.1:7913`（UDP + TCP），完整承担国内/国外分流解析、防污染与 `ipset` 维护；
  - fancyss **不触碰 `/jffs/scripts/dnsmasq.postconf`**、不抢占 53 端口、不修改 `dnsmasq` 上游，由外部 DNS 插件全权接管入口 DNS 与 `dnsmasq`。
- 可选补充：在保留 `dnsmasq` 接管的模式下，支持通过 DBus 变量（如 `ss_ext_dns_port`）指定 `dnsmasq.postconf` 的转发端口（缺省仍为 `7913`），方便 `dnsmasq (53) → AGH (5353) → fancyss (7913)` 串联。

### 2. `/jffs/scripts/dnsmasq.postconf` 和平共处机制
- 评估将独占软链改造为非破坏式标记块挂载（`# BEGIN FANCYSS` / `# END FANCYSS`）：
  - 若 `/jffs/scripts/dnsmasq.postconf` 已存在且非 fancyss 软链，仅在标记块内注入/移除 fancyss 逻辑，避免覆盖或误删其他插件配置；
  - 处于「外部 DNS 接管模式」时完全跳过对该文件的读写。

### 3. 生命周期 Hook 契约与只读状态文件
- **复用并文档化 `/koolshare/ss/postscripts/P*`**（`ss_post_start` 传 `start`、`ss_pre_stop` 传 `stop`），视需要评估新增 `ipset_reset` / `dns_reload` 通知事件：
  - 第三方 AGH 插件可放入如 `P50_adguardhome.sh`：
    - 收到 `stop` 时将 AGH 上游临时回切至路由器运营商 / 公共 DNS，彻底消除 fancyss 关闭或重启期间的 DNS 断档；
    - 收到 `start`（或 `ipset_reset`）时切回上游 `127.0.0.1:7913` 并调用 AGH 本地 API 清空缓存，保证 ipset 重建后即时补录。
- **只读运行时状态文件（如 `/tmp/fancyss_dns.state`）**：
  - 统一输出 `state=running|starting|stopping`、`addr=127.0.0.1`、`port=7913`、`engine=smartdns|chinadns-ng`、`ipset_epoch=<递增序号>`，供软件中心其他插件标准读取，避免硬编码耦合 fancyss 内部 DBus 键。

---

## 四、推荐串联拓扑与避坑约定（供后续文档化）

- **推荐拓扑 A（AGH 接管 53，完整客户端统计 + 去广告）**：
  `客户端 → AGH (53，低缓存或通过 Hook 联动清缓存) → fancyss (127.0.0.1:7913)`，fancyss 开启「外部 DNS 接管模式」。
- **推荐拓扑 B（保留固件原生 dnsmasq DHCP / 本地主机名）**：
  `客户端 → dnsmasq (53, cache-size=0) → AGH (5353) → fancyss (127.0.0.1:7913)`。
- **明确不推荐**：
  `客户端 → fancyss → AGH`（将 AGH 放在 fancyss 下游会破坏国内/海外分流选路、测速择优与防回环逻辑）。
