# fancyss 其余 Zig 工具的源码与随包文件核验

2026-12-04，以 fancyss `3.0` 的 `b201ad4` 为基准。逐个从 GitHub 拉取主仓库记录的完整提交，用 Zig **0.15.2** 重编六个项目。八个可执行程序共 **39 份分发文件的 SHA256 全部一致**。第七个子模块 sub-get 只含 README。前两个工具另有核验记录。[sub-tool 和 node-tool 核验](zig-tools-source-audit-20261204.md)

## 上游、版本和分发产物

每个源码链接都指向本次实际拉取的提交。核验当天，这七个提交也都是各自公开 `main` 的 HEAD。日期为 Git 提交日期。校验清单列出每份发行文件的完整 SHA256。

| 上游与固定提交 | 日期 | VERSION | 分发程序 | 重编匹配 | SHA256 |
| --- | --- | --- | --- | ---: | --- |
| [geotool · 6313740](https://github.com/hq450/geotool/commit/6313740582c5a92354445e5281dfea964b2906fa) | 04-24 | 1.3 | geotool | 5/5 | [清单](../../binaries/geotool/SHA256SUMS-v1.3) |
| [xapi-tool · 5e6d726](https://github.com/hq450/xapi-tool/commit/5e6d726aae371b370d07da10e4d004f927026916) | 04-24 | 0.2.1 | xapi-tool | 4/4 | [清单](../../binaries/xapi-tool/SHA256SUMS-v0.2.1) |
| [ws-tool · fa5e040](https://github.com/hq450/ws-tool/commit/fa5e04077bbc52c7e7b65b634adccd991de6492e) | 04-26 | 0.1.2 | websocketd | 5/5 | [清单](https://github.com/hq450/fancyss/blob/976e08d627bb5aaae87e697b0514f11bb64ae861/binaries/websocketd/SHA256SUMS-v0.1.2) |
| [status-tool · 04efc90](https://github.com/hq450/status-tool/commit/04efc90e4610b98f0b04431931551b1264f2da87) | 05-07 | 0.1.3 | status-tool、statusctl | 10/10 | [清单](https://github.com/hq450/fancyss/blob/d0a0a0b373759e637ba536250cac9c96509d85c6/binaries/status-tool/SHA256SUMS-v0.1.3) |
| [anytls-zig · e491daa](https://github.com/hq450/anytls-zig/commit/e491daa9930717f4235e78707b6654ddfdd896e8) | 05-10 | 0.1.6 | anytls-zig | 5/5 | [清单](https://github.com/hq450/fancyss/blob/7b32577efb870986a681bd3adeae9f4f50b47d8b/binaries/anytls-zig/SHA256SUMS-v0.1.6) |
| [webtest-tool · 57c59dd](https://github.com/hq450/webtest-tool/commit/57c59dd87c47e8807a10440ca6ed73ea4a78a650) | 05-04 | 0.1.1 | webtest-tool、webtestctl | 10/10 | [清单](https://github.com/hq450/fancyss/blob/8b58f6a1caf956550f6526996d45049e956a07db/binaries/webtest-tool/SHA256SUMS-v0.1.1) |
| [sub-get · 3f59b39](https://github.com/hq450/sub-get/commit/3f59b396477e04059e3630da245cc610ddf9d5bb) | 04-14 | — | README 占位，无源码、构建脚本和二进制 | — | — |

在空 Git 仓库中屏蔽系统与用户 Git 配置、禁用凭据助手和交互提示，通过标准 GitHub HTTPS 分别执行 `ls-remote` 和按完整 SHA 的 `fetch --depth=1`。另用本次修改的 `.gitmodules` 和原始 gitlink 建立独立检出，无维护者 SSH 别名或本地 Git 对象，九个子模块均可直接初始化。[子模块地址](../../.gitmodules)

## 编译与架构

使用各固定提交自己的 `scripts/build-release.sh`、静态 musl 和 `ReleaseSmall`。六份脚本的编译器搜索结果均可能覆盖显式的 `ZIG`。本机第一次选中了 0.10.1，构建失败。复验时在独立挂载命名空间中屏蔽旧编译器目录，仅提供 0.15.2，沿用原提交的构建脚本、源码和 CPU 参数。复现时可在只安装此版 Zig 的环境中，将 `upx-4.2.4` 和 `upx-5.0.2` 加入 PATH，从子仓库根目录执行以下命令。xapi-tool 的目标列表去掉 `armv5te`。

```sh
zig version
unset UPX
bash scripts/build-release.sh x86_64 armv5te armv7a armv7hf aarch64
```

| 文件架构名 | fancyss 用途 | CPU 与打包方式 |
| --- | --- | --- |
| `x86_64` | 开发机命令行 | `baseline`。geotool、xapi-tool 用 UPX 5.0.2，其余工具保留未压缩文件 |
| `armv5te` | 旧版 `arm` 包 | geotool 使用 `arm926ej_s`，其余六个程序使用 `arm1176jzf_s`。webtest-tool、webtestctl 用 UPX 5.0.2，其他用 4.2.4。此平台使用 `xray api` 回退 |
| `armv7a` | qca、ipq32 | `mpcorenovfp`，UPX 5.0.2 |
| `armv7hf` | hnd | `cortex_a9`，UPX 5.0.2 |
| `aarch64` | hnd_v8、mtk、ipq64 | `generic`，UPX 5.0.2。ipq64 实际从 `bin-mtk` 装包，同时核对了 `bin-ipq64` 的副本 |

所有压缩文件采用 `--lzma --ultra-brute`。对原分发字节计算哈希，再分别启动八个 x86_64 程序和 31 个 ARM 程序的临时解压副本。全部报告与 `VERSION` 相同的版本号。

**旧 arm 包的 CPU 边界。** 在 QEMU 指定 `arm926` 执行版本命令时，geotool 成功，另外六个 `armv5te` 文件均触发非法指令。指定 `arm1176` 和 `cortex-a9` 时七个程序全部成功。后六个文件的实际构建目标要求 ARMv6 指令。fancyss 列出的旧 BCM4708/4709 路由器属于 ARMv7。本次验证覆盖模拟 CPU 的启动，实际路由器内核兼容性需由实机验证。[支持机型](../../README.md) · [websocketd 发布说明](../../binaries/websocketd/README.md)

## 安装包与构建入口

七个平台的 `fancyss/bin-*` 共 55 个打包输入与分发文件一致。对三组归档分别解包读取程序，逐个核对 SHA256、可执行位、平台标记以及各包型应包含的程序。每组均为 7 个 full、7 个 lite、7 个 full_debug，分别含 55、48、55 个本次工具文件。lite 省略 anytls-zig，全部 arm 包省略 xapi-tool。

| 实际核对的归档 | 匹配的包内文件 |
| --- | ---: |
| 仓库 3.5.30 的 14 个发布包及同批留存的 7 个本地调试包。14 个发布包的归档 MD5 也与版本索引一致 | 158/158 |
| 上轮源码对齐时保留的 21 个候选包 | 158/158 |
| 本轮以重编产物执行 `sync_binary`、`verify_zig_tool_binaries`、`gen_folder`、`build_pkg` 后生成的 21 个隔离测试包 | 158/158 |

六个分发目录的 19 份历史及当前清单合计 122 条 SHA256，全数核对通过，所有版本化文件都有清单记录。本轮从源码重编的范围是表中六个当前版本。[打包脚本](../../build.sh) · [3.5.30 版本索引](../../packages/version.json.js)

**修复了主仓库 Make 目标丢失 x86_64 的问题。** 在空 `dist/` 运行旧的 `update_geotool` 和 `update_xapi_tool` 时，仅重编 ARM，随后目标目录的清单被覆盖为 4 条和 3 条。即使目标目录留有旧 x86_64 文件，也无法用该清单验证它。这两项目标现显式重编和同步 x86_64。从空 `dist/` 和空分发目录重跑后得到 5 条和 4 条，两份清单均与仓库逐字节一致，九个文件全部通过 `sha256sum -c`。[构建入口](../../binaries/Makefile)
