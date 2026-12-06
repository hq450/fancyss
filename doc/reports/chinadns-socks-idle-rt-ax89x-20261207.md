# RT-AX89X 上 ChinaDNS-NG 空闲后首查 SERVFAIL

随包旧版在需要新建 SOCKS TCP 会话时启动后台握手，同时放弃了触发握手的 DNS 查询。解析器收到发送失败的返回值，立即给客户端应答 SERVFAIL。修复版把该查询放入已有的有界 TCP 发送队列，握手成功后发送。直接 TCP、连接寿命、查询数上限、超时和代理失败退避沿用原有逻辑。[组件源码补丁](../../binaries/chinadns-ng/0001-queue-first-socks-tcp-query.patch)

## 测试方法

在 RT-AX89X 的独立回环端口启动 ChinaDNS-NG 和 Xray。两组都将同一个域名组转发到同一个 TCP DNS 上游。SOCKS 组经 Xray 的 SOCKS5 入站，直连组直接访问。上游只对本次合成测试域名返回固定 A 记录，连接可保持到测试结束。每组使用独立查询名、零 TTL，同一轮的显式重试使用原查询名和新的客户端事务 ID。

记录点包括客户端发送/收到应答、SOCKS 接入及 CONNECT 握手、隧道内的 DNS 消息、TCP 上游的 accept/query/close。每次 accept 分配一个新的连接编号。分别对旧包及修复包测试冷启动、短间隔复用、连续四轮 13 秒空闲。每轮均发送首查和紧接着的第二条查询。另以 `?count=0?life=0` 保持连接，作相同 13 秒空闲的对照。主表使用同一份 QCA 安装包中的 Xray 26.11.9。设备原装 Xray 26.5.9 也通过了对应的新旧版对照。

## 实际结果

| 条件 | 随包旧版 2026.01.29 | 修复版 2026.12.07 |
| --- | --- | --- |
| 冷启动，直接 TCP | 首查与重试都到达上游，使用同一条新连接 | 相同 |
| 冷启动，经 SOCKS | 首查 SERVFAIL，隧道和上游均未见 DNS 载荷。重试才送达 | 首查与重试均经新隧道送达 |
| 热连接，短暂停顿 | 直连和 SOCKS 都复用原连接，查询均成功 | 相同 |
| 默认寿命，空闲 13 秒，直接 TCP | 四轮均换新连接，首查 4/4 成功。立即重试复用该轮的新连接 | 相同 |
| 默认寿命，空闲 13 秒，经 SOCKS | 首查 0/4 到达上游，四次均返回 SERVFAIL。重试 4/4 经新连接成功 | 首查 4/4 一次送达。重试 4/4 复用该轮新连接，回答均为预期 A 记录 |
| 取消寿命和次数限制，空闲 13 秒 | 建连后四轮都复用原连接，两种路径的首查和重试全部送达 | 相同 |

默认的 `life=10` 从连接创建时起算，默认 `count=10` 按查询数计数。本轮每次长空闲前尚未达到查询数上限。第一轮长空闲时，旧版 SOCKS 连接从 1 换为 3。客户端首查已收到 SERVFAIL，随后才完成新隧道握手。上游连接 6 只看到了重试。修复后，同一轮的首查和重试都出现在 SOCKS 连接 3、上游连接 6。后面三轮的上游编号依次为 8、10、12。保持连接的 SOCKS 对照则四轮一直使用上游连接 4。[96 条逐次查询记录](chinadns-socks-idle-20261207.csv)

修复版还延迟 SOCKS 握手 250 毫秒，同时发送四个不同的查询。四条均在同一条上游连接上各出现一次，全部得到正确应答。主动拒绝 SOCKS CONNECT 时，查询仍返回 SERVFAIL，上游收到零条。重新允许连接后恢复正常。此前为分流热更新添加的 ChinaDNS-NG 单域名预查已移除，本次首查由客户端直接触发。

## 来源与分发

旧包显示 `2026.01.29 ab6c74f`。单独检出 `ab6c74f` 对应的版本常量仍为 2026.01.27。采用后续固化了 01.29 版本和会话清理改动的源码 `44e9306`，保留旧短提交号并关闭内存报告后，重编的 ARMv7 原件和 UPX 压缩件 SHA256 均与原分发文件完全相同。修复基于 `44e9306`，本地源码提交为 `fc47730`。Zig 0.10.1、wolfSSL 5.8.2、UPX 4.2.4 均与旧包一致。

在独立目录构建七个平台的 full、lite、full_debug 共 21 个离线包，逐包取出 ChinaDNS-NG 核对 SHA256 和执行权限。QCA full 中取出的压缩二进制直接用于实机复测，SHA256 为 `775ee059194c4db5432d790bb7e5de02611ef96caaf502c71a355ec2b9e32191`。[源码重建说明及架构映射](../../binaries/chinadns-ng/README.md)

## 复测与恢复

Linux 主机可直接用 Go 运行回归程序。在 Linux/ARMv7 上测试时，可先交叉编译为单个可执行文件。

```sh
CGO_ENABLED=0 GOOS=linux GOARCH=arm GOARM=7 go build -o chinadns-idle-test scripts/tests/chinadns-tcp-idle.go
./chinadns-idle-test -bin /path/to/chinadns-ng -xray /path/to/xray -mode after -rounds 4 -out trace.json
```

旧版使用 `-mode before` 校验已知故障。测试结束后已停止所有临时进程并移除专用目录，RT-AX89X 保持原装 QCA full 3.5.29 和原停用状态。DBus、WAN/DNS 相关 NVRAM、插件文件、crontab、DNS 文件、防火墙、ipset、策略路由和挂载快照一致。原 dnsmasq 的 PID 和进程启动时间也一致。
