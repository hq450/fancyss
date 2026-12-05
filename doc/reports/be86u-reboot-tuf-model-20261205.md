# RT-BE86U 重启反馈与 TUF-BE6500 安装误拒

2026-12-05 核对本地 `3.0@c80dd42`。两个 RT-BE86U 工单都已公开回复，等待原机资料。较高优先级的下一项 #33932 可以用现有 TUF-BE6500 检查。

## 暂挂的 RT-BE86U 工单

| 工单 | 触发条件与版本 | 日志与缺口 |
| --- | --- | --- |
| #33936（10 月 23 日） | 报告者配置默认 SS 或自定义 VLESS/TCP 无加密后点「应用」，随即重启。fancyss 3.5.30（20260601），Xray 26.6.1-94ffd50 ARM64。内核为 4.19.294，2025-06-08 编译。完整固件号和 full/lite 未给出。 | 09:40:44 最后记录了重启 dnsmasq 和执行 postconf。后贴的 crashlog 有启动内存布局、`BOOT REASON 0x24` 和 `RESET STATUS 0x20000000`。缺故障瞬间的内存、OOM、panic 调用栈或看门狗超时记录。 |
| #33783（4 月 9 日） | 选择 DIRECT 兜底后循环重启，报告称开机后关闭插件或断开互联网可中断循环。固件号、插件版本、包型均未给出。 | 仅有界面截图。Google 内置规则显示 853 条、匹配顺序 #1、走节点，剩余流量走 DIRECT。4 月 9 日和 6 月的历史 hnd_v8 full/lite 包清单均显示 853，无法由此确定安装版本。缺上一轮开机末尾日志。 |

6 月发布的 hnd_v8 full/lite 包内 Xray 的 SHA256 相同，均为 `4f0ca4b54f721571154f73c63e5b5bda3ac0852e15cb7c23f92dff9dbe35ca7d`。普通 SS 和 VLESS 在该版均调用 Xray，节点用域名时 DNS 可以先于代理启动。日志最后出现 postconf，仍不足以定位崩溃进程。对应 BCM 固件源码的常规复位布局将 `0x20000000` 定义为软件复位状态，启动原因字段还区分阶段与历史。单凭这两个值无法确立 OOM 或硬件看门狗因果。[历史启动脚本](https://github.com/hq450/fancyss/blob/b19e82cb6a05e08990a96905353921819d44d134/fancyss/ss/ssconfig.sh#L7233)

现有十台测试机中没有 RT-BE86U。办公 RT-AX86U 的在用 Xray 与上述发布包 SHA256 完全一致。通过标准输入运行 `run -test` 校验了普通 SS、VLESS/TCP 和 Google 走节点时的两种兜底（节点、DIRECT），四项均通过。原启动 ID、Xray 和 dnsmasq PID、插件开关、postconf 链接及 dnsmasq 配置校验均一致。本地旧 QEMU 4.2 未可靠运行六月 ARM64 二进制，其异常未计入设备证据。RT-AX89X 另有透明入口匹配走代理、未匹配走 DIRECT 的实际流量对照。[已有整机分流实测](xray-core-upgrade-20261204.md#rt-ax89x-的-s3-存储实测)

RT-BE88U 可比对 BCM4916、hnd_v8 和 4.19.294，但其系统可见内存约 2 GiB，且承担工作网络，只做只读盘点。TUF-BE3600_V2 与报告的内核版本号和内存容量接近，但运行 32 位 hnd 包。两者都不能回答 BE86U 是否整机复位。恢复排查需要同型号匹配固件、包型、原配置，以及跨重启保留的插件和内核日志。[#33936 已发回复](https://github.com/hq450/fancyss/issues/33936#issuecomment-7436765327) · [#33783 已发回复](https://github.com/hq450/fancyss/issues/33783#issuecomment-7436769243)

## 下一项 #33932，TUF-BE6500 型号别名

TUF-BE6500 实机运行 `3.0.0.6.102_57143_koolcenter`、Linux 5.4.277、aarch64。其 `productid=TUF-BE6500`，`odmpid=TUF_6500`。安装器优先取非空 odmpid，当前固件因此能通过。保持真实内核、架构和软件中心条件，只在测试子进程中切换型号输入，即可复现报告的误拒。[#33932](https://github.com/hq450/fancyss/issues/33932) · [同症状与安装日志 #33862](https://github.com/hq450/fancyss/issues/33862)

| 型号输入 | 当前 IPQ64 full / lite 判断 | 仅在测试进程归一化后的判断 |
| --- | --- | --- |
| 实机原值 `TUF_6500` | 通过 | 通过 |
| odmpid 为空，回退真实 productid `TUF-BE6500` | 拒绝，提示暂不支持 | 通过 |
| odmpid 为 `TUF_BE6500` | 拒绝，提示暂不支持 | 通过 |
| 未知型号（负对照） | 拒绝 | 拒绝 |

使用工作树及仓库安装包原有的 `get_model`、`platform_test` 和包元数据解析函数。共检查两套脚本、三种平台包（IPQ64、IPQ32、MTK）的 full/lite、四种型号输入和归一化前后。96 个结果均符合预期。归一化后，三个合法别名拿错 IPQ32 或 MTK 包都被拒绝，并得到正确的 IPQ64 包提示。测试只调用资格检查，内核、架构和包数据均来自实机或对应归档，未执行安装或自更新。设备启动 ID、插件版本、开关及原页面校验保持一致。

候选修复是在取完型号后将 `TUF-BE6500`、`TUF_BE6500` 统一映射为 `TUF_6500`。这样七处平台分支可继续使用同一个名称。在线更新下载后也会调用该安装器，本次只验证了共同的型号判断。本轮对照只进入资格检查。[型号取值](../../fancyss/install.sh#L403) · [IPQ64 分支](../../fancyss/install.sh#L1033)

## TUF-BE6500 完整安装与更新验收

2026-12-05，安装器在优先选取 odmpid、缺失时回退 productid 后，将 `TUF-BE6500` 和 `TUF_BE6500` 统一为已有的 `TUF_6500`。其它型号沿用原值。七处平台判断共用这一结果。[取型号逻辑](../../fancyss/install.sh#L403) · [别名与优先级回归](../../scripts/tests/install-model-alias.sh)

在同一台 TUF-BE6500（Linux 5.4.277、aarch64、软件中心 1.9.66）运行了固件原有的 `ks_tar_install.sh`、`skipd`、`dbus` 和包内 `ss_update.sh`。测试实例使用独立的挂载、PID 和网络命名空间。其可写插件树与 DBus 数据库取自本机已停用的 3.5.0 full，测试副本放在路由器 RAM 中。每种型号输入只改变测试实例读到的 odmpid，productid 保持实机原值。验收从软件中心离线安装后端及插件更新后端发起，核对安装后的 Web 页面包型、DBus 版本、软件中心登记、安装脚本、更新脚本、Xray 和核心脚本的校验值，并检查 full/lite 的 Naïve 二进制差异。

| 型号输入 | IPQ64 full 离线 | IPQ64 lite 离线 | full 在线 3.5.29 → 3.5.30 | lite 在线 3.5.29 → 3.5.30 | 误选 IPQ32 / MTK 的 full / lite |
| --- | --- | --- | --- | --- | --- |
| 实机原值 `odmpid=TUF_6500` | 通过 | 通过 | 通过 | 通过 | 4/4 提示 IPQ64 |
| odmpid 为空，`productid=TUF-BE6500` | 通过 | 通过 | 通过 | 通过 | 4/4 提示 IPQ64 |
| `odmpid=TUF_BE6500` | 通过 | 通过 | 通过 | 通过 | 4/4 提示 IPQ64 |

- **离线安装**由软件中心读取上传归档，解压并进入 Step 2 运行随包安装器。旧版 3.5.29 在 productid 回退条件下复现误拒，修复版的 6 个正例均完成文件复制和安装登记。
- **在线更新**每轮先装回仓库发布的 3.5.29 对应包，再运行其更新脚本。只将测试副本的下载基址指向隔离网络的 HTTPS 镜像。服务器记录到 6 次版本清单请求、3 次 full 和 3 次 lite 下载。每轮核对清单与下载 MD5 相同，安装后的版本为 3.5.30。候选 full MD5 为 `c0e88335c19417e2254b058219f784c3`，lite 为 `1080677d37ae61c29bf8e31298a149e1`。[3.5.29 对照版本](https://github.com/hq450/fancyss/tree/9fc37ef7fc452de2740a9f1c03a2aac90a7e0b12)
- **错误包**的 12 个实机用例均在复制文件前退出，提示使用 `fancyss_ipq64_full` 或 `fancyss_ipq64_lite`。已装插件的版本文件、页面和 Xray 校验保持一致。软件中心 1.9.66 自身会在失败路径清除模块的安装及版本登记，该行为也在独立库中核实。
- **恢复**完成后关闭测试实例、清除设备上的测试包及副本。原机仍为 3.5.0 full、关闭状态。核对了启动 ID、服务 PID、相关 NVRAM 与 DBus、插件文件和链接、计划任务、挂载表及 DNS 配置。
