# 未来重构笔记：以“前端 JSON 表单 + 后端 Outbound JSON 直出”重构节点数据模型

- **记录日期**：2026-12-10
- **当前状态**：长期架构备忘（**暂不实施**，保留现有双轨方案；适用于未来不考虑旧版兼容性的大版本重构）
- **灵感来源**：`fancyss` 中 XDRIVE 传输层的实现方式（`fancyss/res/ss-xdrive.js`）

---

## 1. 现状痛点与动机

当前 `fancyss` 的主流 Xray 节点（`tcp`/`ws`/`grpc`/`xhttp` + `tls`/`reality` 等）仍以**扁平键值对**存储（如 `xray_network`、`xray_xhttp_mode`、`xray_xhttp_extra`、`xray_publickey`、`xray_shortid`、`xray_pcs`、`xray_vcn`、`xray_fm` 等）：

1. **多端联动维护成本高**：上游 Xray-core 每新增、废弃或调整一个协议/传输字段，需要同步修改：
   - 前端表单定义与字段白名单（`Module_shadowsocks.asp`）
   - 节点归一化与存储脚本（`ss_node_common.sh`、`ss_base.sh`）
   - 订阅解析器（`tool/sub-tool`，Zig）
   - 节点运行产物生成器（`tool/node-tool`，Zig）
   - Shell 配置生成与测速回退路径（`ssconfig.sh`、`ss_webtest_gen.sh`）
2. **编译型二进制承载了过多协议易变逻辑**：`node-tool` 内硬编码了大量扁平字段到 Xray outbound JSON 的组合/拼装逻辑（尤其是 `xhttp`、`reality`、`tls` 各种边界条件）。每次协议字段变更都要改 Zig 源码并重新交叉编译多套路由器架构二进制。
3. **表单模式与 JSON 模式割裂**：普通节点切到 JSON 模式或手写高级字段后，无法在表单与 JSON 视图之间无损往返。

---

## 2. XDRIVE 模式的架构启发

在现有实现中，`XDRIVE` 已经验证了一种解耦极好的模式：

- **关键代码参考**：
  - `fancyss/res/ss-xdrive.js`：`create()` / `bind()` / `load()` / `read()` / `change()`
  - `fancyss/webs/Module_shadowsocks.asp`：`XdriveForm.load` / `XdriveForm.read` / `XdriveForm.change`
- **工作方式**：
  1. **单一真源**：底层始终存储完整的 Xray `outbound` JSON，不再拆成几十个零散字段。
  2. **前端负责字段映射**：前端通过 JSON-Path 双向绑定把表单控件直接映射到 JSON 节点路径（如 `settings.vnext.0.address`、`streamSettings.tlsSettings.serverName`、`streamSettings.xdriveSettings.s3.endpoint`）；新建节点时前端现建骨架 JSON，编辑回显时从 JSON 反向回填表单，并无损保留用户手写的其它字段。
  3. **后端彻底解耦**：`node-tool` 与 `ssconfig.sh` 不关心 XDRIVE 有哪些存储后端或嵌套参数，只把这份 JSON 当作标准 Xray outbound 直接注入运行态配置。

**核心收益**：协议字段的增、删、改、校验规则全部收口到**前端（JS/ASP 热更新）**，后端二进制只需维持稳定的运行时拼装接口，不再频繁重编。

---

## 3. 未来全面重构的目标设计（Clean-Slate）

如果未来做一次不背历史兼容包袱的大重构，推荐的节点数据模型如下：

### 3.1 节点存储结构：“轻量顶层索引 + 原生引擎配置片段”

不再用扁平字段描述协议细节，也不再对 JSON 套一层 Base64（schema2 本身已经是 JSON 存储，Base64 会带来额外 33% 体积膨胀与编解码开销）：

```json
{
  "id": "12",
  "engine": "xray",
  "protocol": "vless",
  "name": "LA-XHTTP-REALITY",
  "group": "自建",
  "mode": "2",
  "server": "example.com",
  "port": 443,
  "meta": {
    "source": "subscribe",
    "profile_id": "sub_01",
    "transport": "xhttp"
  },
  "outbound": {
    "protocol": "vless",
    "settings": { "...": "..." },
    "streamSettings": { "...": "..." }
  }
}
```

- **顶层轻量索引字段**（`engine` / `protocol` / `name` / `group` / `server` / `port` / `mode` / `meta`）：
  - 供节点列表渲染、筛选、排序、直连域名提取（`node_direct_domains.txt`）、统计与分流选择直接 O(1) 读取；
  - 浏览器首屏渲染与 Shell 辅助脚本**无需解析每条节点的 `outbound` 全文**。
- **`outbound` 原生配置对象**：
  - Xray 系节点（VLESS / VMess / Trojan / SS / Hysteria2 / WireGuard / MASQUE / XDRIVE 等）直接存合法 Xray outbound 对象；
  - 非 Xray 旁路引擎（`anytls-zig`、`tuic-client`、`rss-local`、`naive`）同理存各自引擎原生配置片段，由 `engine` 字段区分。

### 3.2 前后端职责边界

| 模块 | 重构后的职责 | 协议新增字段时是否需要改/重编 |
| --- | --- | --- |
| **前端（表单驱动引擎）** | 演进 `ss-xdrive.js` 为通用声明式 JSON-Path 表单引擎，覆盖全部 Xray 协议与传输；负责表单 ↔ JSON 无损双向切换、前端校验、同步维护顶层 `server`/`port`/`protocol` 索引，以及从 `outbound` 反向生成分享 URI/二维码 | **是**（纯文本脚本，改动成本最低） |
| **`node-tool`（Zig）** | 不再硬编码任何协议字段拼装模板；只负责读取 `outbound` 积木并注入运行态属性（`tag`、`sockopt.mark`、分流路由规则、批量测速入站/出站映射、旁路进程端口分配） | **否**（除非新增全新的独立客户端引擎） |
| **`ssconfig.sh` / 分流 / 测速脚本** | 只消费顶层索引（`server`/`port`/`engine`/`protocol`）与 `node-tool` 产出的运行态配置 | **否** |
| **`sub-tool`（Zig）** | 将 `vless://`/`vmess://`/Clash YAML 等订阅直接转换为“顶层索引 + 规范化 `outbound` JSON” | 仅当订阅协议标准新增字段时更新 |

---

## 4. 实施时必须解决的 5 个关键工程问题

如果将来启动此重构，以下 5 点需在设计阶段一并兜底：

1. **存储体积控制（针对 200–500 节点大机场）**
   - 必须**去掉 Base64 外壳**（否则体积膨胀 33%）；
   - `outbound` 仅保留非默认字段（省略空对象、默认 `alterId: 0`、默认空数组等），单节点压缩 JSON 可控制在 ~450–700 B，相比“完整 JSON + Base64（1.2–1.6 KB）”大幅减重；
   - 列表页按需加载：`/api` 列表接口可只下发顶层索引元数据，点击编辑节点时再按需读取完整 `outbound`。
2. **确定性序列化（Deterministic JSON）**
   - `sub-tool` 与前端保存必须使用**固定的字段顺序与默认值裁剪规则**；
   - 订阅变更比对与节点身份对齐（`node_identity_reconcile`）基于规范化 JSON 计算哈希，避免无关的键顺序变化触发整库重写或破坏分流规则绑定。
3. **二维码与分享链接反向生成**
   - 前端需要补齐 `outbound JSON -> vless:// / vmess:// / trojan:// / ss:// / hy2://` 的反序列化器；
   - 仅当 `outbound` 属于无标准分享链接的传输（如 `xdrive`）或包含无法用 URI 表达的自定义结构时，退回「导出原始 JSON」。
4. **顶层索引与 `outbound` 一致性**
   - 用户在原始 JSON 视图手改 `address` / `port` / `protocol` 后，保存时由统一校验函数自动同步回顶层 `server` / `port` / `protocol`，避免“列表显示地址与实际运行地址不一致”。
5. **批量升级/废弃字段迁移能力**
   - 如遇到上游移除字段（例：Xray-core 移除 `allowInsecure`），因为所有节点都遵循标准 Xray schema，反而可以用一条统一规则（按 JSON path 扫描 `streamSettings.tlsSettings.allowInsecure`）对所有协议一次性检测或清理，比扁平字段时代（`v2ray_network_security_ai` / `xray_network_security_ai` / `trojan_ai` / `hy2_ai` 各写一套）更干净。

---

## 5. 过渡期策略（当前执行）

在正式启动大版本重构前，继续维持当前稳妥的混合双轨：
- **高频订阅协议/传输**（`tcp` / `ws` / `grpc` / `xhttp` 常规项 + `tls` / `reality`）：维持轻量扁平字段 + 局部 JSON 扩展字段（如 `xray_xhttp_extra`、`xray_fm`）；
- **低频/重型复杂传输或新协议表单**（如 `XDRIVE`）：直接使用 `ss-xdrive.js` 的“前端 JSON 表单 + 底层 `xray_json`”模式，不再扩张 DBus 字段表。
