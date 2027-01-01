// Bridge adapter & realistic FssBridgeV2 Mock for local preview / automated tests.
// Production entry (src/entries/shunt-v2.js) NEVER auto-falls back to createMockBridge().

import {
  DEFAULT_LIMITS,
  SCHEMA_VERSION,
  computeApplyPlan,
  createDefaultProfiles,
  createDevice,
  normalizeProfiles,
  queryEntityReferences,
  sanitizeSingleLineText,
  truncateSingleLineText,
  uid,
} from './schema.js';
import { planContextKey, profileContent, readLoadedProfiles, runningContextReady, snapshot } from './transaction.js';
import { previewToken } from './planContext.js';
import { PROTOCOL_TABS, protocolFlagToType, typeToProtocolFlag } from './node-form-schema.js';

// Real preset catalog aligned with rules_ng2/meta/presets.json + sample custom preset
export const REAL_PRESET_CATALOG = [
  { id: 'ai', name: 'AI 服务', label: 'AI', group: 'AI 与开发', policy: 'proxy', site: ['ai'], ip: [], sampleDomains: ['chatgpt.com', 'openai.com', 'api.openai.com', 'claude.ai', 'anthropic.com', 'gemini.google.com', 'perplexity.ai', 'cursor.sh'] },
  { id: 'openai', name: 'OpenAI', label: 'OpenAI', group: 'AI 与开发', policy: 'proxy', site: ['openai'], ip: [], sampleDomains: ['chatgpt.com', 'openai.com', 'api.openai.com', 'oaistatic.com'] },
  { id: 'claude', name: 'Claude', label: 'Claude', group: 'AI 与开发', policy: 'proxy', site: ['claude'], ip: [], sampleDomains: ['claude.ai', 'anthropic.com', 'api.anthropic.com'] },
  { id: 'gemini', name: 'Gemini', label: 'Gemini', group: 'AI 与开发', policy: 'proxy', site: ['gemini'], ip: [], sampleDomains: ['gemini.google.com', 'aistudio.google.com', 'notebooklm.google.com'] },
  { id: 'github', name: 'GitHub', label: 'GitHub', group: 'AI 与开发', policy: 'proxy', site: ['github'], ip: [], sampleDomains: ['github.com', 'api.github.com', 'githubusercontent.com', 'ghcr.io'] },
  { id: 'media', name: '媒体合集', label: '媒体合集', group: '流媒体与娱乐', policy: 'proxy', site: ['media'], ip: [], sampleDomains: ['netflix.com', 'nflxvideo.net', 'disneyplus.com', 'hulu.com', 'youtube.com', 'spotify.com'] },
  { id: 'youtube', name: 'YouTube', label: 'YouTube', group: '流媒体与娱乐', policy: 'proxy', site: ['youtube'], ip: [], sampleDomains: ['youtube.com', 'youtu.be', 'googlevideo.com', 'ytimg.com'] },
  { id: 'netflix', name: 'Netflix', label: 'Netflix', group: '流媒体与娱乐', policy: 'proxy', site: ['netflix'], ip: ['netflix'], sampleDomains: ['netflix.com', 'nflxvideo.net', 'nflxext.com'], sampleCidrs: ['45.57.0.0/17'] },
  { id: 'disney', name: 'Disney+', label: 'Disney+', group: '流媒体与娱乐', policy: 'proxy', site: ['disney'], ip: [], sampleDomains: ['disneyplus.com', 'bamgrid.com'] },
  { id: 'spotify', name: 'Spotify', label: 'Spotify', group: '流媒体与娱乐', policy: 'proxy', site: ['spotify'], ip: [], sampleDomains: ['spotify.com', 'scdn.co'] },
  { id: 'tiktok', name: 'TikTok', label: 'TikTok', group: '流媒体与娱乐', policy: 'proxy', site: ['tiktok'], ip: [], sampleDomains: ['tiktok.com', 'tiktokv.com'] },
  { id: 'telegram', name: 'Telegram', label: 'Telegram', group: '代理与平台', policy: 'proxy', site: ['telegram'], ip: ['telegram'], sampleDomains: ['t.me', 'telegram.org', 'web.telegram.org'], sampleCidrs: ['91.108.4.0/22', '149.154.160.0/20'] },
  { id: 'twitter', name: 'Twitter/X', label: 'Twitter/X', group: '代理与平台', policy: 'proxy', site: ['twitter'], ip: ['twitter'], sampleDomains: ['x.com', 'twitter.com', 'twimg.com'] },
  { id: 'discord', name: 'Discord', label: 'Discord', group: '代理与平台', policy: 'proxy', site: ['discord'], ip: ['discord'], sampleDomains: ['discord.com', 'discord.gg', 'discordapp.com'] },
  { id: 'google', name: 'Google', label: 'Google', group: '代理与平台', policy: 'proxy', site: ['google'], ip: [], sampleDomains: ['google.com', 'googleapis.com', 'gstatic.com', 'gmail.com'] },
  { id: 'cryptocurrency', name: '加密货币', label: '加密货币', group: '代理与平台', policy: 'proxy', site: ['cryptocurrency'], ip: [], sampleDomains: ['binance.com', 'okx.com', 'coinbase.com', 'bybit.com'] },
  { id: 'paypal', name: 'PayPal', label: 'PayPal', group: '代理与平台', policy: 'proxy', site: ['paypal'], ip: [], sampleDomains: ['paypal.com', 'paypalobjects.com'] },
  { id: 'cloudflare', name: 'Cloudflare', label: 'Cloudflare', group: '网络与平台', policy: 'proxy', site: ['cloudflare'], ip: [], sampleDomains: ['cloudflare.com', 'dash.cloudflare.com', 'workers.dev', 'pages.dev'] },
  { id: 'cloudflare-cdn', name: 'Cloudflare CDN（含 IP）', label: 'Cloudflare CDN（含 IP）', group: '网络与平台', policy: 'proxy', site: ['cloudflare'], ip: ['cloudflare'], sampleDomains: ['cloudflare.com', 'dash.cloudflare.com'], sampleCidrs: ['104.16.0.0/13', '172.64.0.0/13'] },
  { id: 'games', name: '游戏平台', label: '游戏平台', group: '网络与平台', policy: 'proxy', site: ['games'], ip: [], sampleDomains: ['steampowered.com', 'epicgames.com', 'nintendo.net'] },
  { id: 'gfw', name: 'GFW 扩展', label: 'GFW 扩展', group: '网络与平台', policy: 'proxy', site: ['gfw'], ip: [], sampleDomains: ['google.com', 'wikipedia.org', 'bbc.com'] },
  { id: 'proxy', name: '代理扩展', label: '代理扩展', group: '网络与平台', policy: 'proxy', site: ['proxy'], ip: [], sampleDomains: ['medium.com', 'reddit.com', 'quora.com'] },
  { id: 'chnlist', name: '国内常见 (CN)', label: '国内常见', group: '直连推荐', policy: 'direct', direct: true, site: ['cn'], ip: ['cn', 'private'], sampleDomains: ['baidu.com', 'qq.com', 'bilibili.com', 'taobao.com', 'jd.com', 'zhihu.com'], sampleCidrs: ['114.114.114.114/32', '223.5.5.5/32'] },
  { id: 'apple-cn', name: 'Apple 中国', label: 'Apple 中国', group: '直连推荐', policy: 'direct', direct: true, site: ['apple-cn'], ip: [], sampleDomains: ['apple.com.cn', 'icloud.com.cn'] },
  { id: 'google-cn', name: 'Google 中国', label: 'Google 中国', group: '直连推荐', policy: 'direct', direct: true, site: ['google-cn'], ip: [], sampleDomains: ['google.cn', 'dl.google.com'] },
  { id: 'games-cn', name: '游戏下载直连', label: '游戏下载直连', group: '直连推荐', policy: 'direct', direct: true, site: ['games-cn'], ip: [], sampleDomains: ['steamcontent.com', 'cdn.steamstatic.com'] },
  { id: 'custom_ads', name: '自定义广告拦截', label: '自定义广告拦截', group: '用户自定义规则集', policy: 'proxy', custom: true, domains: ['domain:doubleclick.net', 'domain:googlesyndication.com', 'domain:adservice.google.com'], ips: [], sampleDomains: ['doubleclick.net', 'googlesyndication.com', 'adservice.google.com'] },
];

export function createMockBridge(options = {}) {
  const listeners = new Set();
  // Demo revision markers. The production host supplies real catalog digests.
  const catalogRev = options.catalogRev || 'preview-nodes-1';
  const rulesetRev = options.rulesetRev || 'preview-presets-1';
  let skin = options.skin || 'ASUSWRT';
  let mainMode = Number(options.mainMode || 7);
  let proxyIpv6 = options.proxyIpv6 !== undefined ? Boolean(options.proxyIpv6) : true;

  // Test simulation hooks (for Chrome visual & error-recovery verification)
  const sim = {
    loadBehavior: 'ok', // 'ok' | 'error' | 'corrupted' | 'future_schema'
    applyBehavior: 'ok', // 'ok' | 'fail_rollback' | 'fail_rollback_error' | 'conflict'
    applyDelayMs: 0,
  };

  const nodes = [
    {
      id: '1', name: '🇭🇰 香港 BGP 01', identity: 'hk01', group: '极速机场', type: 4, typeName: 'VLESS', latency: '42', cfgErr: '', shuntSupported: true,
      mode: '7', server: 'hk01.demo.example', port: '443', xray_uuid: '11111111-2222-3333-4444-555555555551',
      xray_encryption: 'none', xray_network: 'xhttp', xray_network_security: 'tls', xray_network_security_sni: 'hk01.demo.example',
      xray_network_host: 'hk01.demo.example', xray_network_path: '/xhttp', xray_xhttp_mode: 'auto', xray_fingerprint: 'chrome',
    },
    {
      id: '2', name: '🇸🇬 新加坡 流媒体', identity: 'sg01', group: '极速机场', type: 4, typeName: 'VLESS', latency: '68', cfgErr: '', shuntSupported: true,
      mode: '7', server: 'sg01.demo.example', port: '443', xray_uuid: '11111111-2222-3333-4444-555555555552',
      xray_encryption: 'none', xray_network: 'ws', xray_network_security: 'tls', xray_network_security_sni: 'sg01.demo.example',
      xray_network_host: 'sg01.demo.example', xray_network_path: '/media',
    },
    {
      id: '3', name: '🇺🇸 美国 AI 专线', identity: 'us01', group: '极速机场', type: 4, typeName: 'VLESS', latency: '142', cfgErr: '', shuntSupported: true,
      mode: '7', server: 'us01.demo.example', port: '443', xray_uuid: '11111111-2222-3333-4444-555555555553',
      xray_encryption: 'none', xray_network: 'grpc', xray_network_security: 'tls', xray_network_security_sni: 'us01.demo.example',
      xray_grpc_mode: 'gun', xray_network_path: 'ai-grpc',
    },
    {
      id: '4', name: '🇯🇵 日本 东京 02', identity: 'jp02', group: '备用机场', type: 8, typeName: 'Hysteria2', latency: '89', cfgErr: '', shuntSupported: true,
      mode: '7', server: 'jp02.demo.example', port: '8443', hy2_server: 'jp02.demo.example', hy2_port: '8443,20000-20099',
      hy2_hop_interval: '30', hy2_pass: 'demo-hy2-pass', hy2_up: '100', hy2_dl: '500', hy2_sni: 'jp02.demo.example', hy2_cg: 'brutal',
    },
    {
      id: '5', name: '🛡️ 自建 VPS (洛杉矶)', identity: 'vps1', group: '手动节点', type: 4, typeName: 'VLESS-REALITY', latency: '218', cfgErr: '', shuntSupported: true,
      mode: '7', server: 'vps-la.demo.example', port: '443', xray_uuid: '11111111-2222-3333-4444-555555555555',
      xray_encryption: 'none', xray_network: 'tcp', xray_network_security: 'reality', xray_flow: 'xtls-rprx-vision',
      xray_fingerprint: 'chrome', xray_network_security_sni: 'www.microsoft.com', xray_publickey: 'DemoRealityPublicKey1234567890abcdefghijk', xray_shortid: 'a1b2c3d4',
    },
    {
      id: '6', name: '🇹🇼 台湾 动画疯', identity: 'tw01', group: '备用机场', type: 9, typeName: 'AnyTLS', latency: '56', cfgErr: '', shuntSupported: true,
      mode: '7', server: 'tw01.demo.example', port: '8443', anytls_server: 'tw01.demo.example', anytls_port: '8443',
      anytls_pass: 'demo-anytls-pass', anytls_sni: 'tw01.demo.example',
    },
    {
      id: '7', name: '🧪 仅单节点 Naïve', identity: 'nv01', group: '手动节点', type: 6, typeName: 'NaïveProxy', latency: '180', cfgErr: '', shuntSupported: false, unsupportedReason: 'NaïveProxy 不支持作为 Xray 分流出站',
      mode: '2', server: 'nv01.demo.example', port: '443', naive_prot: 'https', naive_server: 'nv01.demo.example', naive_port: '443', naive_user: 'demo', naive_pass: 'demo-naive-pass',
    },
  ];

  const presets = snapshot(REAL_PRESET_CATALOG);

  const lanDevices = [
    { name: 'sadogsione17pro', customName: '', hostname: 'sadogsione17pro', ip: '192.168.3.131', mac: 'A4:C3:F0:77:11:22', online: true, isStatic: false, source: 'lan' },
    { name: '客厅 Apple TV', customName: '客厅 Apple TV', hostname: 'Apple-TV', ip: '192.168.3.22', mac: 'A4:83:E7:11:22:33', online: true, isStatic: true, source: 'lan' },
    { name: '书房主力 PC', customName: '书房主力 PC', hostname: 'DESKTOP-MAIN', ip: '192.168.3.10', mac: 'D8:BB:C1:44:55:66', online: true, isStatic: true, source: 'lan' },
    { name: '群晖 NAS', customName: '群晖 NAS', hostname: 'DS923plus', ip: '192.168.3.88', mac: '00:11:32:77:88:99', online: true, isStatic: true, source: 'lan' },
    { name: 'Nintendo Switch', customName: 'Nintendo Switch', hostname: 'Nintendo', ip: '192.168.3.55', mac: '98:B6:E9:AA:BB:CC', online: false, isStatic: true, source: 'lan' },
    { name: '小米扫地机器人', customName: '小米扫地机器人', hostname: 'roborock-s8', ip: '192.168.3.120', mac: '64:90:C1:DD:EE:FF', online: true, isStatic: false, source: 'lan' },
    { name: '卧室 MacBook Pro', customName: '卧室 MacBook Pro', hostname: 'MacBook-Pro', ip: '', mac: 'BC:D0:74:33:44:55', online: false, isStatic: false, source: 'lan' },
  ];

  const tailscalePeers = [
    { name: 'iphone-17-pro', ip: '100.70.172.84', online: true, os: 'iOS', source: 'tailscale' },
    { name: 'macbook-pro-m4', ip: '100.70.172.92', online: true, os: 'macOS', source: 'tailscale' },
    { name: 'ipad-pro', ip: '100.70.172.105', online: false, os: 'iOS', source: 'tailscale' },
    { name: 'windows-office', ip: '100.70.172.118', online: true, os: 'windows', source: 'tailscale' },
  ];

  const presetMeta = {
    date: '2026-12-22',
    items: {
      ai: { label: 'AI', description: 'AI 服务合集（含 OpenAI / Claude / Gemini / xAI / Perplexity / Cursor / Copilot / Apple Intelligence）', policy: 'proxy', siteCount: 242, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/category-ai-!cn'] },
      openai: { label: 'OpenAI', description: 'OpenAI / ChatGPT 域名集合', policy: 'proxy', siteCount: 38, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/openai'] },
      claude: { label: 'Claude', description: 'Anthropic / Claude / Claude Code 域名集合', policy: 'proxy', siteCount: 16, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/anthropic'] },
      gemini: { label: 'Gemini', description: 'Google Gemini / DeepMind / AI Studio / NotebookLM 域名集合', policy: 'proxy', siteCount: 24, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/google-gemini'] },
      github: { label: 'GitHub', description: 'GitHub 代码托管、Raw、Release 与容器镜像域名', policy: 'proxy', siteCount: 47, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/github'] },
      media: { label: '媒体合集', description: '海外主流流媒体合集（Netflix / Disney+ / YouTube / Spotify / HBO / TikTok 等）', policy: 'proxy', siteCount: 518, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/category-entertainment'] },
      youtube: { label: 'YouTube', description: 'YouTube 视频播放与静态资源域名', policy: 'proxy', siteCount: 52, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/youtube'] },
      netflix: { label: 'Netflix', description: 'Netflix 域名与官方 CDN IP 段', policy: 'proxy', siteCount: 34, ipCount: 186, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/netflix', 'https://github.com/Loyalsoldier/geoip'] },
      disney: { label: 'Disney+', description: 'Disney+ 流媒体相关域名', policy: 'proxy', siteCount: 29, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/disney'] },
      spotify: { label: 'Spotify', description: 'Spotify 音乐流媒体相关域名', policy: 'proxy', siteCount: 23, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/spotify'] },
      tiktok: { label: 'TikTok', description: 'TikTok 国际版短视频域名', policy: 'proxy', siteCount: 64, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/tiktok'] },
      telegram: { label: 'Telegram', description: 'Telegram 官方域名及全部数据中心 CIDR IP 段', policy: 'proxy', siteCount: 19, ipCount: 12, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/telegram', 'https://core.telegram.org/resources/cidr.txt'] },
      twitter: { label: 'Twitter/X', description: 'Twitter / X 域名及官方 IP 段', policy: 'proxy', siteCount: 27, ipCount: 42, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/twitter'] },
      discord: { label: 'Discord', description: 'Discord 聊天与语音服务器域名及 IP 段', policy: 'proxy', siteCount: 31, ipCount: 18, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/discord'] },
      google: { label: 'Google', description: 'Google 搜索、Gmail、Cloud、Workspace 等主域名集', policy: 'proxy', siteCount: 412, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/google'] },
      cryptocurrency: { label: '加密货币', description: 'Binance / OKX / Coinbase / Bybit 等交易所与 Web3 域名', policy: 'proxy', siteCount: 138, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/category-cryptocurrency'] },
      paypal: { label: 'PayPal', description: 'PayPal 国际支付相关域名', policy: 'proxy', siteCount: 18, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/paypal'] },
      cloudflare: { label: 'Cloudflare', description: 'Cloudflare 自有域名（控制台 / Workers / Pages / R2 / 1.1.1.1 / WARP，不含 CDN IP，不误伤第三方站点）', policy: 'proxy', siteCount: 76, ipCount: 0, sources: ['https://raw.githubusercontent.com/666OS/rules/geo/site/cloudflare.txt'] },
      'cloudflare-cdn': { label: 'Cloudflare CDN（含 IP）', description: 'Cloudflare 域名及全网 CDN IP 段（会匹配所有套 Cloudflare 的第三方网站，请放置于具体站点规则下方）', policy: 'proxy', siteCount: 76, ipCount: 914, sources: ['https://raw.githubusercontent.com/666OS/rules/geo/site/cloudflare.txt', 'https://raw.githubusercontent.com/666OS/rules/geo/ip/cloudflare.txt'] },
      games: { label: '游戏平台', description: 'Steam / Epic / PlayStation / Xbox / Nintendo 商店与联机域名', policy: 'proxy', siteCount: 295, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/category-games'] },
      gfw: { label: 'GFW 扩展', description: 'GFWList 扩展被封锁域名集合', policy: 'proxy', siteCount: 6420, ipCount: 0, sources: ['https://github.com/gfwlist/gfwlist'] },
      proxy: { label: '代理扩展', description: '常见海外社区、技术博客与非大陆域名扩展集', policy: 'proxy', siteCount: 11250, ipCount: 0, sources: ['https://github.com/Loyalsoldier/v2ray-rules-dat'] },
      chnlist: { label: '国内常见', description: '中国大陆常见域名（geosite:cn）+ 大陆与私有 IP 段（geoip:cn / private），适合全局引流下作为国内直连规则', policy: 'direct', siteCount: 72480, ipCount: 8340, sources: ['https://github.com/felixonmars/dnsmasq-china-list', 'https://github.com/misakaio/chnroutes2'] },
      'apple-cn': { label: 'Apple 中国', description: 'Apple 中国大陆 CDN、App Store 与 iCloud 云上贵州直连域名', policy: 'direct', siteCount: 84, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/apple-cn'] },
      'google-cn': { label: 'Google 中国', description: 'Google 中国可用直连域名（如 dl.google.com、google.cn）', policy: 'direct', siteCount: 36, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/google-cn'] },
      'games-cn': { label: '游戏下载直连', description: 'Steam / 暴雪 / 育碧等大陆 CDN 游戏下载加速直连域名', policy: 'direct', siteCount: 62, ipCount: 0, sources: ['https://github.com/v2fly/domain-list-community/blob/master/data/category-games@cn'] },
    },
  };

  const capabilities = {
    ipv6Ready: true,
    ipv6Deferred: false,
    xtMacV4: true,
    xtMacV6: true,
    ipsetV6: true,
    dnsPlan: 'chinadns-ng',
    dnsGroupsUsed: 7,
    dnsGroupsMax: 20,
    arch: 'hnd/aarch64 (模拟预览)',
    isLite: false,
    supportedSidecars: ['AnyTLS', 'TUIC', 'SSR'],
    unsupportedProtocols: ['NaïveProxy'],
  };

  let savedRev = 1;
  let appliedRev = 1;
  let runtimeState = options.initialRuntimeState || 'applied';

  // Only hard-coded demo templates use form defaults. Never fill missing
  // fields on a loaded document or a proposed transaction before validation.
  const defaults = createDefaultProfiles();
  const demoGroups = options.includeDemoGroups === false ? undefined : [
    {
      id: 'grp_us_ai',
      name: '🇺🇸 美国 AI 主备组',
      strategy: 'failover',
      members: [
        { node_id: '3', identity: 'us01', label_snapshot: '🇺🇸 美国 AI 专线' },
        { node_id: '5', identity: 'vps1', label_snapshot: '🛡️ 自建 VPS (洛杉矶)' },
      ],
      selected_member: null,
      probe: { url: 'http://www.gstatic.com/generate_204', interval_sec: 60, timeout_ms: 3000, sampling: 3 },
      fallback_mode: 'first_member',
      fallback_target: null,
    },
    {
      id: 'grp_hk_auto',
      name: '🇭🇰 港台自动优选',
      strategy: 'least_load',
      members: [
        { node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港 BGP 01' },
        { node_id: '6', identity: 'tw01', label_snapshot: '🇹🇼 台湾 动画疯' },
      ],
      selected_member: null,
      probe: { url: 'http://www.gstatic.com/generate_204', interval_sec: 60, timeout_ms: 3000, sampling: 3 },
      fallback_mode: 'first_member',
      fallback_target: null,
    },
    {
      id: 'grp_asia_lb',
      name: '🌏 亚太负载均衡',
      strategy: 'round_robin',
      members: [
        { node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港 BGP 01' },
        { node_id: '2', identity: 'sg01', label_snapshot: '🇸🇬 新加坡 流媒体' },
        { node_id: '4', identity: 'jp02', label_snapshot: '🇯🇵 日本 东京 02' },
      ],
      selected_member: null,
      probe: { url: 'http://www.gstatic.com/generate_204', interval_sec: 60, timeout_ms: 3000, sampling: 3 },
      fallback_mode: 'first_member',
      fallback_target: null,
    },
  ];
  let profiles = normalizeProfiles({
    ...defaults,
    ...(demoGroups ? { node_groups: demoGroups } : {}),
    default_acl_mode: 'follow',
    devices: [
      {
        id: 'kc_iot',
        enabled: true,
        name: 'IoT 零代理直连',
        icon: 'chip',
        members: [
          { id: 'm_iot_1', label: '小米扫地机器人', enabled: true, match_mode: 'mac', ip: '', mac: '64:90:C1:DD:EE:FF', ipv6_mode: 'mac' },
          { id: 'm_iot_2', label: '客厅智能插座', enabled: true, match_mode: 'mac', ip: '', mac: '64:90:C1:DD:EE:11', ipv6_mode: 'mac' },
        ],
        mode: 0,
        gate: { ingress_mode: 'chnroute', ports: 'common', custom_ports: '', udp: false, quic_block: false },
      },
      {
        id: 'kc_switch',
        enabled: true,
        name: 'Nintendo Switch',
        icon: 'game',
        members: [
          { id: 'm_sw_1', label: 'Nintendo Switch', enabled: true, match_mode: 'ip_mac', ip: '192.168.3.55', mac: '98:B6:E9:AA:BB:CC', ipv6_mode: 'mac' },
        ],
        mode: 3,
        gate: { ingress_mode: 'chnroute', ports: 'all', custom_ports: '', udp: true, quic_block: false },
      },
      {
        id: 'xc_phone',
        mode: 7,
        enabled: true,
        name: '主力手机（在家 + 出门）',
        icon: 'phone',
        members: [
          { id: 'm_ph_home', label: 'iPhone 局域网', enabled: true, match_mode: 'ip_mac', ip: '192.168.3.131', mac: 'A4:C3:F0:77:11:22', ipv6_mode: 'mac' },
          { id: 'm_ph_ts', label: 'iPhone Tailscale', enabled: true, match_mode: 'ip', ip: '100.70.172.84', mac: '', ipv6_mode: 'skip' },
        ],
        port_slot: 3341,
        gate: { ingress_mode: 'chnroute', ports: 'all', custom_ports: '', udp: true, quic_block: true },
        rules: [
          { id: 'r_ph_ai', enabled: true, name: 'AI 服务', match_type: 'preset', preset_id: 'ai', network: 'tcp,udp', port: '', target: demoGroups ? { kind: 'group', group_id: 'grp_us_ai', label_snapshot: '🇺🇸 美国 AI 主备组' } : { kind: 'node', node_id: '3', identity: 'us01', label_snapshot: '🇺🇸 美国 AI 专线' } },
          { id: 'r_ph_yt', enabled: true, name: 'YouTube', match_type: 'preset', preset_id: 'youtube', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港 BGP 01' } },
        ],
        default_target: { kind: 'main' },
        outbound_order: demoGroups ? ['direct', 'block', 'main', 'group:grp_us_ai', 'node:1'] : ['direct', 'block', 'main', 'node:3', 'node:1'],
      },
      {
        id: 'xc_pc',
        mode: 7,
        enabled: true,
        name: '书房主力 PC',
        icon: 'pc',
        members: [
          { id: 'm_pc_1', label: '书房主力 PC', enabled: true, match_mode: 'ip_mac', ip: '192.168.3.10', mac: 'D8:BB:C1:44:55:66', ipv6_mode: 'mac' },
        ],
        port_slot: 3342,
        gate: { ingress_mode: 'chnroute', ports: 'all', custom_ports: '', udp: true, quic_block: true },
        rules: [
          { id: 'r_pc_ads', enabled: true, name: '广告拦截', match_type: 'preset', preset_id: 'custom_ads', network: 'tcp,udp', port: '', target: { kind: 'block' } },
          { id: 'r_pc_ai', enabled: true, name: 'AI 服务', match_type: 'preset', preset_id: 'ai', network: 'tcp,udp', port: '', target: demoGroups ? { kind: 'group', group_id: 'grp_us_ai', label_snapshot: '🇺🇸 美国 AI 主备组' } : { kind: 'node', node_id: '3', identity: 'us01', label_snapshot: '🇺🇸 美国 AI 专线' } },
          { id: 'r_pc_crypto', enabled: true, name: '加密货币', match_type: 'preset', preset_id: 'cryptocurrency', network: 'tcp', port: '443', target: { kind: 'node', node_id: '4', identity: 'jp02', label_snapshot: '🇯🇵 日本 东京 02' } },
          { id: 'r_pc_yt', enabled: true, name: 'YouTube', match_type: 'preset', preset_id: 'youtube', network: 'tcp,udp', port: '', target: demoGroups ? { kind: 'group', group_id: 'grp_hk_auto', label_snapshot: '🇭🇰 港台自动优选' } : { kind: 'node', node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港 BGP 01' } },
          { id: 'r_pc_bt', enabled: false, name: 'P2P 下载', match_type: 'protocol', protocol: ['bittorrent'], network: 'tcp,udp', port: '', target: { kind: 'direct' } },
        ],
        default_target: { kind: 'node', node_id: '5', identity: 'vps1', label_snapshot: '🛡️ 自建 VPS (洛杉矶)' },
        outbound_order: demoGroups ? ['direct', 'block', 'group:grp_us_ai', 'node:4', 'group:grp_hk_auto', 'node:5'] : ['direct', 'block', 'node:3', 'node:4', 'node:1', 'node:5'],
      },
      {
        id: 'xc_tv',
        mode: 7,
        enabled: true,
        name: '客厅 Apple TV',
        icon: 'tv',
        members: [
          { id: 'm_tv_1', label: '客厅 Apple TV', enabled: true, match_mode: 'mac', ip: '', mac: 'A4:83:E7:11:22:33', ipv6_mode: 'mac' },
        ],
        port_slot: 3343,
        gate: { ingress_mode: 'on_demand', ports: 'all', custom_ports: '', udp: true, quic_block: true },
        rules: [
          { id: 'r_tv_stream', enabled: true, name: '流媒体合集', match_type: 'preset', preset_id: 'media', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '2', identity: 'sg01', label_snapshot: '🇸🇬 新加坡 流媒体' } },
        ],
        default_target: { kind: 'direct' },
        outbound_order: ['direct', 'block', 'node:2'],
      },
      {
        id: 'xc_nas',
        mode: 7,
        enabled: true,
        name: '群晖 NAS',
        icon: 'nas',
        members: [
          { id: 'm_nas_1', label: '群晖 NAS', enabled: true, match_mode: 'ip_mac', ip: '192.168.3.88', mac: '00:11:32:77:88:99', ipv6_mode: 'mac' },
        ],
        port_slot: 3344,
        gate: { ingress_mode: 'chnroute', ports: 'all', custom_ports: '', udp: true, quic_block: false },
        rules: [
          { id: 'r_nas_bt', enabled: true, name: 'BitTorrent', match_type: 'protocol', protocol: ['bittorrent'], network: 'tcp,udp', port: '', target: { kind: 'direct' } },
          { id: 'r_nas_gh', enabled: true, name: 'GitHub', match_type: 'preset', preset_id: 'github', network: 'tcp', port: '443', target: { kind: 'node', node_id: '2', identity: 'sg01', label_snapshot: '🇸🇬 新加坡 流媒体' } },
        ],
        default_target: { kind: 'direct' },
        outbound_order: ['direct', 'block', 'node:2'],
      },
    ].map(createDevice),
    remaining_xray: {
      ...defaults.remaining_xray,
      rules: [
        { id: 'r_rem_ai', enabled: true, name: 'AI 服务', match_type: 'preset', preset_id: 'ai', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '3', identity: 'us01', label_snapshot: '🇺🇸 美国 AI 专线' } },
        { id: 'r_rem_media', enabled: true, name: '媒体合集', match_type: 'preset', preset_id: 'media', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '2', identity: 'sg01', label_snapshot: '🇸🇬 新加坡 流媒体' } },
      ],
      default_target: { kind: 'main' },
      outbound_order: ['direct', 'block', 'main', 'node:3', 'node:2'],
    },
  });

  // A draft must never become the comparison baseline until apply succeeds.
  let appliedProfiles = snapshot(profiles);
  const plans = new Map();
  const receipts = new Map();
  const context = () => ({
    mainMode, proxyIpv6, nodes, currentNode: nodes[0], presets, catalogRev, rulesetRev, limits: DEFAULT_LIMITS,
    slots: options.slots, occupiedPorts: options.occupiedPorts,
    capabilities: { ...capabilities, ipv6Ready: proxyIpv6 },
  });
  let runningContext = snapshot(context());
  // Only the standalone preview opts in. A stress dataset must never replace
  // the user's ordinary preview, even after it is subsequently edited.
  const storageKey = 'fancyss:shunt-preview:v2';
  // The storage key identifies the preview session, not its schema. Read
  // existing v1 envelopes in place; only an explicit successful write upgrades them.
  let storage = options.session || null;
  let recovery = null;
  if (storage) {
    let raw = null;
    try {
      raw = storage.getItem(storageKey);
    } catch {
      storage = null;
    }
    if (raw != null) {
      try {
        const entry = JSON.parse(raw);
        const loaded = readLoadedProfiles(entry);
        if (loaded.error) {
          recovery = { ...entry, ok: false, status: loaded.error, message: loaded.message };
        } else {
          if (Array.isArray(entry.presets)) presets.splice(0,presets.length,...entry.presets);
          profiles = loaded.saved;
          appliedProfiles = loaded.running;
          savedRev = entry.savedRev;
          appliedRev = entry.appliedRev;
          runtimeState = entry.runtimeState;
          mainMode = entry.mainMode ?? mainMode;
          proxyIpv6 = entry.proxyIpv6 ?? proxyIpv6;
          // Earlier demo sessions stored the two scalar flags only. A
          // supplied full snapshot must never be replaced with live data.
          if ('runningContext' in entry) {
            const prev = entry.runningContext;
            if (!runningContextReady(prev)) throw new Error('invalid running snapshot');
            runningContext = snapshot(prev);
          } else {
            runningContext = snapshot({
              ...context(), mainMode: entry.runningMainMode ?? mainMode, proxyIpv6: entry.runningProxyIpv6 ?? proxyIpv6,
            });
          }
        }
      } catch {
        recovery = { ok: false, status: 'corrupted', message: '预览档案无法读取，已保留原始数据。' };
      }
    }
  }
  function persist() {
    if (!storage) return;
    try {
      storage.setItem(storageKey, JSON.stringify({
        ok: true, status: 'ok', schemaVersion: SCHEMA_VERSION, profiles, appliedProfiles, savedRev, appliedRev, runtimeState,
        mainMode, proxyIpv6, runningContext, presets,
      }));
    } catch {
      // Private browsing or quota limits may make storage unavailable.
      storage = null;
    }
  }
  function planAgainstRunning(next) {
    return computeApplyPlan(appliedProfiles, next, {
      ...context(),
      runningMainMode: runningContext.mainMode,
      runningProxyIpv6: runningContext.proxyIpv6,
      runningNodes: runningContext.nodes,
      runningCurrentNode: runningContext.currentNode,
      runningPresets: runningContext.presets,
      runningRulesetRev: runningContext.rulesetRev,
      runningCapabilities: runningContext.capabilities,
      runningSlots: runningContext.slots, runningOccupiedPorts: runningContext.occupiedPorts,
    });
  }
  function remember(map, key, value) {
    map.set(key, value);
    if (map.size > 32) map.delete(map.keys().next().value);
  }
  function evidence() {
    return JSON.stringify([appliedRev, planContextKey(runningContext), planContextKey(context())]);
  }
  function conflict(req) {
    if (recovery) return { ok: false, status: 'failed', message: recovery.message };
    const expected = plans.get(req.planId);
    if (!expected || req.baseRev !== savedRev || expected.baseRev !== savedRev ||
        expected.digest !== req.candidateDigest || expected.body !== JSON.stringify(req.profiles) ||
        expected.context !== evidence()) {
      return { ok: false, conflict: true, status: 'conflict', savedRev, appliedRev, message: '预览或配置版本已过期，请重新核对后再应用。' };
    }
    return null;
  }
  async function executeApply(req) {
    const candidate = req.profiles;
    await delay(sim.applyDelayMs);
    const stale = conflict(req);
    if (stale) return stale;
    if (sim.applyBehavior === 'conflict') {
      return { ok: false, status: 'conflict', savedRev, appliedRev, message: '检测到并发编辑冲突，您的本地修改已保留。' };
    }
    const plan = planAgainstRunning(candidate);
    if (!plan.ok) return { ok: false, status: 'failed', savedRev, appliedRev, message: '预检未通过，未改动运行配置。' };
    if (sim.applyBehavior === 'fail_rollback') {
      runtimeState = 'rolled_back';
      return { ok: false, status: 'failed_rolled_back', tier: plan.tier, appliedRev, savedRev,
        message: '应用失败（模拟 Xray API 拒绝规则），已确认回滚至上一版配置，您的修改已保留' };
    }
    if (sim.applyBehavior === 'fail_rollback_error') {
      runtimeState = 'rollback_failed';
      return { ok: false, status: 'failed_rollback_error', tier: plan.tier, appliedRev, savedRev,
        affectedServices: ['iptables (IPv6)', 'ChinaDNS-NG'],
        message: '应用失败且自动回滚异常，IPv6 防火墙与 DNS 可能处于中间态，请检查日志或重施配置' };
    }
    if (!plan.hasAnyDiff && savedRev === appliedRev) {
      return { ok: true, status: 'noop', tier: 0, savedRev, appliedRev, message: '配置与运行版相同，无需重载。' };
    }
    const nextRev = profileContent(profiles) !== profileContent(candidate) || appliedRev === savedRev ? savedRev + 1 : savedRev;
    if (!Number.isSafeInteger(nextRev)) throw new Error('配置修订号超出范围');
    profiles = normalizeProfiles({ ...candidate, rev: nextRev });
    appliedRev = savedRev = nextRev;
    appliedProfiles = snapshot(profiles);
    runningContext = snapshot(context());
    runtimeState = 'applied';
    persist();
    return {
      ok: true, status: 'applied', tier: plan.tier, savedRev, appliedRev,
      message: plan.tier === 0 ? '展示偏好已保存，Xray 与防火墙未重载（预览模拟）'
        : `已更新预览模拟状态。${plan.tierLabel}，实际执行方式待设备验证。`,
    };
  }

  // Matches real ss_shunt_stats.sh shape (traffic_ready inside summary)
  const nowSec = Math.floor(Date.now() / 1000);
  const stats = {
    ok: 1,
    enabled: 1,
    summary: {
      traffic_ready: 1,
      memory_text: '26.4 MB',
      uptime_text: '3天 14小时',
      total_uplink: 4120000000,
      total_downlink: 52890000000,
      total_traffic: 57010000000,
    },
    stats: {
      direct: { uplink: 9450000000, downlink: 64200000000, total: 73650000000 },
      block: { uplink: 0, downlink: 0, total: 0 },
      proxy1: { uplink: 1280000000, downlink: 19400000000, total: 20680000000 },
      proxy2: { uplink: 640000000, downlink: 22100000000, total: 22740000000 },
      proxy3: { uplink: 920000000, downlink: 4850000000, total: 5770000000 },
      proxy4: { uplink: 310000000, downlink: 1620000000, total: 1930000000 },
      proxy5: { uplink: 970000000, downlink: 4920000000, total: 5890000000 },
      proxy6: { uplink: 140000000, downlink: 1850000000, total: 1990000000 },
    },
    observatory: {
      outbounds: [
        { tag: 'proxy1', alive: true, delay_ms: 42, avg_ms: 44, min_ms: 39, max_ms: 51, dev_ms: 4, all: 3, fail: 0, last_seen: nowSec - 8, last_try: nowSec - 8, last_error: '' },
        { tag: 'proxy2', alive: true, delay_ms: 68, avg_ms: 71, min_ms: 64, max_ms: 82, dev_ms: 6, all: 3, fail: 0, last_seen: nowSec - 8, last_try: nowSec - 8, last_error: '' },
        { tag: 'proxy3', alive: true, delay_ms: 142, avg_ms: 146, min_ms: 138, max_ms: 158, dev_ms: 7, all: 3, fail: 0, last_seen: nowSec - 8, last_try: nowSec - 8, last_error: '' },
        { tag: 'proxy4', alive: true, delay_ms: 89, avg_ms: 93, min_ms: 84, max_ms: 106, dev_ms: 8, all: 3, fail: 0, last_seen: nowSec - 8, last_try: nowSec - 8, last_error: '' },
        { tag: 'proxy5', alive: true, delay_ms: 218, avg_ms: 222, min_ms: 205, max_ms: 244, dev_ms: 14, all: 3, fail: 0, last_seen: nowSec - 8, last_try: nowSec - 8, last_error: '' },
        { tag: 'proxy6', alive: true, delay_ms: 56, avg_ms: 59, min_ms: 52, max_ms: 68, dev_ms: 5, all: 3, fail: 0, last_seen: nowSec - 8, last_try: nowSec - 8, last_error: '' },
      ],
      balancers: {
        bal_grp_us_ai: { override_target: '', principle_targets: ['proxy3'] },
        bal_grp_hk_auto: { override_target: '', principle_targets: ['proxy1'] },
      },
    },
  };
  let statusSettings = {
    bg: false,
    interval: '2',
    furl: 'http://www.google.com/generate_204',
    curl: 'http://connectivitycheck.platform.hicloud.com/generate_204',
  };
  let mockRunningId = String(nodes[0]?.id || '1');
  let mockSelectedId = mockRunningId;
  let mockSelectedMode = String(mainMode);
  let mockEnabled = true;
  let mockLatencyEnabled = true;
  let mockNodeOrder = nodes.map((n) => String(n.id));
  const mockUiPrefs = {
    row: '16',
    nodeCards: true,
    defaultTab: '0',
    defaultNodesTab: false,
    hideServer: false,
    heroTheme: 'globe',
  };
  let mockWebtest = { batchRunning: false, batchStopPending: false, batchGroupKey: '', batchGroupLabel: '', singleRunning: false, singleNodeId: '', finishTs: String(Math.floor(Date.now() / 1000) - 95) };
  let mockWebtestTimer = null;

  const emit = () => listeners.forEach((fn) => fn());
  const delay = (ms) => (ms > 0 ? new Promise((r) => setTimeout(r, ms)) : Promise.resolve());

  function buildMockNodesHostSnapshot() {
    const orderRank = new Map(mockNodeOrder.map((id, idx) => [String(id), idx]));
    const secMap = new Map();
    for (const n of nodes) {
      const grp = String(n.group || '').trim();
      const isSubscribe = Boolean(grp && grp !== '本地节点' && grp !== '手动节点');
      const label = isSubscribe ? grp : '本地节点';
      const identity = (isSubscribe ? 'subscribe:' : 'local:') + label;
      const key = encodeURIComponent(identity);
      if (!secMap.has(key)) {
        secMap.set(key, { key, label, isSubscribe, profileId: isSubscribe ? `mock_sub_${label}` : '', priority: isSubscribe ? 1 : 0, nodes: [] });
      }
      const id = String(n.id);
      const t = Number(n.type);
      const typeLabel = n.typeName || (t === 8 ? 'HY2' : t === 9 ? 'AnyTLS' : t === 11 ? 'Mieru' : t === 6 ? 'Naïve' : t === 7 ? 'TUIC' : t === 10 ? 'Chain' : 'VLESS');
      secMap.get(key).nodes.push({
        id,
        identity: String(n.identity || ''),
        name: String(n.name || `节点 #${id}`),
        type: t,
        typeLabel,
        protoClass: `proto-${String(typeLabel).toLowerCase().replace(/[^a-z0-9]/g, '')}`,
        group: grp,
        server: String(n.server || `node-${id}.demo.example`),
        port: String(n.port || '443'),
        isPureSocks: Boolean(t === 4 && n.xray_prot === 'socks'),
        chainSummary: t === 10
          ? (() => {
              const r = nodes.find((x) => String(x.id) === String(n.chain_relay_id || ''));
              const l = nodes.find((x) => String(x.id) === String(n.chain_landing_id || ''));
              return r && l ? `${r.name} → ${l.name}` : '链式节点';
            })()
          : '',
        chainBroken: null,
        cfgErr: null,
        latency: String(n.latency || ''),
      });
    }
    const sections = [...secMap.values()];
    for (const sec of sections) {
      sec.nodes.sort((a, b) => (orderRank.get(a.id) ?? 9999) - (orderRank.get(b.id) ?? 9999));
    }
    sections.sort((a, b) => a.priority - b.priority);
    return {
      enabled: mockEnabled,
      runningId: mockRunningId,
      selectedId: mockSelectedId,
      latencyEnabled: mockLatencyEnabled,
      webtest: { ...mockWebtest },
      deletingIds: [],
      deleteBusy: false,
      subscribeLinkCount: 2,
      preferCards: mockUiPrefs.nodeCards,
      hideServer: mockUiPrefs.hideServer,
      maxRows: Number(mockUiPrefs.row) || 16,
      sections,
    };
  }

  function runMockLatencyBatch(targetIds, groupKey = '', groupLabel = '') {
    if (mockWebtestTimer) { clearTimeout(mockWebtestTimer); mockWebtestTimer = null; }
    mockWebtest = {
      ...mockWebtest,
      batchRunning: true,
      batchStopPending: false,
      batchGroupKey: groupKey,
      batchGroupLabel: groupLabel,
    };
    const idSet = new Set(targetIds.map(String));
    for (const n of nodes) {
      if (idSet.has(String(n.id))) n.latency = 'testing';
    }
    emit();
    mockWebtestTimer = setTimeout(() => {
      for (const n of nodes) {
        if (!idSet.has(String(n.id))) continue;
        const base = n.id === '1' ? 41 : n.id === '2' ? 66 : n.id === '3' ? 139 : n.id === '4' ? 86 : n.id === '5' ? 214 : 58;
        n.latency = String(Math.max(18, base + Math.floor(Math.random() * 19) - 9));
      }
      mockWebtest = {
        ...mockWebtest,
        batchRunning: false,
        batchStopPending: false,
        batchGroupKey: '',
        batchGroupLabel: '',
        finishTs: String(Math.floor(Date.now() / 1000)),
      };
      mockWebtestTimer = null;
      emit();
    }, 320);
  }

  function buildMockChainCandidates(excludeId = '') {
    const relays = [];
    const landings = [];
    for (const n of nodes) {
      const sid = String(n.id);
      if (excludeId && sid === String(excludeId)) continue;
      const t = Number(n.type);
      if (t === 10 || t === 6) continue;
      const entry = {
        id: sid,
        name: n.name || `节点 #${sid}`,
        type: t,
        typeLabel: n.typeName || PROTOCOL_TABS.find((p) => p.type === t)?.short || `类型 ${t}`,
        group: n.group || '本地节点',
        host: n.server || n.hy2_server || n.anytls_server || n.mieru_server || n.tuic_server || '',
        airportKey: n.group && n.group !== '手动节点' && n.group !== '本地节点' ? `sub:${n.group}` : '',
        airportName: n.group || '',
        isQuicUdp: t === 8 || t === 7 || (t === 11 && String(n.mieru_transport || 'TCP').toUpperCase() === 'UDP'),
      };
      if (!(t === 4 && n.xray_prot === 'socks')) relays.push(entry);
      landings.push(entry);
    }
    return { relays, landings };
  }

  function extractMockHostAndPort(form, type) {
    if (type === 6) return { server: form.naive_server || '', port: form.naive_port || '' };
    if (type === 7) return { server: form.tuic_server || '', port: form.tuic_port || '' };
    if (type === 8) return { server: form.hy2_server || '', port: form.hy2_port || '' };
    if (type === 9) return { server: form.anytls_server || '', port: form.anytls_port || '' };
    if (type === 11) return { server: form.mieru_server || '', port: form.mieru_port || '' };
    if (type === 10) return { server: '', port: '' };
    return { server: form.server || '', port: form.port || '' };
  }

  function deriveMockTypeLabel(form, type) {
    if (type === 4) {
      if (form.xray_prot === 'wireguard' || form.flag === 'wireguard') return 'WireGuard';
      if (form.xray_prot === 'socks' || form.flag === 'socks5') return 'SOCKS5';
      if (form.xray_use_json === '1') return 'Xray-JSON';
      if (form.xray_network_security === 'reality') return 'VLESS-REALITY';
      return 'VLESS';
    }
    if (type === 3) return form.v2ray_use_json === '1' ? 'V2Ray-JSON' : 'VMess';
    return PROTOCOL_TABS.find((p) => p.type === type)?.short || 'Node';
  }

  function buildMockAccountSnapshot() {
    const selId = String(mockSelectedId || mockRunningId || nodes[0]?.id || '');
    const target = nodes.find((x) => String(x.id) === selId) || nodes[0] || null;
    return {
      enabled: mockEnabled,
      runningId: mockRunningId,
      selectedId: selId,
      mode: String(mockSelectedMode || mainMode),
      savedMode: String(mainMode),
      pkgType: capabilities.isLite ? 'lite' : 'full',
      node: target ? snapshot({ ...target, flag: target.flag || typeToProtocolFlag(target.type, target) }) : null,
      cfgErr: null,
      chainCandidates: buildMockChainCandidates(selId),
      nodeDigest: target ? JSON.stringify([target.id, target.name, target.type, target.server, target.port, target.mode]) : '',
    };
  }

  const mockNodesHost = {
    getSnapshot: buildMockNodesHostSnapshot,
    getAccountSnapshot: buildMockAccountSnapshot,
    getNodeEditorData(nodeId) {
      const sid = String(nodeId || '').trim();
      const target = sid ? nodes.find((x) => String(x.id) === sid) : null;
      const isChainRef = sid
        ? nodes.some((x) => Number(x.type) === 10 && (String(x.chain_relay_id || '') === sid || String(x.chain_landing_id || '') === sid))
        : false;
      return {
        pkgType: capabilities.isLite ? 'lite' : 'full',
        isRunning: Boolean(sid && mockEnabled && sid === mockRunningId),
        isChainReferenced: isChainRef,
        node: target ? snapshot({ ...target, flag: target.flag || typeToProtocolFlag(target.type, target) }) : null,
        cfgErr: null,
        chainCandidates: buildMockChainCandidates(sid),
      };
    },
    getNodeQrData(nodeId) {
      const sid = String(nodeId || '').trim();
      const target = sid ? nodes.find((x) => String(x.id) === sid) : null;
      if (!target) return { ok: false, error: '未找到该节点，请刷新页面后重试。' };
      const t = Number(target.type);
      const name = String(target.name || `节点 #${sid}`);
      const typeLabel = target.typeName || PROTOCOL_TABS.find((p) => p.type === t)?.short || `类型 ${t}`;
      const hostStr = target.server || target.hy2_server || target.anytls_server || target.mieru_server || target.tuic_server || `node-${sid}.demo.example`;
      const portStr = target.port || target.hy2_port || target.anytls_port || target.mieru_port || target.tuic_port || '443';
      const remark = encodeURIComponent(name);
      if (t === 10) {
        const r = nodes.find((x) => String(x.id) === String(target.chain_relay_id || ''));
        const l = nodes.find((x) => String(x.id) === String(target.chain_landing_id || ''));
        const summary = r && l ? `${r.name} → ${l.name}` : '中转节点 → 落地节点';
        return {
          ok: true,
          id: sid,
          name,
          typeLabel,
          serverSummary: summary,
          kind: 'chain',
          noticeTitle: '链式代理节点',
          noticeDesc: `${summary}\n链式节点引用本机已有节点，不支持单条二维码分享。`,
        };
      }
      if (t === 4 && target.xray_use_json === '1') {
        const rawText = target.xray_json || JSON.stringify({ protocol: target.xray_prot || 'vless', remark: name }, null, 2);
        return {
          ok: true,
          id: sid,
          name,
          typeLabel,
          serverSummary: `${hostStr}:${portStr}`,
          kind: 'raw_json',
          noticeTitle: '原始 JSON 分享',
          noticeDesc: '此节点包含高级自定义 JSON 配置，暂不支持标准二维码，请复制或导出原始 JSON 分享。',
          rawJsonText: rawText,
          rawJsonFilename: name,
        };
      }
      let uri = '';
      if (t === 8) {
        uri = `hysteria2://demo-auth-token@${hostStr}:${portStr}/?sni=${hostStr}&alpn=h3#${remark}`;
      } else if (t === 9) {
        uri = `anytls://demo-anytls-pass@${hostStr}:${portStr}/?sni=${hostStr}#${remark}`;
      } else if (t === 11) {
        const tr = String(target.mieru_transport || 'TCP').toUpperCase() === 'UDP' ? 'UDP' : 'TCP';
        uri = `mierus://${encodeURIComponent(target.mieru_user || 'demo')}:${encodeURIComponent(target.mieru_pass || 'demo-pass')}@${hostStr}?profile=${remark}&port=${encodeURIComponent(portStr)}&protocol=${tr}#${remark}`;
      } else if (t === 7) {
        uri = `tuic://11111111-2222-3333-4444-555555555555:demo-pass@${hostStr}:${portStr}/?congestion_control=bbr&alpn=h3&sni=${hostStr}#${remark}`;
      } else if (t === 5) {
        uri = `trojan://demo-trojan-pass@${hostStr}:${portStr}?sni=${hostStr}&type=tcp#${remark}`;
      } else if (t === 0) {
        const b64 = typeof btoa === 'function' ? btoa(`aes-256-gcm:demo-ss-pass@${hostStr}:${portStr}`) : Buffer.from(`aes-256-gcm:demo-ss-pass@${hostStr}:${portStr}`).toString('base64');
        uri = `ss://${b64}#${remark}`;
      } else {
        uri = `vless://11111111-2222-3333-4444-555555555555@${hostStr}:${portStr}?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=DemoPublicKey1234567890ABCDEF&sid=6ba85179e30d4fc2&type=tcp&flow=xtls-rprx-vision#${remark}`;
      }
      return {
        ok: true,
        id: sid,
        name,
        typeLabel,
        serverSummary: `${hostStr}:${portStr}`,
        kind: 'uri',
        uri,
      };
    },
    async saveNode(payload) {
      await delay(80);
      const form = snapshot(payload?.form || {});
      if (payload?.wireguardJson) {
        form.xray_use_json = '1';
        form.xray_prot = 'wireguard';
        form.xray_json = payload.wireguardJson;
        if (payload.wireguardServer) form.server = payload.wireguardServer;
        if (payload.wireguardPort) form.port = payload.wireguardPort;
      } else if (payload?.socksJson) {
        form.xray_use_json = '1';
        form.xray_prot = 'socks';
        form.xray_json = payload.socksJson;
      } else if (payload?.xdriveJson) {
        form.xray_use_json = '1';
        form.xray_json = payload.xdriveJson;
      }
      if (payload?.normalizedHy2) {
        form.hy2_port = payload.normalizedHy2.port;
        form.hy2_hop_interval = payload.normalizedHy2.hopInterval;
      }
      if (payload?.normalizedMieru) {
        form.mieru_port = payload.normalizedMieru.port;
        form.mieru_transport = payload.normalizedMieru.transport;
        form.mieru_mux = payload.normalizedMieru.mux;
        form.mieru_handshake = payload.normalizedMieru.handshake;
        form.mieru_mtu = payload.normalizedMieru.mtu;
        form.mieru_tp = payload.normalizedMieru.tp;
      }
      const type = Number.isInteger(Number(payload?.type)) ? Number(payload.type) : Number(protocolFlagToType(form.flag));
      const { server, port } = extractMockHostAndPort(form, type);
      const typeName = deriveMockTypeLabel(form, type);
      const shuntSupported = type !== 6 && !(type === 0 && form.ss_obfs === 'tls');
      const isEdit = Boolean(payload?.isEdit || payload?.mode === 'edit');
      if (isEdit && payload?.nodeId) {
        const sid = String(payload.nodeId);
        const idx = nodes.findIndex((x) => String(x.id) === sid);
        if (idx < 0) return { ok: false, error: `未找到节点 #${sid}` };
        const prev = nodes[idx];
        nodes[idx] = {
          ...prev,
          ...form,
          id: sid,
          type,
          typeName,
          server,
          port,
          shuntSupported,
        };
        emit();
        return { ok: true, nodeId: sid, message: `节点「${form.name || prev.name}」已保存（预览模拟）` };
      }
      const nextNum = nodes.reduce((m, n) => Math.max(m, Number(n.id) || 0), 0) + 1;
      const id = String(nextNum);
      let finalName = sanitizeSingleLineText(form.name || '').trim();
      if (!finalName && type === 10) {
        const r = nodes.find((x) => String(x.id) === String(form.chain_relay_id || ''));
        const l = nodes.find((x) => String(x.id) === String(form.chain_landing_id || ''));
        finalName = r && l ? truncateSingleLineText(`${r.name} → ${l.name}`, 64).trim() : `链式节点 #${id}`;
      }
      nodes.push({
        ...form,
        id,
        identity: `mock_${id}`,
        name: finalName || `新建节点 #${id}`,
        group: form.group || '手动节点',
        type,
        typeName,
        server,
        port,
        latency: '',
        cfgErr: '',
        shuntSupported,
      });
      mockNodeOrder.push(id);
      emit();
      return { ok: true, nodeId: id, message: `已添加节点「${finalName || `新建节点 #${id}`}」（预览模拟）` };
    },
    selectAccountNode(id) {
      mockSelectedId = String(id || '');
      emit();
    },
    selectAccountMode(mode) {
      mockSelectedMode = String(mode || '7');
      emit();
    },
    async applyAccountForm(payload) {
      await delay(100);
      const sid = String(payload?.nodeId || mockSelectedId || '');
      if (sid) {
        mockSelectedId = sid;
        mockRunningId = sid;
      }
      if (payload?.mode) {
        mockSelectedMode = String(payload.mode);
        mainMode = Number(payload.mode);
      }
      if (payload?.formDirty && payload?.form && sid) {
        const idx = nodes.findIndex((x) => String(x.id) === sid);
        if (idx >= 0) {
          const form = snapshot(payload.form);
          if (payload?.wireguardJson) {
            form.xray_use_json = '1';
            form.xray_prot = 'wireguard';
            form.xray_json = payload.wireguardJson;
            if (payload.wireguardServer) form.server = payload.wireguardServer;
            if (payload.wireguardPort) form.port = payload.wireguardPort;
          } else if (payload?.socksJson) {
            form.xray_use_json = '1';
            form.xray_prot = 'socks';
            form.xray_json = payload.socksJson;
          } else if (payload?.xdriveJson) {
            form.xray_use_json = '1';
            form.xray_json = payload.xdriveJson;
          }
          if (payload?.normalizedHy2) {
            form.hy2_port = payload.normalizedHy2.port;
            form.hy2_hop_interval = payload.normalizedHy2.hopInterval;
          }
          if (payload?.normalizedMieru) {
            form.mieru_port = payload.normalizedMieru.port;
            form.mieru_transport = payload.normalizedMieru.transport;
            form.mieru_mux = payload.normalizedMieru.mux;
            form.mieru_handshake = payload.normalizedMieru.handshake;
            form.mieru_mtu = payload.normalizedMieru.mtu;
            form.mieru_tp = payload.normalizedMieru.tp;
          }
          const type = Number.isInteger(Number(payload.type)) ? Number(payload.type) : Number(protocolFlagToType(form.flag));
          const { server, port } = extractMockHostAndPort(form, type);
          nodes[idx] = {
            ...nodes[idx],
            ...form,
            id: sid,
            type,
            typeName: deriveMockTypeLabel(form, type),
            server,
            port,
          };
        }
      }
      mockEnabled = true;
      plans.clear();
      emit();
      return { ok: true, message: '帐号设置已保存并应用（预览模拟）' };
    },
    updateXrayBinary() {
      if (typeof window !== 'undefined' && typeof window.alert === 'function') {
        window.alert('在路由器端将触发 Xray 核心更新流程');
      }
    },
    selectNode(id) {
      mockSelectedId = String(id || '');
      emit();
    },
    applySelected() {
      if (mockSelectedId) mockRunningId = mockSelectedId;
      mockEnabled = true;
      emit();
    },
    cancelSelection() {
      mockSelectedId = mockRunningId;
      emit();
    },
    addNode() {
      const nextNum = nodes.reduce((m, n) => Math.max(m, Number(n.id) || 0), 0) + 1;
      const id = String(nextNum);
      nodes.push({ id, identity: `mock_${id}`, name: `✨ 新建测试节点 #${id}`, type: 4, typeName: 'VLESS', group: '手动节点', server: `new-${id}.demo.example`, port: '443', latency: '64' });
      mockNodeOrder.push(id);
      emit();
    },
    editNode(id) {
      const n = nodes.find((x) => String(x.id) === String(id));
      if (typeof window !== 'undefined' && typeof window.alert === 'function') {
        window.alert(`在路由器端将打开协议编辑弹窗：${n?.name || id}`);
      }
    },
    openQr(id) {
      const n = nodes.find((x) => String(x.id) === String(id));
      if (typeof window !== 'undefined' && typeof window.alert === 'function') {
        window.alert(`在路由器端将弹出分享二维码：${n?.name || id}`);
      }
    },
    deleteNode(id) {
      const sid = String(id || '');
      if (sid === mockRunningId && mockEnabled) return false;
      const idx = nodes.findIndex((x) => String(x.id) === sid);
      if (idx < 0) return false;
      nodes.splice(idx, 1);
      mockNodeOrder = mockNodeOrder.filter((x) => x !== sid);
      if (mockSelectedId === sid) mockSelectedId = mockRunningId;
      emit();
      return true;
    },
    batchDeleteNodes(ids) {
      for (const id of ids || []) mockNodesHost.deleteNode(id);
    },
    saveOrder(order) {
      if (Array.isArray(order) && order.length) mockNodeOrder = order.map(String);
      emit();
    },
    testSingle(id) {
      const sid = String(id || '');
      const n = nodes.find((x) => String(x.id) === sid);
      if (!n) return;
      mockWebtest = { ...mockWebtest, singleRunning: true, singleNodeId: sid };
      n.latency = 'testing';
      emit();
      setTimeout(() => {
        n.latency = String(35 + Math.floor(Math.random() * 140));
        mockWebtest = { ...mockWebtest, singleRunning: false, singleNodeId: '' };
        emit();
      }, 240);
    },
    testGroup(sectionKey) {
      const snap = buildMockNodesHostSnapshot();
      const sec = snap.sections.find((s) => s.key === sectionKey);
      if (!sec) return;
      runMockLatencyBatch(sec.nodes.map((n) => n.id), sec.key, sec.label);
    },
    testAll() {
      runMockLatencyBatch(nodes.map((n) => n.id));
    },
    stopTest() {
      if (mockWebtestTimer) { clearTimeout(mockWebtestTimer); mockWebtestTimer = null; }
      mockWebtest = { ...mockWebtest, batchRunning: false, batchStopPending: false, batchGroupKey: '', batchGroupLabel: '' };
      emit();
    },
    clearLatency() {
      for (const n of nodes) n.latency = '';
      mockWebtest = { ...mockWebtest, finishTs: '' };
      emit();
    },
    openLatencySettings() {
      if (typeof window !== 'undefined' && typeof window.FssUi?.openLatencySettings === 'function') {
        window.FssUi.openLatencySettings();
        return;
      }
      if (typeof window !== 'undefined' && typeof window.alert === 'function') {
        window.alert('在路由器端将打开测速参数设置弹窗');
      }
    },
    toggleLatencyFeature(enable) {
      mockLatencyEnabled = Boolean(enable);
      emit();
    },
    runSubscribe() {
      if (typeof window !== 'undefined' && typeof window.alert === 'function') {
        window.alert('在路由器端将触发订阅更新（并自动同步动态节点分组与联动热重载）');
      }
    },
    syncSectionSubscribe(profileId) {
      if (typeof window !== 'undefined' && typeof window.alert === 'function') {
        window.alert(profileId ? `在路由器端将仅更新本机场订阅（${profileId}）` : '在路由器端将触发全部订阅更新');
      }
    },
    openSubscribeTab() {
      if (typeof window !== 'undefined' && typeof window.__FSS_PREVIEW_SWITCH_TAB__ === 'function') {
        window.__FSS_PREVIEW_SWITCH_TAB__('update');
        return;
      }
      if (typeof window !== 'undefined' && typeof window.alert === 'function') {
        window.alert('在路由器端将跳转至「更新管理 → 节点订阅设置」');
      }
    },
    switchToTab(idx) {
      if (typeof window !== 'undefined' && typeof window.fssSwitchTab === 'function') {
        return window.fssSwitchTab(idx) !== false;
      }
      if (typeof window !== 'undefined' && typeof window.__FSS_PREVIEW_SWITCH_TAB__ === 'function') {
        window.__FSS_PREVIEW_SWITCH_TAB__(Number(idx));
        return true;
      }
      return false;
    },
    switchToNodesTab() {
      if (typeof window !== 'undefined' && typeof window.__FSS_PREVIEW_SWITCH_TAB__ === 'function') {
        window.__FSS_PREVIEW_SWITCH_TAB__('nodes');
      }
    },
    switchToShuntTab() {
      if (typeof window !== 'undefined' && typeof window.__FSS_PREVIEW_SWITCH_TAB__ === 'function') {
        window.__FSS_PREVIEW_SWITCH_TAB__('shunt');
      }
    },
  };

  return {
    bridgeVersion: 2,
    profileSchemaVersion: SCHEMA_VERSION,
    isMock: true,
    sim,
    getSkin: () => skin,
    setSkin(next) {
      skin = next;
      emit();
    },
    getMainMode: () => mainMode,
    setMainMode(next) {
      if (mainMode !== Number(next)) plans.clear();
      mainMode = Number(next);
      mockSelectedMode = String(mainMode);
      emit();
    },
    getProxyIpv6: () => proxyIpv6,
    setProxyIpv6(next) {
      if (proxyIpv6 !== Boolean(next)) plans.clear();
      proxyIpv6 = Boolean(next);
      emit();
    },
    getCapabilities: () => ({ ...capabilities, ipv6Ready: proxyIpv6 }),
    getLimits: () => ({ ...DEFAULT_LIMITS }),
    getCurrentNode: () => nodes.find((n) => String(n.id) === mockRunningId) || nodes[0],
    getNodes: () => nodes,
    nodesHost: mockNodesHost,
    getSlots: () => options.slots,
    getOccupiedPorts: () => options.occupiedPorts,
    getPresets: () => presets,
    async readPreset(baseRev,id) {
      const preset = presets.find(p=>p.id===id && (p.custom || p.customPreset));
      return {ok:!!preset && baseRev===savedRev,preset:preset && snapshot(preset)};
    },
    async savePreset(baseRev,item) {
      if (baseRev!==savedRev) return {ok:false,message:'档案已变化，请重新载入。'};
      const idx=presets.findIndex(p=>p.id===item.id);
      if (idx>=0 && !presets[idx].custom && !presets[idx].customPreset) return {ok:false};
      const row={...snapshot(item),name:item.label,custom:true,group:'定制规则'};
      if (idx<0) presets.push(row); else presets.splice(idx,1,row);
      profiles.rev=++savedRev;
      runtimeState='draft_pending';
      plans.clear(); persist();
      return {ok:true,status:'saved',savedRev,appliedRev};
    },
    async deletePreset(baseRev,id) {
      if (baseRev!==savedRev) return {ok:false};
      const idx=presets.findIndex(p=>p.id===id && (p.custom || p.customPreset));
      if (idx<0 || [profiles,appliedProfiles].some(doc=>[...doc.devices,doc.remaining_xray].some(
        card=>card.rules.some(r=>r.match_type==='preset' && r.preset_id===id)))) return {ok:false,message:'仍有规则引用此集合。'};
      presets.splice(idx,1);
      profiles.rev=++savedRev;
      runtimeState='draft_pending';
      plans.clear();persist();
      return {ok:true,status:'saved',savedRev,appliedRev};
    },
    getRulesetRev: () => rulesetRev,
    getCatalogRev: () => catalogRev,
    getLanDevices: () => lanDevices,
    getTailscalePeers: () => tailscalePeers,
    getPresetMeta: () => presetMeta,
    getTrafficStats: () => stats,
    getStatusSettings: () => ({ ...statusSettings }),
    setStatusSettings(val) {
      if (!val || typeof val !== 'object') return;
      statusSettings = {
        bg: Boolean(val.bg),
        interval: ['1', '2', '3', '4', '5'].includes(String(val.interval || '')) ? String(val.interval) : '2',
        furl: String(val.furl || statusSettings.furl),
        curl: String(val.curl || statusSettings.curl),
      };
    },
    async overrideGroup(groupId, targetTag = '') {
      await delay(sim.applyDelayMs ? Math.min(300, sim.applyDelayMs) : 60);
      const btag = `bal_${groupId}`;
      const existing = stats.observatory.balancers[btag] || { override_target: '', principle_targets: [] };
      stats.observatory.balancers[btag] = {
        ...existing,
        override_target: targetTag || '',
        principle_targets: targetTag ? [targetTag] : (existing.principle_targets?.length ? existing.principle_targets : ['proxy1']),
      };
      const manualGrp = (appliedProfiles?.node_groups || []).find((g) => g.id === groupId && g.strategy === 'manual');
      if (manualGrp && targetTag) {
        const nid = String(targetTag).replace(/^proxy/, '');
        const node = nodes.find((n) => String(n.id) === nid);
        const sel = { node_id: nid, identity: String(node?.identity || ''), label_snapshot: String(node?.name || targetTag) };
        manualGrp.selected_member = { ...sel };
        const draftGrp = (savedProfiles?.node_groups || []).find((g) => g.id === groupId && g.strategy === 'manual');
        if (draftGrp) draftGrp.selected_member = { ...sel };
        return {
          ok: true, status: 'ok', method: 'overrideGroup', groupId, targetTag,
          persisted: true, selectedMember: sel, savedRev, appliedRev,
          observatory: snapshot(stats.observatory),
        };
      }
      return { ok: true, status: 'ok', method: 'overrideGroup', groupId, targetTag, observatory: snapshot(stats.observatory) };
    },
    async probeGroups() {
      await delay(sim.applyDelayMs ? Math.min(400, sim.applyDelayMs) : 180);
      const now = Math.floor(Date.now() / 1000);
      stats.observatory.outbounds = stats.observatory.outbounds.map((o) => {
        if (!o.alive) return { ...o, last_try: now };
        const jitter = Math.floor(Math.random() * 11) - 5;
        const nextDelay = Math.max(12, o.delay_ms + jitter);
        return { ...o, delay_ms: nextDelay, avg_ms: Math.round((o.avg_ms + nextDelay) / 2), last_seen: now, last_try: now };
      });
      return { ok: true, status: 'ok', method: 'probeGroups', observatory: snapshot(stats.observatory) };
    },

    async loadProfiles() {
      if (recovery) return snapshot(recovery);
      if (sim.loadBehavior === 'error') {
        return { ok: false, status: 'error', message: '模拟读取超时：路由器 CGI 未响应（15s）' };
      }
      if (sim.loadBehavior === 'corrupted') {
        return { ok: false, status: 'corrupted', message: 'shunt_profiles.json 校验失败（JSON 语法损坏），已阻止空模板覆盖' };
      }
      if (sim.loadBehavior === 'future_schema') {
        return {
          ok: true,
          status: 'future_schema',
          schemaVersion: SCHEMA_VERSION + 1,
          profiles: { ...snapshot(profiles), version: SCHEMA_VERSION + 1, __futureSchema: true },
          savedRev,
          appliedRev,
          runtimeState,
          message: `检测到较新版本配置（Schema v${SCHEMA_VERSION + 1}），已进入只读保护模式`,
        };
      }
      return {
        ok: true,
        status: 'ok',
        schemaVersion: SCHEMA_VERSION,
        profiles: snapshot(profiles),
        appliedProfiles: snapshot(appliedProfiles),
        runningContext: snapshot(runningContext),
        catalogRev, rulesetRev,
        savedRev,
        appliedRev,
        runtimeState,
      };
    },

    async planChanges({ baseRev, profiles: candidate }) {
      if (recovery) return { ok: false, message: recovery.message };
      if (candidate?.version !== SCHEMA_VERSION) throw new Error('请先将档案迁移至统一设备配置。');
      if (baseRev !== savedRev) return { ok: false, conflict: true, message: '配置版本已变化，请重新载入。' };
      const plan = planAgainstRunning(candidate);
      const contextKey = evidence();
      const digest = previewToken('candidate', [baseRev, contextKey, appliedProfiles, candidate]);
      if (plan.ok || plan.canSaveDraft) {
        remember(plans, plan.planId, { body: JSON.stringify(candidate), context: contextKey, baseRev, digest });
      }
      return { ...plan, baseRev, appliedRev, catalogRev, rulesetRev, candidateDigest: digest };
    },

    async saveProfiles(request) {
      const req = snapshot(request);
      await delay(sim.applyDelayMs);
      const stale = conflict(req);
      if (stale) return stale;
      const plan = planAgainstRunning(req.profiles);
      if (!plan.ok && !plan.canSaveDraft) return { ok: false, message: '配置存在校验错误，已阻止保存' };
      if (!Number.isSafeInteger(savedRev + 1)) throw new Error('配置修订号超出范围');
      const prevSaved = snapshot(profiles);
      profiles = normalizeProfiles({ ...req.profiles, rev: savedRev + 1 });
      savedRev = profiles.rev;
      let appliedMainSynced = false;
      if (runtimeState === 'disabled' && appliedProfiles) {
        const mtChanged = JSON.stringify(profiles.main_target || null) !== JSON.stringify(prevSaved.main_target || null);
        const ngChanged = JSON.stringify(profiles.node_groups || []) !== JSON.stringify(prevSaved.node_groups || []);
        const rulesUnchanged =
          JSON.stringify(profiles.devices || []) === JSON.stringify(prevSaved.devices || []) &&
          JSON.stringify(profiles.remaining_xray || {}) === JSON.stringify(prevSaved.remaining_xray || {});
        const differsApplied =
          JSON.stringify(profiles.main_target || null) !== JSON.stringify(appliedProfiles.main_target || null) ||
          JSON.stringify(profiles.node_groups || []) !== JSON.stringify(appliedProfiles.node_groups || []);
        if (mtChanged || ngChanged || (rulesUnchanged && differsApplied)) {
          const nextApplied = snapshot(appliedProfiles);
          const newGroups = snapshot(profiles.node_groups || []);
          const newIds = new Set(newGroups.map((g) => g.id));
          const apRefs = new Set();
          const collectRef = (t) => { if (t?.kind === 'group' && t.group_id) apRefs.add(t.group_id); };
          collectRef(nextApplied.remaining_xray?.default_target);
          (nextApplied.remaining_xray?.rules || []).forEach((r) => collectRef(r?.target));
          (nextApplied.devices || []).forEach((d) => {
            collectRef(d?.default_target);
            (d?.rules || []).forEach((r) => collectRef(r?.target));
          });
          const keptOld = (nextApplied.node_groups || []).filter((g) => apRefs.has(g.id) && !newIds.has(g.id));
          nextApplied.node_groups = [...newGroups, ...keptOld];
          if (profiles.main_target?.kind === 'group') nextApplied.main_target = snapshot(profiles.main_target);
          else delete nextApplied.main_target;
          const apCheck = planAgainstRunning(nextApplied);
          if (apCheck.ok) {
            appliedProfiles = nextApplied;
            appliedMainSynced = true;
            const stripRev = (p) => { const c = snapshot(p); delete c.rev; delete c.updated_at; return JSON.stringify(c); };
            if (stripRev(profiles) === stripRev(appliedProfiles)) {
              savedRev += 1;
              appliedRev = savedRev;
              profiles.rev = savedRev;
              appliedProfiles.rev = appliedRev;
            }
          }
        }
      } else {
        runtimeState = 'draft_pending';
      }
      persist();
      return {
        ok: true, status: 'saved', savedRev, appliedRev,
        ...(appliedMainSynced ? { appliedMainSynced: true } : {}),
        requestId: req.requestId, candidateDigest: req.candidateDigest, planId: req.planId, baseRev: req.baseRev,
        message: appliedMainSynced
          ? '主出口与虚拟节点设置已保存，启用插件后将直接生效。'
          : `草稿已暂存（修订 #${savedRev}，${storage ? '刷新本页可继续编辑' : '仅保留在本次预览内存中'}）`,
      };
    },

    async discardDraft({ baseRev }) {
      if (recovery) return { ok: false, message: recovery.message };
      if (baseRev !== savedRev) return { ok: false, conflict: true, message: '草稿有更新，请重新载入。' };
      if (!Number.isSafeInteger(savedRev + 1)) throw new Error('配置修订号超出范围');
      // Preserve monotonic revisions so stale tabs cannot overwrite the next draft.
      savedRev += 1;
      appliedRev = savedRev;
      profiles = { ...snapshot(appliedProfiles), rev: savedRev };
      presets.splice(0,presets.length,...snapshot(runningContext.presets));
      appliedProfiles = snapshot(profiles);
      runtimeState = 'applied';
      persist();
      return { ok: true, savedRev, appliedRev };
    },

    async applyChanges(req) {
      const { requestId, planId, baseRev, candidateDigest } = req;
      if (!requestId) throw new Error('缺少请求编号');
      const prior = receipts.get(requestId);
      const key = JSON.stringify(req);
      if (prior) {
        if (prior.key !== key) throw new Error('同一请求编号不能提交不同候选');
        return prior.promise;
      }
      const entry = { key };
      entry.promise = executeApply(snapshot(req)).then(result => {
        entry.result = { ...result, requestId, planId, baseRev, candidateDigest };
        return snapshot(entry.result);
      });
      remember(receipts, requestId, entry);
      return entry.promise;
    },

    async getApplyStatus(requestId) {
      const result = receipts.get(requestId)?.result;
      return result ? { done: true, result: snapshot(result) } : { done: false };
    },

    async queryReferences(q) {
      return queryEntityReferences(profiles, q, nodes, nodes[0], mainMode);
    },

    // Stress dataset helper for Chrome & QA pressure testing (long names, many devices, many rules, 120+ nodes)
    loadStressDataset() {
      storage = null;
      recovery = null;
      if (nodes.length < 100) {
        const subNames = ['机场 A · 极速专线', '机场 B · 全球中转', '机场 C · 影音流媒体'];
        const regions = ['🇭🇰 香港', '🇸🇬 新加坡', '🇯🇵 东京', '🇺🇸 洛杉矶', '🇹🇼 台北', '🇬🇧 伦敦'];
        const protos = [
          { type: 4, typeName: 'VLESS' },
          { type: 5, typeName: 'Trojan' },
          { type: 8, typeName: 'Hysteria2' },
          { type: 9, typeName: 'AnyTLS' },
          { type: 0, typeName: 'SS' },
        ];
        let nextId = nodes.reduce((m, n) => Math.max(m, Number(n.id) || 0), 0) + 1;
        for (let k = 0; k < 120; k++) {
          const id = String(nextId++);
          const p = protos[k % protos.length];
          const grp = subNames[k % subNames.length];
          const reg = regions[k % regions.length];
          nodes.push({
            id,
            identity: `stress_${id}`,
            name: k === 0 ? `${reg} 超长节点名称压力测试 IEPL-BGP-IPLC-Pro-Max-01` : `${reg} 专线 ${String((k % 40) + 1).padStart(2, '0')}`,
            type: p.type,
            typeName: p.typeName,
            group: grp,
            server: `s${id}.stress.example`,
            port: String(443 + (k % 10)),
            latency: k % 11 === 0 ? 'timeout' : String(28 + ((k * 17) % 240)),
          });
          mockNodeOrder.push(id);
        }
      }
      const devices = [];
      for (let i = 1; i <= 12; i++) {
        devices.push({
          id: `kc_s_${i}`,
          enabled: i % 4 !== 0,
          name: i === 1 ? '超长策略名称测试客厅智能电视机顶盒Pro Max Ultra' : `实验室 IoT 传感器组 #${i}`,
          members: [{
            id: `m_ks_${i}`,
            label: `IoT #${i}`,
            enabled: true,
            match_mode: i % 3 === 0 ? 'ip' : i % 3 === 1 ? 'mac' : 'ip_mac',
            ip: i % 3 === 1 ? '' : `192.168.3.${150 + i}`,
            mac: i % 3 === 0 ? '' : `64:90:C1:AA:00:${String(i).padStart(2, '0')}`,
            ipv6_mode: i % 3 === 0 ? 'skip' : 'mac',
          }],
          mode: i % 2 === 0 ? 0 : 3,
          gate: { ingress_mode: 'chnroute', ports: 'all', udp: i % 2 !== 0, quic_block: i % 2 !== 0 },
        });
      }
      for (let i = 1; i <= 8; i++) {
        const rules = [];
        for (let r = 1; r <= 6; r++) {
          const presetIds = ['ai', 'youtube', 'netflix', 'github', 'cryptocurrency', 'telegram'];
          rules.push({
            id: `r_s_${i}_${r}`,
            enabled: r !== 5,
            name: `${['AI 服务', 'YouTube 4K', 'Netflix 原画', 'GitHub 研发', '备用规则', 'Telegram 通知'][r - 1]}`,
            match_type: 'preset',
            preset_id: presetIds[r - 1],
            network: 'tcp,udp',
            port: r === 4 ? '443' : '',
            target: { kind: 'node', node_id: String(((i + r) % 5) + 1), identity: nodes[((i + r) % 5)].identity },
          });
        }
        devices.push({
          mode: 7,
          id: `xc_s_${i}`,
          enabled: true,
          name: i === 1 ? '研发工作站超长主机别名-MacStudio-M4-Ultra-10GbE' : `精细分流终端组 #${i}`,
          icon: ['pc', 'tv', 'nas', 'phone', 'game'][i % 5],
          members: [{
            id: `m_xs_${i}`,
            label: `终端 #${i}`,
            enabled: true,
            match_mode: i % 2 === 0 ? 'ip_mac' : 'mac',
            ip: i % 2 === 0 ? `192.168.3.${20 + i}` : '',
            mac: `D8:BB:C1:EE:00:${String(i).padStart(2, '0')}`,
            ipv6_mode: 'mac',
          }],
          port_slot: 3340 + i,
          gate: { ingress_mode: i === 2 ? 'on_demand' : 'chnroute', ports: 'all', udp: true, quic_block: true },
          rules,
          default_target: { kind: 'main' },
          outbound_order: ['direct', 'block', 'main'],
        });
      }
      savedRev += 1;
      appliedRev = savedRev;
      runtimeState = 'applied';
      profiles = normalizeProfiles({ ...profiles, rev: savedRev, devices: devices.map(createDevice) });
      appliedProfiles = snapshot(profiles);
      runningContext = snapshot(context());
      emit();
      return snapshot(profiles);
    },

    loadEmptyDataset() {
      nodes.length = 0;
      mockNodeOrder = [];
      mockRunningId = '';
      mockSelectedId = '';
      mockEnabled = false;
      emit();
      return snapshot(profiles);
    },

    onUpdate(cb) {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    openNodeEditor(nodeId) {
      alert(`在路由器端将跳转编辑节点 #${nodeId}`);
    },

    pagesHost: (() => {
      const mockWanDns = { '1': '202.96.134.133', '2': '202.96.128.86', v6_1: '240e:1f:1::1', v6_2: '' };
      const mockChinaDnsData = {
        '阿里公共DNS': [
          { addr: '223.5.5.5', net: 'ipv4', type: 3 },
          { addr: '223.6.6.6', net: 'ipv4', type: 3 },
          { addr: 'dns.alidns.com@223.5.5.5', net: 'ipv4', type: 4 },
        ],
        'DNSPod DNS': [
          { addr: '119.29.29.29', net: 'ipv4', type: 1 },
          { addr: '119.28.28.28', net: 'ipv4', type: 3 },
          { addr: 'dot.pub@120.53.53.53', net: 'ipv4', type: 4 },
        ],
        '114 DNS': [
          { addr: '114.114.114.114', net: 'ipv4', type: 3, description: '纯净版' },
        ],
        '字节跳动DNS': [
          { addr: '180.184.1.1', net: 'ipv4', type: 3 },
        ],
      };
      const mockTrustDnsData = {
        'Google DNS': [
          { addr: '8.8.8.8', net: 'ipv4', type: 3 },
          { addr: '8.8.4.4', net: 'ipv4', type: 3 },
          { addr: 'dns.google.com@8.8.8.8', net: 'ipv4', type: 4 },
          { addr: 'dns.google.com@8.8.4.4', net: 'ipv4', type: 4 },
        ],
        'Cloudflare DNS': [
          { addr: '1.1.1.1', net: 'ipv4', type: 3 },
          { addr: '1.0.0.1', net: 'ipv4', type: 3 },
          { addr: 'one.one.one.one@1.1.1.1', net: 'ipv4', type: 4 },
        ],
        Quad9: [
          { addr: '9.9.9.9', net: 'ipv4', type: 3 },
          { addr: 'dns.quad9.net@9.9.9.9', net: 'ipv4', type: 4 },
        ],
      };
      let mockDnsState = {
        enabled: true,
        ipv6ServiceEnabled: true,
        dnsPlan: '1',
        chngStrategy: '3',
        smrtStrategy: '3',
        chinaSlots: [
          { chk: true, typ: 'udp', udpOpt: 'isp_udp_1', udpUsr: '114.114.114.114', tcpOpt: '119.28.28.28', tcpUsr: '114.114.114.114', dotOpt: 'dns.alidns.com@223.5.5.5', dotUsr: 'dot.pub@1.12.12.21' },
          { chk: true, typ: 'tcp', udpOpt: '223.5.5.5', udpUsr: '114.114.115.115', tcpOpt: '223.5.5.5', tcpUsr: '114.114.115.115', dotOpt: 'dns.alidns.com@223.5.5.5', dotUsr: 'dot.pub@1.12.12.21' },
          { chk: true, typ: 'dot', udpOpt: '119.29.29.29', udpUsr: '114.114.115.115', tcpOpt: '119.28.28.28', tcpUsr: '114.114.115.115', dotOpt: 'dns.alidns.com@223.5.5.5', dotUsr: 'dot.pub@1.12.12.21' },
        ],
        trustSlots: [
          { chk: true, typ: 'tcp', udpOpt: '1.1.1.1', udpUsr: '8.8.8.8:53', tcpOpt: '8.8.8.8', tcpUsr: '8.8.8.8:53', dotOpt: 'dns.google.com@8.8.4.4', dotUsr: 'one.one.one.one@1.1.1.1' },
          { chk: true, typ: 'tcp', udpOpt: '1.1.1.1', udpUsr: '8.8.8.8:53', tcpOpt: '1.1.1.1', tcpUsr: '8.8.8.8:53', dotOpt: 'dns.google.com@8.8.4.4', dotUsr: 'one.one.one.one@1.1.1.1' },
          { chk: true, typ: 'dot', udpOpt: '1.1.1.1', udpUsr: '8.8.8.8:53', tcpOpt: '8.8.8.8', tcpUsr: '8.8.8.8:53', dotOpt: 'dns.google.com@8.8.4.4', dotUsr: 'one.one.one.one@1.1.1.1' },
        ],
        blockResov: false,
        dnsHijack: '1',
        digOpt: 'www.google.com',
        digUsr: '',
        customDnsmasq: '# address=/nas.home/192.168.3.88\n',
        smrtChnSelected: [
          { id: 'isp_udp_1', proto: 'udp', provider: '活动 WAN 主用 DNS', kind: 'isp', slot: '1', isp: 1, net: 'ipv4' },
          { id: 'udp_223.5.5.5_53', proto: 'udp', provider: '阿里公共DNS', kind: 'preset', addr: '223.5.5.5', port: 53, net: 'ipv4' },
          { id: 'udp_119.29.29.29_53', proto: 'udp', provider: 'DNSPod DNS', kind: 'preset', addr: '119.29.29.29', port: 53, net: 'ipv4' },
        ],
        smrtGfwSelected: [
          { id: 'tcp_8.8.8.8_53', proto: 'tcp', provider: 'Google DNS', kind: 'preset', addr: '8.8.8.8', port: 53, net: 'ipv4' },
          { id: 'tcp_1.1.1.1_53', proto: 'tcp', provider: 'Cloudflare DNS', kind: 'preset', addr: '1.1.1.1', port: 53, net: 'ipv4' },
        ],
        smrtCustomChn: [
          { id: 'cus_doh_demo1', proto: 'doh', provider: '阿里 DoH', kind: 'custom', url: 'https://dns.alidns.com/dns-query', host: 'dns.alidns.com', host_ip: '223.5.5.5', port: 443, net: 'ipv4' },
        ],
        smrtCustomGfw: [],
        chngCacheCfg: { enable: 1, size: 4096, ttl_min: 0, ttl_max: 600, nodata_ttl: 60, stale: 3600, refresh: 20, persist: 0, verdict_enable: 1, verdict_size: 4096, verdict_persist: 0 },
        chngNocache: 'asuscomm.com',
        smrtCacheCfg: { enable: 1, size: 4096, ttl_min: 0, ttl_max: 600, ttl_reply_max: 60, prefetch: 1, serve_expired: 1, serve_expired_ttl: 3600, serve_expired_reply_ttl: 3, persist: 0, checkpoint: 3600 },
        smrtNocache: 'asuscomm.com',
        airportConflicts: null,
      };
      let mockWblistState = {
        whiteIp: '# 公司内网出口\n114.114.114.114\n',
        whiteDomain: '# 强制直连域名\napple.com\n',
        blackIp: '8.8.8.8\n',
        blackDomain: 'openai.com\nclaude.ai\n',
      };
      const mockRuleSummary = {
        date: '2026-12-22',
        dat: {
          'geosite.dat': { size: 3251480, md5: '8a91ef20c31b4501aa22' },
          'geoip.dat': { size: 412890, md5: '3d0f991a7741b2c0ee11' },
        },
        site: {
          gfw: { total: 6428 }, cn: { total: 58412 }, proxy: { total: 11240 }, ai: { total: 186 },
          openai: { total: 54 }, claude: { total: 22 }, gemini: { total: 38 }, google: { total: 612 },
          youtube: { total: 128 }, netflix: { total: 84 }, disney: { total: 49 }, github: { total: 72 },
          telegram: { total: 36 }, twitter: { total: 42 }, 'apple-cn': { total: 96 }, 'google-cn': { total: 68 },
          'block-list': { total: 415 }, private: { total: 28 }, 'cdn-test': { total: 145 },
        },
        ip: {
          cn: { ipv4: 8620, ipv4_ips: 342891008, ipv6: 2140, total: 10760 },
          private: { ipv4: 18, ipv6: 8, total: 26 },
          cloudflare: { ipv4: 15, ipv6: 7, total: 22 },
          telegram: { ipv4: 11, ipv6: 6, total: 17 },
          netflix: { ipv4: 68, ipv6: 24, total: 92 },
        },
      };
      let mockRuleSchedule = { mode: '1', hour: '4', min: '15', week: '1', day: '1', interPre: '3', interHour: '12', interDay: '3', custom: '5,17' };
      let mockSubProfiles = [
        {
          id: 'mock_sub_1',
          name: 'Nexitally 主订阅',
          url: 'https://sub.example.invalid/api/v1/client/subscribe?token=demo1',
          enabled: true,
          subscribe_mode: '7',
          download_policy: 'auto',
          ua_mode: 'auto',
          ua_preset: 'default',
          ua_custom: '',
          exclude: '官网,流量,到期',
          include: '香港,日本,台湾,新加坡,美国',
          allow_insecure: false,
          force_secure: false,
          hy2_up: '',
          hy2_dl: '',
          hy2_tfo_switch: '2',
          hy2_cg_opt: 'bbr',
          schedule_enabled: true,
          schedule_type: '1',
          schedule_hour: '3',
          schedule_minute: '15',
          node_count: 142,
          last_ok_ts: Math.floor(Date.now() / 1000) - 5400,
          last_error: '',
          last_download_path: 'proxy',
          last_ua_preset: 'mihomo',
        },
        {
          id: 'mock_sub_2',
          name: 'ssLinks 备用机场',
          url: 'https://sub2.example.invalid/link/demo2',
          enabled: true,
          subscribe_mode: '7',
          download_policy: 'direct',
          ua_mode: 'fixed',
          ua_preset: 'v2rayn',
          ua_custom: '',
          exclude: '倍率[3-9]',
          include: '',
          allow_insecure: false,
          force_secure: true,
          hy2_up: '50',
          hy2_dl: '300',
          hy2_tfo_switch: '2',
          hy2_cg_opt: 'bbr',
          schedule_enabled: false,
          schedule_type: '2',
          schedule_week: '6',
          schedule_hour: '4',
          schedule_minute: '0',
          node_count: 68,
          last_ok_ts: Math.floor(Date.now() / 1000) - 86400,
          last_error: '',
          last_download_path: 'direct',
          last_ua_preset: 'v2rayn',
        },
      ];
      let mockCacheEntries = [
        { domain: 'www.baidu.com', qtype: 'A', result: '180.101.50.242', ttl: 412, rcode: 0 },
        { domain: 'www.google.com', qtype: 'A', result: '142.250.196.196', ttl: 265, rcode: 0 },
        { domain: 'api.openai.com', qtype: 'A', result: '104.18.32.47', ttl: 188, rcode: 0 },
        { domain: 'nas.asuscomm.com', qtype: 'A', result: '113.87.160.22', ttl: 24, rcode: 0 },
      ];
      const mockPluginLog = [
        '【20261223 00:15:10】: ======================= 梅林固件 - 【科学上网】 ========================',
        '【20261223 00:15:10】: ------------------------- 重启【科学上网】 -----------------------------',
        '【20261223 00:15:10】: 🟠重启节点：【🇺🇸 USA Los Angeles 02 → hy2_la_self】',
        '【20261223 00:15:10】: 代理模式：Xray分流模式，IPv6代理：关闭，网桥：br0',
        '【20261223 00:15:11】: 生成并校验Xray、防火墙与分流运行配置...',
        '【20261223 00:15:12】: 开启Xray主进程（PID 16873）与chinadns-ng进程（PID 16903）...',
        '【20261223 00:15:13】: 写入iptables规则到nat/mangle/filter表中（IPv4，网桥 br0）...',
        '【20261223 00:15:14】: ✅ DNS解析与代理通道连通性检测通过！',
        '【20261223 00:15:14】: ------------------------ 【科学上网】 启动完毕 ------------------------',
        '【20261223 00:15:14】: Across the Great Wall we can reach every corner in the world!',
      ].join('\n');
      const mockAddonsState = {
        reboot: {
          mode: '1',
          week: '1',
          day: '1',
          interPre: '1',
          interMin: '10',
          interHour: '1',
          interDay: '1',
          custom: '',
          hour: '4',
          min: '30',
        },
        uiPrefs: mockUiPrefs,
        behavior: {
          proxyIpv6: false,
          nodeIpv4Only: false,
          proxyNewb: true,
          noNetCheck: true,
          noChnIpCheck: true,
          noFrnIpCheck: false,
        },
      };
      const mockSubLog = [
        '【20261223 00:08:01】: 开始同步订阅配置【Nexitally 主订阅】...',
        '【20261223 00:08:02】: 使用代理通道下载订阅成功（UA: mihomo，大小 84.2 KB）',
        '【20261223 00:08:03】: 解析到 156 个节点，关键词过滤排除 14 个，入库 142 个节点',
        '【20261223 00:08:03】: 检测到高级分流引用 4 个节点，身份指纹保持一致，无需重启服务',
        '【20261223 00:08:04】: ✅ 订阅同步完成！',
      ].join('\n');

      return {
        getDnsSnapshot: () => snapshot({
          ...mockDnsState,
          wanDns: { ...mockWanDns },
          chinaDnsData: mockChinaDnsData,
          trustDnsData: mockTrustDnsData,
        }),
        refreshWanDns: async () => snapshot(mockWanDns),
        applyDns: async (payload) => {
          mockDnsState = { ...mockDnsState, ...snapshot(payload) };
          await delay(250);
          return { ok: true, message: 'DNS 设置已保存并应用（预览模拟）' };
        },
        saveSmartDnsCustomPools: async (chnPool, gfwPool, chnSel, gfwSel) => {
          mockDnsState.smrtCustomChn = snapshot(chnPool);
          mockDnsState.smrtCustomGfw = snapshot(gfwPool);
          mockDnsState.smrtChnSelected = snapshot(chnSel);
          mockDnsState.smrtGfwSelected = snapshot(gfwSel);
          return { ok: true };
        },
        restartDnsmasq: async () => ({ ok: true, message: '已触发重启 dnsmasq（预览模拟）' }),
        startDnsTest: (type, digOpt, digUsr, onChunk) => {
          const target = digOpt === '99' ? (digUsr || 'example.com') : digOpt;
          const lines = type === 6
            ? [
                `; <<>> DiG 9.18 <<>> @127.0.0.1 ${target}`,
                ';; ANSWER SECTION:',
                `${target}.\t\t245\tIN\tA\t142.250.196.196`,
                ';; Query time: 18 msec',
                ';; SERVER: 127.0.0.1#53(127.0.0.1)',
              ]
            : [
                '1\t180.101.50.242\tmainland_ip!\twww.baidu.com',
                '2\t110.242.68.66\tmainland_ip!\twww.taobao.com',
                '3\t142.250.196.196\toverseas_ip!\twww.google.com',
                '------------------------------------------------------------------------',
                '解析总共耗时：\t1秒',
                '总共解析域名：\t3个\t成功：3个\t大陆：2个\t海外：1个',
              ];
          let idx = 0;
          const timer = setInterval(() => {
            idx++;
            onChunk(lines.slice(0, idx).join('\n'), idx >= lines.length);
            if (idx >= lines.length) clearInterval(timer);
          }, 180);
          return { cancel: () => clearInterval(timer), download: () => alert('预览模式下不下载路由器临时文件') };
        },
        readDnsCache: async (mode) => {
          await delay(180);
          if (mode === 'smartdns') {
            return {
              running: true,
              ip_geo: { '180.101.50.242': 'cn', '142.250.196.196': 'overseas', '104.18.32.47': 'overseas', '113.87.160.22': 'cn' },
              audit_entries: [
                { domain: 'www.baidu.com', qtype: 'A', result: '180.101.50.242', group: 'chn', time_ms: 0, ts: '00:14:22' },
                { domain: 'api.openai.com', qtype: 'A', result: '104.18.32.47', group: 'gfw', time_ms: 28, ts: '00:14:25' },
              ],
              snapshot_entries: [
                { domain: 'www.baidu.com', qtype: 'A', result: '180.101.50.242', ttl: 410, speed: '11.2ms' },
                { domain: 'api.openai.com', qtype: 'A', result: '104.18.32.47', ttl: 195, speed: '42.0ms' },
              ],
            };
          }
          return {
            running: true,
            has_mgr: true,
            ip_geo: { '180.101.50.242': 'cn', '142.250.196.196': 'overseas', '104.18.32.47': 'overseas', '113.87.160.22': 'cn' },
            cache_entries: snapshot(mockCacheEntries),
            verdict_entries: [
              { domain: 'cdn.jsdelivr.net', is_china: false },
              { domain: 'mirrors.tuna.tsinghua.edu.cn', is_china: true },
            ],
          };
        },
        saveDnsCache: async (mode, cfg, nocacheText) => {
          if (mode === 'smartdns') {
            mockDnsState.smrtCacheCfg = snapshot(cfg);
            mockDnsState.smrtNocache = String(nocacheText || '');
          } else {
            mockDnsState.chngCacheCfg = snapshot(cfg);
            mockDnsState.chngNocache = String(nocacheText || '');
          }
          await delay(200);
          return { ok: true, result: 'ok:reloaded', message: '配置已保存并热生效（预览模拟）' };
        },
        actionDnsCache: async (mode, action, arg) => {
          await delay(200);
          if (action === 'flush') mockCacheEntries = [];
          if (action === 'remove' && arg) mockCacheEntries = mockCacheEntries.filter((x) => x.domain !== arg);
          return { ok: true, result: 'ok:reloaded', message: '缓存操作已完成（预览模拟）' };
        },
        getWblistSnapshot: () => snapshot({ enabled: mockEnabled, proxyNewb: true, ...mockWblistState }),
        openWblistTab: () => true,
        applyWblist: async (payload) => {
          mockWblistState = snapshot(payload);
          await delay(220);
          return { ok: true, message: '黑白名单已保存并应用（预览模拟）' };
        },
        getUpdateSnapshot: () => snapshot({
          enabled: mockEnabled,
          pkgType: 'full',
          ruleSummary: mockRuleSummary,
          ruleSchedule: mockRuleSchedule,
          profiles: mockSubProfiles,
        }),
        refreshRuleSummary: async () => snapshot(mockRuleSummary),
        saveRuleSchedule: async (sched) => {
          mockRuleSchedule = snapshot(sched);
          await delay(180);
          return { ok: true, message: '规则定时更新已保存（预览模拟）' };
        },
        updateRulesNow: async () => ({ ok: true, message: '已触发规则手动更新（预览模拟）' }),
        startXrayUpdate: async () => ({ ok: true, message: '已开始更新 Xray 程序（预览模拟）' }),
        loadSubscriptionProfiles: async () => snapshot(mockSubProfiles),
        resolveProfileAirportDnsId: (prof) => (prof && prof.airportDnsId ? String(prof.airportDnsId) : ''),
        loadAirportDns: async () => ({
          ok: true,
          pluginEnabled: mockEnabled,
          dnsPlan: mockDnsState.plan === '2' ? 'smartdns' : 'chinadns-ng',
          items: [
            {
              airportIdentity: 'mock_airport',
              airportLabel: '示例机场',
              profileId: mockSubProfiles[0]?.id || '',
              payloadKind: 'clash-yaml',
              extractor: 'clash.proxy-server-nameserver',
              preferredDnsPlan: 'smartdns',
              upstreams: [
                { raw: 'https://dns.example.net:8448/dns-query', proto: 'DoH' },
                { raw: 'quic://doq.example.net:8448', proto: 'DoQ' },
              ],
              policies: [],
              activeNodeDomains: 6,
              active: mockEnabled,
            },
          ],
        }),
        saveSubscriptionProfile: async (profile) => {
          const item = { ...snapshot(profile), id: profile.id || `mock_sub_${Date.now().toString(16).slice(-6)}`, node_count: profile.node_count || 0 };
          const idx = mockSubProfiles.findIndex((p) => p.id === item.id);
          if (idx >= 0) mockSubProfiles[idx] = { ...mockSubProfiles[idx], ...item };
          else mockSubProfiles.push(item);
          await delay(180);
          return { ok: true, item: snapshot(item), items: snapshot(mockSubProfiles) };
        },
        deleteSubscriptionProfile: async (id) => {
          mockSubProfiles = mockSubProfiles.filter((p) => p.id !== id);
          await delay(180);
          return { ok: true, items: snapshot(mockSubProfiles) };
        },
        runSubscriptionTask: async ({ action, profileId, title, onLog, onDone }) => {
          const lines = [
            `正在执行：${title || `订阅操作 #${action}`}${profileId ? ` (${profileId})` : ''}`,
            '正在拉取并解析节点列表…',
            '正在校验高级分流与节点分组引用…',
            '✅ 任务已完成（预览模拟）',
          ];
          for (let i = 0; i < lines.length; i++) {
            await delay(220);
            onLog?.(lines.slice(0, i + 1).join('\n'), i === lines.length - 1 ? '任务已完成' : '任务运行中...');
          }
          onDone?.(true);
          return { ok: true };
        },
        loadLog: (view, { onReplace, onDone }) => {
          const map = {
            plugin: mockPluginLog,
            subscribe: mockSubLog,
            xray: '2026/12/27 12:35:01.102 [Info] app/proxyman/inbound: connection received from 192.168.3.11:51244\n2026/12/27 12:35:01.108 [Info] proxy/freedom: accepted tcp:api.openai.com:443 [in_main -> proxy12]\n2026/12/27 12:35:02.410 [Warning] core: outbound proxy8 timeout, balancer bal_grp_hk_auto selected proxy1',
            chinadns: '2026-12-27 12:35:01 [I] query: www.baidu.com A -> tag:chn (hit cache, ttl=420s)\n2026-12-27 12:35:02 [I] query: chatgpt.com A -> tag:gfw -> 172.64.155.209 (add ipset: gfwlist)\n2026-12-27 12:35:03 [W] upstream tcp://8.8.8.8#53 retry #1',
            'smartdns-audit': '2026-12-27 12:35:01 192.168.3.11 query www.baidu.com, type 1, time 4ms, group chn, result 110.242.68.66\n2026-12-27 12:35:02 192.168.3.11 query github.com, type 1, time 48ms, group gfw, result 20.205.243.166',
            'smartdns-error': '2026-12-27 12:30:10 [ERROR] connect tcp://1.1.1.1:53 timeout',
            vnode: [
              JSON.stringify({ ts: Math.floor(Date.now() / 1000) - 900, bal: 'bal_grp_hk_auto', strat: 'leastload', lvl: 1, ev: 'init', to: 'proxy1', tr: 41, td: 2, tf: 0, ta: 6, ts_s: 45 }),
              JSON.stringify({ ts: Math.floor(Date.now() / 1000) - 420, bal: 'bal_grp_hk_auto', strat: 'leastload', lvl: 1, ev: 'fast_yield', sub: 'c1', from: 'proxy1', to: 'proxy2', cnt: 3, lim: 3, tr: 44, td: 3, tf: 0, ta: 6, ts_s: 50 }),
              JSON.stringify({ ts: Math.floor(Date.now() / 1000) - 180, bal: 'bal_grp_hk_auto', strat: 'leastload', lvl: 2, ev: 'compete_cooldown', from: 'proxy2', to: 'proxy2', cand: 'proxy3', fr: 52, fd: 4, ff: 0, fa: 6, fs: 60, tr: 36, td: 2, tf: 0, ta: 6, ts_s: 40, tol: 30, rem: 112 }),
              JSON.stringify({ ts: Math.floor(Date.now() / 1000) - 45, bal: 'bal_grp_hk_auto', strat: 'leastload', lvl: 1, ev: 'compete', from: 'proxy2', to: 'proxy3', fr: 68, fd: 8, ff: 0, fa: 6, fs: 84, tr: 40, td: 3, tf: 0, ta: 6, ts_s: 46, tol: 30 }),
            ].join('\n'),
          };
          const timer = setTimeout(() => {
            onReplace?.(map[view] ?? mockPluginLog);
            onDone?.(true);
          }, 120);
          return () => clearTimeout(timer);
        },
        getRuntimeLogStatus: async () => ({
          plugin_enabled: mockEnabled,
          core: 'xray',
          xray_available: mockEnabled,
          xray_vnode_capable: true,
          xray_caps: 'fancyss-vnode:v2',
          xray_ver: '26.11.9',
          dns_engine: mockDnsState.plan === '2' ? 'smartdns' : 'chinadns',
          max_bytes: 262144,
          xray: { enabled: false, level: 'info', remaining_sec: 0, size_bytes: 0 },
          chinadns: { enabled: false, remaining_sec: 0, size_bytes: 0 },
          smartdns: { available: mockEnabled && mockDnsState.plan === '2', audit_bytes: 4096, error_bytes: 512 },
          vnode: { mode: 1, size_bytes: 640, max_bytes: 131072 },
        }),
        enableRuntimeLog: async () => ({ ok: true }),
        disableRuntimeLog: async () => ({ ok: true }),
        clearRuntimeLog: async () => ({ ok: true }),
        setVNodeLogMode: async () => ({ ok: true }),
        getAddonsSnapshot: () => snapshot({
          enabled: mockEnabled,
          mode: String(mainMode || 7),
          routerDomains: mockAddonsState.routerDomains || '',
          sniffExclude: mockAddonsState.sniffExclude || '',
          savedSniffOverride: mockAddonsState.behavior?.sniffOverride !== false,
          lanIp: '192.168.50.1',
          localSocks: mockAddonsState.localSocks || {
            enabled: false,
            port: '10808',
            scope: 'lan',
            mode: 'proxy',
            user: '',
            pass: '',
            activePort: '',
          },
          reboot: mockAddonsState.reboot,
          uiPrefs: mockAddonsState.uiPrefs,
          behavior: { routerProxy: true, sniffOverride: true, proxyProbeMode: '0', ...mockAddonsState.behavior, proxyIpv6 },
        }),
        exportBackup: async (kind) => {
          await delay(140);
          return { ok: true, message: kind === 'legacy' ? '已触发旧版兼容配置 (.sh) 导出（预览模拟）' : '已触发新版本 JSON 配置导出（预览模拟）' };
        },
        packPlugin: async () => {
          await delay(140);
          return { ok: true, message: '已触发插件离线打包（预览模拟）' };
        },
        restoreBackupFile: async (file, kind) => {
          await delay(200);
          return { ok: true, message: `已上传 ${file?.name || 'backup'}（${kind === 'sh' ? '旧版 SH' : '新版 JSON'}）并触发恢复（预览模拟）` };
        },
        resetAllConfig: async () => {
          await delay(160);
          return { ok: true, message: '已触发清空配置任务（预览模拟，未破坏演示数据）' };
        },
        saveRebootCron: async (sched) => {
          mockAddonsState.reboot = snapshot(sched);
          await delay(160);
          return { ok: true, message: '插件定时重启设置已保存（预览模拟）' };
        },
        saveAddonsUiPref: async (dbusKey, val) => {
          if (dbusKey === 'ss_basic_row') mockUiPrefs.row = String(val || '16');
          if (dbusKey === 'ss_basic_node_cards') mockUiPrefs.nodeCards = String(val) === '1';
          if (dbusKey === 'ss_basic_tablet') {
            const norm = ['1', '6'].includes(String(val)) ? String(val) : '0';
            mockUiPrefs.defaultTab = norm;
            mockUiPrefs.defaultNodesTab = norm === '1';
          }
          if (dbusKey === 'ss_basic_noserver') mockUiPrefs.hideServer = String(val) === '1';
          if (dbusKey === 'ss_basic_hero_theme') {
            const nextTheme = val === 'radar' || val === 'none' ? val : 'globe';
            mockUiPrefs.heroTheme = nextTheme;
            if (typeof window !== 'undefined' && typeof window.__FSS_PREVIEW_SET_HERO_THEME__ === 'function') {
              window.__FSS_PREVIEW_SET_HERO_THEME__(nextTheme);
            }
          }
          await delay(80);
          emit();
          return { ok: true };
        },
        applyAddons: async (beh) => {
          mockAddonsState.behavior = snapshot(beh);
          proxyIpv6 = Boolean(beh?.proxyIpv6);
          await delay(220);
          emit();
          return { ok: true, message: '附加功能配置已保存并应用（预览模拟）' };
        },
        saveRouterProxyDomains: async (text) => {
          mockAddonsState.routerDomains = String(text || '');
          await delay(140);
          emit();
          return { ok: true, result: mockEnabled ? 'ok:reloaded' : 'ok:saved' };
        },
        saveSniffExcludeDomains: async (text) => {
          mockAddonsState.sniffExclude = String(text || '');
          await delay(140);
          emit();
          return {
            ok: true,
            result: mockEnabled && mockAddonsState.behavior?.sniffOverride !== false ? 'ok:applying' : 'ok:saved',
          };
        },
        saveLocalSocks: async (cfg) => {
          const prev = mockAddonsState.localSocks || { enabled: false };
          mockAddonsState.localSocks = {
            enabled: Boolean(cfg?.enabled),
            port: String(cfg?.port || '10808'),
            scope: cfg?.scope === 'wan' ? 'wan' : 'lan',
            mode: cfg?.mode === 'direct' ? 'direct' : 'proxy',
            user: String(cfg?.user || ''),
            pass: String(cfg?.pass || ''),
            activePort: mockEnabled && cfg?.enabled ? String(cfg?.port || '10808') : '',
          };
          await delay(140);
          emit();
          return {
            ok: true,
            result: mockEnabled && (prev.enabled || cfg?.enabled) ? 'ok:applying' : 'ok:saved',
          };
        },
      };
    })(),
  };
}
