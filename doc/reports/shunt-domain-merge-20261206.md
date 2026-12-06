# RT-AX89X 多规则代理域名与 DNS 热重载

2026-12-06，从本地 `3.0@05ee583` 开始。构建 QCA full 候选包并在 RT-AX89X 实际运行，使用固件 dnsmasq、真实 ChinaDNS-NG / SmartDNS、Xray API 和内核透明代理链。

## 修复与离线回归

域名汇总统一使用最终活动规则。规则数和代理节点数裁剪完成后，读取有效代理规则的 full/domain 条目，剥离 DAT 属性，排序去重。DIRECT 和 REJECT 仍参与 Xray 路由。冷启动的出站缓存筛选也保留这两种内置目标。遇到缺失的节点产物时，同步重算代理域名。

| 输入 | 修复前 | 修复后 |
| --- | --- | --- |
| 两个代理目标、直连及拒绝目标，共含一个重复域名和一个 keyword | 最后只剩拒绝域名 | 代理域名 a、b、shared 各一次 |
| 将规则上限设为 2 | 重建时混入直连域名 | 只有裁剪后保留的代理域名 a、shared |
| 将代理节点上限设为 1 | 混合大小写的内置目标在裁剪中丢失 | 保留直连和拒绝路由。代理域名只有 a、shared |

另覆盖出站缓存缺一项和全部缺失、手工黑名单、DAT 属性和热重载保留运行状态探测规则。用包内 CN 分类另做对照，109,679 行原始条目投影后的域名与 geotool 原生 domain 导出的去重结果逐字节相同。[可运行的回归用例](../../scripts/tests/shunt-proxy-domains.sh)

## 设备验证

使用两个受控 DNS 上游，对同一批测试域名分别返回 192.0.2.0/24 和 198.51.100.0/24 内的可辨认地址，TTL 为 300 秒。每个阶段从路由器向其 LAN 地址的 UDP 53 端口发出真实 A 查询，再对实际答案、可信地址的运行态 ipset 归属及静态黑名单逐项断言。每阶段还对同一名字立即首查一次，覆盖旧缓存影响。

流量由 RT-AX89X 本机发起。测试仅给指定测试地址、HTTP 端口和源端口范围加临时定向规则，将真实 TCP 请求送入插件的 SHADOWSOCKS_SHU 链和 3333 透明入口。A、B、默认节点及 DIRECT 的返回正文各不相同。REJECT 必须不能得到 HTTP 响应。对照透明链计数和运行中 Xray API 的规则顺序及目标。用于新增规则的 A/B 出站均在启动时加载。

| 阶段 | DNS 代理域名集合 | a 出口 | c 出口 | shared 出口 | DNS 进程 |
| --- | --- | --- | --- | --- |
| 启动 | a、b、shared | A | default | A | 启动 |
| 新增 | a、b、c、shared | A | A | A | 重新加载 |
| 删除 | b、c、shared | default | A | B | 重新加载 |
| 重排 | b、c、shared | default | A | A | 保留 |
| 重复应用 | b、c、shared | default | A | A | 保留 |
| 清空代理规则 | 空 | default | default | default | 重新加载 |
| 重新新增 | b、shared | default | default | B | 重新加载 |
| 回滚至启动基线 | a、b、shared | A | default | A | 重新加载 |

两个后端各通过 8 个阶段。每阶段的直连和拒绝样本分别命中 DIRECT 和 REJECT。手工代理域名、手工 IP 和内置静态网段一直保留。删除或清空代理规则后，旧可信地址退出代理集合。同一后端整个序列的 Xray PID 不变，纯重排和重复应用的 DNS PID 也不变。两轮合计 144 次 DNS 查询、128 次透明请求验收。[逐域名结果 CSV](shunt-domain-merge-20261206.csv)

域名成员变化时，复用当前解析器配置，只重新启动 fancyss 管理的解析进程，清理旧 DNS 答案、判决缓存及相关动态 ipset，并保留静态黑名单。通过 dnsmasq 转发时，用 SIGHUP 清除其缓存。中间候选在新增后的首查曾返回一次 SERVFAIL，最终包单独断言了每阶段的首次应答。[dnsmasq 缓存行为](https://thekelleys.org.uk/dnsmasq/docs/setup.html)

## 恢复

测试前的插件为 3.5.29 full，处于关闭状态。QCA full 和 lite 均已打包并核对四个改动脚本的包内副本。停止候选包、卸载临时挂载、清理定向规则后核对原插件文件、节点及主备、软件中心 DBus、DNS 配置和 NVRAM、ipset、策略路由和防火墙。UPnP 自主管理的同目标 ACCEPT 租约允许等价条目重排，其余链按顺序比对。
