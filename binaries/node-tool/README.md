# node-tool binaries

`node-tool` 的发布二进制来源于：

- [上游仓库](https://github.com/hq450/node-tool)
- [固定源码](../../tool/node-tool)和 [VERSION](../../tool/node-tool/VERSION)。同版本的 `SHA256SUMS-v<版本>` 覆盖五份分发文件。

当前版本 `0.1.66`，主要用途如下。

- 编译与校验高级分流计划，一次生成 Xray、防火墙和 DNS 候选，提供预览、应用账本、引用迁移及私有备份恢复
- 为 `fancyss` 的本地节点库操作提供轻量级结构化 CLI
- 服务订阅脚本中的 schema2 节点导出、删除、写入
- 服务节点缓存预热与计划生成

发布约定：

- 由 `tool/node-tool/scripts/build-release.sh` 统一生成
- 默认启用 `UPX`
- `armv5te` 为未压缩静态 ELF，兼容 Linux 2.6.36 的多核设备
- ARMv7 和 AArch64 使用 `UPX 5.0.2`
- x86_64 产物按发布脚本保留为未压缩的静态二进制

打包链路：

- `build.sh` 会将本目录下的 `node-tool-v<ver>-linux-*` 同步到各平台 `bin-*`
- 路由器导出包会在检测到 `/koolshare/bin/node-tool` 时将其一起打包
