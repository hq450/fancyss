# TX-AX6000 上的 USB2JFFS 挂载与 fancyss 启动

2026-12-08，在原先停用 fancyss 的 TX-AX6000 上验证了延迟挂载、重复回调和停用状态。设备运行 388.34157 官改、软件中心 1.9.66、USB2JFFS 2.2.1。受测 fancyss 为本地 `3.0@d2115a4` 构建的 MTK full 3.5.30，包 SHA256 为 `3e5706353a608b72eadb53943a5b83f2d59e6cbf604165ab4d76b66e686508ad`。

## 钩子顺序

- 固件在 WAN 进入 connected 时发起 `wan-start`。该固件的 WAN-up 路径随后调用 `start_firewall`；NAT 规则成功装载后才发起 `nat-start`。两者均异步执行，可以重叠。设备现存系统日志在 12 月 5 日 21:38:58 先记录 WAN、再记录 NAT。
- USB 卷挂载后，固件另行调用 `post-mount <挂载点>`，该回调的等待上限为 120 秒。它与 WAN 上线属于不同事件，不能假定三者有固定总顺序。源码位置为 TX 固件树 `88d10c33e` 的 `rc/wan.c`、`rc/services.c`、`rc/usb.c` 和 `shared/scripts.c`。
- 软件中心分别枚举 `S*`、`N*`、`M*`。原始 JFFS 的 `S02usb2jffs.sh` 在 WAN 回调写入 `/tmp/ks_wanstart_flag`。随后 `M01usb2jffs.sh` 将卷内的 `.koolshare_jffs` 绑定到 `/jffs`，检测到该标记时异步补调 WAN 分发器，并再次分发挂载事件。挂载前未发生 WAN 事件时，fancyss 由之后到达的 WAN 或 NAT 回调启动。本机 M01 与 `rogsoft@ccf86b2` 的 2.2.1 文件逐字节摘要一致（MD5 `cb45b2eaec16ed4267e56e6e4c3bd75e`）。

## 测试范围

使用路由器内核的 loop 设备和 12 MiB ext4 镜像，在独立挂载命名空间及 chroot 中运行设备上的三个钩子、四个软件中心分发器、S02、M01 和 start-stop-daemon。镜像设备在该视图中命名为 `/dev/sda1`，以便执行 M01 自带的重复挂载判断。模拟的内部 JFFS 仅有 USB2JFFS 启动入口；镜像上才有 fancyss 的 S99/N99 入口。ext4 挂载、卸载和对测试 `/jffs` 的递归绑定均由内核实际执行。

测试视图内的 skipd/perp 启停、NVRAM 提交和内部闪存备份挂载使用替身。S99/N99 实际收到的动作被转交给同一台路由器上的 fancyss 安装包入口，使用真实的 DBus、Xray、ChinaDNS-NG、dnsmasq 和内核防火墙。此方法覆盖了挂载后的回调分发与插件数据面，物理 USB 枚举、整机带盘冷启动、真实 JFFS 及软件中心数据库的接管仍待真盘验证。

## 实测

| 条件 | 观察结果 |
| --- | --- |
| 开启插件，先 WAN、再 NAT，磁盘延迟就绪 | 挂载前无 Xray 和插件规则。NAT 回调后约 5.3 秒挂载镜像；绑定完成后约 0.11 秒观测到补发的 S99 start。无需再次手动保存，DNS 与代理均通过。 |
| 就绪后分别重复 post-mount、WAN、NAT，再并发触发 WAN 和 NAT | 重复 post-mount 被 USB2JFFS 自身处理。WAN/NAT 重走防火墙应用路径。Xray PID 15798、ChinaDNS-NG PID 16599 和 dnsmasq PID 16474 的进程启动时间全程相同。每轮数据面探测均通过。 |
| 磁盘先就绪，随后 NAT、WAN | 挂载时无 WAN 标记，未提前启动 fancyss。第一次 N99 start_nat 完成启动；后续 WAN、重复挂载及并发 WAN/NAT 保持 Xray PID 26603，DNS 与代理均通过。 |
| 插件停用，先 NAT、WAN，再挂载并重复触发 | 挂载后确实收到了补发的 start，之后还有 start_nat 和 start。所有回调结束后 enable/status 仍为 0/0，无 Xray、ChinaDNS-NG 和 fancyss 防火墙规则。原生 dnsmasq 可解析域名。 |

每次启用态探测均向路由器的 53 端口查询 `www.qq.com` 并检查 A 记录，同时核对 dnsmasq 向本机 ChinaDNS-NG 的转发配置。另经本机 SOCKS5、临时 VLESS/TLS 节点请求仅监听 Ubuntu 回环的 HTTP 服务；同时核对响应中的随机值和服务端请求记录。

本轮使用 IPv4 代理。就绪后，涉及 fancyss 链的 IPv4 NAT、mangle、filter 规则分别为 **32、27、23** 条。重复及并发回调后，规则数、顺序和逐链规则文本摘要均相同，完全相同的插件规则重复数为 **0**。磁盘先就绪一组还对比了 IPv4/IPv6 六张表的完整 `-S` 输出和策略路由，复测后均相同。

验收结束后恢复了原插件、两个原节点及停用状态。逐项核对了 fancyss 的 DBus、相关 NVRAM、启动 ID、挂载表、备份的配置与运行文件、防火墙、ipset、策略路由和 TCP Fast Open。内部 `/jffs` 仍是原 UBIFS，loop 镜像已释放，测试端点已关闭。恢复后路由器原生 DNS 再次返回 A 记录。
