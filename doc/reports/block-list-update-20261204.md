# block_list 在线清单与 RT-AX89X 更新验证

2026-12-04，fancyss `3.0` 的公开规则正文含 **903 个域名**，没有重复、注释或空行。按下载的原始字节计算，MD5 为 `b3de4b4c47cdd8cb5dcb11cc2d8126c9`。

| 项目 | 修复前 | 修复后 |
| --- | --- | --- |
| 清单计数 | 898 | 903 |
| 清单 MD5 | `3f74ab73534fe82a7c7c226ac3c5dfd5` | `b3de4b4c47cdd8cb5dcb11cc2d8126c9` |
| 清单日期（北京时间） | 2026-01-19 00:48 | 2026-05-09 23:57 |

5 月 9 日发布 3.5.27 时，在线正文和打包输入都增加了五行，两份清单沿用了旧值。旧 MD5 与该提交父版本的 898 行正文一致。更新器用清单日期判断是否下载，这次修正采用正文最后修改的 Git 提交时间。提交 `030a786` 已发布，变动限于两份清单中的 `block_list` 对象。[正文变更](https://github.com/hq450/fancyss/commit/6e0fd3d164ed1eb71f97af182e691ad1c666f35f) · [清单修正](https://github.com/hq450/fancyss/commit/030a78626deefa1f631dd8f3de43eae02bcff7b5)

## 安装包核对

仓库的 3.5.30 发布包共 14 个，归档 MD5 均与版本索引一致。它们和另外 7 个同批本地调试包都含 903 行正文和 898 条的旧清单。从修正后的打包输入另行生成 QCA full 和 lite 测试包，再解包核对，两者的正文、MD5、清单计数和本次修正的更新脚本均相符。[版本索引](../../packages/version.json.js) · [打包用清单](../../fancyss/ss/rules/rules.json.js)

## 路由器实测

RT-AX89X（QCA）测试前关闭了 fancyss，安装版本为 3.5.29。路由器原有正文为 903 条，本地清单为 898 条。该机直连 GitHub Raw 时 DNS 解析正常，四个 IPv4 地址分别出现连接超时或 TLS 重置。实测为更新进程临时设置 HTTPS CONNECT 出口，原版 wget 从脚本配置的 `3.0` 分支 URL 下载清单和正文，等到该 URL 的缓存返回新版本后运行普通 `update`。[在线清单](https://raw.githubusercontent.com/hq450/fancyss/3.0/rules_ng/rules.json.js) · [在线正文](https://raw.githubusercontent.com/hq450/fancyss/3.0/rules_ng/block_list.txt)

1. 原版更新器成功下载 `block_list.txt`、通过 MD5 校验并覆盖目标文件，清单同步到 903 条。实测还复现了原版在插件关闭时也调用 `restart` 的问题，导致启用开关为 0、运行状态却变为 1。
2. 停止意外启动的服务后，修正更新器，应用规则前重新读取 `ss_basic_enable`。把真实的历史 898 行正文及配套清单放回测试机，再运行普通更新。只有 `block_list` 发生更新，落盘的 903 行与 GitHub 正文字节完全相同，启用开关和运行状态都保持为 0。[更新脚本](../../fancyss/scripts/ss_rule_update.sh)
3. 紧接着再运行一次。日志显示本地版本与在线版本相同，正文和清单的 inode 均保持原值。与测试前对比，其他规则清单项、当前节点、节点配置、运行模式及故障切换设置均一致。临时出口已撤除。
