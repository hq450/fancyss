# 七平台可复现打包与旧内核验收

2026-12-06，固定安装包输入提交 `d8438af`，在两个干净目录独立执行 `bash build.sh`。两轮的 7 个 full、7 个 lite、7 个 full_debug 安装包逐字节一致，包内版本均为 3.5.30。更新清单也逐字节一致，SHA256 为 `510fcf73a9b56fa8ebee1ffdebe82550914cbd3913c6face21aa9958b0e1f44d`。已有发布包和公开更新清单保留原版本。

## 逐包结果

表内为两轮相同的 SHA256 前 12 位。完整的 21 条摘要可直接用于 `sha256sum -c`。每包核对了 `.valid`、`ss/version`、页面包型、可执行权限和所选 Zig 发行文件；另核对规则正文、规则清单及 rules_ng2（包含两份 DAT）。在线索引的 14 组 MD5、SHA256 与发布包逐项匹配，7 个 debug 包通过独立摘要复核。[完整 SHA256 清单](repro-packages-20261206.sha256)

| 平台 | full | lite | full_debug |
|---|---|---|---|
| arm | `8e6db6a1f683` | `f2bc93ba4674` | `ea7a6b2acb9e` |
| hnd | `2d05ccf5ed77` | `bcfa7e230179` | `b28716ef3437` |
| hnd_v8 | `57d129bef35d` | `b57932924654` | `13337267d20a` |
| mtk | `baa2dbd30fbe` | `05eb7170aa2f` | `e5810a06c3ee` |
| ipq32 | `d89b0c97f072` | `011637a192a1` | `fc75dbdfe262` |
| ipq64 | `86e8ade4bee6` | `d150a0ca0b5f` | `b6f23bd967c1` |
| qca | `da735cdf1df4` | `ba640d15364c` | `951f81644d2a` |

## 差异与修复

- 修复前，同一份 `56673c2` 构建的 21 个包全部不同。归档内路径、文件内容与链接目标全部相同。两轮权限掩码不同使 21 个包的权限位不同，其中 4 个包还包含不同的修改时间，在线索引的 28 个摘要值全部变化。
- full、lite 和 debug 现在共用 GNU tar 的排序、固定时间、UID/GID 0 和权限规范，目录与可执行文件为 0755，普通文件为 0644。gzip 使用 `-n -6`。默认 `SOURCE_DATE_EPOCH=0`，发行时可显式指定同一个时间。删除重复的一次 HND lite 打包。对规则计数需要重新生成的情况，另用固定时间、两份缺少旧计数的目录验证了输出一致。
- 两轮分别使用 umask 022 和 077，并改变时区。规则树固定为 `rules_ng@74afc28`、`rules_ng2@288db75`，二进制树为 `binaries@1b1ae8f`，九个工具子模块由 Git 指针固定。构建使用 GNU tar 1.30、gzip 1.10、Go 1.25.6 和已缓存的 go.sum 依赖；规则生成走 `--no-fetch`。本轮结论针对相同工具链。

## Zig 工具与旧内核

| 工具 | 定位与修复 | 复核 |
|---|---|---|
| status-tool / statusctl 0.1.4 | 旧配置读取在 4.1 和 4.4 上返回 `Unexpected`。主机独立注入 `statx=ENOSYS` 得到相同错误。读取器现用大小提示避开 statx，继续执行 1 MiB 上限。控制命令及换行合并写入，避免服务端已回复关闭而客户端仍在补写换行。 | 实机加载文件配置、Unix socket ping 和 HTTP 204。超过 1 MiB 的文件仍返回 `FileTooBig`。子模块 `99ed57e`。 |
| webtest-tool / webtestctl 0.1.2 | 旧 arm 文件在 Linux 2.6.36 上启动即收到 SIGSEGV。同一 ELF 解压后、用 UPX 4.2.4 重新压缩后均能启动。传统 arm 改用 4.2.4，其他 ARM 架构继续用 5.0.2；控制端同步改为完整命令一次写入。 | 2.6.36 运行原始压缩文件并完成 Unix socket ping。两台实机经私有 SOCKS 节点完成一次有数值延迟的 HTTP 204 测速。子模块 `8f1173c`。 |
| ws-tool / websocketd 0.1.3 | RT-AX68U 普通文本回显曾断连，内核记录 websocketd 收到信号 11。代码检查发现部分线程创建失败时已有线程仍可能引用连接栈，连接和子进程管道也有重复关闭路径。收紧描述符所有权，回收已启动的线程，并将每个工作线程的栈预算改为 256 KiB。 | 两台实机使用包内原始 websocketd 连续执行 5 次回显。子模块 `08ddaac`。 |

三个项目都用 Zig 0.15.2 生成五种发行架构的文件。显式指定的 `ZIG` 优先于自动发现。分发目录保留旧版，打包目录与新版本 SHA256 清单对齐。

- **RT-AX68U** 的 `.valid` 为 hnd，Linux 4.1.52 aarch64 运行包内 32 位 armv7hf 工具。**RT-AX89X** 的 `.valid` 为 qca，Linux 4.4.60 armv7l 运行 armv7a 工具。每台从 full 包取出 10 个原始 Zig 程序，逐一回读 SHA256 并启动。
- 两台均检查了 geotool 对两份 DAT 的分类计数、sub-tool 解析两个测试 URI、node-tool 写入并读回独立 skipd、状态探测、批量测速、xapi-tool 读取独立 Xray 流量、WebSocket 回显和 AnyTLS 严格校验证书后的数据往返。另用设备自带 tar 直接解读 RT-AX68U 的 full_debug、RT-AX89X 的 lite 并启动其中的 statusctl。测试进程、私有套接字和临时目录均已清理，设备原有 DBus、挂载和服务状态已核对。
- **传统 arm** 用 QEMU 整机启动真实 Linux 2.6.36，机型 RealView PBX-A9、CPU Cortex-A9。从安装包取出的 9 个原始压缩程序全部启动；status-tool 读取配置并报告预设的离线端点失败，webtestd 与 webtestctl 完成 ping/pong。另以 QEMU 用户态跑过七个平台各自的 69 个 full 包工具条目；QEMU 4.2.1 用户态不能稳定加载 UPX 启动段，因此该组使用临时解压副本。2.6.36 的整机测试和两台物理设备均使用未改动的包内字节。其他五个平台本轮没有新增物理设备测试。

## 复验

在已初始化子模块的本地仓库中运行下面的命令。它会创建两个独立检出并输出 21 条 SHA256。也可以向检查器直接传入已有的两份构建目录。

```sh
bash scripts/tests/repro-build.sh /path/to/scratch HEAD
python3 scripts/tests/repro-packages.py /path/to/a/packages /path/to/b/packages
```

旧内核回归入口接受已编译的 ARM 内核构建目录和传统 arm full 安装包。内核需包含 RealView PBX、ARMv7、EABI、PL011 串口、initramfs、procfs 和 Unix socket。此次从上游 Linux 2.6.36 源码（tar.xz SHA256 `8feffb29ad70eadcac9ae70f19f455a12c58b166f82e5cac4b62fff57fc0a9f0`）的 `realview-smp_defconfig` 衍生，显式启用 CPU_V7，关闭 SMP 和高物理地址选项。编译器为 ARM GCC 4.6.3；为适配开发机 Perl，仅在临时内核源码中把 `kernel/timeconst.pl` 的 `!defined(@val)` 改为 `!@val`。[上游内核源码](https://cdn.kernel.org/pub/linux/kernel/v2.6/linux-2.6.36.tar.xz) · [整机回归脚本](../../scripts/tests/arm26-smoke.sh)

```sh
CC=/path/to/arm-linux-gcc bash scripts/tests/arm26-smoke.sh \
    /path/to/linux-2.6.36 /path/to/packages/fancyss_arm_full.tar.gz
```
