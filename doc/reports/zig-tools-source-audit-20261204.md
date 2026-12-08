# sub-tool、node-tool 源码与二进制核验

2026 年 12 月 4 日，核对了 fancyss `3.0`、已有的 3.5.30 安装包、维护工作区及本轮候选包。sub-tool 0.1.23 修复了解析结果的内存泄漏，node-tool 为 0.1.19。两个版本的源码现均可从 GitHub 匿名克隆。

## 上游与源码指针

| 核对点 | sub-tool | node-tool |
| --- | --- | --- |
| 推送前的公开子仓库 `main` | `eb0d48b`，0.1.17 | `e5dba0a`，0.1.16 |
| 原公开 fancyss `3.0`（`b19e82c`）的 gitlink | `b7dbfc0`，0.1.18，推送前无法取回 | `ee7bdf8`，0.1.15，可取回 |
| 本地原 fancyss HEAD（`04d6e50`）的 gitlink | `b7dbfc0`，0.1.18 | `e5dba0a`，0.1.16 |
| 本轮开始时的子模块检出及打包输入 | `24fcd24`，0.1.22 | `a625039`，0.1.19 |
| fancyss `8925c73` 的 gitlink 和打包输入，对应推送后的子仓库 `main` | `85de1d841f11dc7804aafdc5a64804b28dfaa032`，0.1.23 | `a625039ee40973f04320c592ef69c249a5961379`，0.1.19 |

推送前，通过匿名 HTTPS 枚举公开引用并按完整 SHA 拉取时，sub-tool 从 `b7dbfc0` 到 `85de1d8` 的六个提交、node-tool 从 `db35f61` 到 `a625039` 的三个提交均返回 `upload-pack: not our ref`。两个子仓库的 `main` 快进推送后，从 GitHub 匿名 HTTPS 重新克隆，已取回这九个提交，并核对两个 HEAD 的完整 SHA 和 `VERSION`。fancyss 的这两个子模块也已改用标准 HTTPS 克隆地址。 [sub-tool 0.1.23 源码](https://github.com/hq450/sub-tool/commit/85de1d841f11dc7804aafdc5a64804b28dfaa032) · [node-tool 0.1.19 源码](https://github.com/hq450/node-tool/commit/a625039ee40973f04320c592ef69c249a5961379) · [推送前的 fancyss 快照](https://github.com/hq450/fancyss/tree/b19e82cb6a05e08990a96905353921819d44d134)

## 现存包与候选包

- **现存 3.5.30** 的 14 个受版本控制的 full/lite 包与公开主仓库快照一致，归档 MD5 与版本索引逐包相符。另有 7 个本地 full_debug 包。逐一解包核对后，这 21 个归档均含 sub-tool 0.1.18 和 node-tool 0.1.16。分别从 `b7dbfc0` 和 `e5dba0a` 的干净检出重编，五种架构的 SHA256 均与这两个版本的分发清单一致。由此确认，公开主仓库的 node-tool gitlink 虽然可取回，但比实际包内源码早一个版本。 [3.5.30 版本索引](../../packages/version.json.js) · [sub-tool 0.1.18 校验和](https://github.com/hq450/fancyss/blob/c7beb62cced093726930f230fd48eb2f4dd42000/binaries/sub-tool/SHA256SUMS-v0.1.18) · [node-tool 0.1.16 校验和](https://github.com/hq450/fancyss/blob/b19e82cb6a05e08990a96905353921819d44d134/binaries/node-tool/SHA256SUMS-v0.1.16)
- **修复前的工作区** 中，sub-tool 0.1.22 和 node-tool 0.1.19 各有五份产物。固定提交独立重编后，十份 SHA256 全部相符；七个 `fancyss/bin-*` 目录的文件也与其目标架构一致。 [sub-tool 0.1.22 校验和](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/sub-tool/SHA256SUMS-v0.1.22)
- **本轮候选包** 由维护工作区经 `build.sh` 的 `gen_folder`、`build_pkg` 在独立目录生成。七个平台各生成 full、lite、full_debug 三种包，检查归档平台标记、两个工具的可执行位和 SHA256。42 个包内文件全部匹配下表；`ipq64` 的实际打包分支取 `bin-mtk`，另外也核对了 `bin-ipq64` 的副本。原 3.5.30 归档及其公开版本索引保持原值。 [sub-tool 候选清单](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/sub-tool/SHA256SUMS-v0.1.23) · [node-tool 候选清单](https://github.com/hq450/fancyss/blob/8925c73951c07efc4e56e9bc6131a3bd2f9565b8/binaries/node-tool/SHA256SUMS-v0.1.19)

| 架构 | 使用位置 | sub-tool 0.1.23 SHA256 | node-tool 0.1.19 SHA256 |
| --- | --- | --- | --- |
| `aarch64` | hnd_v8、mtk、ipq64 | `6b442d1d96cbe92f452dfd5ada7e9566236dff970ae39c4abfb2cfb96510ef81` | `d5d8936b3445abe9b180fffc8dea5fe7e19bdd85a7ba9a17e418d3d8eca4c714` |
| `armv7a` | qca、ipq32 | `b3dc05fa5fe3282f7c761662bad25d5b71293c12c83f6364087ea5532eb61efd` | `734c1ee7754d0319d9d2ab399fe57c38485c6d27134eac738da71ce2285e5889` |
| `armv7hf` | hnd | `551b82a0d38abf32bac4c560f995e04e5457810b49c368e7438e0234689afd8e` | `db27a3243ab7f962f6cfcb27b25ae9ce15dd04a1a37556826ec62fb78fc3b7b8` |
| `armv5te` | arm | `c3d91a97bbc667de3a726f6074678f6c9a540a12d686663ccb22b59a25a4fc23` | `bb5ed9d7635f9b19de3313f2b64ad85a578e289213a586ebfcca73d796fef5d0` |
| `x86_64` | 开发机 CLI | `f4eac5ea0135aa20f7baee0b1dffe2bdef6de6445d36084c385c74a2cdf24025` | `846c272e10c2d8943ea7f81f1c594f292b80d5873fa1469d12eaeb612126addf` |

使用 Zig 0.15.2、`ReleaseSmall`、`-fstrip -fsingle-threaded -lc` 和子仓库发布脚本中的 musl 目标。x86_64 选 `baseline`，armv5te 选 `arm926ej_s`，armv7a 选 `mpcorenovfp`，armv7hf 选 `cortex_a9`，aarch64 选 `generic`。armv5te 用 UPX 4.2.4，其他 ARM 使用 5.0.2，均为 `--lzma --ultra-brute`。x86_64 的 sub-tool 用 UPX 5.0.2，node-tool 按其发布脚本保持未压缩。候选 sub-tool 先以发布脚本构建，再用无本地 Git 对象共享的干净检出和独立编译缓存重编；node-tool 已在本轮开始时完成同样的逐字节比对。x86_64 直接执行 `version`；ARM 使用临时解压副本通过 QEMU 运行 `version`。哈希比较始终针对原分发字节。

## 历史清单的六处偏差

完整扫描 sub-tool 的 14 份清单（70 个文件）和 node-tool 的 18 份清单（89 个文件）时，发现并修复了六条与当前候选版本无关的历史偏差。

- **sub-tool 0.1.8，x86_64。** fancyss `751f208` 提交的旧二进制 SHA256 为 `c2d839b8724350d3860ca88d22ba9ce920a521b6f9dde2ba1305a2ea71e93658`。`90c259e` 更新清单和四个 ARM 文件时，x86_64 文件仍是旧内容。用 fancyss `ceaf522:tool/sub-tool` 的源码、不加 UPX，独立重编得到 `b51a6841362cb561ce57bd8eb6ffade29247ab79d942d6d399ca6e00fd127df7`，与历史清单及旧 dist 留存文件完全一致，已据此恢复 x86_64 二进制。该版本四份 ARM 产物另由 `6fb7995`（与当时 gitlink `87a967a` 同树）重编匹配。 [历史 SHA256 清单](https://github.com/hq450/fancyss/blob/90c259e6ff65911dbdece36bca7decec44902ba3/binaries/sub-tool/SHA256SUMS-v0.1.8)
- **node-tool 0.1.1，五个架构。** 历史清单对应 fancyss `ab23512` 的五份二进制。`802b86b` 随 gitlink `bf3bac6` 替换了全部二进制，仍保留旧清单。通过 GitHub 按 SHA 取回此历史源码（与 `7fd701a` 同树），五个架构重编均与现存文件逐字节一致，已校正五条 SHA256。 [历史 SHA256 清单](https://github.com/hq450/fancyss/blob/bece1145c511971276c9b13a3b94e7bf270872eb/binaries/node-tool/SHA256SUMS-v0.1.1)

复查后两个目录共 159 个版本化文件全部与清单相符。维护工作区新增的中间版本（sub-tool 0.1.19、0.1.20、0.1.21 和 node-tool 0.1.17、0.1.18）也另从各自提交独立重编，共 25 个字节级匹配。

## 五项内存泄漏

在修复前的 sub-tool 0.1.22 执行 `zig test src/main.zig -lc`，22 个测试断言通过，测试分配器记录 30 笔未释放分配，退出码为 1。

| 触发用例 | 未释放分配数 |
| --- | ---: |
| Clash SS2022，行内映射 | 5 |
| Clash SS obfs，块映射 | 7 |
| Clash Trojan WS，块映射 | 8 |
| Clash AnyTLS，行内映射 | 5 |
| Clash AnyTLS，块映射 | 5 |

这些分配来自 `baseNode` 和 `clashProxyToNormalizedNode` 复制的协议、名称、服务器、密码及可选字段。中间的 `ClashProxy` 有自己的清理逻辑；转换成功后，新节点的字符串归 `ParseResult` 所有。旧 `ParseResult.deinit` 只释放 ArrayList 的底层数组，遗漏了逐节点的 `NormalizedNode.deinit`。五个测试复现了同一个生命周期缺口。CLI 的 `summary` 和 `parse-uri-lines` 都使用这条路径，进程退出时操作系统会回收其内存。

修复后解析结果逐个销毁节点；追加失败时释放尚未移交的节点；后续块解析失败时回收已收集的节点。公共节点构造函数也能回滚部分分配，SS/SSR 链接指定分组时直接选择最终分组。新增三个回归用例覆盖 URI 分组所有权、第二个 Clash 块损坏，以及两个节点解析全过程的分配失败注入。 [修复后的源码](../../tool/sub-tool/src/main.zig)

sub-tool 的 `zig test src/main.zig -lc` 和 `zig build test --summary all` 均实际执行 25 项测试，退出码为 0，泄漏报告为 0。此前 `zig build test` 仅编译测试产物。本轮也用 `zig test src/main.zig -lc` 实际执行了 node-tool 的 13 项测试，全部通过。用新旧 x86_64 分发文件处理五组 Clash YAML、明文和 Base64 URI 七份输入，分别运行 inspect、summary、normalized 和 fancyss 解析，28 组标准输出、标准错误和退出码逐项一致。
