# ChinaDNS-NG

随包版本为 `2026.12.07 fc47730`，使用 Zig 0.10.1 和 wolfSSL 5.8.2。ARMv5、ARMv7 和 AArch64 各保留 fast+lto 原件及 UPX 4.2.4 压缩件，AArch64 另保留 debug 原件。七个平台的安装包均取对应架构的压缩件。[SHA256 清单](SHA256SUMS)

| fancyss 平台 | 产物的 target 与 CPU |
| --- | --- |
| arm | `arm-linux-musleabi / generic+v5te+soft_float` |
| hnd、ipq32、qca | `arm-linux-musleabi / generic+v7a` |
| hnd_v8、mtk、ipq64 | `aarch64-linux-musl / generic+v8a` |

## 对应源码

在 [sadoneli/chinadns-ng 的固定提交](https://github.com/sadoneli/chinadns-ng/tree/44e930672e678a6ba5c9f121c3ef23fef17a4a5f) 上应用[随包补丁](0001-queue-first-socks-tcp-query.patch)。修复提交为 `fc47730e3a8305f7149477399c746bb66c2d2077`。补丁包含版本号和交叉编译参数，延续旧包关闭内存报告的设置。

以下命令适用于干净的源码目录。

```sh
git switch --detach 44e930672e678a6ba5c9f121c3ef23fef17a4a5f
git am --committer-date-is-author-date /path/to/fancyss/binaries/chinadns-ng/0001-queue-first-socks-tcp-query.patch
ZIG_BIN=/path/to/zig-0.10.1/zig UPX_424_BIN=/path/to/upx-4.2.4 bash tool/build_wolfssl_cross_upx.sh
```

编译器把 Git 短提交号写入版本字符串。使用补丁作者相同的提交者身份和上述日期选项可重建原提交。换用其他身份会产生新的提交号。wolfSSL 源码包 `wolfssl-5.8.2.tar.gz` 的 SHA256 为 `3ef126e3466e2f8f6ebb62b916a7f8fb26c6709dbdf2b63a167759f2fdb53068`。
