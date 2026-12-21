# B01 高级分流离线行为基线

适用于 3.6.11 正式版 `d7bd927` 和 3.6.12 开发版 `111959a` 加冻结的 `webs/` 工作树。入口为 [shunt-backend-baseline.py](../../shunt-backend-baseline.py)。脚本只比较已知输入，不启动路由器服务，也不修改正式包、DBus 或期望值。

## 快速复测

从业务仓库根目录运行。开发机使用 Ubuntu 20.04、Python 3.8、Node 22.13.1、Git、util-linux、chroot、BusyBox、jq、base64 和 ldd。要求允许普通用户在独立 user、network、PID 及 IPC namespace 内运行隔离桩。未提供隔离能力时直接失败。不要在宿主上直接 source 路由器脚本。新入口本身无需 npm 安装、Zig 编译、Vite 服务、联网或设备凭据。

```bash
python3 -B scripts/tests/shunt-backend-baseline.py
python3 -B scripts/tests/shunt-backend-baseline.py --json > /tmp/fss-b01-results.json
```

默认用本地 Git 对象读取固定版本的四个 Shell 源文件，验证 `packages/` 中 14 个包、每包 5 个关键二进制、版本清单、规则元数据及当前前端源码。两轮各开新进程运行，比较去除非业务信息后的全部实测字段。输出 JSON 的 `observationsSha256` 是对以用例 ID 为键的实测结果排序、紧凑 UTF-8 编码后的 SHA256。退出码 0 表示复现基线，1 表示观察结果与预期不同，2 表示环境、输入完整性、写入保护或可重复性检查失败。

## 输入文件和比较方法

| 编号 | 入口 | 校验内容 |
| --- | --- | --- |
| L01–L21 | [旧 DBus 样本](legacy-dbus/cases.json) 和 [旧函数适配器](legacy-dbus/legacy.py) | 从固定版本提取 ACL、默认值、三表、SHU 和路由相关函数。隔离的 BusyBox ash 生成规则，Python 仅解释本组支持的选择器与跳转。动态邻居为空，进程、节点、监听和集合为模拟条件 |
| D01–D08 | [Demo v1](demo-v1/cases.json) | 两组设备合并、主模式、默认主机、迁移幂等、分别读取两份修订、拒绝不完整档案 |
| V01–V38 | [统一设备 v2](profiles-v2/cases.json) | C1–C6、双栈、身份冲突、顺序、休眠、端口、结构错误、规则展开与已知偏差 |
| P01–P18 | [同请求对照](pairs/cases.json) 和 [手工候选](catalog/paired-profiles.json) | 从输入引用的 L 用例取相同地址、协议、端口、域名和主模式。独立构造 v2 档案，比较设备、逻辑规则、入站和出站，记录变化字段。既有直接照抄会改变行为的反例，也有保留旧实际行为的对照 |

[Node 适配器](preview.mjs) 直接导入待测 `schema.js` 和 `transaction.js`。读取 [档案](catalog/profiles.json)、[节点](catalog/nodes.json)、[预设](catalog/presets.json) 与 [设备能力](catalog/capabilities.json)。节点身份仅为合成值。P 组使用旧端相同的身份别名。旧端 `fss_probe_domain` 和新端 `probe` 按逻辑规则对齐。`__default__` 对齐 `fss_default`。普通主模式的默认转发和入站名按已知分支映射，设备专属入口按卡 ID 推导。未使用实际 Xray、DNS、ipset、路由器连接或出站测量。

- `equivalent` 表示复现该行指定的参考行为。只有 P 组做了同一请求的跨版本字段比较。
- `expected_difference` 表示预先登记的差异，含转换陷阱、调序对照和已知缺陷。V38 记录了 `mac_hint` 被用作实际绑定的偏差，修复后应触发差异复核，不能作为 B02 的合规期望。
- `indeterminate` 表示隔离条件下的输出可复现，实际去向仍需邻居、DNS 或集合证据。`conditional` 是某次试算的证据等级，不能当作已完成实机验证。
- `failed` 表示意外差异。比较器逐字段核对类型、取值、增删以及用例全集。修改规则要更新独立版本的预期及评审理由，不自动以程序输出重写基线。

## 脱离当前工作树复测

[固定清单](baseline.json) 记录提交、子模块、前端文件、包和规则摘要。原始 B01 归档早于测试入口，必须从含本测试套件的目录调用下面的命令。若已有完整还原树，直接从最后一条命令开始。`--release-root` 使用给定目录的固定 Shell 和正式包，`--dev-root` 使用指定目录的前端和规则输入。

```bash
set -eu
base=$(mktemp -d)
kit=scripts/tests/fixtures/shunt-v2
archive=../fancyss-agent/collaboration/designs/enhanced_shunt/b01/webs-3.6.12.tar.gz
python3 -B "$kit/snapshot.py" "$base/trees" --webs-archive "$archive"
python3 -B scripts/tests/shunt-backend-baseline.py --json \
  --release-root "$base/trees/3.6.11" --dev-root "$base/trees/3.6.12" > "$base/results.json"
```

`snapshot.py` 从本地已存在的主仓库及 11 个子模块 Git 对象还原普通文件，逐对象验证、保留执行权限，再核对两份全量文件清单的摘要。只接受仓库外尚不存在的目标目录。还原需要约 2.4 GiB 空间。未指定 `--webs-archive` 时仅接受与冻结内容完全一致的 `webs/`。还原树用于读源码和运行离线测试，不含 Git 历史、缓存和依赖目录。

要对照变更后的前端可在明确指定两份输入树的情况下加 `--candidate`。只跳过前端冻结值限制，其他固定输入和全部逐项断言仍生效。实际执行结果有偏差会返回非零。后端迁移器、正式的数据面与真机验收属于后续步骤。
