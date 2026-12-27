# ChinaDNS-NG

随包版本为 `2026.12.27 f3efa10`，使用 Zig 0.10.1 和 wolfSSL 5.8.2。ARMv5、ARMv7 和 AArch64 各保留 fast+lto 原件及 UPX 4.2.4 压缩件，AArch64 另保留 debug 原件。七个平台的安装包均取对应架构的压缩件。[SHA256 清单](SHA256SUMS)

| fancyss 平台 | 产物的 target 与 CPU |
| --- | --- |
| arm | `arm-linux-musleabi / generic+v5te+soft_float` |
| hnd、ipq32、qca | `arm-linux-musleabi / generic+v7a` |
| hnd_v8、mtk、ipq64 | `aarch64-linux-musl / generic+v8a` |

## 对应源码

源码由 [tool/chinadns-ng](../../tool/chinadns-ng) 子模块固定，当前为 `f3efa10`。支持精确域名匹配、按需引流与其他分组同时回填、命中缓存时重新检查集合，并保留 `TTL=0` 不缓存语义及异常门户回复主动轮换 UDP 套接字。历史补丁已经合入子模块，不要二次应用。

```sh
cd tool/chinadns-ng
ZIG_BIN=/path/to/zig-0.10.1/zig UPX_424_BIN=/path/to/upx-4.2.4 bash tool/build_wolfssl_cross_upx.sh
sha256sum -c dist/SHA256SUMS
```

编译器将当前 Git 短提交号写入版本。wolfSSL 源码包 `wolfssl-5.8.2.tar.gz` 的 SHA256 为 `3ef126e3466e2f8f6ebb62b916a7f8fb26c6709dbdf2b63a167759f2fdb53068`。分发目录的 `SHA256SUMS` 在该目录内校验，另含三份未变的 `dns_cache_mgr`。
