// Curated, modernized 3.7.0 hint catalog distilled from legacy ss-menu.js.
// Keeps only high-value operational hints with up-to-date Xray/fancyss 3.7.0 semantics.

export const HINTS = {
  main_node: {
    title: '当前主节点说明',
    badge: '全局核心出口',
    lead: '主节点是插件默认的「主代理通道」，在不同工作模式下承担以下核心职责：',
    points: [
      { label: '非 Xray 分流模式', text: '在 GFWList / 大陆白名单 / 游戏 / 全局 / 回国模式下，主节点就是唯一的代理出口，所有需代理的流量均经此节点转发。' },
      { label: 'Xray 分流模式默认兜底', text: '在「大陆白名单引流」或「全局引流」下，未命中自定义精细分流规则的海外流量，会默认交由主节点兜底出站。' },
      { label: '全局黑名单隐式转发', text: '列入全局域名/IP 黑名单的流量，以及需要隐式接管的海外目标，优先经由主节点通道出口。' },
      { label: '可信 DNS 代理通道', text: '插件防 DNS 污染时向海外可信 DNS 发起的解析查询，固定通过主节点隧道发出，保障域名解析不泄露、不被污染。' },
    ],
    tip: '新手建议：优先挑选稳定、低延迟的节点作为主节点；也可以在「节点管理」顶部新建「虚拟节点」，将多个节点组合成自动容灾、延迟优选或手动选择出口并直接在此下拉选为主出口。',
  },

  mode: {
    title: '代理模式说明',
    badge: '核心路由机制',
    lead: '决定未单独配置高级分流策略的设备（以及各内核直控设备卡）的默认分流方式。',
    table: {
      headers: ['模式', '核心机制', '特点与适用场景'],
      rows: [
        ['Xray 分流模式（推荐）', '内核预筛 + Xray 路由树', '支持按设备组/域名/IP/端口/协议精细分流到多节点或虚拟节点，兼顾性能与自由度。'],
        ['大陆白名单模式', 'chnroute 区分国内外（TCP）', '国内 IP 走内核直连，海外网站自动走代理，省心均衡；需配合防污染 DNS 使用。'],
        ['GFWList 模式', '仅命中黑名单/GFW 走代理', '最省流量、避免 PT/BT 误走代理；未收录的海外站点需手动加入域名黑名单。'],
        ['游戏模式', '大陆白名单 + 全量 UDP 代理', '支持 TCP + UDP 代理与主机 NAT2；海外 P2P/BT 的 UDP 流量也会走代理。'],
        ['全局模式', '除局域网/白名单外全走代理', '不做国内外区分、转发路径最直接；国内站点与下载均会消耗代理流量。'],
        ['回国模式', '海外访问国内服务', '仅适合身处海外的用户经中转访问国内音视频；海外 DNS 需保持直连。'],
      ],
    },
    tip: '提示：切换主节点或代理模式支持秒级零重启热切；无论主节点选择哪种模式，在「高级分流」中都可以为任意指定设备单独配置 Xray 精细分流或内核直控规则。',
  },

  use_json: {
    title: '自定义 JSON 配置说明',
    badge: '高级接管',
    lead: '在标准表单之外，直接提供原始 outbound JSON 以解锁更多协议特性。',
    points: [
      { label: '不勾选（表单自动生成）', text: '按当前表单字段自动生成对应的 V2Ray / Xray outbound 配置，省心且自动适配防回环与路由。' },
      { label: '勾选（自定义 JSON）', text: '插件会自动提取 JSON 中的 outbound / outbounds（含 XDRIVE / SOCKS5 / 实验性参数），同时由 fancyss 自动托管透明代理入口、DNS 与路由分流。' },
      { label: '安全校验', text: '提交前会自动检查 JSON 语法与 Xray 兼容项，建议先点击「格式化」核对结构。' },
    ],
  },

  uuid: {
    title: '用户 ID（UUID）',
    badge: '身份认证',
    lead: '对应客户端 JSON 中的 outbounds → settings → vnext → users → id，用于向服务端证明合法身份。',
    points: [
      { label: '标准格式', text: '通常为 36 位 UUID（如 11111111-2222-3333-4444-555555555555）；Xray 也支持将任意短字符串自动映射为 UUIDv5。' },
      { label: '严格匹配', text: '必须与服务端配置完全一致，首尾不要多粘贴空格或换行。' },
    ],
  },

  vless_encryption: {
    title: 'VLESS 加密（encryption）',
    badge: 'VLESS 专属',
    lead: '对应 outbounds → settings → vnext → users → encryption。',
    points: [
      { label: '常规场景填 none', text: 'VLESS 协议默认依赖外层 TLS / REALITY 提供加密保护，常规节点直接保持 none 即可。' },
      { label: 'VLESS 原生加密', text: '仅当服务端显式启用了 Xray 新版 VLESS Encryption（mlkem768x25519plus 等后量子加密串）时，再完整粘贴服务端给出的加密参数。' },
    ],
  },

  vless_flow: {
    title: '流控模式（flow）',
    badge: 'XTLS Vision',
    lead: '对应 outbounds → settings → vnext → users → flow，控制 XTLS 流量特征消除与零拷贝加速。',
    points: [
      { label: '生效条件', text: '仅在传输协议为 raw (tcp) 且开启 TLS 或 REALITY 时生效；使用 ws / xhttp / grpc 等传输时请留空。' },
      { label: '推荐选项', text: '现代节点通常选择 xtls-rprx-vision（若服务端开启 UDP443 选项则选 xtls-rprx-vision-udp443），需与服务端一致。' },
    ],
  },

  network: {
    title: '传输协议（network）',
    badge: '底层承载',
    lead: '对应 outbounds → streamSettings → network，决定代理流量在网络上伪装为何种传输层形态。',
    points: [
      { label: 'raw (tcp)', text: 'Xray-core 上游已将 tcp 更名为 raw，后端会自动输出 raw；搭配 REALITY + Vision 是目前延迟最低、吞吐最高的直连组合。' },
      { label: 'xhttp / ws / httpupgrade / grpc', text: '适合配合 CDN、反向代理（Nginx/Caddy）或多路复用穿越复杂网络环境；其中 xhttp 为 Xray 主推的新一代分裂流传输。' },
      { label: 'xdrive', text: '将流量封装为网盘（S3 / Google Drive 等）接口请求，需完整配置存储凭证与远端目录。' },
    ],
  },

  path_host: {
    title: '伪装域名（host）与路径（path）',
    badge: 'HTTP / WS / XHTTP',
    lead: '对应 streamSettings 中各传输层（wsSettings / xhttpSettings / httpupgradeSettings / rawSettings）的 host 与 path 字段。',
    points: [
      { label: '路径（path）', text: '通常以 / 开头（例如 /ray 或 /ws）；未配置请留空。若 URL 中带有 ?ed=2048 等早期数据参数可原样填写。' },
      { label: '伪装域名（host）', text: '套 CDN 或反代分流时填写服务端绑定域名；未配置请留空。' },
    ],
  },

  xhttp_extra: {
    title: 'XHTTP extra 扩展参数',
    badge: 'XHTTP 进阶',
    lead: '对应 xhttpSettings → extra 的 JSON 对象，用于定制上下行分离（downloadSettings）、padding、多路复用等高级行为。',
    points: [
      { label: '留空即默认', text: '普通 XHTTP 节点无需填写；如服务商提供了 extra JSON，点击按钮打开带行号的编辑器粘贴即可。' },
      { label: '上下行分离域名', text: '若 extra 中配置了独立下载域名，fancyss 启动时会自动纳入节点直连 DNS 列表防回环。' },
    ],
  },

  finalmask: {
    title: 'FinalMask 底层伪装',
    badge: '抗干扰 / 混淆',
    lead: '对应 streamSettings → finalmask 的 JSON 对象，用于在底层 TCP/UDP 报文外层叠加协议伪装或混淆插件。',
    points: [
      { label: 'Hysteria2 场景', text: '留空时 fancyss 会根据端口/混淆自动生成标准 Hysteria2 FinalMask；仅在需要自定义底层 UDP 伪装链时手动修改，可随时一键恢复自动生成。' },
      { label: 'Xray 通用场景', text: '必须为合法 JSON 对象，服务端与客户端 FinalMask 链必须严格对称匹配。' },
    ],
  },

  tls_sni_alpn: {
    title: 'TLS / SNI / 指纹与 ALPN',
    badge: '传输安全',
    lead: '控制 TLS 握手阶段向服务器与中间网络呈现的域名、客户端指纹和协商协议。',
    points: [
      { label: 'SNI（serverName）', text: 'TLS 握手目标域名，通常与服务端证书域名一致；套 CDN 或中转时与服务器 IP 分离填写。' },
      { label: 'uTLS 指纹（fingerprint）', text: '模拟真实浏览器（如 chrome / firefox / safari / randomized）的 TLS 握手特征，降低被特征识别风险。' },
      { label: 'ALPN', text: '应用层协议协商（h3 / h2 / http/1.1），一般留空自动协商，除非服务端明确要求指定。' },
      { label: 'XDRIVE 说明', text: '使用 xdrive 对象存储传输时，底层传输安全固定关闭或由存储服务 HTTPS 自行承载。' },
    ],
  },

  reality: {
    title: 'REALITY 核心安全参数',
    badge: '免证书抗探测',
    lead: 'REALITY 借用真实外部站点的 TLS 证书完成加密握手，消除自签证书与中间人特征。',
    points: [
      { label: 'PublicKey（pbk）', text: '服务端私钥对应的公钥（必填），须与服务端严格配对。' },
      { label: 'ShortId（sid）', text: '1–16 位十六进制短标识（选填，视服务端是否限制白名单而定）。' },
      { label: 'SpiderX（spx）', text: '爬虫初始路径，常规填写 / 或留空即可。' },
      { label: 'Mldsa65Verify（pqv）', text: '仅当服务端开启了后量子签名验证时填写，否则留空。' },
    ],
  },

  allow_insecure: {
    title: '跳过证书校验与证书钉扎',
    badge: '安全警示',
    lead: '对应 tlsSettings → allowInsecure 以及替代它的 pinnedPeerCertSha256 / verifyPeerCertByName。',
    points: [
      { label: 'allowInsecure 已被 Xray 移除', text: 'Xray-core 已于 2026-06 正式移除 allowInsecure 字段；开启不安全跳过会导致新版 Xray 拒绝启动或暴露于中间人攻击。' },
      { label: '推荐替代方案', text: '自签证书节点请取消勾选「允许不安全」，改填服务端证书的 SHA-256 指纹（pinnedPeerCertSha256）或校验域名（verifyPeerCertByName）。' },
    ],
  },

  anytls_cert_verify: {
    title: 'AnyTLS 证书验证（anytls-zig）',
    badge: 'TLS 安全',
    lead: '控制内置 anytls-zig 客户端与服务端建立 TLS 握手时的证书校验方式（由 anytls-zig 原生处理，不依赖 Xray-core）。',
    points: [
      { label: '默认严格校验（--verify）', text: '未勾选「允许不安全」时，使用系统根证书（CA）与 SNI 域名校验服务端证书，适用于具备正规证书的节点。' },
      { label: '跳过证书验证（--insecure）', text: '勾选后跳过 CA 与域名校验（anytls-zig 仍支持该参数），但连接会暴露于中间人劫持风险；若服务端为自签证书，更建议取消勾选并填写下方 pinnedPeerCertSha256 锁定证书指纹。' },
    ],
  },

  anytls_pcs: {
    title: 'AnyTLS 证书指纹钉扎（--pcs）',
    badge: 'SHA-256 指纹',
    lead: '对应内置 anytls-zig 客户端的 --pcs 参数，用于在保持 TLS 校验的前提下精准信任指定服务端证书（特别适合自签证书节点）。',
    points: [
      { label: '填写格式', text: '填入服务端证书的 64 位十六进制 SHA-256 指纹，多个指纹可用英文逗号（,）分隔；正规 CA 证书节点直接留空即可。' },
      { label: '生效条件', text: '仅在未勾选「允许不安全」时生效；填写后 anytls-zig 会严格比对对端证书 SHA-256 指纹，既可正常连接自签证书服务端，又能防范中间人攻击。' },
      { label: '与 Xray 参数区别', text: '字段名沿用 pinnedPeerCertSha256 以兼容订阅链接与通用配置格式，底层由 anytls-zig --pcs 原生校验，而非 Xray-core。' },
    ],
  },

  mux: {
    title: '多路复用（Mux）',
    badge: '连接复用',
    lead: '将多条逻辑 TCP 连接复用到单条代理隧道中，减少高频短连接握手开销。',
    points: [
      { label: '并发数（concurrency）', text: '单条物理隧道承载的最大子连接数，常规默认 8；不了解请保持关闭或留空。' },
      { label: '注意兼容场景', text: '使用 XTLS Vision（flow）、REALITY 或高吞吐视频下载时，通常建议关闭 Mux 以避免队头阻塞与协议冲突。' },
    ],
  },

  ss_obfs: {
    title: 'Shadowsocks 混淆插件（obfs-local）',
    badge: '兼容边界',
    lead: '为传统 Shadowsocks 节点叠加简易 HTTP / TLS 流量混淆。',
    points: [
      { label: '模式兼容说明', text: 'obfs=tls 需借助独立插件运行，暂不支持作为 Xray 分流模式（Mode 7）主节点；纯无混淆 SS 或 obfs=http 可正常进入 Xray 分流。' },
      { label: 'obfs-host', text: '开启混淆时填写用于伪装的常见域名（如 bing.com），留空使用默认值。' },
    ],
  },

  ssr_param: {
    title: 'SSR 协议与混淆参数',
    badge: 'ShadowsocksR',
    lead: '对应 SSR 客户端的 protocol / protocol_param / obfs / obfs_param 字段。',
    points: [
      { label: '未知请留空', text: '如果机场或服务端未提供 protocol_param 或 obfs_param，请保持留空，乱填会导致握手失败。' },
      { label: '多域名混淆', text: 'obfs_param 支持用英文分号分隔多个伪装域名（例如 cloudflare.com;bing.com）。' },
    ],
  },

  hy2_ports: {
    title: 'Hysteria2 端口跳跃与带宽设置',
    badge: 'QUIC 加速',
    lead: 'Hysteria2 基于 QUIC（UDP）传输，支持多端口动态跳跃以规避单端口 UDP QoS 限速。',
    points: [
      { label: '端口格式', text: '支持单端口（443）、范围（20000-20099）或逗号混合写法（443,5000-5010），跳转间隔默认 30 秒（最小 5 秒）。' },
      { label: '最大上下行（Mbps）', text: '留空使用服务端协商或 BBR 拥塞控制；填写本地真实宽带上下行上限可激活 Brutal 发包速率控制。' },
    ],
  },

  tuic_json: {
    title: 'TUIC 客户端 JSON',
    badge: '独立旁路 / Xray 接入',
    lead: '支持 TUIC v5（relay 结构）与 2.x 顶层 server / tls / backend JSON 格式。',
    points: [
      { label: '示例一键套用', text: '点击右上角「relay 示例 / 2.x 示例 / 2.x ECH 示例」可快速生成模板再按需修改服务器、UUID 与密码。' },
      { label: 'ECH 证书路径', text: '若使用 ECHConfigList，建议填写路由器本地绝对路径并确保文件可读。' },
    ],
  },

  socks5_chain: {
    title: 'SOCKS5 节点使用说明',
    badge: '推荐作落地节点',
    lead: '支持粘贴 ip:port:user:pass 或 socks5://... 快速拆填，也支持切换自定义 JSON。',
    points: [
      { label: '不建议裸连出国', text: '纯 SOCKS5 协议无传输加密，强烈建议作为「链式代理」的落地节点，配合加密前置节点组合使用。' },
      { label: 'UDP 能力', text: 'UDP 转发与测速是否可用取决于远端 SOCKS5 服务端是否开启 UDP Associate。' },
    ],
  },

  chain_proxy: {
    title: '链式代理（前置中转 → 落地出口）',
    badge: '双跳链路',
    lead: '流量由路由器经加密「前置节点」转发，再通过「落地节点」访问目标站点，常用于中转加速或家宽/纯净 IP 落地。',
    points: [
      { label: '互斥保护', text: '系统会自动禁止选择自身、同机场或同服务器节点互链，防止路由死循环或无效套娃。' },
      { label: 'UDP / QUIC 落地提示', text: '若落地节点为 Hysteria2 / TUIC 等基于 UDP 的协议，请确认前置节点支持稳定的 UDP 转发，否则建议改用 TCP 类协议落地。' },
    ],
  },

  virtual_node_intro: {
    title: '什么是虚拟节点？',
    badge: '多节点自动容灾与优选',
    lead: '虚拟节点由多个真实代理节点（或按正则动态匹配的机场节点）组合而成，像普通节点一样既可以选中作为全局主出口，也可以在「高级分流」规则中直接指定为分流出口。',
    points: [
      { label: '自动容灾 / 优选 / 均衡', text: '开启自动策略后，由 Xray 原生探活引擎自动监测成员状态，主节点异常时毫秒级无感切备，无需重启插件。' },
      { label: '手动选择（对齐 Clash select）', text: '固定走手动选定的成员节点，绝不自动跳 IP 且零后台探活开销；展开卡片即可一键秒级热切到组内其他节点。' },
      { label: '成员状态颜色含义（绿色 / 灰色）', text: '展开虚拟节点后，绿色高亮（生效中 / 已选中 / 已锁定）表示当前实际承接新连接的出口；灰色表示健康待命（未中选）或已离线。「自动容灾 / 最低延迟 / 综合优选 / 手动选择」同时仅亮 1 个绿色，仅「负载均衡」会点亮全部存活成员。' },
      { label: '全模式可用', text: '虚拟节点在 Xray 分流模式以及大陆白名单 / GFWList / 游戏 / 全局等所有代理模式下均可直接选为主出口使用。' },
    ],
  },

  node_group_main_exit: {
    title: '全局主出口绑定',
    badge: '虚拟节点接管',
    lead: '决定全局默认代理流量（包括非分流模式、以及高级分流中指向「当前主节点」的规则与兜底流量）由单个真实节点直出，还是交由一个虚拟节点调度容灾。',
    points: [
      { label: '单节点模式', text: '直接使用「帐号设置 / 节点管理」中选中的单个真实节点。' },
      { label: '虚拟节点模式', text: '直接点击虚拟节点卡片或在「帐号设置 → 当前主节点」中选择虚拟节点，由 Xray 原生引擎执行自动容灾、延迟优选或手动热切。' },
    ],
  },

  node_group_fallback: {
    title: '全组成员不可用时的兜底策略',
    badge: '极端断线保护',
    lead: '当虚拟节点内所有成员均连续探活失败时，决定 Xray 如何处理发往该虚拟节点的新连接。',
    points: [
      { label: '继续尝试首节点（默认）', text: '即便全员离线仍继续尝试组内第 1 个节点，避免在网络瞬断或探活误判时意外直连泄露流量。' },
      { label: '回退到指定备用节点', text: '指定一个独立的保底节点（例如稳定专线或自建落地），组内全挂时自动接管。' },
      { label: '直连 / 阻断', text: '直连会直接走路由器 WAN 出口；阻断会直接拒绝连接以防止隐私泄露。' },
    ],
  },

  status_interval: {
    title: '主节点状态检测间隔',
    badge: '顶部状态栏监测',
    lead: '控制后台状态检测脚本对「国外 / 国内」连通性的周期探测频率与历史日志记录间隔。',
    points: [
      { label: '推荐默认（4s - 7s）', text: '兼顾状态卡片刷新灵敏度与路由器 CPU / 闪存开销；低配机型可适当调大间隔。' },
      { label: '历史日志查看', text: '弹窗下方可直接打开「国外状态历史」或「国内状态历史」查看近期连通性波动记录。' },
    ],
  },

  node_group_strategy: {
    title: '虚拟节点调度策略总览',
    badge: '5 种策略对比 · 颜色含义',
    lead: '前 4 种自动策略由 Xray 连接观测器后台探活维护健康状态；「手动选择」固定指向所选成员且零探活开销。',
    table: {
      headers: ['策略', '同时生效数', 'IP 稳定性', '适用场景'],
      rows: [
        ['自动容灾', '始终 1 个（单绿）', '极高（仅故障切换）', '主用专线 + 备用节点，平时固定出口不乱跳 IP。'],
        ['最低延迟', '始终 1 个（单绿）', '中等（随延迟切换）', '多条高速机场线路自动追当前最低延迟。'],
        ['综合优选', '始终 1 个（单绿）', '较高（优选低抖动）', '日常主力推荐，兼顾低抖动、低延迟与低失败率。'],
        ['负载均衡', '全部存活（多绿）', '低（每连接轮换）', '多线程下载或并发分摊带宽（慎用于风控网站）。'],
        ['手动选择', '始终 1 个（单绿）', '最高（永不自动跳）', '对齐 Clash select，适合 AI / 银行 / 游戏固定出口。'],
      ],
    },
    points: [
      { label: '成员绿色 vs 灰色含义', text: '绿色高亮表示当前实际承接新连接的出口（显示「生效中 / 已选中 / 已锁定」）；灰色表示处于待命监控（本轮未中选）或探活离线。只有「负载均衡」会同时点亮多个存活成员，其余策略始终只亮 1 个。' },
      { label: '手动锁定与软切换机制', text: '自动策略运行期间可对任意成员点击「锁定」临时强制指定出口，点「解锁」恢复自动调度。锁定或自动切备均作用于新建连接，已建立的长连接会保持不断流并在自然结束后迁移到新出口。' },
    ],
    tip: '点击每张策略卡片标题旁（或虚拟节点详情栏策略标签旁）的「?」图标，可查看该策略的底层算法与最佳实践。',
  },

  vnode_strategy_failover: {
    title: '策略详解：自动容灾（failover）',
    badge: '单出口 · 严格按序主备',
    lead: '严格按照成员列表从上到下的顺序，始终选用第 1 个存活节点作为唯一出口；仅当靠前节点探活失败时才自动顺延到下一个备用节点。',
    table: {
      headers: ['特性维度', '运行行为'],
      rows: [
        ['同时生效数', '始终 1 个 — 列表中仅当前优先存活的 1 个成员显示绿色「生效中」，其余为灰色热备'],
        ['成员上限', '大节点池（64位最高 128 个 / 32位最高 64 个），支持整机场线路入组'],
        ['选路依据', '严格遵循手动列表顺序（或动态筛选中的置顶顺序），不会被延迟更低的备用节点抢占'],
        ['故障切备', '当前主用节点探活判定离线后，新连接立即无缝顺延到下一个存活备用节点'],
        ['主节点回切', '更靠前的节点重新探活恢复健康后，新连接自动切回优先级更高的主节点'],
        ['出口 IP 稳定性', '极高 — 只要主节点存活，出口 IP 长期保持不变'],
      ],
    },
    points: [
      { label: '全员异常兜底', text: '若组内全部成员均连续探活失败，Xray 将按第 3 步配置的「全挂兜底策略」（默认继续尝试首节点）处理，防止在瞬断或探活误判时意外断流或直连泄露。' },
      { label: '适用场景', text: '「自建主力 / 专线 + 备用机场」组合，以及流媒体、网银、远程办公等既要求平时出口 IP 稳定、又需要主线宕机时自动切备的场景。' },
      { label: '配置建议', text: '建议配合「手动挑选节点」使用，将最稳节点排在 #1，依次安排 #2、#3 备用；若使用动态正则筛选，建议通过「置顶常驻节点」把主力节点固定在首位。' },
    ],
    tip: '运行中若想临时改走某个备用节点，可展开虚拟节点点击该成员的「锁定」；排查或主线恢复后点「解锁」即恢复按序容灾。',
  },

  vnode_strategy_least_ping: {
    title: '策略详解：最低延迟（leastPing）',
    badge: '单出口 · 实时速度优先',
    lead: '持续通过 Xray 连接观测器探测所有成员，实时比较全部存活节点的最新延迟，始终选择当前 RTT 最低的 1 个健康节点作为唯一出口。',
    table: {
      headers: ['特性维度', '运行行为'],
      rows: [
        ['同时生效数', '始终 1 个 — 仅实时延迟最低的 1 个存活成员显示绿色「生效中」，其余为灰色待命'],
        ['成员上限', '大节点池（64位最高 128 个 / 32位最高 64 个），其余成员仅低频周期探活'],
        ['选路依据', '直接对比全部存活成员的最新探活延迟（RTT 越低越优先），离线节点自动剔除'],
        ['动态切换', '每轮周期探活或点击「立即复测」更新结果后，若有更低延迟节点则自动切换新连接'],
        ['出口 IP 稳定性', '中等 — 多条线路延迟相近（如仅差几毫秒）时，可能会在它们之间来回切换'],
      ],
    },
    points: [
      { label: '短命热连接测速口径', text: 'fancyss 定制 Xray 观测器已采用「1 次预热建连 + 2 次热测取最低」机制，与节点列表测速口径一致，避免首次握手拖高延迟读数，同时建连失败仍会立即判错保障容灾。' },
      { label: '与「综合优选」的区别', text: '「最低延迟」只看当前瞬时延迟，反应最快；若某条线路平时很快但偶尔剧烈抖动或丢包，建议改用会综合考量抖动与失败率的「综合优选」。' },
      { label: '适用场景', text: '同地区多条高速机场节点自动追低延迟（如香港 / 台湾 / 日本多线择优）、日常网页浏览、视频播放等对出口 IP 变动不敏感的提速场景。' },
    ],
    tip: '若多条节点延迟接近导致切换过频，可适当调大探测间隔（如 60–120 秒），或切换为「综合优选」策略。',
  },

  vnode_strategy_least_load: {
    title: '策略详解：综合优选（leastLoad）',
    badge: '单出口 · 稳定低抖动推荐',
    lead: '综合评估采样窗口内的延迟抖动、平均延迟与失败次数，自动过滤超时（≥ 3 秒）及离线节点，始终挑出综合最稳定的 1 个节点作为唯一出口。',
    table: {
      headers: ['特性维度', '运行行为'],
      rows: [
        ['同时生效数', '始终 1 个 — 仅综合得分第 1 的节点显示绿色「生效中」，绝不在多个节点间随机跳 IP'],
        ['成员上限', '大节点池（64位最高 128 个 / 32位最高 64 个），整机场入组亦保持低内存开销'],
        ['健康准入门槛', '必须探活存活且延迟 < 3000ms（maxRTT = 3s）；超时或离线节点立即移出候选'],
        ['综合排序规则', '① RTT 抖动标准差（越小越稳）→ ② 窗口平均延迟（越低越好）→ ③ 窗口失败次数（越少越好）→ ④ 有效采样数'],
        ['出口 IP 稳定性', '较高 — 单一最优出口持续承接流量，仅当当前节点抖动变大、变慢或故障时才平滑切换'],
      ],
    },
    points: [
      { label: '为什么比「最低延迟」更稳？', text: '综合优选利用采样窗口（默认 3 次）统计延迟标准差（波动幅度）和失败率，优先选出延迟平稳、不丢包的线路，有效避开“偶尔很快但频繁抽风抖动”的节点。' },
      { label: '单节点优胜模式', text: 'fancyss 将 leastLoad 固定为单优胜配置（expected = 1，不启用多节点随机基线池），因此不会像默认负载均衡那样把同一会话拆到多个 IP 上，兼顾自动择优与防风控。' },
      { label: '适用场景', text: '绝大多数用户的日常主力推荐策略！尤其适合搭配「正则动态筛选」（自动聚合香港 / 日本 / 新加坡等同区机场线路），长期免维护。' },
    ],
    tip: '将鼠标悬停在成员延迟上可查看窗口内的均值、最低、最高与抖动（±dev），直观看到当前节点为何胜出。',
  },

  vnode_strategy_round_robin: {
    title: '策略详解：负载均衡（roundRobin）',
    badge: '多出口 · 并发轮询分摊',
    lead: '在全部存活的健康成员之间按新建连接依次轮询（#1 → #2 → #3 → #1…），将并发流量均匀分摊到多条线路上，并自动跳过探活离线的节点。',
    table: {
      headers: ['特性维度', '运行行为'],
      rows: [
        ['同时生效数', '全部存活成员 — 所有健康节点同时显示绿色「生效中」，仅探活离线节点显示灰色'],
        ['成员上限', '保守限额（64位最高 16 个 / 32位最高 12 个），避免多线路并发建连撑高路由器连接数与内存'],
        ['分发粒度', '按每条新建 TCP / UDP 连接依次轮转分配，单条连接内部保持走同一节点'],
        ['故障自动跳过', '探活发现某成员离线后自动跳过，只在剩余存活成员间继续轮询；恢复后自动归队'],
        ['出口 IP 稳定性', '低 — 不同连接会从不同节点出口发出，同一站点短时间内会看到多个来源 IP'],
      ],
    },
    points: [
      { label: '带宽叠加与防限速', text: '适合多线程下载、批量数据抓取、多并发请求，或将多条单线限速的节点组合成更高并发吞吐的场景。' },
      { label: '风控注意事项（重要）', text: '网银支付、ChatGPT / Claude / Gemini 等 AI 服务、流媒体账号以及部分联机游戏对多 IP 并发登录高度敏感，容易触发验证或封号；请勿用于此类流量，改用「手动选择」或「自动容灾」。' },
      { label: '临时单节点锁定', text: '排障期间若想临时固定走其中 1 个成员，可直接点击该成员的「锁定」（此时仅该成员亮绿），排查完毕点「解锁」立即恢复多节点轮询。' },
    ],
    tip: '如果你只希望同时使用 1 个最佳节点并在故障时自动切换，请选择「综合优选」「最低延迟」或「自动容灾」，不要选「负载均衡」。',
  },

  vnode_strategy_manual: {
    title: '策略详解：手动选择（manual）',
    badge: '单出口 · 对齐 Clash select',
    lead: '完全由你手动指定组内某 1 个成员作为固定出站节点；Xray 路由直接指向该实体节点，绝不自动跳 IP，且完全关闭后台探活。',
    table: {
      headers: ['特性维度', '运行行为'],
      rows: [
        ['同时生效数', '始终 1 个 — 仅当前指定的成员显示绿色「已选中」，其余成员为灰色备选'],
        ['成员上限', '大节点池（64位最高 128 个 / 32位最高 64 个），仅激活所选 1 个节点，几乎零额外开销'],
        ['后台探活开销', '零开销 — 不加入 Xray Observatory 探活池，零额外 CPU、内存与测速流量消耗'],
        ['切换方式', '在「节点管理」展开虚拟节点卡片或「帐号设置」中点击「切换」，即可秒级热切并持久化保存'],
        ['出口 IP 稳定性', '最高 — 只要你不手动切换，出口 IP 永久固定，不受偶发网络抖动影响'],
      ],
    },
    points: [
      { label: '无自动故障转移', text: '因为不启动后台探活，若当前选中的节点宕机不会自动切备，需手动展开卡片点击组内其他成员切换。若需要主线断线自动切备，请改用「自动容灾」。' },
      { label: '可搭配正则动态收录', text: '支持「手动选择 + 正则动态筛选」组合：订阅更新后同地区新节点会自动收入备选列表，同时出口仍严格保持你手动选中的那一个，不会自动乱跳。' },
      { label: '适用场景', text: '完全对齐 Clash 的 select 代理组习惯；最适合 ChatGPT / Claude / Gemini 等 AI 服务、跨境电商/社媒养号、银行金融与联机游戏等对固定 IP 要求极高的规则或主出口。' },
    ],
    tip: '展开虚拟节点卡片后，直接点击目标成员行或右侧「切换」按钮即可完成热切，无需进入编辑向导。',
  },

  node_group_probe: {
    title: '虚拟节点探活与观测延迟说明',
    badge: 'Xray Observatory',
    lead: 'fancyss 定制 Xray 核心已对连接观测器实现与节点列表一致的短命热连接测速机制（1 次预热建连 + 2 次热测取最低，测完立即释放）。',
    table: {
      headers: ['环节', '机制说明', '作用'],
      rows: [
        ['单次探测', '先发 1 次 HEAD 预热（丢弃握手耗时），同连接连测 2 次取 min', '与节点列表 webtest-tool 口径一致，且建连失败仍立即判错保容灾'],
        ['定时巡检', '按采样窗口（默认 3 次）计算滑动均值与抖动', '供「综合优选 / 最低延迟」平滑择优，连续 2 次失败才切备防误判'],
        ['立即复测', '并行复测全部成员并原子刷新最新结果', '点击后旧延迟先置灰，新结果返回即刻覆写，不被旧历史均值拖慢'],
      ],
    },
    points: [
      { label: '单成员与手动选择零探活', text: '当虚拟节点仅包含 1 个成员或策略为「手动选择」时，系统自动跳过周期探活，零闲置 CPU 与流量开销。' },
      { label: '推荐明文 HTTP 204', text: '默认使用 http://www.gstatic.com/generate_204；避免后台探活额外执行端到端 TLS 握手与路由器 CPU 开销。' },
      { label: '查看详细波动', text: '将鼠标悬停在延迟数值上，可查看该节点窗口内的均值、最低、最高与抖动（±dev）。' },
    ],
  },

  dns_plan: {
    title: 'DNS 主方案对比',
    badge: '防污染分流核心',
    lead: '决定路由器的分流 DNS 解析引擎，同时承接国内外域名分流、ipset 联动和防 DNS 污染职责。',
    table: {
      headers: ['方案', '核心特点', '适用建议'],
      rows: [
        ['ChinaDNS-NG（推荐）', '极低内存占用、支持 UDP/TCP/DoT、内置响应缓存与分流判决缓存，支持单域名精准移出缓存', '适合绝大多数路由器与日常稳定使用。'],
        ['SmartDNS', '多上游并发测速选优、支持 DoH/DoT/DoQ/H3 与高度自定义上游池', '适合追求多协议加密上游或精细 TTL 调优的进阶用户。'],
      ],
    },
  },

  dns_strategy: {
    title: '国内外分流解析策略',
    badge: 'ChinaDNS-NG / SmartDNS',
    lead: '决定未明确命中 gfwlist / chnlist 的未知域名如何判别归属：',
    points: [
      { label: '1：国内优先', text: '优先查询国内 DNS，若返回大陆 IP 直接采用，否则自动回退海外可信 DNS；国内站点解析最快。' },
      { label: '2：国外优先', text: '优先走海外可信 DNS 解析，最大程度防止未知海外域名被运营商污染。' },
      { label: '3：智能判断（推荐）', text: '结合规则集与双路结果自动判断并写入判决缓存，兼顾国内 CDN 速度与海外防污染准确性。' },
    ],
  },

  dns_china_upstream: {
    title: '中国 DNS（直连上游）',
    badge: '国内 CDN 精准解析',
    lead: '用于解析国内域名（chnlist）及国内直连站点，全程直连不走代理节点。',
    points: [
      { label: '运营商 WAN DNS', text: '推荐将「中国 DNS-1」保持为活动 WAN 主用 DNS，可获得最贴合本省本运营商的国内 CDN 节点。' },
      { label: '多路并发防单点故障', text: '可同时勾选 2–3 个不同协议（UDP / TCP / DoT）的国内公共 DNS 互为冗余。' },
    ],
  },

  dns_trust_upstream: {
    title: '可信 DNS（代理上游）',
    badge: '防污染海外解析',
    lead: '用于解析被墙域名（gfwlist）及海外代理站点，查询流量默认经代理通道送往海外公共 DNS。',
    points: [
      { label: '推荐 TCP / DoT', text: '代理节点对 TCP 转发兼容性最佳；若选择 UDP，请确认当前主节点支持稳定的 UDP 转发。' },
      { label: '自定义格式', text: 'UDP/TCP 自定义需带端口（如 8.8.8.8:53）；DoT 格式为 域名@IP（如 one.one.one.one@1.1.1.1）。' },
    ],
  },

  dns_no_ipv6: {
    title: '过滤 AAAA 记录（--no-ipv6）',
    badge: 'IPv6 解析控制',
    lead: '按直连/代理域名分别控制是否拦截 IPv6（AAAA）解析结果，强制客户端回退 IPv4。',
    points: [
      { label: '过滤直连', text: '关闭时保留国内 IPv6 直连访问；仅在运营商 IPv6 链路异常卡顿时勾选。' },
      { label: '过滤代理（默认推荐）', text: '未开启「IPv6 代理」时建议保持勾选，防止海外站点解析出 IPv6 后绕过 IPv4 透明代理导致超时。' },
    ],
  },

  dns_smrt_groups: {
    title: 'SmartDNS 上游分组（chn / gfw）',
    badge: '多协议上游池',
    lead: 'SmartDNS 将上游划分为国内直连组（chn）与海外代理组（gfw），每组最多选择 12 个服务器并发择优。',
    points: [
      { label: '国内 chn 组', text: '建议保留运营商 WAN DNS + 2~4 个低延迟公共 DNS（如阿里/DNSPod/114），不宜过多以免增加并发查询开销。' },
      { label: '海外 gfw 组', text: '走代理通道查询，推荐优先使用 TCP / DoT / DoH；如添加自定义 DoQ/H3/UDP 请确保节点支持 UDP。' },
    ],
  },

  dns_other: {
    title: '屏蔽解析 / 替换 dnsmasq / DNS 重定向',
    badge: '局域网接管选项',
    lead: '控制路由器侧 DNS 流量拦截、广告屏蔽及本地 dnsmasq 协作方式：',
    points: [
      { label: '屏蔽 BlockList 域名解析', text: '直接对内置拦截名单返回空记录，减少无效广告与追踪请求。' },
      { label: '替换 dnsmasq（实验特性）', text: '让分流 DNS 直接接管局域网主解析端口；常规环境保持关闭，交由 dnsmasq 转发更稳妥。' },
      { label: 'DNS 重定向（推荐开启）', text: '通过防火墙强制将局域网设备发往外部 53 端口的明文 DNS 请求劫持到路由器本机，防止设备写死 DNS 绕过分流。' },
    ],
  },

  dns_block_resov: {
    title: '屏蔽 BlockList 域名解析',
    badge: '广告与追踪拦截',
    lead: '在分流 DNS 层面直接对内置 BlockList 拦截名单返回空记录（NXDOMAIN / NODATA）。',
    points: [
      { label: '减少无效请求', text: '在 DNS 解析阶段提前阻断常见广告与统计域名，降低无效连接开销。' },
      { label: '误杀排查', text: '如发现个别 App 或网页功能异常，可关闭此项或通过 Dig / 缓存查看器确认是否命中拦截名单。' },
    ],
  },

  dns_serverx: {
    title: '替换 dnsmasq（实验特性）',
    badge: '实验功能',
    lead: '由当前选用的分流 DNS（ChinaDNS-NG / SmartDNS）直接监听并接管局域网主 DNS 端口，绕过系统 dnsmasq 转发层。',
    points: [
      { label: '常规建议保持关闭', text: '保持默认关闭时由系统 dnsmasq 负责本地域名、DHCP 主机名解析与转发，兼容性与稳定性最佳。' },
      { label: '注意事项', text: '开启后部分依赖 dnsmasq 自定义指令或局域网主机名解析的功能可能受影响，仅建议熟悉路由器 DNS 架构的进阶用户测试。' },
    ],
  },

  dns_hijack: {
    title: 'DNS 重定向（端口 53 劫持）',
    badge: '防绕过 · 推荐开启',
    lead: '通过防火墙规则将局域网设备发往外部 53 端口的明文 DNS 查询强制重定向至路由器本机分流 DNS。',
    points: [
      { label: '防止写死 DNS 绕过分流', text: '部分智能电视、IoT 设备或手动指定了 8.8.8.8 / 114.114.114.114 的终端，开启后仍可正常受控分流并防 DNS 污染。' },
      { label: '加密 DNS 说明', text: '仅拦截标准 UDP/TCP 53 端口；若终端浏览器启用了私有 DoH / DoT，建议在终端侧关闭以保证完整分流。' },
    ],
  },

  dns_cache_enable_chng: {
    title: '启用 ChinaDNS-NG 响应缓存',
    badge: 'cache',
    lead: '开启后在内存中缓存上游 DNS 解析结果，重复访问同域名直接 0ms 响应，大幅降低解析延迟与上游查询压力。',
    points: [
      { label: '零中断查看与移除', text: '开启缓存后，支持通过 SIGUSR1 实时查看缓存表，并可在「缓存查看器」中精准移除单个域名缓存而不影响其它记录。' },
      { label: '关闭缓存（cache 0）', text: '关闭后每次解析均实时请求上游 DNS，仅在深度排障或内存极度紧张的路由器上建议关闭。' },
    ],
  },

  dns_cache_enable_smart: {
    title: '启用 SmartDNS 内存缓存',
    badge: 'cache-size',
    lead: '开启后 SmartDNS 会在内存中保留最优测速解析结果，避免每次查询都重新并发测速上游。',
    points: [
      { label: '显著提速', text: '开启缓存配合预取/乐观过期，高频域名解析几乎无感知延迟。' },
      { label: '关闭缓存（cache-size 0）', text: '关闭后每次查询都会重新向上游并发请求并测速，会增加上游查询量与首次解析等待时间。' },
    ],
  },

  dns_cache_size: {
    title: '缓存条数上限',
    badge: 'cache / cache-size',
    lead: '内存中最多保留的 DNS 记录条目数（允许范围 0–65536），超出后按淘汰策略覆盖较旧记录。',
    points: [
      { label: '家庭常规推荐', text: '一般家庭路由器建议设为 4096（约占数 MB 内存），可覆盖绝大多数日常高频域名。' },
      { label: '大内存 / 多终端', text: '设备较多或大内存机型（如 512MB/1GB 以上）可调至 8192；低内存旧机型建议 1024–2048。' },
    ],
  },

  dns_cache_ttl_reply_max: {
    title: '客户端最大返回 TTL（秒）',
    badge: 'rr-ttl-reply-max',
    lead: '限制 SmartDNS 返回给局域网终端（手机/电脑）的 DNS 记录最大 TTL，不影响 SmartDNS 自身内部缓存时长。',
    points: [
      { label: '为何建议设小（30–60s）', text: '设小后终端会更频繁地向路由器本机确认（毫秒级走 SmartDNS 内存缓存），一旦切换分流策略、节点或 DDNS 变更，终端能更快拿到新结果。' },
      { label: '填 0', text: '填 0 表示不限制，直接透传内部缓存剩余 TTL 给客户端。' },
    ],
  },

  dns_cache_nodata_ttl: {
    title: 'NODATA 缓存时长（秒）',
    badge: 'cache-nodata-ttl',
    lead: '当上游 DNS 返回空记录（NODATA，例如域名没有 IPv6 AAAA 记录）时，在 ChinaDNS-NG 缓存中保留该空应答的时长。',
    points: [
      { label: '减少重复空查', text: '双栈环境下大量仅支持 IPv4 的站点会不断触发 AAAA 查询；设为 60 秒可有效过滤无意义的重复空查。' },
      { label: '填 0（关闭）', text: '填 0 表示不缓存 NODATA 结果，每次均实时向上游确认。' },
    ],
  },

  dns_cache_ttl_min: {
    title: '最小 TTL（秒）',
    badge: 'cache-min-ttl / rr-ttl-min',
    lead: '强制拉高上游返回过短 TTL 的下限值；若上游返回的 TTL 小于此值，将按该下限缓存。',
    points: [
      { label: '填 0（推荐 · 跟随上游）', text: '完全尊重上游 DNS 原始 TTL，避免 DDNS 动态域名或短 TTL 负载均衡 IP 被强行缓存过久。' },
      { label: '何时调大（如 60s）', text: '仅在追求极致命中率且已把个人 DDNS 加入「不缓存域名」时，可适度设为 60 秒。' },
    ],
  },

  dns_cache_ttl_max: {
    title: '最大 TTL（秒）',
    badge: 'cache-max-ttl / rr-ttl-max',
    lead: '对缓存记录的生存时间封顶；即使上游返回数小时或数天的超长 TTL，缓存中最多也只保留此时长。',
    points: [
      { label: '推荐 600 秒（10 分钟）', text: '既能保证高命中率，又能防止 CDN 节点切换或线路变更后长时间停留在旧 IP 上。' },
      { label: 'DDNS / 高速切换场景', text: '对 IP 时效敏感可调低至 120 秒；填 0 表示不设上限（完全跟随上游）。' },
    ],
  },

  dns_cache_stale: {
    title: '陈旧过期保留（秒）',
    badge: 'cache-stale',
    lead: 'ChinaDNS-NG 在记录正常 TTL 到期后，继续在内存中保留陈旧记录的宽限时长（类似 RFC 8767 乐观缓存）。',
    points: [
      { label: '零等待体验', text: '宽限期内再次查询该域名时，先秒回旧 IP 给客户端，同时后台静默向上游刷新缓存。' },
      { label: '填 0 关闭', text: '若网络中有严格实时生效要求的 DDNS 且未加入不缓存名单，可设为 0 关闭陈旧复用。' },
    ],
  },

  dns_cache_refresh: {
    title: '后台预刷新阈值（%）',
    badge: 'cache-refresh',
    lead: '当缓存记录的剩余 TTL 降至初始 TTL 的指定百分比以下，且期间有终端查询命中该域名时，自动在后台提前刷新。',
    points: [
      { label: '默认 20% 推荐', text: '热点域名在即将到期前即完成续期，既不会像无差别轮询那样浪费流量，又能维持高频域名持续秒回。' },
      { label: '填 0 关闭', text: '填 0 表示不做提前预刷新，等待记录自然过期后再查上游。' },
    ],
  },

  dns_cache_prefetch: {
    title: '域名预取 (prefetch-domain)',
    badge: 'SmartDNS',
    lead: '开启后，SmartDNS 会在高频访问域名的 TTL 即将到期前主动向各上游重新发起查询与测速并刷新缓存。',
    points: [
      { label: '优点', text: '常用站点（网页、流媒体、游戏）几乎每次都命中热缓存，解析耗时维持 0ms。' },
      { label: '代价', text: '会略微增加路由器的后台 DNS 查询频率与少量 CPU 开销；极低配设备或按量计费链路可关闭。' },
    ],
  },

  dns_cache_serve_expired: {
    title: '乐观过期缓存 (serve-expired)',
    badge: 'RFC 8767',
    lead: '当缓存中的域名 TTL 归零过期后，先立即返回旧缓存结果给客户端，同时在后台异步向上游拉取最新记录。',
    points: [
      { label: '消除偶发卡顿', text: '特别适合海外上游链路抖动或高延迟节点场景，客户端打开网页不再干等 DNS 超时。' },
      { label: 'DDNS 注意', text: '对个人 DDNS 变动极度敏感时，建议将 DDNS 域名加入「不缓存域名」，或直接关闭本项。' },
    ],
  },

  dns_cache_serve_expired_ttl: {
    title: '过期保留时间（秒）',
    badge: 'serve-expired-ttl',
    lead: '开启乐观过期缓存后，允许已过期记录继续作为兜底应答返回的最长宽限时间。',
    points: [
      { label: '推荐 3600 秒（1 小时）', text: '超过此时长仍未刷新成功的过期记录将彻底失效，强制客户端等待上游返回全新结果。' },
      { label: '保守 / 激进档', text: 'DDNS 敏感可选 600 秒；追求弱网容灾可选 86400 秒（1 天）。' },
    ],
  },

  dns_cache_serve_expired_reply_ttl: {
    title: '过期应答 TTL（秒）',
    badge: 'serve-expired-reply-ttl',
    lead: '当 SmartDNS 返回一条「已过期但仍在宽限期内」的兜底缓存时，附带下发给客户端的极短 TTL。',
    points: [
      { label: '推荐 3 秒', text: '告诉客户端先用旧 IP 建连，但 3 秒后重新向路由器查询——届时后台异步刷新已完成，客户端立刻拿到最新 IP。' },
      { label: '不要设过大', text: '若设得太大，客户端会长时间缓存旧 IP 而错过刚刚刷新回来的新地址。' },
    ],
  },

  dns_cache_persist: {
    title: '跨重启保留缓存',
    badge: 'cache-db / cache-persist',
    lead: '开启后会将内存缓存持久化保存到 /tmp 目录，服务热重载或短时重启插件后自动回载热点缓存。',
    points: [
      { label: '默认关闭原因', text: '避免切换节点、变更分流规则或重启服务后意外复用旧节点/旧 DDNS 对应的过期解析结果。' },
      { label: '存放位置', text: '写入 /tmp（内存文件系统），不损耗路由器闪存寿命，路由器整机断电重启后会自动清空。' },
    ],
  },

  dns_cache_verdict: {
    title: '分流判决缓存 (verdict-cache)',
    badge: 'ChinaDNS-NG',
    lead: '专用于策略 3（智能判断）下未命中内置名单的未知域名，缓存其「大陆直连 / 海外代理」的分流归属判决。',
    points: [
      { label: '降低重复双查开销', text: '同一未知域名首次判别完成后直接复用归属判决，后续查询无需再次并发探测双路上游。' },
      { label: '与响应缓存区别', text: '响应缓存存的是「域名 → IP」，判决缓存存的是「未知域名 → 走国内组还是可信组」。' },
    ],
  },

  dns_cache_verdict_size: {
    title: '判决缓存容量',
    badge: 'verdict-cache',
    lead: 'ChinaDNS-NG 内存中最多记录的未知域名归属判决条数（0–65536）。',
    points: [
      { label: '推荐 4096 条', text: '与响应缓存容量保持同量级即可，足以覆盖日常访问的各类长尾未知域名。' },
    ],
  },

  dns_cache_verdict_persist: {
    title: '跨重启保留判决缓存',
    badge: 'verdict-cache-db',
    lead: '将未知域名的「大陆 / 海外」分流判决表保存到 /tmp/chinadns_verdict_cache.db，重启 ChinaDNS-NG 后无需重新学习。',
    points: [
      { label: '何时关闭', text: '如果你刚大幅调整过国内外分流策略或遇到未知域名归属误判，建议关闭或点击「清空缓存」重新判别。' },
    ],
  },

  dns_cache_nocache: {
    title: '不缓存域名列表',
    badge: 'DDNS / 动态 IP',
    lead: '加入此列表的域名仍严格遵循原有国内直连 / 海外代理分流规则，但每次解析都会跳过 DNS 缓存直查上游。',
    points: [
      { label: '根域名自动覆盖子域名', text: '填写 asuscomm.com 会自动匹配 myrouter.asuscomm.com 等所有子域名（支持 # 行注释）。' },
      { label: '典型适用场景', text: '个人 DDNS 域名、内网动态解析域名、以及需要秒级切换最新解析记录的服务域名。' },
    ],
  },

  dns_custom_dnsmasq: {
    title: '自定义 dnsmasq 附加配置',
    badge: '高级配置',
    lead: '逐行写入原生 dnsmasq 指令，插件启动时自动合并加载。',
    points: [
      { label: '自定义静态解析', text: '例如：address=/nas.home/192.168.50.10' },
      { label: '过滤劫持 IP', text: '例如：bogus-nxdomain=220.250.64.18' },
      { label: '语法注意', text: '错误指令会导致 dnsmasq 启动失败，修改后建议结合「重启 dnsmasq」验证生效。' },
    ],
  },

  wblist_white: {
    title: 'IP / 域名白名单（强制直连）',
    badge: '不走代理',
    lead: '填入白名单的 IP / CIDR 与域名在所有分流模式下都会优先走内核直连，不经代理节点转发。',
    points: [
      { label: 'IP / CIDR 格式', text: '每行一个 IPv4 或 IPv6 地址/网段（如 2.2.2.2、4.4.4.4/24、2400:3200::1/64），不支持端口与 /0。' },
      { label: '域名格式', text: '每行一个纯根域名（如 google.com，自动覆盖其全部子域名），不要带 http://、路径或通配符 *。' },
      { label: '生效提示', text: '修改并保存应用后，建议刷新终端 DNS 缓存以立即生效。' },
    ],
  },

  wblist_black: {
    title: 'IP / 域名黑名单（强制代理）',
    badge: '强制走代理',
    lead: '填入黑名单的 IP / CIDR 与域名会跳过大陆白名单（chnroute）直连判定，强制引入代理通道。',
    points: [
      { label: '典型用途', text: '当某个海外站点被误判为国内 IP、或位于 GFWList 未收录域名时，加入此处即可强制走代理。' },
      { label: '在高级分流中的位置', text: '内核层将黑名单流量引入 Xray 入口后，仍可继续命中下方设备分流规则（若未命中则走兜底节点）。' },
    ],
  },

  rule_schedule: {
    title: '规则库与定时更新说明',
    badge: 'rules_ng2',
    lead: 'fancyss 3.7.0 统一使用编译后的 geosite.dat 与 geoip.dat 规则库，同时服务于内核 ipset、分流 DNS 与 Xray 路由树。',
    points: [
      { label: '热更新同步', text: '定时或手动更新规则后，后台会自动校验文件完整性并刷新生效，无需手工重启路由器。' },
      { label: '自定义小时格式', text: '填写 0–23 之间的整数，多个时间点用英文逗号分隔（例如 5,17 表示每天 05 点与 17 点更新）。' },
    ],
  },

  sub_url: {
    title: '机场订阅链接格式说明',
    badge: '多格式自动识别',
    lead: '填写机场提供的 http:// 或 https:// 订阅地址，后台会自动识别常见订阅格式并增量同步。',
    points: [
      { label: '支持格式', text: '兼容 Base64（V2rayN / Shadowrocket）、Clash / Mihomo YAML、明文节点列表以及 XDRIVE JSON 订阅。' },
      { label: '联动热重载', text: '若订阅更新后影响了当前运行节点、节点分组或高级分流引用的节点，后台会自动重新生成配置并触发热重载。' },
    ],
  },

  sub_mode: {
    title: '订阅默认节点模式',
    badge: '导入默认模式',
    lead: '为该订阅新导入的节点设置默认代理模式（如 Xray 分流模式 / 大陆白名单模式）。',
    points: [
      { label: '推荐配置', text: '日常推荐保持「Xray 分流模式」，以便直接接入高级分流与节点分组。' },
    ],
  },

  sub_download_policy: {
    title: '订阅下载网络策略',
    badge: '直连 / 代理拉取',
    lead: '控制路由器拉取订阅链接时使用的网络通道。',
    points: [
      { label: '自动判断（推荐）', text: '优先直连获取，失败时自动尝试通过当前代理通道重试。' },
      { label: '走代理 / 不走代理', text: '若订阅域名被墙可固定选择「走代理」；若国内中转订阅地址禁止海外 IP 访问可选择「不走代理」。' },
    ],
  },

  sub_ua: {
    title: '订阅 User-Agent 策略',
    badge: '客户端伪装',
    lead: '部分机场会根据请求头中的 User-Agent 返回不同格式的节点列表（如 Clash YAML、V2rayN 或 Shadowrocket）。',
    points: [
      { label: '智能自适应（推荐）', text: '优先使用 fancyss 默认标识，按机场响应内容自动兼容解析。' },
      { label: '固定预设 / 自定义', text: '当特定机场要求指定 UA（如 clash.meta / mihomo / Shadowrocket）才能下发完整协议节点时使用。' },
    ],
  },

  sub_filter: {
    title: '订阅关键词过滤与正则规则',
    badge: 'POSIX 正则兼容',
    lead: '按节点名称过滤要排除或保留的节点，多项之间使用英文逗号 "," 分隔，支持标准 POSIX 扩展正则。',
    points: [
      { label: '排除关键词', text: '命中任意一项的节点不会被导入，如：官网,流量,到期,倍率[3-9]|x[3-9]。' },
      { label: '包含关键词', text: '留空表示不限制；填写后仅导入命中其中至少一项的节点，如：香港,新加坡,日本,^(HK|SG|JP)。' },
      { label: '路由器正则注意', text: '路由器采用 POSIX 正则，不支持 (?=...) / (?:...) / \\d / \\w，请改用 (...) 与 [0-9]。' },
    ],
  },

  sub_security: {
    title: '订阅节点安全标志（允许不安全 / 强制安全）',
    badge: '证书校验策略',
    lead: '两项互斥：仅可在「允许不安全」「强制安全」或「遵循机场原始配置（均不勾选）」中三选一。',
    points: [
      { label: '允许不安全', text: '仅对 AnyTLS / TUIC 协议生效；新版 Xray-core 已移除 allowInsecure，对 VLESS / VMess / Trojan / Hysteria2 不再生效。' },
      { label: '强制安全', text: '强制清除订阅节点中的跳过证书校验标记，确保 TLS 严格验签（若机场使用自签证书可能导致该节点不可用）。' },
    ],
  },

  sub_hy2: {
    title: 'Hysteria2 订阅默认参数',
    badge: '批量覆写默认项',
    lead: '为该订阅导入的 Hysteria2 节点统一补充带宽上限、TFO 与拥塞控制参数。',
    points: [
      { label: '上行 / 下行（Mbps）', text: '留空则保留订阅源自带值或自动协商；按宽带实际签约速率填写可获得更稳定的 Brutal 发包表现。' },
      { label: 'TFO 与拥塞控制', text: '默认保持「根据订阅」与 Brutal 即可，遇到极端丢包链路时可改选 BBR。' },
    ],
  },

  addons_backup: {
    title: '配置导出与离线打包说明',
    badge: '数据安全',
    lead: '完整导出节点、高级分流、节点分组、DNS 与黑白名单设置，支持跨设备迁移或重装后一键恢复。',
    table: {
      headers: ['格式 / 操作', '用途说明'],
      rows: [
        ['新版本 JSON 配置（推荐）', '包含 3.7.0+ 原生节点、高级分流、节点分组及完整设置，恢复时无损还原。'],
        ['旧版兼容配置（.sh）', '兼容旧版本 fancyss 的脚本格式备份，适用于需回退旧版本时恢复。'],
        ['打包插件（.tar.gz）', '将路由器当前安装的插件本体打包为离线安装包，不包含私人节点与分流档案，可安全分享。'],
      ],
    },
  },

  addons_restore: {
    title: '恢复插件配置',
    badge: '配置还原',
    lead: '上传此前导出的备份文件以还原节点、订阅、高级分流及插件参数，支持点击选择或直接拖拽文件。',
    points: [
      { label: '支持格式', text: '兼容 3.7.0+ 原生 .json 备份与旧版本 .sh 兼容脚本备份，上传时会自动识别格式。' },
      { label: '覆盖提醒', text: '恢复流程会覆盖路由器当前插件配置并按备份内容重新写入，建议先导出一份当前配置留底。' },
    ],
  },

  addons_reset: {
    title: '重置全部配置',
    badge: '高危操作',
    lead: '清空路由器中保存的所有代理节点、机场订阅档案、高级分流、节点分组、DNS 及黑白名单设置，恢复至初始空白状态。',
    points: [
      { label: '不可撤销', text: '清空后原数据无法自动找回，执行前请务必先通过上方「导出 JSON 配置」做好本地备份。' },
    ],
  },

  addons_reboot: {
    title: '插件定时重启设定',
    badge: 'Cron 定时任务',
    lead: '按设定周期自动执行插件重启，适用于需要定期清理长连接或刷新动态拨号环境的场景。',
    points: [
      { label: '自定义小时写法', text: '填写 0–23 之间的整数，多时间点用英文逗号分隔（如 4,16 表示每天 04 点和 16 点）。' },
      { label: '独立生效', text: '点击「保存定时设置」立即写入系统 crontab，无需点击底部「保存&应用」。' },
    ],
  },

  addons_node_rows: {
    title: '节点列表最大显示行数',
    badge: '即时保存',
    lead: '设置「节点管理」列表视图滚动容器的最大可见行数（1–50 行），便于按屏幕高度平衡可视密度。',
    points: [
      { label: '修改即预览', text: '下拉切换后会立即写入配置并自动跳转至「节点管理」页面查看实际排版效果，无需重启插件。' },
    ],
  },

  addons_default_nodes_tab: {
    title: '默认进入标签页',
    badge: '即时保存',
    lead: '勾选后，每次打开科学上网插件页面时将直接进入「节点管理」，不再默认停留在「帐号设置」。',
    points: [
      { label: '即时生效', text: '勾选后立即保存并自动跳转至「节点管理」页面，无需点击底部「保存&应用」或重启插件。' },
    ],
  },

  addons_hero_theme: {
    title: '状态卡片动效',
    badge: '即时保存',
    lead: '实时切换顶部运行状态卡片的动态背景风格，切换后立即生效并自动保存，无需重启插件。',
    points: [
      { label: '旋转星球（默认）', text: '3D 倾斜经纬线地球缓慢旋转，并叠加点对点大圆飞线动效。' },
      { label: '战术雷达', text: '经典同心雷达扫描与实时网络脉搏波形，低占用高辨识度。' },
      { label: '关闭动效', text: '隐藏状态卡片背景动画，呈现简洁纯色面板并降低前端渲染开销。' },
    ],
  },

  addons_proxy_ipv6: {
    title: '开启 IPv6 代理',
    badge: '双栈透明代理',
    lead: '开启后，匹配代理规则的局域网 IPv6 流量将通过 ip6tables 透明代理接管，DNS 方案同步放行代理域名的 AAAA 解析。',
    points: [
      { label: '前提条件', text: '需路由器 WAN/LAN 已获得可用 IPv6 地址，且所选代理节点服务端支持 IPv6 出口。' },
      { label: '状态栏联动', text: '开启后顶部运行状态检测会自动拆分为「国外 IPv4」与「国外 IPv6」两项。' },
      { label: '架构降级保护', text: '若固件内核缺少 IPv6 策略路由或 REDIRECT 模块，后台会自动仅启用 IPv4 并在日志提示。' },
    ],
  },

  addons_node_ipv4_only: {
    title: '节点域名仅解析 IPv4',
    badge: '防落地 IPv6 不可达',
    lead: '开启后，路由器分流 DNS 会过滤所有代理节点服务器域名（含机场专属 DNS 与 XHTTP 独立下行域名）的 AAAA 记录。',
    points: [
      { label: '适用场景', text: '部分机场入口域名同时解析出 IPv4/IPv6，但本地运营商 IPv6 绕路或丢包严重时，开启后可强制核心仅经 IPv4 连接服务器。' },
      { label: '不影响代理内 IPv6', text: '仅约束「路由器 → 代理服务器」连接阶段，不影响代理通道内部访问目标站的 IPv6 流量。' },
    ],
  },

  addons_proxy_newb: {
    title: 'New Bing / Copilot 模式',
    badge: '区域分流',
    lead: '开启后将 bing.com 相关域名引导至代理通道，避免访问 https://bing.com/ 时被自动重定向至 cn.bing.com。',
    points: [
      { label: '生效方式', text: '需点击底部「保存&应用」使 DNS 与分流规则同步更新。' },
    ],
  },

  addons_nonetcheck: {
    title: '跳过网络可用性检测',
    badge: '启动加速',
    lead: '插件启动前默认先探测本地基础网络连通性；若路由器网络环境稳定，勾选后可跳过该检查缩短启动时间。',
    points: [
      { label: '注意', text: '若开机拨号尚未就绪时跳过检测，可能需依赖 WAN 回调再次触发启动。' },
    ],
  },

  addons_nochnipcheck: {
    title: '跳过国内出口 IP 检测',
    badge: '启动加速',
    lead: '插件启动初期默认查询一次国内出口 IP 并在日志中提示公网/私网与地域信息，该结果仅作诊断展示，不影响实际分流。',
    points: [
      { label: '建议', text: '日常建议保持勾选以节省 0.5–1 秒启动耗时；排查网络环境时可临时取消勾选查看启动日志。' },
    ],
  },

  addons_nofrnipcheck: {
    title: '跳过代理出口 IP 检测',
    badge: '启动验证',
    lead: '插件启动完成后默认通过当前代理通道探测一次海外出口 IP，用于在日志中确认节点已真实连通。',
    points: [
      { label: '建议', text: '建议保持取消勾选，便于重启或换节点时第一时间从启动日志确认落地 IP 与连通性。' },
    ],
  },

  status_check: {
    title: '运行状态检测与故障排查说明',
    badge: '连通性诊断',
    lead: '插件通过路由器本地代理通道与国内直连分别向检测地址发起 HTTP 请求，实时反映外网代理与国内直连的连通性及响应延迟。',
    points: [
      { label: '国外连接 / IPv4 · IPv6', text: '使用延迟测试设置中的「国外测试网址」经代理通道检测；开启「IPv6 代理」后自动拆分为国外 IPv4 与国外 IPv6 两行。' },
      { label: '国内连接', text: '使用「国内测试网址」经国内直连链路检测，若显示正常说明路由器基础外网与直连分流正常。' },
      { label: '持续异常排查', text: '如国外连接长时间报错，请核对节点端口/密钥/传输配置、确认路由器系统时间准确，或在「详细状态」与「查看日志」中查看核心进程与报错。' },
      { label: '历史检测记录', text: '开启节点分组/状态检测后，可点击状态卡片的「历史记录」查看国外与国内连续探测日志。' },
    ],
  },

  latency_furl: {
    title: 'Web 延迟测试网址（国外）',
    badge: '节点测速 / 状态检测',
    lead: '同时用于节点列表的 Web 延迟测速与顶部状态栏的国外连接检测。',
    points: [
      { label: '推荐 204 接口', text: '优先选用 http://www.google.com/generate_204 或 http://www.gstatic.com/generate_204 等无正文响应地址，耗时最贴近真实 RTT 且不消耗额外带宽。' },
      { label: '修改后即时同步', text: '保存后将同步更新测速配置；如需重新评估节点延迟，点击「全部测速」即可。' },
    ],
  },

  latency_curl: {
    title: 'Web 延迟测试网址（国内）',
    badge: '国内直连检测',
    lead: '用于顶部状态栏「国内连接」与国内链路健康探测。',
    points: [
      { label: '优先国内 204 节点', text: '推荐使用华为/小米/OPPO 等国内厂商 captive portal 204 地址，响应稳定且无跳转。' },
    ],
  },

  latency_auto: {
    title: '定时测速与自动刷新说明',
    badge: '延迟缓存策略',
    lead: '控制节点延迟测速的后台计划任务与打开页面时的自动刷新周期。',
    points: [
      { label: '定时测试节点延迟', text: '开启后由路由器 cron 定期在后台刷新全部节点延迟，打开页面直接读取缓存结果；此时页面自动刷新会自动暂停。' },
      { label: '测速结果自动刷新', text: '未开启定时测试时，若距离上次完整测速超过设定分钟数，进入节点管理页将自动发起一次测速。' },
    ],
  },
};

export function getHintContent(key) {
  return HINTS[String(key || '')] || null;
}
