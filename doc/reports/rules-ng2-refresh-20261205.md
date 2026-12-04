# rules_ng2 分流资产刷新与 RT-AX89X 验证

2026-12-05，以 fancyss `3.0` 的 `6bdb98f` 为起点，更新 33 个域名分类和 7 个 IP 分类。两份 DAT 共编码 152,728 条域名匹配规则及 10,065 条 IP 前缀（IPv4 为 7,834 条，IPv6 为 2,231 条）。40 个分类均有内容，32 个前端预设均有非零总数。条数按分类累计，同一条规则可以属于多个预设。

## 各分类的上游和变动

通过 GitHub 分支查询分别固定 DustinWin 的 `domains` 提交 `ab8995457e40` 与 666OS 的 `geo` 提交 `5e6b20fd0ab8`，按完整提交下载 33 份远端文件。国内域名、GFW 和国内 IP 等五个分类来自上轮刷新的六份本地 `rules_ng` 输入。逐个按源格式独立解析、去重并比较集合。Discord 的 12 条域名和 13 条 IP 为人工维护，两份文件与基线逐字节相同。[来源定义](../../rules_ng2/meta/assets.json) · [前端预设组成](../../rules_ng2/meta/presets.json)

下表按旧文本与新文本比较新增和移除。域名保留精确、后缀和关键词匹配的区别。IP 按规范前缀比较，单个 IPv4 的 `/32` 写法变化不计为增删。

| 类型 | 分类 | 原条数 | 新增 | 移除 | 现条数 | 来源 |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| site | `ai` | 145 | 84 | 14 | 215 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/ai.list) |
| site | `openai` | 18 | 6 | 0 | 24 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/openai.txt) |
| site | `telegram` | 20 | 1 | 0 | 21 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/telegram.txt) |
| site | `twitter` | 24 | 0 | 0 | 24 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/twitter.txt) |
| site | `discord` | 12 | 0 | 0 | 12 | [手工文件](../../rules_ng2/site/discord.txt) |
| site | `github` | 33 | 35 | 2 | 66 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/github.txt) |
| site | `google` | 1,100 | 17 | 38 | 1,079 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/google.txt) |
| site | `apple` | 1,782 | 23 | 139 | 1,666 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/apple.txt) |
| site | `media` | 1,307 | 705 | 738 | 1,274 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/media.list) |
| site | `youtube` | 181 | 0 | 4 | 177 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/youtube.list) |
| site | `netflix` | 36 | 0 | 12 | 24 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/netflix.list) |
| site | `disney` | 172 | 67 | 16 | 223 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/disney.list) |
| site | `max` | 87 | 3 | 25 | 65 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/max.list) |
| site | `primevideo` | 31 | 0 | 7 | 24 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/primevideo.list) |
| site | `appletv` | 8 | 0 | 0 | 8 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/appletv.list) |
| site | `spotify` | 28 | 5 | 8 | 25 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/spotify.list) |
| site | `tiktok` | 54 | 4 | 19 | 39 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/tiktok.list) |
| site | `bilibili` | 116 | 5 | 68 | 53 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/bilibili.list) |
| site | `games` | 826 | 159 | 94 | 891 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/games.list) |
| site | `networktest` | 83 | 1,884 | 8 | 1,959 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/networktest.list) |
| site | `connectivity-check` | 14 | 16 | 2 | 28 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/connectivity-check.txt) |
| site | `cloudflare` | 74 | 2 | 0 | 76 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/cloudflare.txt) |
| site | `social-media` | 598 | 41 | 12 | 627 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/category-social-media-%21cn.txt) |
| site | `microsoft` | 686 | 93 | 18 | 761 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/microsoft.txt) |
| site | `trackerslist` | 449 | 7 | 18 | 438 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/category-public-tracker.txt) |
| site | `bybit` | 16 | 0 | 0 | 16 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/bybit.txt) |
| site | `cryptocurrency` | 184 | 58 | 1 | 241 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/category-cryptocurrency.txt) |
| site | `google-cn` | 143 | 0 | 31 | 112 | [google_china.txt](../../rules_ng/google_china.txt) |
| site | `apple-cn` | 167 | 4 | 6 | 165 | [apple_china.txt](../../rules_ng/apple_china.txt) |
| site | `gfw` | 6,446 | 418 | 155 | 6,709 | [gfwlist.gz](../../rules_ng/gfwlist.gz) |
| site | `cn` | 118,220 | 4,248 | 12,789 | 109,679 | [chnlist.gz](../../rules_ng/chnlist.gz) |
| site | `private` | 129 | 4 | 1 | 132 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/site/private.txt) |
| site | `proxy` | 27,829 | 2,261 | 4,215 | 25,875 | [DustinWin](https://github.com/DustinWin/domain-list-custom/blob/ab8995457e407b702101bb57ec1c5ae936575686/proxy.list) |
| ip | `cn` | 10,328 | 726 | 2,100 | 8,954 | [chnroute.txt](../../rules_ng/chnroute.txt), [chnroute6.txt](../../rules_ng/chnroute6.txt) |
| ip | `private` | 18 | 10 | 0 | 28 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/ip/private.txt) |
| ip | `telegram` | 12 | 0 | 0 | 12 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/ip/telegram.txt) |
| ip | `twitter` | 21 | 2 | 3 | 20 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/ip/twitter.txt) |
| ip | `discord` | 13 | 0 | 0 | 13 | [手工文件](../../rules_ng2/ip/discord.txt) |
| ip | `cloudflare` | 901 | 322 | 307 | 916 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/ip/cloudflare.txt) |
| ip | `netflix` | 80 | 52 | 10 | 122 | [666OS](https://github.com/666OS/rules/blob/5e6b20fd0ab863dc61d588f311cdf5aaca246f66/ip/netflix.txt) |

## 大幅变动和过滤口径

- `networktest` 从 83 增至 1,959。上游固定文件含 1,847 条后缀和 112 条精确规则。新增 1,884 条中有 106 条包含 `speedtest`，也包含 IP 查询等服务。新增规则中没有单标签后缀。
- `media` 的净变化只有 −33，实际新增 705、移除 738；`bilibili` 从 116 降到 53，`proxy` 从 27,829 降到 25,875。上游新增的整后缀规则在 `max` 有 `.hbo`，在 `media` 有 `.hbo`、`.imdb`、`.nico`，在 `proxy` 有 `.gmo`、`.hbo`、`.hkt`、`.nhk`、`.pccw`。逐项与上游相符。
- 国内 IP 的 8,954 条由 6,907 条 IPv4 与 2,047 条 IPv6 组成。国内域名输入共 109,685 条，现有普通后缀导入策略只接收带点的域名，因此六个单标签后缀没有导入。666OS 的 OpenAI、Google、Private 源中共四条正则规则按现有支持范围跳过。所有其余源条目按原有类型映射和去重规则核对。
- 手工 Discord IP 原有 13 个前缀，旧 DAT 自动聚合为 11 个；旧 GitHub 文本 33 条，旧 DAT 省略了被后缀覆盖的精确规则，仅余 31 条。本轮采用固定版本的 V2Ray protobuf 定义，按规范化文本逐条编码，保留匹配类型和 CIDR 边界。实际从两份新 DAT 反向导出后，对 40 个分类分别排序比较，内容和数量均一致。[构建器](../../scripts/geodata/main.go)

## 构建、包内和实机结果

- 在线及 `--no-fetch` 入口均先在临时目录准备文本、构建 DAT、生成计数，再同步到源码目录和插件目录。使用固定快照重复生成以及离线重建得到相同的文本、DAT、计数 JSON 和前端清单。分别模拟上游失败、返回空分类、输入非法 CIDR，旧资产和清单均保留。
- `geosite.dat` 的 SHA256 为 `bd892c21c989eb55595646fff727840c064bb0537e30cf1ed693138c1a107b25`，`geoip.dat` 为 `49ef91ad5e10bdff7de50a8568fac2aefe4b0958dbb9c4d3a60142dbe50e892c`。七个平台的 full、lite 和 full_debug 共 21 个候选包均已解包，每包核对 47 份资产文件及前端清单。
- RT-AX89X 使用机上 geotool 从 DAT 导出全部 40 类，逐类与落盘文本比较。通过共享 Chrome 打开实际插件的规则编辑器，依次选择 32 个预设，读取预览中显示的域名数、IP 数和总数，全部与预设对应的资产之和相符。例如“国内常见”包含 CN 域名、CN IP 和 Private IP，预览为 109,679 + 8,982 = 118,661。
- 使用 RT-AX89X 已安装的 fancyss 3.5.29 和 Xray 26.5.9，在分流模式分别启动文本、DAT 后端。测试使用三个临时 VLESS 出口，每个出口对应独立 HTTP 回显。通过临时定向规则将六次真实 TCP 请求送入 3333 透明代理入口；分别核对转发包计数、插件生成的规则标签及收到的响应。内置 SOCKS 23456 在该模式固定走当前节点，仅用作入口行为对照。

| 请求 | 匹配规则 | 文本后端响应 | DAT 后端响应 |
| --- | --- | --- | --- |
| HTTP Host `api.github.com` | GitHub 域名 | `fss-dat-domain` | `fss-dat-domain` |
| IPv4 目标 `1.1.1.1` | Cloudflare 的 `1.1.1.0/24` | `fss-dat-ip` | `fss-dat-ip` |
| `probe.fancyss-test.example.net` | 默认出口 | `fss-dat-default` | `fss-dat-default` |

域名测试使用指定的测试目标地址，以 HTTP Host 验证透明入口的域名识别。响应由受控测试出口返回。测试结束后，路由器保留本次规则和前端清单，原有节点、相关 DBus/NVRAM 配置和关闭状态均已恢复，临时转发规则和测试服务已清理。
