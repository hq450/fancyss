# rules_ng 普通规则刷新与 RT-AX89X 验证

2026-12-04 从 12 个上游文件生成普通规则，以推送后的 `21e1d5a` 为基线。8 份生成规则发生变化，5 份人工维护列表的正文、顺序、日期和 MD5 均与基线一致。在线和插件打包输入的清单及全部 13 份正文已逐字节比对。[规则提交](https://github.com/hq450/fancyss/commit/f2c0b920d786ab1f55e02296a3e45c406585969a)

## 计数和校验

新增、移除按完整条目集合比较。三个 gzip 文件按解压后的规则行计数，MD5 校验实际分发的压缩字节。IPv4 的地址覆盖另行计算。

| 规则 | 原条数 | 新增 | 移除 | 现条数 | 分发文件 MD5 |
| --- | ---: | ---: | ---: | ---: | --- |
| `gfwlist` | 6,451 | 361 | 103 | 6,709 | `dc48946d1902c0971ae4c6f1f5ced2ac` |
| `chnlist` | 116,421 | 3,098 | 9,834 | 109,685 | `1bd8636080d2134104e2a5ae7904270a` |
| `apple_china` | 167 | 4 | 6 | 165 | `4e4295f1172fca522bb78901aff78264` |
| `google_china` | 143 | 0 | 31 | 112 | `9910b5e06dfcdb5a9be57e131dcc35d9` |
| `cdn_test` | 89 | 4 | 0 | 93 | `19fa82eb6a5aaeecc40e0c3227a34ee7` |
| `chnroute` | 8,291 | 701 | 2,085 | 6,907 | `dc51d65eabefdfcfedfb60420690f437` |
| `chnroute6` | 2,041 | 17 | 11 | 2,047 | `702c69c5af1b8d37faef565bef75276f` |
| `adslist` | 114,270 | 23,119 | 29,241 | 108,148 | `c64707d3b314b4be80d83ceb1d21a4e1` |
| `udplist` | 50 | 0 | 0 | 50 | `28323628249066941011e39e18219911` |
| `rotlist` | 28 | 0 | 0 | 28 | `8205dd76fbdca655a4862b1e37aad583` |
| `white_list` | 7 | 0 | 0 | 7 | `25f05424ba3ecb16e850a56b022f4ec4` |
| `black_list` | 1 | 0 | 0 | 1 | `ca21177ab36d888b1400cc0a4253f0fc` |
| `block_list` | 903 | 0 | 0 | 903 | `b3de4b4c47cdd8cb5dcb11cc2d8126c9` |

## 上游和增删核对

- **GFW 域名。** Loukky 的 AutoProxy 规则解析出 5,030 个候选域名，pexcn 提供 4,491 个。合并后按现有规则去除 IP 和脚本中的五类人工排除项。独立解析与最终的 6,709 个域名完全一致。[Loukky 快照](https://github.com/Loukky/gfwlist-by-loukky/blob/4ca8268c3d9599b61a46557c73f80f6bee3c1911/gfwlist.txt) · [pexcn 快照](https://github.com/pexcn/daily/blob/0391a38decf8e219f957ea5b7306b397b05cf18f/gfwlist/gfwlist.txt)
- **国内域名及附表。** 分别解析 felixonmars 的三个 dnsmasq 文件，再比对并集。用 4 月上游快照同样还原了旧表的全部 116,421 个域名。国内表净减 6,736 个域名，原有六个单标签后缀均保留。Google 附表移除的 31 条中有 17 条属于 `.corp.google.com`。CDN 探测表只有四项新增。[旧国内主表](https://github.com/felixonmars/dnsmasq-china-list/blob/db3e7f01276ee9181bf58371e79e52d95127abb5/accelerated-domains.china.conf) · [国内主表](https://github.com/felixonmars/dnsmasq-china-list/blob/66304930c7b80e0aa83a99cb118a02762985024c/accelerated-domains.china.conf) · [Apple](https://github.com/felixonmars/dnsmasq-china-list/blob/c2b16b3faf2a7eb88a7360a821574bd2e0366280/apple.china.conf) · [Google](https://github.com/felixonmars/dnsmasq-china-list/blob/94f89bb5065cdff0777ef3a116ecfecb14ca1f56/google.china.conf) · [CDN 探测表](https://github.com/felixonmars/dnsmasq-china-list/blob/e0add0e141b64d26b70a74167dcbb8496ba50d89/cdn-testlist.txt)
- **广告。** anti-AD 网站发布的 `20261202231204` 版本与其 GitHub 源文件逐字节相同，去注释后恰为上游声明的 108,148 个唯一域名。新增 23,119 条、移除 29,241 条，变动集中在 `.com`、`.online`、`.space` 等后缀。新增项中没有单标签顶级域。按相同方法处理 4 月 28 日的上游文件，也精确还原了旧表的 114,270 条。[旧广告表](https://github.com/privacy-protection-tools/anti-AD/blob/c041e7dbd3cf713b8743bb05c5c8ab0ed66d8027/anti-ad-domains.txt) · [anti-AD 固定版本](https://github.com/privacy-protection-tools/anti-AD/blob/a13edb3a62c34ffe21ee93a45226f353446f23e5/anti-ad-domains.txt) · [发布地址](https://anti-ad.net/domains.txt)
- **IPv4。** 合并 misakaio 3,874 条、17mon 7,456 条、FireHOL IPIP 7,166 条、FireHOL GeoLite2 6,765 条，以及 APNIC 中国区 8,797 条 IPv4 分配记录。按原始起止地址独立合并，结果与生成器的 6,907 个网段完全相同。旧表覆盖 358,747,708 个地址，新表覆盖 357,085,624 个；实际新增 168,836 个、移除 1,830,920 个，净减约 0.46%。例如旧表中的 `101.44.0.0/14` 已不在这五个来源的并集中。[misakaio](https://github.com/misakaio/chnroutes2/blob/fa7839ab61a14d18fc40caf88611a462b94ad9c5/chnroutes.txt) · [17mon](https://github.com/17mon/china_ip_list/blob/ad969874df17c5e15e437c682cd928309db5059c/china_ip_list.txt) · [FireHOL IPIP](https://github.com/firehol/blocklist-ipsets/blob/32a88ae413340a96d5580fb71305e183bfecca8a/ipip_country/ipip_country_cn.netset) · [FireHOL GeoLite2](https://github.com/firehol/blocklist-ipsets/blob/32a88ae413340a96d5580fb71305e183bfecca8a/geolite2_country/country_cn.netset)
- **IP 数据日期。** misakaio 快照时间为 12 月 4 日 15:00 UTC。17mon 文件的最后一次提交日期是 2025-03-04，FireHOL 两份文件内标注的源数据日期分别为 2025-12-16 和 2026-05-19。独立合并按文件正文计算；GeoLite2 文件头的网段数与正文不同，实际地址总数与文件头的 346,116,065 一致。
- **IPv6。** 与 IPv4 使用同一份 APNIC 委派数据，序号 `20261205`，数据截止日 `20261204`。原始下载的 MD5 为 `550f1565bc069398b16b4e5030aca02a`，与 APNIC 发布的校验值一致。逐前缀比对中国区全部 2,047 条 IPv6 分配记录，新增 17 条、移除 11 条。[APNIC 委派表](https://ftp.apnic.net/stats/apnic/delegated-apnic-latest) · [APNIC 校验文件](https://ftp.apnic.net/stats/apnic/delegated-apnic-latest.md5)

## 打包与复现

保存原始上游响应后，在两个独立目录内运行仓库生成器，两次得到的 13 份正文逐字节一致。7 个平台的 full、lite、full_debug 共生成 21 个隔离测试包，逐包核对平台标记、13 份正文和一份清单，273 份文件及 21 份清单全部匹配。每包均含 805,766 字节的 `adslist.gz`。仓库现有 3.5.30 发行归档继续使用原版本索引。[生成器](../../rules_ng/update_rules.sh) · [打包脚本](../../build.sh)

## RT-AX89X 普通更新

运行路由器已安装的 `ss_rule_update.sh update`（QCA，fancyss 3.5.29，含关闭状态修复）。测试前已备份规则目录，旧包内缺少广告表。路由器直连 GitHub Raw 未能取回清单，测试期间临时提供仅通往该域名的 HTTPS CONNECT 出口，全程访问插件配置的正式分支地址。

1. 第一次允许路由器读取真实在线清单，随后模拟正文下载失败。八项更新均报告失败，原有十二份规则及本地清单与备份逐字节一致，广告表也没有生成空文件。
2. 恢复下载后再次执行普通更新，八份新规则全部通过 MD5 校验并落盘。对路由器上的十三份正文逐个对比公开分发字节、清单计数及摘要，全部一致。路由器显示的 GFW 域名数为 6,709，国内域名数为 109,685，IPv4 网段数为 6,907，覆盖 357,085,624 个地址。
3. 再执行一次，更新器检查的十二项均因版本相同而跳过，规则文件和清单的 inode 均保持原值。第十三项是通过安装包分发的手工 `udplist`，也已独立核对。测试结束时插件仍为关闭状态，当前节点和节点配置摘要与测试前一致，临时出口已撤除。[路由器更新入口](../../fancyss/scripts/ss_rule_update.sh) · [在线清单](https://raw.githubusercontent.com/hq450/fancyss/3.0/rules_ng/rules.json.js)
