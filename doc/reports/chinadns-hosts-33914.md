# RT-AX89X DHCP hosts 与 ChinaDNS-NG 验证

2026-12-05，以本地 `3.0@3fea7a9` 为对照，验证 PR #33914 的两个提交 `18996bb`、`cf129eb`。旧脚本只清理空白字符前的句点，最后一个主机名的句点会保留。修复后，生成、清洗及 DNS 配置都使用 `/tmp/etc/chng_hosts`，同时覆盖空白符前和行末的句点。[PR #33914](https://github.com/hq450/fancyss/pull/33914) · [启动脚本](../../fancyss/ss/ssconfig.sh)

## 硬件和方法

在 RT-AX89X 的独立根目录中分别解包基线和候选 QCA full 离线包。使用路由器的 BusyBox、包内完整的 `start_chinadns_ng` 函数及 ChinaDNS-NG `2026.01.29 ab6c74f`。两份包内的 DNS 二进制 SHA256 均为 `2b228c49d971386fb91182d160c6af39516c2ef94bd5631851952747a3ca1dd6`。

每组提供相同的合成 DHCP hosts，保留固件的 `/etc -> /tmp/etc` 布局。逐字节核对输入和生成文件，检查配置里的 `hosts` 路径。测试实例在回环专用端口提供 UDP DNS，上游指向未监听的测试端口。DBus 写入由夹具接收。每次成功启动后都核对实际监听的进程，并在路由器上对每个名称分别查询 A 和 AAAA。失败用例核对退出码、解析器日志及监听状态。

## 结果

每组在 IPv4 和 IPv6 地址行上使用同一串名称。表中用空格展示字段，实际样本还包含制表符与连续空格。

| DHCP hosts 的名称列 | 基线生成与启动结果 | 候选生成与实查结果 |
| --- | --- | --- |
| `camera.` | 保留 `camera.`，报 invalid domain，退出码 1 | 生成 `camera`，2 次查询均命中 |
| `desk.home.test. print.home.test. keep.home.test` | 中间两处句点被清理，6 次查询均命中 | 与基线相同，3 个名称均命中，共 6 次 |
| `store.home.test. old.home.test last.home.test.` | 首个句点被清理，末尾仍为 `last.home.test.`，报 invalid domain，退出码 1 | 生成 `store.home.test old.home.test last.home.test`，6 次查询均命中 |
| `host.home.test alias.home.test` | 名称列与输入相同，4 次查询均命中 | 名称列与输入相同，4 次查询均命中 |

候选的 4 组均成功启动，18 次查询全部返回对应 hosts 行的地址；基线成功启动的 2 组共返回 10 个预期应答。各组源 hosts 在运行前后逐字节一致。QCA lite 包的同一启动函数也已与 full 包比对，并通过主机回归。[hosts 回归脚本](../../scripts/tests/chinadns-hosts.sh)

清理测试实例和临时目录后，在线 DHCP 设置、hosts 与插件配置文件、相关 DBus 配置、ipset 和服务进程均与测试前一致。RT-AX89X 保留原装 fancyss `3.5.29`、关闭状态及原主备节点，本机 dnsmasq 查询正常。
