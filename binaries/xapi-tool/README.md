# xapi-tool binaries

[源码与构建脚本](../../tool/xapi-tool)由子模块固定。当前版本 `0.3.3`。Xray API 客户端用于流量统计、组合条件试路由、受管规则替换和出站增删。

宿主 x86_64 和旧 arm 包的程序保持未压缩。其他三个目标使用 UPX 5.0.2。`armv5te` 沿用发布清单里的历史文件名，该程序按 `arm1176jzf_s` 构建，要求 ARMv6 指令。旧版 BCM4708/4709 的目标是 Cortex-A9。七个平台的 full、lite 都随包提供 xapi-tool。

```sh
sha256sum -c SHA256SUMS-v0.3.3
```
