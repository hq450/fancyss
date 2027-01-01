// Pure, DOM-free helpers & validators shared across DNS, Wblist, Update Manager, and Logs Vue tabs.
// 100% aligned with fancyss 3.6.12 backend scripts & legacy Module_shadowsocks.asp rules.

export const SMARTDNS_STORAGE_PREFIX = 'j1:';
export const SMARTDNS_GROUP_LIMIT = 16;
export const SMARTDNS_CUSTOM_LIMIT = 32;
export const SMARTDNS_PROTO_LIST = ['udp', 'tcp', 'dot', 'doh', 'h3', 'doq'];

export const SMARTDNS_PROTO_META = {
  udp: { label: 'UDP', needHostIp: false, phChn: '223.5.5.5 或 192.168.1.2:5353', phGfw: '8.8.8.8 或 1.1.1.1:53', exChn: '223.5.5.5:53', exGfw: '8.8.8.8:53', exHipChn: '', exHipGfw: '' },
  tcp: { label: 'TCP', needHostIp: false, phChn: 'tcp://119.29.29.29:53 或 119.29.29.29', phGfw: 'tcp://1.1.1.1:53 或 8.8.8.8', exChn: 'tcp://119.29.29.29:53', exGfw: 'tcp://1.1.1.1:53', exHipChn: '', exHipGfw: '' },
  dot: { label: 'DoT', needHostIp: true, phChn: 'tls://dns.alidns.com:853 或 dns.alidns.com@223.5.5.5', phGfw: 'tls://dns.google:853 或 one.one.one.one@1.1.1.1', exChn: 'tls://dns.alidns.com:853', exGfw: 'tls://dns.google:853', exHipChn: '223.5.5.5', exHipGfw: '8.8.8.8' },
  doh: { label: 'DoH', needHostIp: true, phChn: 'https://dns.alidns.com/dns-query', phGfw: 'https://dns.google/dns-query', exChn: 'https://dns.alidns.com/dns-query', exGfw: 'https://dns.google/dns-query', exHipChn: '223.5.5.5', exHipGfw: '8.8.8.8' },
  h3: { label: 'H3', needHostIp: true, phChn: 'h3://dns.alidns.com/dns-query', phGfw: 'h3://dns.google/dns-query', exChn: 'h3://dns.alidns.com/dns-query', exGfw: 'h3://dns.google/dns-query', exHipChn: '223.5.5.5', exHipGfw: '8.8.8.8' },
  doq: { label: 'DoQ', needHostIp: true, phChn: 'quic://dns.alidns.com:853', phGfw: 'quic://dns.adguard-dns.com:853', exChn: 'quic://dns.alidns.com:853', exGfw: 'quic://dns.adguard-dns.com:853', exHipChn: '223.5.5.5', exHipGfw: '94.140.14.14' },
};

export const WAN_DNS_SLOTS = [
  { slot: '1', label: '活动 WAN 主用 DNS' },
  { slot: '2', label: '活动 WAN 备用 DNS' },
  { slot: 'v6_1', label: '运营商 IPv6 主用 DNS' },
  { slot: 'v6_2', label: '运营商 IPv6 备用 DNS' },
];

export const DNS_PLAN_OPTIONS = [
  { value: '1', label: 'ChinaDNS-NG', desc: '轻量高性能双路分流，内置响应缓存与分流判决缓存（默认推荐）' },
  { value: '2', label: 'SmartDNS', desc: '多上游并发测速优选，支持 DoH / DoT / DoQ / H3 与精细缓存控制' },
];

export const DNS_STRATEGY_OPTIONS = [
  { value: '1', label: '1：国内优先', desc: '未知域名优先由国内上游解析，命中大陆 IP 即直连，否则回退海外可信上游' },
  { value: '2', label: '2：国外优先', desc: '未知域名优先由海外可信上游解析，最大程度防污染' },
  { value: '3', label: '3：智能判断', desc: '自动结合规则集与双路探测动态判别，兼顾国内 CDN 速度与海外准确性（推荐）' },
];

export const DNS_HIJACK_OPTIONS = [
  { value: '1', label: '劫持到分流 DNS（1053，默认推荐）', desc: '局域网 53 端口直达分流 DNS，省去 dnsmasq 中转，性能最优' },
  { value: '2', label: '劫持到本机 53 端口（兼容 dnsmasq / AdGuard Home）', desc: '先经本机 53 端口（dnsmasq 自定义规则或 AdGuard Home），再转发至 1053 分流' },
  { value: '0', label: '关闭 DNS 重定向', desc: '不劫持局域网 53 端口（适用于独立旁路 AGH / Pi-hole / 内网 AD DNS）' },
];

export const DIG_DOMAIN_GROUPS = [
  {
    label: '国内域名',
    items: ['www.baidu.com', 'www.sina.com.cn', 'www.sohu.com', 'www.163.com', 'www.qq.com', 'www.taobao.com', 'www.jd.com', 'www.bilibili.com', 'www.bing.com'],
  },
  {
    label: '国外域名',
    items: ['www.google.com', 'www.google.com.hk', 'www.youtube.com', 'www.facebook.com', 'www.twitter.com', 'www.wikipedia.org', 'www.instagram.com', 'www.netflix.com', 'www.reddit.com', 'www.github.com'],
  },
  {
    label: '自定义域名',
    items: [{ value: '99', label: '自定义域名' }],
  },
];

export const DNS_TEST_ACTIONS = [
  {
    id: 1,
    label: '测试 CDN',
    logName: 'dns_cdn',
    file: '/_temp/dns_cdn.txt',
    notes: [
      '测试域名来自 dnsmasq-china-list 的 cdn-testlist.txt（经 fancyss 整理）。',
      '解析结果与耗时受当前节点、DNS 方案及缓存影响，仅供参考。',
    ],
  },
  {
    id: 2,
    label: 'Apple China',
    logName: 'dns_cdn_apple',
    file: '/_temp/dns_cdn_apple.txt',
    notes: [
      'Apple China 域名来自 dnsmasq-china-list 的 apple.china.conf。',
      '理想情况下，Apple China 域名应尽可能解析到中国大陆 IP 地址。',
    ],
  },
  {
    id: 3,
    label: 'Google China',
    logName: 'dns_cdn_google',
    file: '/_temp/dns_cdn_google.txt',
    notes: [
      'Google China 域名来自 dnsmasq-china-list 的 google.china.conf。',
      '理想情况下，Google China 域名应尽可能解析到中国大陆 IP 地址。',
    ],
  },
  {
    id: 4,
    label: 'GFWList',
    logName: 'dns_gfwlist',
    file: '/_temp/dns_gfwlist.txt',
    notes: [
      '随机从 rules_ng2/site/gfw.txt 选取 100 个域名进行解析测试。',
      '理想情况下，GFWList 域名应全部解析为海外 IP，无大陆污染 IP。',
    ],
  },
  {
    id: 5,
    label: 'CHNList',
    logName: 'dns_cdn_china',
    file: '/_temp/dns_cdn_china.txt',
    notes: [
      '随机从 chnlist 选取域名测试；部分跨国站点的国内 NS 解析出海外 IP 属正常现象。',
    ],
  },
  {
    id: 6,
    label: 'Dig 解析诊断',
    logName: 'dns_dig_result',
    file: '/_temp/dns_dig_result.txt',
    notes: [
      '首次执行如未安装 dig 程序，路由器会自动下载并安装到 /koolshare/bin 或 /tmp。',
      '每次执行前会自动刷新 dnsmasq 缓存，直接对本机 53 端口做真实解析验证。',
    ],
  },
];

export const SMARTDNS_CACHE_DEFAULTS = {
  enable: 1,
  size: 4096,
  ttl_min: 0,
  ttl_max: 600,
  ttl_reply_max: 60,
  prefetch: 1,
  serve_expired: 1,
  serve_expired_ttl: 3600,
  serve_expired_reply_ttl: 3,
  persist: 0,
  checkpoint: 3600,
};

export const SMARTDNS_CACHE_PRESETS = {
  default: {
    label: '平衡默认',
    desc: '4096 条缓存，最大 TTL 10 分钟、过期宽限 1 小时，兼顾解析速度与 IP 更新及时性。',
    cfg: { ...SMARTDNS_CACHE_DEFAULTS },
  },
  ddns: {
    label: 'DDNS 敏感',
    desc: '关闭乐观过期缓存并将最大 TTL 收紧至 2 分钟，DDNS / 动态 IP 变更后更快感知。',
    cfg: { enable: 1, size: 2048, ttl_min: 0, ttl_max: 120, ttl_reply_max: 30, prefetch: 1, serve_expired: 0, serve_expired_ttl: 60, serve_expired_reply_ttl: 3, persist: 0, checkpoint: 3600 },
  },
  perf: {
    label: '极速性能',
    desc: '8192 条大容量缓存，开启预取与 24 小时过期兜底，最大化 0ms 缓存命中率。',
    cfg: { enable: 1, size: 8192, ttl_min: 60, ttl_max: 3600, ttl_reply_max: 120, prefetch: 1, serve_expired: 1, serve_expired_ttl: 86400, serve_expired_reply_ttl: 3, persist: 0, checkpoint: 3600 },
  },
  off: {
    label: '禁用缓存',
    desc: '关闭 SmartDNS 内存缓存（cache-size 0），每次查询直查上游 DNS，彻底避免旧记录残留。',
    cfg: { enable: 0, size: 0, ttl_min: 0, ttl_max: 600, ttl_reply_max: 60, prefetch: 0, serve_expired: 0, serve_expired_ttl: 3600, serve_expired_reply_ttl: 3, persist: 0, checkpoint: 3600 },
  },
};

export const CHINADNS_CACHE_DEFAULTS = {
  enable: 1,
  size: 4096,
  ttl_min: 0,
  ttl_max: 600,
  nodata_ttl: 60,
  stale: 3600,
  refresh: 20,
  persist: 0,
  verdict_enable: 1,
  verdict_size: 4096,
  verdict_persist: 0,
};

export const CHINADNS_CACHE_PRESETS = {
  default: {
    label: '默认均衡',
    desc: '4096 条缓存、最大 TTL 10 分钟、过期陈旧保留 1 小时、剩余 20% 自动预刷新、开启分流判决缓存。',
    cfg: { ...CHINADNS_CACHE_DEFAULTS },
  },
  ddns: {
    label: 'DDNS 敏感',
    desc: '收紧最大 TTL 至 2 分钟、关闭陈旧过期缓存、不跨重启保留，确保动态域名变更快速生效。',
    cfg: { enable: 1, size: 2048, ttl_min: 0, ttl_max: 120, nodata_ttl: 30, stale: 0, refresh: 20, persist: 0, verdict_enable: 1, verdict_size: 2048, verdict_persist: 0 },
  },
  perf: {
    label: '极致性能',
    desc: '8192 条大容量缓存、最小 TTL 60s / 最大 1 小时、过期保留 1 天并开启跨重启持久化。',
    cfg: { enable: 1, size: 8192, ttl_min: 60, ttl_max: 3600, nodata_ttl: 120, stale: 86400, refresh: 25, persist: 1, verdict_enable: 1, verdict_size: 8192, verdict_persist: 1 },
  },
  off: {
    label: '关闭缓存',
    desc: '彻底关闭响应缓存与分流判决缓存（cache 0），每次请求实时查询上游 DNS。',
    cfg: { enable: 0, size: 0, ttl_min: 0, ttl_max: 0, nodata_ttl: 0, stale: 0, refresh: 0, persist: 0, verdict_enable: 0, verdict_size: 0, verdict_persist: 0 },
  },
};

export const NOCACHE_QUICK_DOMAINS = ['asuscomm.com', 'ddns.net', 'dynv6.net', 'duckdns.org', 'synology.me', '3322.org'];

export const ROUTER_PROXY_BUILTIN_DOMAINS = [
  'adblockplus.org',
  'api.skk.moe',
  'apnic.net',
  'bin.entware.net',
  'captive.apple.com',
  'connectivitycheck.gstatic.com',
  'cp.cloudflare.com',
  'developer.google.cn',
  'dns.google.com',
  'edge.microsoft.com',
  'entware.diversion.ch',
  'entware.net',
  'github.com',
  'github.io',
  'githubusercontent.com',
  'google.com',
  'google.com.hk',
  'google.com.tw',
  'icanhazip.com',
  'ifconfig.me',
  'ip-api.com',
  'ip.sb',
  'ip.skk.moe',
  'ipecho.net',
  'ipinfo.io',
  'raw.githubusercontent.com',
  'us.ip111.cn',
  'www.google.com',
  'www.google.com.hk',
  'www.google.com.tw',
  'www.gstatic.com',
];

export const ROUTER_PROXY_PRESETS = [
  {
    id: 'tailscale_ctrl',
    label: 'Tailscale 协调服务器',
    desc: '仅代理 Tailscale 控制面与登录认证，不影响 UDP 直连打洞',
    domains: ['controlplane.tailscale.com', 'login.tailscale.com', 'log.tailscale.io'],
  },
  {
    id: 'tailscale_all',
    label: 'Tailscale 全域（含 DERP）',
    desc: '连同官方 TCP DERP 中继一起走代理（不影响 UDP P2P 直连）',
    domains: ['tailscale.com', 'tailscale.io'],
  },
  {
    id: 'telegram',
    label: 'Telegram 推送接口',
    desc: '路由器脚本 / 告警插件访问 Telegram Bot API',
    domains: ['api.telegram.org'],
  },
  {
    id: 'cloudflare_api',
    label: 'Cloudflare API',
    desc: '路由器 DDNS / 证书脚本调用 Cloudflare 接口',
    domains: ['api.cloudflare.com'],
  },
  {
    id: 'zerotier',
    label: 'ZeroTier 协调服务',
    desc: '路由器 ZeroTier 客户端拉取控制面配置',
    domains: ['my.zerotier.com'],
  },
  {
    id: 'docker_ghcr',
    label: 'Docker / GHCR 镜像',
    desc: '路由器拉取 GitHub Container Registry 与 Docker Hub 镜像',
    domains: ['ghcr.io', 'registry-1.docker.io'],
  },
  {
    id: 'pkg_py_npm',
    label: 'PyPI / npm 包源',
    desc: 'Entware / 容器环境下载 Python 与 Node 依赖',
    domains: ['pypi.org', 'registry.npmjs.org'],
  },
  {
    id: 'entware_opkg',
    label: 'Entware 官方源',
    desc: 'Entware opkg 官方主源（bin.entware.net）',
    domains: ['bin.entware.net'],
  },
  {
    id: 'openwrt',
    label: 'OpenWrt / Alpine 源',
    desc: '下载 OpenWrt 或 Alpine 软件源安装包',
    domains: ['downloads.openwrt.org', 'dl-cdn.alpinelinux.org'],
  },
];

export function parseRouterProxyDomains(text) {
  const lines = String(text || '').split(/\r?\n/);
  const seen = new Set();
  const list = [];
  for (const raw of lines) {
    let s = raw.replace(/#.*/, '').trim().toLowerCase();
    if (!s) continue;
    s = s.replace(/^[a-z0-9+.-]+:\/\//, '').replace(/[/?#].*$/, '').replace(/:\d+$/, '');
    s = s.replace(/^(?:domain|full):/, '').replace(/^\*\./, '').replace(/^\.+/, '').replace(/\.+$/, '');
    if (/^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/.test(s) && s.split('.').length <= 8 && !seen.has(s)) {
      seen.add(s);
      list.push(s);
    }
  }
  return list;
}

export const SNIFF_EXCLUDE_BUILTIN_DOMAINS = [
  { rule: 'push.apple.com', note: 'Apple APNs 推送' },
  { rule: 'Mijia Cloud', note: '米家智能家居' },
  { rule: 'full:dlg.io.mi.com', note: '米家 IoT 设备' },
  { rule: 'oray.com', note: '花生壳 / 向日葵' },
  { rule: 'sunlogin.net', note: '向日葵远程控制' },
  { rule: 'vivox.com', note: '游戏语音（彩虹六号等）' },
  { rule: 'c2c.wechat.com', note: '微信点对点 / 文件传输' },
  { rule: 'kakao.com', note: 'KakaoTalk LOCO 兜底' },
];

export function parseSniffExcludeDomains(text) {
  const lines = String(text || '').split(/\r?\n/);
  const seen = new Set();
  const list = [];
  for (const raw of lines) {
    const trimmed = String(raw || '').trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    if (/^regexp:/i.test(trimmed)) {
      const body = trimmed.slice(7).trim();
      if (!body) continue;
      const entry = `regexp:${body}`;
      if (!seen.has(entry)) {
        seen.add(entry);
        list.push(entry);
      }
      continue;
    }
    let s = trimmed.replace(/#.*/, '').trim();
    if (!s) continue;
    const prefMatch = s.match(/^(domain|full|keyword):(.*)$/i);
    if (prefMatch) {
      const kind = prefMatch[1].toLowerCase();
      let body = prefMatch[2].trim().toLowerCase();
      if (kind !== 'keyword') {
        body = body.replace(/^(?:\*\.|\+\.)+/, '').replace(/^\.+/, '').replace(/\.+$/, '');
      }
      if (!body) continue;
      const entry = `${kind}:${body}`;
      if (!seen.has(entry)) {
        seen.add(entry);
        list.push(entry);
      }
      continue;
    }
    const stripped = s
      .replace(/^[a-z0-9+.-]+:\/\//i, '')
      .replace(/[/?#].*$/, '')
      .replace(/:\d+$/, '')
      .replace(/^(?:\*\.|\+\.)+/, '')
      .replace(/^\.+/, '')
      .replace(/\.+$/, '')
      .toLowerCase();
    const entry = /^[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?(\.[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?)+$/.test(stripped)
      ? stripped
      : s.toLowerCase();
    if (entry && !seen.has(entry)) {
      seen.add(entry);
      list.push(entry);
    }
  }
  return list;
}

export function clampInt(val, lo, hi, def) {
  const n = parseInt(val, 10);
  if (Number.isNaN(n)) return def;
  return Math.max(lo, Math.min(hi, n));
}

export function normalizeCacheCfg(mode, raw) {
  const obj = raw && typeof raw === 'object' ? raw : {};
  if (mode === 'smartdns') {
    return {
      enable: clampInt(obj.enable, 0, 1, 1),
      size: clampInt(obj.size, 0, 65536, 4096),
      ttl_min: clampInt(obj.ttl_min, 0, 86400, 0),
      ttl_max: clampInt(obj.ttl_max, 0, 604800, 600),
      ttl_reply_max: clampInt(obj.ttl_reply_max, 0, 86400, 60),
      prefetch: clampInt(obj.prefetch, 0, 1, 1),
      serve_expired: clampInt(obj.serve_expired, 0, 1, 1),
      serve_expired_ttl: clampInt(obj.serve_expired_ttl, 0, 604800, 3600),
      serve_expired_reply_ttl: clampInt(obj.serve_expired_reply_ttl, 0, 3600, 3),
      persist: clampInt(obj.persist, 0, 1, 0),
      checkpoint: clampInt(obj.checkpoint, 60, 86400, 3600),
    };
  }
  return {
    enable: clampInt(obj.enable, 0, 1, 1),
    size: clampInt(obj.size, 0, 65536, 4096),
    ttl_min: clampInt(obj.ttl_min, 0, 86400, 0),
    ttl_max: clampInt(obj.ttl_max, 0, 604800, 600),
    nodata_ttl: clampInt(obj.nodata_ttl, 0, 3600, 60),
    stale: clampInt(obj.stale, 0, 604800, 3600),
    refresh: clampInt(obj.refresh, 0, 100, 20),
    persist: clampInt(obj.persist, 0, 1, 0),
    verdict_enable: clampInt(obj.verdict_enable, 0, 1, 1),
    verdict_size: clampInt(obj.verdict_size, 0, 65536, 4096),
    verdict_persist: clampInt(obj.verdict_persist, 0, 1, 0),
  };
}

export function parseNocacheDomains(text, maxLabels = 0) {
  const lines = String(text || '').split(/\r?\n/);
  const seen = new Set();
  const list = [];
  for (const raw of lines) {
    let s = raw.replace(/#.*/, '').trim();
    if (!s) continue;
    s = s.replace(/^\*\./, '').replace(/^\./, '').replace(/\.$/, '').toLowerCase();
    if (/^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/.test(s) && !seen.has(s)) {
      if (maxLabels > 0 && s.split('.').length > maxLabels) continue;
      seen.add(s);
      list.push(s);
    }
  }
  return list;
}

export function detectCachePreset(mode, cfg) {
  const presets = mode === 'smartdns' ? SMARTDNS_CACHE_PRESETS : CHINADNS_CACHE_PRESETS;
  const keys = ['default', 'ddns', 'perf', 'off'];
  for (const k of keys) {
    const p = presets[k].cfg;
    if (k === 'off') {
      if (mode === 'smartdns') {
        if (cfg.enable === 0 || cfg.size === 0) return 'off';
      } else if ((cfg.enable === 0 || cfg.size === 0) && (cfg.verdict_enable === 0 || cfg.verdict_size === 0)) {
        return 'off';
      }
      continue;
    }
    const allMatch = Object.keys(p).every((field) => {
      if (mode === 'smartdns' && (field === 'serve_expired_reply_ttl' || field === 'checkpoint')) return true;
      return Number(cfg[field]) === Number(p[field]);
    });
    if (allMatch) return k;
  }
  return '';
}

export function formatCacheTtl(sec, isChinaDns = false) {
  const n = parseInt(sec, 10);
  if (Number.isNaN(n)) return '-';
  if (n <= 0) {
    if (!isChinaDns) return '已过期';
    const ago = -n;
    if (ago < 60) return `陈旧 -${ago}s`;
    if (ago < 3600) return `陈旧 -${Math.floor(ago / 60)}m`;
    return `陈旧 -${Math.floor(ago / 3600)}h`;
  }
  if (n < 60) return `${n}s`;
  if (n < 3600) return `${Math.floor(n / 60)}m ${n % 60}s`;
  return `${Math.floor(n / 3600)}h ${Math.floor((n % 3600) / 60)}m`;
}

export function formatCacheSummary(mode, cfg, nocacheText) {
  const c = normalizeCacheCfg(mode, cfg);
  const ncCount = parseNocacheDomains(nocacheText, mode === 'chinadns' ? 8 : 0).length;
  if (c.enable === 0 || c.size === 0) {
    if (mode === 'chinadns' && c.verdict_enable === 1 && c.verdict_size > 0) {
      return { off: true, text: '响应缓存已关 · 判决缓存开' };
    }
    return { off: true, text: '缓存已关闭' };
  }
  const parts = ['缓存开启', `${c.size} 条`];
  if (c.ttl_max > 0) parts.push(`最大 TTL ${c.ttl_max}s`);
  if (ncCount > 0) parts.push(`不缓存 ${ncCount} 项`);
  return { off: false, text: parts.join(' · ') };
}

// ---------- SmartDNS Custom Server Parsing & Normalization ----------
export function smartdnsShortHash(str) {
  let h = 2166136261;
  const s = String(str || '');
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h += (h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24);
  }
  return (h >>> 0).toString(16);
}

export function isValidIpv4(addr) {
  const parts = String(addr || '').split('.');
  if (parts.length !== 4) return false;
  for (let i = 0; i < 4; i++) {
    if (!/^(0|[1-9]\d{0,2})$/.test(parts[i])) return false;
    const n = parseInt(parts[i], 10);
    if (Number.isNaN(n) || n < 0 || n > 255) return false;
  }
  return true;
}

export function isValidIpv6(addr) {
  const s = String(addr || '');
  if (!s || s === ':' || !s.includes(':') || s.includes(':::')) return false;
  if (/^:[^:]/.test(s) || /[^:]:$/.test(s)) return false;
  const dcParts = s.split('::');
  if (dcParts.length > 2) return false;
  const parseSide = (side, allowIpv4Tail) => {
    if (!side) return 0;
    const segs = side.split(':');
    let count = 0;
    for (let i = 0; i < segs.length; i++) {
      const seg = segs[i];
      if (!seg) return -1;
      if (seg.includes('.')) {
        if (!allowIpv4Tail || i !== segs.length - 1 || !isValidIpv4(seg)) return -1;
        count += 2;
      } else {
        if (!/^[0-9A-Fa-f]{1,4}$/.test(seg)) return -1;
        count += 1;
      }
    }
    return count;
  };
  if (dcParts.length === 1) return parseSide(dcParts[0], true) === 8;
  const leftCnt = parseSide(dcParts[0], false);
  const rightCnt = parseSide(dcParts[1], true);
  if (leftCnt < 0 || rightCnt < 0) return false;
  return leftCnt + rightCnt <= 7;
}

function smartdnsIsIp(val) {
  return isValidIpv4(val) || isValidIpv6(val);
}

function smartdnsIsHostname(val) {
  if (!val || val.length > 253) return false;
  return /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$/.test(val);
}

function smartdnsSplitHostPort(raw, defaultPort) {
  const s = String(raw || '').trim();
  let host = '';
  let port = defaultPort;
  if (!s) return null;
  if (s.startsWith('[')) {
    const closeIdx = s.indexOf(']');
    if (closeIdx <= 1) return null;
    host = s.substring(1, closeIdx);
    const rest = s.substring(closeIdx + 1);
    if (rest) {
      if (!rest.startsWith(':') || !/^\d{1,5}$/.test(rest.substring(1))) return null;
      port = parseInt(rest.substring(1), 10);
    }
  } else {
    const firstColon = s.indexOf(':');
    const lastColon = s.lastIndexOf(':');
    if (firstColon !== -1 && firstColon === lastColon) {
      host = s.substring(0, lastColon);
      const pStr = s.substring(lastColon + 1);
      if (!/^\d{1,5}$/.test(pStr)) return null;
      port = parseInt(pStr, 10);
    } else {
      host = s;
    }
  }
  if (!host || Number.isNaN(port) || port < 1 || port > 65535) return null;
  return { host, port };
}

export function normalizeSmartDnsItem(item) {
  if (!item || typeof item !== 'object') return null;
  const proto = String(item.proto || '').toLowerCase();
  if (!SMARTDNS_PROTO_LIST.includes(proto)) return null;
  const kind = item.kind === 'isp' ? 'isp' : item.kind === 'custom' ? 'custom' : 'preset';
  const normalized = {
    id: String(item.id || ''),
    proto,
    provider: String(item.provider || ''),
    description: String(item.description || ''),
    kind,
    isp: kind === 'isp' ? 1 : 0,
  };
  if (kind === 'isp') {
    const slot = String(item.slot || '');
    if (!['1', '2', 'v6_1', 'v6_2'].includes(slot)) return null;
    normalized.slot = slot;
    normalized.id = normalized.id || `isp_udp_${slot}`;
    normalized.net = String(item.net || 'ipv4');
    return normalized;
  }
  if (proto === 'dot') {
    normalized.host = String(item.host || '').trim();
    normalized.host_ip = String(item.host_ip || '').trim();
    normalized.port = parseInt(item.port || 853, 10) || 853;
    normalized.net = String(item.net || ((normalized.host_ip || normalized.host).includes(':') ? 'ipv6' : 'ipv4'));
    if (!normalized.host) return null;
    if (kind !== 'custom' && !normalized.host_ip) return null;
    normalized.id = normalized.id || ((kind === 'custom' ? 'cus_dot_' : 'dot_') + (kind === 'custom'
      ? smartdnsShortHash(`${normalized.host}:${normalized.port}@${normalized.host_ip}`)
      : `${normalized.host}_${normalized.host_ip}_${normalized.port}`));
    return normalized;
  }
  if (proto === 'doh' || proto === 'h3') {
    normalized.url = String(item.url || '').trim();
    normalized.host = String(item.host || '').trim();
    normalized.host_ip = String(item.host_ip || '').trim();
    normalized.port = parseInt(item.port || 443, 10) || 443;
    if (!normalized.url) return null;
    if (proto === 'doh' && !/^https:\/\/[A-Za-z0-9._:[\]-]+(\/[A-Za-z0-9._~/?=&%+:@-]*)?$/.test(normalized.url)) return null;
    if (proto === 'h3' && !/^h3:\/\/[A-Za-z0-9._:[\]-]+(\/[A-Za-z0-9._~/?=&%+:@-]*)?$/.test(normalized.url)) return null;
    if (!normalized.host) {
      const um = normalized.url.match(/^[a-z0-9]+:\/\/(?:\[([^\]]+)\]|([^/:?#]+))/i);
      normalized.host = um ? (um[1] || um[2] || '') : '';
    }
    normalized.net = String(item.net || ((normalized.host_ip || normalized.host).includes(':') ? 'ipv6' : 'ipv4'));
    normalized.id = normalized.id || `cus_${proto}_${smartdnsShortHash(`${normalized.url}@${normalized.host_ip}`)}`;
    return normalized;
  }
  if (proto === 'doq') {
    normalized.url = String(item.url || '').trim();
    normalized.host = String(item.host || '').trim();
    normalized.host_ip = String(item.host_ip || '').trim();
    normalized.port = parseInt(item.port || 853, 10) || 853;
    if (!normalized.url && normalized.host) {
      const fmtH = normalized.host.includes(':') ? `[${normalized.host}]` : normalized.host;
      normalized.url = `quic://${fmtH}:${normalized.port}`;
    }
    if (!normalized.url || !/^quic:\/\/[A-Za-z0-9._:[\]-]+(:[0-9]{1,5})?$/.test(normalized.url)) return null;
    if (!normalized.host) {
      const qm = normalized.url.match(/^quic:\/\/(?:\[([^\]]+)\]|([^/:?#]+))(?::(\d+))?$/i);
      if (qm) {
        normalized.host = qm[1] || qm[2] || '';
        if (qm[3]) normalized.port = parseInt(qm[3], 10) || 853;
      }
    }
    normalized.net = String(item.net || ((normalized.host_ip || normalized.host).includes(':') ? 'ipv6' : 'ipv4'));
    normalized.id = normalized.id || `cus_doq_${smartdnsShortHash(`${normalized.url}@${normalized.host_ip}`)}`;
    return normalized;
  }
  normalized.addr = String(item.addr || '').trim();
  normalized.port = parseInt(item.port || 53, 10) || 53;
  normalized.net = String(item.net || (normalized.addr.includes(':') ? 'ipv6' : 'ipv4'));
  if (!normalized.addr) return null;
  normalized.id = normalized.id || ((kind === 'custom' ? 'cus_' : '') + `${proto}_` + (kind === 'custom'
    ? smartdnsShortHash(`${normalized.addr}:${normalized.port}`)
    : `${normalized.addr}_${normalized.port}`));
  return normalized;
}

export function buildSmartDnsPayload(items, limit = SMARTDNS_GROUP_LIMIT) {
  const seen = new Set();
  const payload = [];
  for (const raw of Array.isArray(items) ? items : []) {
    const normalized = normalizeSmartDnsItem(raw);
    if (!normalized || !normalized.id || seen.has(normalized.id)) continue;
    seen.add(normalized.id);
    payload.push(normalized);
    if (payload.length >= limit) break;
  }
  return { version: 1, items: payload };
}

export function formatSmartDnsDisplayAddr(item, wanDnsMap = {}) {
  if (!item) return '';
  if (item.kind === 'isp') {
    return wanDnsMap[String(item.slot)] || item.provider || '运营商 DNS';
  }
  if (item.proto === 'dot') {
    const p = item.port && item.port !== 853 ? `:${item.port}` : '';
    return `tls://${item.host}${p}${item.host_ip ? ` -host-ip ${item.host_ip}` : ''}`;
  }
  if (item.proto === 'doh' || item.proto === 'h3' || item.proto === 'doq') {
    return `${item.url}${item.host_ip ? ` -host-ip ${item.host_ip}` : ''}`;
  }
  const addrText = (item.addr?.includes(':') && item.port && item.port !== 53)
    ? `[${item.addr}]:${item.port}`
    : `${item.addr}${item.port && item.port !== 53 ? `:${item.port}` : ''}`;
  return `${item.proto === 'tcp' ? 'tcp://' : ''}${addrText}`;
}

export function formatSmartDnsBatchLine(item) {
  const base = formatSmartDnsDisplayAddr(item);
  const note = String(item?.provider || '').trim();
  return note ? `${base} # ${note}` : base;
}

export function formatSmartDnsChipLabel(item, wanDnsMap = {}) {
  if (!item) return '';
  if (item.kind === 'isp') {
    return wanDnsMap[String(item.slot)] || item.provider || '运营商 DNS';
  }
  if (item.kind === 'custom' && item.provider) return item.provider;
  if (item.proto === 'dot') {
    const p = item.port && item.port !== 853 ? `:${item.port}` : '';
    return `${item.host}${p}${item.host_ip ? `@${item.host_ip}` : ''}`;
  }
  if (item.proto === 'doh' || item.proto === 'h3' || item.proto === 'doq') {
    return String(item.url || '').replace(/^(?:https|h3|quic):\/\//i, '');
  }
  return `${item.addr}${item.port && item.port !== 53 ? `:${item.port}` : ''}`;
}

export function formatSmartDnsChipTip(item, wanDnsMap = {}) {
  const parts = [];
  const pm = SMARTDNS_PROTO_META[item?.proto];
  if (pm) parts.push(`[${pm.label}]`);
  if (item?.kind === 'custom') parts.push('自定义');
  if (item?.provider) parts.push(item.provider);
  if (item?.description) parts.push(item.description);
  if (item?.kind === 'isp') {
    const ispAddr = wanDnsMap[String(item.slot)];
    if (ispAddr) parts.push(ispAddr);
    parts.push('使用当前 WAN 获取到的运营商 DNS');
  } else {
    parts.push(formatSmartDnsDisplayAddr(item, wanDnsMap));
  }
  return parts.join(' · ');
}

export function parseSmartDnsCustomLine(rawLine, forcedProto, explicitHostIp, explicitName, groupKey) {
  let line = String(rawLine || '').trim();
  let note = String(explicitName || '').trim();
  let hostIp = String(explicitHostIp || '').trim();
  if (!line) return { ok: false, err: '请输入 DNS 服务器地址' };
  if (!note) {
    const hashIdx = line.indexOf('#');
    if (hashIdx > 0) {
      note = line.substring(hashIdx + 1).trim();
      line = line.substring(0, hashIdx).trim();
    }
  }
  let dirProto = '';
  const dirM = line.match(/^(server-tcp|server-tls|server-https|server-quic|server)\s+(.+)$/i);
  if (dirM) {
    const d = dirM[1].toLowerCase();
    line = dirM[2].trim();
    if (d === 'server-tcp') dirProto = 'tcp';
    else if (d === 'server-tls') dirProto = 'dot';
    else if (d === 'server-https') dirProto = /^h3:\/\//i.test(line) ? 'h3' : 'doh';
    else if (d === 'server-quic') dirProto = 'doq';
    else dirProto = 'udp';
  }
  const hipM = line.match(/\s+-host-ip\s+(\S+)/i);
  if (hipM) {
    if (!hostIp) hostIp = hipM[1].trim();
    line = line.replace(/\s+-host-ip\s+\S+/ig, '').trim();
  }
  if (/\s/.test(line)) line = line.split(/\s+/)[0];
  if (!line) return { ok: false, err: 'DNS 地址不能为空' };
  if (/[\s"'`$;\\|&<>#]/.test(line)) return { ok: false, err: '地址中包含非法字符' };

  let proto = String(forcedProto || '').toLowerCase();
  if (!proto) {
    if (dirProto) proto = dirProto;
    else if (/^https:\/\//i.test(line)) proto = 'doh';
    else if (/^h3:\/\//i.test(line)) proto = 'h3';
    else if (/^quic:\/\//i.test(line)) proto = 'doq';
    else if (/^(?:tls|dot):\/\//i.test(line) || line.includes('@')) proto = 'dot';
    else if (/^tcp:\/\//i.test(line)) proto = 'tcp';
    else proto = 'udp';
  }
  if (!SMARTDNS_PROTO_LIST.includes(proto)) return { ok: false, err: `不支持的协议类型：${proto}` };

  if (hostIp) {
    hostIp = hostIp.replace(/^\[|\]$/g, '');
    if (!smartdnsIsIp(hostIp)) return { ok: false, err: '-host-ip 必须是合法的 IPv4 或 IPv6 地址（例如 223.5.5.5）' };
  }

  const warnings = [];
  let item = null;
  if (proto === 'udp' || proto === 'tcp') {
    const stripped = line.replace(/^(?:udp|tcp):\/\//i, '');
    const hp = smartdnsSplitHostPort(stripped, 53);
    if (!hp || !smartdnsIsIp(hp.host)) {
      return { ok: false, err: `${proto.toUpperCase()} 格式应为 IP 或 IP:端口（如 223.5.5.5 或 192.168.1.2:5353）` };
    }
    item = normalizeSmartDnsItem({
      proto,
      kind: 'custom',
      provider: note || (hp.host + (hp.port !== 53 ? `:${hp.port}` : '')),
      description: '',
      addr: hp.host,
      port: hp.port,
      net: hp.host.includes(':') ? 'ipv6' : 'ipv4',
    });
  } else if (proto === 'dot') {
    let dotRaw = line.replace(/^(?:tls|dot):\/\//i, '');
    const atIdx = dotRaw.indexOf('@');
    if (atIdx !== -1) {
      if (!hostIp) hostIp = dotRaw.substring(atIdx + 1).trim().replace(/^\[|\]$/g, '');
      dotRaw = dotRaw.substring(0, atIdx).trim();
      if (hostIp && !smartdnsIsIp(hostIp)) return { ok: false, err: `@ 后的 Bootstrap IP 无效：${hostIp}` };
    }
    const dhp = smartdnsSplitHostPort(dotRaw, 853);
    if (!dhp || (!smartdnsIsIp(dhp.host) && !smartdnsIsHostname(dhp.host))) {
      return { ok: false, err: 'DoT 格式应为 tls://域名[:853] 或 域名@IP（如 tls://dns.alidns.com:853）' };
    }
    if (!smartdnsIsIp(dhp.host) && !hostIp) {
      warnings.push(`未填 -host-ip：SmartDNS 启动时需借助其它 IP 上游解析 ${dhp.host}，建议补充 Bootstrap IP。`);
    }
    item = normalizeSmartDnsItem({
      proto: 'dot',
      kind: 'custom',
      provider: note || dhp.host,
      description: '',
      host: dhp.host,
      port: dhp.port,
      host_ip: hostIp,
    });
  } else if (proto === 'doh' || proto === 'h3') {
    const expectScheme = proto === 'doh' ? 'https://' : 'h3://';
    if (!line.toLowerCase().startsWith(expectScheme)) {
      return { ok: false, err: `${proto === 'doh' ? 'DoH' : 'H3 (DoH3)'} 地址必须以 ${expectScheme} 开头` };
    }
    const urlRe = proto === 'doh'
      ? /^https:\/\/(?:\[([0-9A-Fa-f:.]+)\]|([A-Za-z0-9._-]+))(?::(\d{1,5}))?(\/[A-Za-z0-9._~/?=&%+:@-]*)?$/
      : /^h3:\/\/(?:\[([0-9A-Fa-f:.]+)\]|([A-Za-z0-9._-]+))(?::(\d{1,5}))?(\/[A-Za-z0-9._~/?=&%+:@-]*)?$/;
    const um = line.match(urlRe);
    if (!um) return { ok: false, err: `${proto === 'doh' ? 'DoH' : 'H3'} URL 格式不合法，请检查域名、端口与路径` };
    const uHost = um[1] || um[2] || '';
    const uPort = um[3] ? parseInt(um[3], 10) : 443;
    if (Number.isNaN(uPort) || uPort < 1 || uPort > 65535 || (!smartdnsIsIp(uHost) && !smartdnsIsHostname(uHost))) {
      return { ok: false, err: 'URL 中的主机名或端口无效' };
    }
    if (!smartdnsIsIp(uHost) && !hostIp) {
      warnings.push(`未填 -host-ip：SmartDNS 启动时需借助其它 IP 上游解析 ${uHost}，建议补充 Bootstrap IP。`);
    }
    item = normalizeSmartDnsItem({
      proto,
      kind: 'custom',
      provider: note || uHost,
      description: '',
      url: line,
      host: uHost,
      port: uPort,
      host_ip: hostIp,
    });
  } else if (proto === 'doq') {
    const qRaw = line.replace(/^quic:\/\//i, '');
    if (qRaw.includes('/')) return { ok: false, err: 'DoQ 格式应为 quic://域名[:853]（无需路径）' };
    const qhp = smartdnsSplitHostPort(qRaw, 853);
    if (!qhp || (!smartdnsIsIp(qhp.host) && !smartdnsIsHostname(qhp.host))) {
      return { ok: false, err: 'DoQ 格式应为 quic://域名[:853]（如 quic://dns.alidns.com:853）' };
    }
    const fmtQHost = qhp.host.includes(':') ? `[${qhp.host}]` : qhp.host;
    const qUrl = `quic://${fmtQHost}:${qhp.port}`;
    if (!smartdnsIsIp(qhp.host) && !hostIp) {
      warnings.push(`未填 -host-ip：SmartDNS 启动时需借助其它 IP 上游解析 ${qhp.host}，建议补充 Bootstrap IP。`);
    }
    item = normalizeSmartDnsItem({
      proto: 'doq',
      kind: 'custom',
      provider: note || qhp.host,
      description: '',
      url: qUrl,
      host: qhp.host,
      port: qhp.port,
      host_ip: hostIp,
    });
  }
  if (!item) return { ok: false, err: 'DNS 条目校验失败，请检查输入格式' };
  if (groupKey === 'gfw' && (proto === 'udp' || proto === 'h3' || proto === 'doq')) {
    warnings.push(`海外 gfw 组使用 ${SMARTDNS_PROTO_META[proto].label} 需代理节点支持 UDP 转发，否则可能超时。`);
  }
  return { ok: true, item, warn: warnings.join(' ') };
}

// ---------- Wblist Validators (100% Parity with Module_shadowsocks.asp) ----------
export function isValidWblistDomain(token) {
  const d = String(token || '').toLowerCase();
  if (!d || d.length > 253 || !d.includes('.') || d.includes('..')) return false;
  const labels = d.split('.');
  for (const lbl of labels) {
    if (!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(lbl)) return false;
  }
  const tld = labels[labels.length - 1];
  return /^([a-z]{2,63}|xn--[a-z0-9-]{2,59})$/.test(tld);
}

export function validateWblistIpLine(rawLine) {
  const clean = String(rawLine || '').replace(/#.*$/, '');
  const token = clean.trim();
  if (!token) return { ok: true, empty: true, normalized: rawLine };
  if (/^\[[^\]]+\]:\d+$/.test(token) || /^\d+\.\d+\.\d+\.\d+:\d+$/.test(token)) {
    return { ok: false, reason: '不支持填写端口号，请去掉端口部分' };
  }
  let normToken = token;
  let bracketChanged = false;
  if (/^\[([^\]]+)\](\/\d+)?$/.test(token)) {
    normToken = token.replace(/^\[([^\]]+)\](\/\d+)?$/, '$1$2');
    bracketChanged = true;
  }
  if (/[\s,，;；、]/.test(normToken)) {
    return { ok: false, reason: '一行请仅填写一个 IP 或 CIDR（勿含空格、逗号或中文标点）' };
  }
  if (/^https?:\/\//i.test(normToken) || (normToken.match(/\//g) || []).length > 1) {
    return { ok: false, reason: '请勿填写网址或路径；域名请改填到「域名白/黑名单」' };
  }
  const slashIdx = normToken.indexOf('/');
  const host = slashIdx >= 0 ? normToken.slice(0, slashIdx) : normToken;
  const prefixStr = slashIdx >= 0 ? normToken.slice(slashIdx + 1) : '';
  if (slashIdx >= 0 && !/^\d+$/.test(prefixStr)) {
    return { ok: false, reason: 'CIDR 前缀长度无效（示例：4.4.4.4/24 或 2001:db8::/32）' };
  }
  const prefix = slashIdx >= 0 ? parseInt(prefixStr, 10) : -1;
  if (isValidIpv4(host)) {
    if (slashIdx >= 0 && (prefix < 1 || prefix > 32)) {
      return { ok: false, reason: prefix === 0 ? 'ipset 不支持 /0 全网段，IPv4 前缀需为 /1 ~ /32' : 'IPv4 CIDR 前缀范围应为 /1 ~ /32' };
    }
    return { ok: true, empty: false, token: normToken, normalized: bracketChanged ? rawLine.replace(token, normToken) : rawLine };
  }
  if (isValidIpv6(host)) {
    if (slashIdx >= 0 && (prefix < 1 || prefix > 128)) {
      return { ok: false, reason: prefix === 0 ? 'ipset 不支持 /0 全网段，IPv6 前缀需为 /1 ~ /128' : 'IPv6 CIDR 前缀范围应为 /1 ~ /128' };
    }
    return { ok: true, empty: false, token: normToken, normalized: bracketChanged ? rawLine.replace(token, normToken) : rawLine };
  }
  if (slashIdx < 0 && isValidWblistDomain(host)) {
    return { ok: false, reason: '检测到域名，请改填到「域名白/黑名单」' };
  }
  return { ok: false, reason: '不是有效的 IPv4/IPv6 地址或 CIDR（示例：2.2.2.2、4.4.4.4/24、2400:3200::1/64）' };
}

export function validateWblistDomainLine(rawLine) {
  const clean = String(rawLine || '').replace(/#.*$/, '');
  const token = clean.trim();
  if (!token) return { ok: true, empty: true, normalized: rawLine };
  if (/[\s,，;；、]/.test(token)) {
    return { ok: false, reason: '一行请仅填写一个域名（勿含空格、逗号或中文标点）' };
  }
  if (/^https?:\/\//i.test(token)) {
    return { ok: false, reason: '请勿包含 http:// 或 https:// 协议头，仅填写纯域名' };
  }
  const ipCheck = validateWblistIpLine(token);
  if (ipCheck.ok && !ipCheck.empty) {
    return { ok: false, reason: '检测到 IP/CIDR 地址，请改填到「IP/CIDR 白/黑名单」' };
  }
  if (token.includes('/')) {
    return { ok: false, reason: '请勿包含路径或斜杠，仅填写纯域名（如 example.com）' };
  }
  if (/:[0-9]+$/.test(token)) {
    return { ok: false, reason: '请勿包含端口号，仅填写纯域名' };
  }
  if (token.startsWith('*.') || token.startsWith('.') || token.includes('*')) {
    return { ok: false, reason: '请勿添加通配符 * 或前导点，直接填写域名即可（如 google.com）' };
  }
  if (/[^\x00-\x7F]/.test(token)) {
    return { ok: false, reason: '包含中文或非 ASCII 字符，请填写标准英文或 Punycode 域名' };
  }
  if (!isValidWblistDomain(token)) {
    return { ok: false, reason: '不是有效的域名格式（示例：google.com、openai.com）' };
  }
  return { ok: true, empty: false, token: token.toLowerCase(), normalized: rawLine };
}

export function validateWblistText(text, kind) {
  const lines = String(text || '').replace(/\r\n?/g, '\n').split('\n');
  const errors = [];
  const normalizedLines = [];
  let entryCount = 0;
  let commentCount = 0;
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    const trimmed = raw.trim();
    if (trimmed.startsWith('#')) commentCount++;
    const res = kind === 'ip' ? validateWblistIpLine(raw) : validateWblistDomainLine(raw);
    if (!res.ok) {
      errors.push({ line: i + 1, text: trimmed.slice(0, 64), reason: res.reason });
      normalizedLines.push(raw);
    } else {
      if (!res.empty) entryCount++;
      normalizedLines.push(res.normalized);
    }
  }
  return {
    ok: errors.length === 0,
    entryCount,
    commentCount,
    errors,
    normalizedText: normalizedLines.join('\n'),
  };
}

export function cleanWblistText(text, kind) {
  const lines = String(text || '').replace(/\r\n?/g, '\n').split('\n');
  const seen = new Set();
  const out = [];
  let removedDupes = 0;
  for (const raw of lines) {
    const trimmed = raw.trim();
    if (!trimmed) continue;
    if (trimmed.startsWith('#')) {
      out.push(trimmed);
      continue;
    }
    const res = kind === 'ip' ? validateWblistIpLine(raw) : validateWblistDomainLine(raw);
    if (res.ok && !res.empty) {
      const key = String(res.token || trimmed).toLowerCase();
      if (seen.has(key)) {
        removedDupes++;
        continue;
      }
      seen.add(key);
      out.push(res.normalized.trim());
    } else {
      out.push(trimmed);
    }
  }
  return { text: out.join('\n'), removedDupes };
}

// ---------- Rule Summary, Categories & Schedule Helpers ----------
export const RULE_SITE_LABELS = {
  gfw: '被墙域名 (gfwlist)',
  cn: '大陆直连域名 (chnlist)',
  proxy: '常见海外代理域名',
  'block-list': '内置拦截域名',
  rotlist: '内置强制代理列表',
  private: '局域网与保留域名',
  'cdn-test': 'CDN 测速域名',
  'connectivity-check': '网络连通性检测',
  ai: 'AI 服务合集',
  apple: 'Apple 国际服务',
  'apple-cn': 'Apple 中国直连',
  appletv: 'Apple TV+',
  bahamut: '巴哈姆特 / 动画疯',
  bilibili: '哔哩哔哩',
  bybit: 'Bybit',
  claude: 'Anthropic / Claude',
  cloudflare: 'Cloudflare',
  cryptocurrency: '加密货币',
  discord: 'Discord',
  disney: 'Disney+',
  games: '海外游戏平台',
  'games-cn': '游戏下载直连 (Steam/主机)',
  gemini: 'Google Gemini / DeepMind',
  github: 'GitHub',
  google: 'Google 国际服务',
  'google-cn': 'Google 中国服务',
  max: 'Max / HBO',
  media: '海外流媒体合集',
  microsoft: 'Microsoft 服务',
  'microsoft-cn': 'Microsoft 中国直连',
  netflix: 'Netflix',
  networktest: '网络测速',
  openai: 'OpenAI / ChatGPT',
  paypal: 'PayPal 跨境支付',
  primevideo: 'Amazon Prime Video',
  pubg: '绝地求生海外服 (PUBG)',
  scholar: '海外学术科研',
  'social-media': '海外社交平台',
  spotify: 'Spotify',
  telegram: 'Telegram',
  tiktok: 'TikTok',
  trackerslist: 'BT Tracker',
  twitter: 'X / Twitter',
  youtube: 'YouTube',
};

export const RULE_SITE_GROUP_ORDER = ['代理与平台', '流媒体与娱乐', '网络与工具', '直连推荐', '系统内部规则'];
export const RULE_SITE_INTERNAL_ORDER = ['block-list', 'rotlist', 'private', 'cdn-test'];
export const RULE_SITE_DIRECT_ORDER = ['chnlist', 'cn', 'google-cn', 'apple-cn', 'microsoft-cn', 'games-cn'];
const RULE_SITE_MEDIA_SET = new Set(['media', 'youtube', 'netflix', 'disney', 'max', 'primevideo', 'appletv', 'spotify', 'tiktok', 'bilibili', 'bahamut', 'games', 'pubg']);
const RULE_SITE_TOOLS_SET = new Set(['networktest', 'connectivity-check', 'trackerslist']);

export const RULE_IP_ORDER = ['cn', 'private', 'cloudflare', 'telegram', 'netflix', 'twitter', 'discord'];
export const RULE_IP_LABELS = {
  cn: '中国大陆 IP 段 (chnroute)',
  private: '内网 / 保留 IP 段',
  cloudflare: 'Cloudflare CDN',
  telegram: 'Telegram 服务',
  netflix: 'Netflix 服务',
  twitter: 'X / Twitter 服务',
  discord: 'Discord 服务',
};

export function getRuleCategoryGroup(id) {
  const key = String(id || '');
  if (RULE_SITE_INTERNAL_ORDER.includes(key)) return '系统内部规则';
  if (RULE_SITE_DIRECT_ORDER.includes(key)) return '直连推荐';
  if (RULE_SITE_TOOLS_SET.has(key)) return '网络与工具';
  if (RULE_SITE_MEDIA_SET.has(key)) return '流媒体与娱乐';
  return '代理与平台';
}

export function formatRuleNum(val) {
  const n = Number(val);
  if (!Number.isFinite(n)) return '--';
  return String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

export function formatRuleBytes(bytes) {
  const n = Number(bytes);
  if (!Number.isFinite(n) || n <= 0) return '--';
  if (n >= 1048576) return `${(n / 1048576).toFixed(2)} MB`;
  if (n >= 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${Math.round(n)} B`;
}

export function normalizeRuleCustomHours(raw) {
  const text = String(raw || '').replace(/，/g, ',').trim();
  if (!text) return null;
  const parts = text.split(',');
  const seen = new Set();
  const out = [];
  for (const p of parts) {
    const t = p.trim();
    if (!/^\d{1,2}$/.test(t)) return null;
    const n = parseInt(t, 10);
    if (Number.isNaN(n) || n < 0 || n > 23) return null;
    const key = String(n);
    if (!seen.has(key)) {
      seen.add(key);
      out.push(key);
    }
  }
  return out.length ? out.join(',') : null;
}

export function buildRuleSchedulePreview(sched) {
  const mode = String(sched?.mode || '0');
  if (mode === '0') {
    return { valid: true, text: '当前未启用规则定时更新，可随时点击「立即更新规则」手动同步。', cronExpr: '' };
  }
  const hour = clampInt(sched?.hour, 0, 23, 4);
  const min = clampInt(sched?.min, 0, 59, 0);
  const hh = String(hour).padStart(2, '0');
  const mm = String(min).padStart(2, '0');
  const interUnit = String(sched?.interPre || '3');

  if (mode === '1') {
    return { valid: true, text: `每天 ${hh}:${mm} 自动更新规则`, cronExpr: `${min} ${hour} * * *` };
  }
  if (mode === '2') {
    const weekMap = { 1: '周一', 2: '周二', 3: '周三', 4: '周四', 5: '周五', 6: '周六', 7: '周日', 0: '周日' };
    const w = String(sched?.week || '1');
    const cw = w === '7' ? '0' : w;
    return { valid: true, text: `每${weekMap[w] || '周一'} ${hh}:${mm} 自动更新规则`, cronExpr: `${min} ${hour} * * ${cw}` };
  }
  if (mode === '3') {
    const d = clampInt(sched?.day, 1, 31, 1);
    return { valid: true, text: `每月 ${d} 日 ${hh}:${mm} 自动更新规则`, cronExpr: `${min} ${hour} ${d} * *` };
  }
  if (mode === '4') {
    if (interUnit === '2') {
      const ih = clampInt(sched?.interHour, 1, 12, 12);
      return { valid: true, text: `每隔 ${ih} 小时（每周期第 ${mm} 分）自动更新规则`, cronExpr: `${min} */${ih} * * *` };
    }
    const iday = clampInt(sched?.interDay, 1, 30, 3);
    return { valid: true, text: `每隔 ${iday} 天 ${hh}:${mm} 自动更新规则`, cronExpr: `${min} ${hour} */${iday} * *` };
  }
  if (mode === '5') {
    const norm = normalizeRuleCustomHours(sched?.custom);
    if (!norm) {
      return { valid: false, text: '', cronExpr: '', error: '请输入 0–23 之间的小时，用英文逗号分隔，例如：5,17' };
    }
    return { valid: true, text: `每天 ${norm} 点 ${mm} 分自动更新规则`, cronExpr: `${min} ${norm} * * *`, normalizedCustom: norm };
  }
  return { valid: true, text: '', cronExpr: '' };
}

// ---------- Subscription Profile Helpers & Validators ----------
export const SUBSCRIPTION_DOWNLOAD_POLICIES = [
  { value: 'auto', label: '自动判断' },
  { value: 'proxy', label: '走代理' },
  { value: 'direct', label: '不走代理' },
];

export const SUBSCRIPTION_UA_MODES = [
  { value: 'auto', label: '自动检测' },
  { value: 'fixed', label: '固定预设' },
  { value: 'custom', label: '自定义字符串' },
];

export const SUBSCRIPTION_UA_PRESETS = [
  { value: 'default', label: 'fancyss 默认' },
  { value: 'mihomo', label: 'Mihomo / clash.meta' },
  { value: 'clash_verge', label: 'Clash Verge' },
  { value: 'singbox', label: 'sing-box' },
  { value: 'v2rayn', label: 'V2rayN' },
  { value: 'v2rayng', label: 'V2rayNG' },
  { value: 'shadowrocket', label: 'Shadowrocket' },
  { value: 'curl', label: 'curl/wget' },
];

export const SUBSCRIPTION_HY2_TFO_OPTIONS = [
  { value: '0', label: '强制关闭' },
  { value: '1', label: '强制开启' },
  { value: '2', label: '根据订阅' },
];

export const SUBSCRIPTION_HY2_CG_OPTIONS = [
  { value: 'bbr', label: 'bbr' },
  { value: 'brutal', label: 'brutal' },
];

export function createSubscriptionProfileDraft(profile = null) {
  const p = profile || {};
  return {
    id: String(p.id || ''),
    name: String(p.name || ''),
    url: String(p.url || ''),
    enabled: p.enabled !== false,
    subscribe_mode: String(p.subscribe_mode || '7'),
    download_policy: String(p.download_policy || 'auto'),
    ua_mode: String(p.ua_mode || 'auto'),
    ua_preset: String(p.ua_preset || 'default'),
    ua_custom: String(p.ua_custom || ''),
    exclude: String(p.exclude || ''),
    include: String(p.include || ''),
    allow_insecure: p.allow_insecure === true && p.force_secure !== true,
    force_secure: p.force_secure === true,
    hy2_up: String(p.hy2_up || ''),
    hy2_dl: String(p.hy2_dl || ''),
    hy2_tfo_switch: String(p.hy2_tfo_switch || '2'),
    hy2_cg_opt: String(p.hy2_cg_opt || 'bbr'),
    schedule_enabled: p.schedule_enabled !== false,
    schedule_type: String(p.schedule_type === '0' ? '1' : (p.schedule_type || '1')),
    schedule_week: String(p.schedule_week || '1'),
    schedule_day: String(p.schedule_day || '7'),
    schedule_hour: String(p.schedule_hour || '3'),
    schedule_minute: String(p.schedule_minute || '5'),
    schedule_interval_value: String(p.schedule_interval_value || '1'),
    schedule_interval_unit: String(p.schedule_interval_unit || '2'),
    schedule_custom_hours: String(p.schedule_custom_hours || ''),
  };
}

export function validateSubscriptionCustomHours(raw) {
  const s = String(raw || '').trim();
  if (!s || !/^[0-9,]+$/.test(s) || s.includes(',,') || s.startsWith(',') || s.endsWith(',')) {
    return { ok: false, error: '自定义更新时间不合法：只能填写 0–23 的数字，并用英文逗号分隔。' };
  }
  for (const part of s.split(',')) {
    if (!/^[0-9]+$/.test(part)) return { ok: false, error: '自定义更新时间不合法：只能填写 0–23 的数字。' };
    const v = parseInt(part, 10);
    if (Number.isNaN(v) || v < 0 || v >= 24) return { ok: false, error: '自定义更新时间不合法：小时必须小于 24。' };
  }
  return { ok: true, error: '' };
}

export function validateSubscriptionKeywordFilter(rawValue, fieldLabel = '关键词') {
  const raw = String(rawValue || '').trim();
  if (!raw) return { ok: true, error: '' };
  if (/[\r\n]/.test(raw)) return { ok: false, error: `【${fieldLabel}】不能包含换行符，请使用英文逗号分隔多项。` };
  if (/[，、；;]/.test(raw)) return { ok: false, error: `【${fieldLabel}】请使用英文逗号 "," 分隔多项（请勿使用中文逗号、顿号或分号）。` };

  const parts = [];
  let start = 0;
  let esc = false;
  let bracketIn = false;
  let braceDepth = 0;
  for (let i = 0; i <= raw.length; i++) {
    const isEnd = i === raw.length;
    const ch = isEnd ? '' : raw.charAt(i);
    if (!isEnd) {
      if (esc) { esc = false; continue; }
      if (ch === '\\') { esc = true; continue; }
      if (bracketIn) { if (ch === ']') bracketIn = false; continue; }
      if (ch === '[') { bracketIn = true; continue; }
      if (ch === '{') { braceDepth++; continue; }
      if (ch === '}' && braceDepth > 0) { braceDepth--; continue; }
    }
    if (isEnd || (ch === ',' && braceDepth === 0)) {
      parts.push(raw.slice(start, i));
      start = i + 1;
    }
  }
  for (let p = 0; p < parts.length; p++) {
    const token = parts[p].trim();
    if (!token) return { ok: false, error: `【${fieldLabel}】第 ${p + 1} 项为空，请检查多余的逗号或空格。` };
    if (token.startsWith('|') || token.endsWith('|') || token.includes('||') || /\(\||\|\)/.test(token)) {
      return { ok: false, error: `【${fieldLabel}】中的表达式 "${token}" 存在空的 "|" 分支。` };
    }
    const hasMeta = /[[\](){}*+?^$\\|]/.test(token);
    if (hasMeta) {
      if (/(^|[^\\])\(\?[=!<:]/.test(token)) {
        return { ok: false, error: `【${fieldLabel}】"${token}" 使用了路由器 POSIX 正则不支持的扩展分组（(?=...) / (?:...) 等），请改用标准括号 (...)。` };
      }
      if (/(^|[^\\])\\[dwsDWSbB]/.test(token)) {
        return { ok: false, error: `【${fieldLabel}】"${token}" 使用了 POSIX 正则不支持的简写转义（\\d / \\w / \\s），请改用 [0-9]、[A-Za-z0-9_]。` };
      }
      if (/(^|[^\\])\\$/.test(token)) {
        return { ok: false, error: `【${fieldLabel}】"${token}" 末尾存在未闭合的反斜杠 "\\" 。` };
      }
      try {
        new RegExp(token, 'i');
      } catch (err) {
        return { ok: false, error: `【${fieldLabel}】正则表达式 "${token}" 语法错误：${err?.message || '无效语法'}` };
      }
    }
  }
  return { ok: true, error: '' };
}

export function formatSubscriptionTime(ts) {
  let num = parseInt(ts, 10);
  if (Number.isNaN(num) || num <= 0) return '未同步';
  if (num < 1000000000000) num *= 1000;
  const d = new Date(num);
  const pad = (v) => (v < 10 ? `0${v}` : String(v));
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function getSubscriptionHost(url) {
  const m = String(url || '').match(/^[a-z][a-z0-9+.-]*:\/\/([^/@:]+)/i);
  return m ? m[1] : '';
}

export function formatSubscriptionSchedule(item) {
  if (!item || item.schedule_enabled === false) return '未启用定时';
  const type = String(item.schedule_type || '1');
  const hh = String(parseInt(item.schedule_hour || '3', 10) || 0).padStart(2, '0');
  const mm = String(parseInt(item.schedule_minute || '5', 10) || 0).padStart(2, '0');
  if (type === '1') return `每天 ${hh}:${mm}`;
  if (type === '2') {
    const w = { 1: '周一', 2: '周二', 3: '周三', 4: '周四', 5: '周五', 6: '周六', 7: '周日' };
    return `每${w[String(item.schedule_week || '1')] || '周一'} ${hh}:${mm}`;
  }
  if (type === '3') return `每月 ${item.schedule_day || '7'} 日 ${hh}:${mm}`;
  if (type === '4') {
    const unit = String(item.schedule_interval_unit || '2');
    const val = String(item.schedule_interval_value || '1');
    if (unit === '1') return `每隔 ${val} 分钟`;
    if (unit === '2') return `每隔 ${val} 小时 (:${mm})`;
    return `每隔 ${val} 天 ${hh}:${mm}`;
  }
  if (type === '5') return `每天 ${item.schedule_custom_hours || '3'} 点 ${mm} 分`;
  return `每天 ${hh}:${mm}`;
}

// ---------- Logs Parsing Helper ----------
export function parseLogLines(rawText) {
  const clean = String(rawText || '').replace(/\r\n?/g, '\n').replace(/^XU6J03M6$/gm, '').replace(/\n+$/, '');
  if (!clean) return [];
  return clean.split('\n').map((line, idx) => {
    let level = 'info';
    if (/❌|🚨/.test(line)) {
      level = 'error';
    } else if (/⚠️|💡/.test(line)) {
      level = 'warn';
    } else if (/^[=\-]{6,}|【科学上网】|【环境(?:摘要)?】|【组件(?:资源)?】|【运行(?:摘要)?】|={5,}.*={5,}|-{5,}.*-{5,}/.test(line)) {
      level = 'section';
    } else if (/失败|错误|异常|拒绝|无法|超时|\[Error\]|\[ERROR\]|\[E\]|ERROR|FAIL|rejected|denied/i.test(line)) {
      level = /警告|注意|跳过|\[Warning\]|\[WARN\]|\[W\]|WARN/i.test(line) && !/失败|错误|\[Error\]|\[ERROR\]|\[E\]|ERROR|FAIL/i.test(line) ? 'warn' : 'error';
    } else if (/警告|注意|\[Warning\]|\[WARN\]|\[W\]|WARN/i.test(line)) {
      level = 'warn';
    } else if (/成功|通过|完毕|完成|✅|✨|🎉|Across the Great Wall|accepted /i.test(line)) {
      level = 'success';
    }
    return { num: idx + 1, text: line, level };
  });
}

// ---------- Addons: Reboot Schedule & Backup Validation ----------
export const REBOOT_MODE_OPTIONS = [
  { value: '0', label: '关闭' },
  { value: '1', label: '每天' },
  { value: '2', label: '每周' },
  { value: '3', label: '每月' },
  { value: '4', label: '每隔' },
  { value: '5', label: '自定义小时' },
];

export const REBOOT_WEEK_OPTIONS = [
  { value: '1', label: '周一' },
  { value: '2', label: '周二' },
  { value: '3', label: '周三' },
  { value: '4', label: '周四' },
  { value: '5', label: '周五' },
  { value: '6', label: '周六' },
  { value: '7', label: '周日' },
];

export const REBOOT_INTER_PRE_OPTIONS = [
  { value: '1', label: '分钟' },
  { value: '2', label: '小时' },
  { value: '3', label: '天' },
];

export const REBOOT_INTER_MIN_OPTIONS = ['1', '5', '10', '15', '20', '25', '30'];

export function buildRebootSchedulePreview(cfg) {
  const mode = String(cfg?.mode ?? '0');
  const min = parseInt(cfg?.min ?? '0', 10);
  const hour = parseInt(cfg?.hour ?? '0', 10);
  const week = String(cfg?.week ?? '1');
  const day = parseInt(cfg?.day ?? '1', 10);
  const interPre = String(cfg?.interPre ?? '1');
  const interMin = parseInt(cfg?.interMin ?? '10', 10);
  const interHour = parseInt(cfg?.interHour ?? '1', 10);
  const interDay = parseInt(cfg?.interDay ?? '1', 10);
  const pad2 = (v) => String(Math.max(0, Number.isNaN(v) ? 0 : v)).padStart(2, '0');
  const m = Number.isNaN(min) || min < 0 || min > 59 ? 0 : min;
  const h = Number.isNaN(hour) || hour < 0 || hour > 23 ? 0 : hour;
  const hh = pad2(h);
  const mm = pad2(m);

  if (mode === '0') {
    return { valid: true, text: '当前未启用定时重启，插件保持持续运行。', cron: '', error: '' };
  }
  if (mode === '1') {
    return { valid: true, text: `每天 ${hh}:${mm} 自动重启插件`, cron: `${m} ${h} * * *`, error: '' };
  }
  if (mode === '2') {
    const wObj = REBOOT_WEEK_OPTIONS.find((x) => x.value === week) || REBOOT_WEEK_OPTIONS[0];
    return { valid: true, text: `每${wObj.label} ${hh}:${mm} 自动重启插件`, cron: `${m} ${h} * * ${wObj.value}`, error: '' };
  }
  if (mode === '3') {
    const d = Number.isNaN(day) || day < 1 || day > 31 ? 1 : day;
    return { valid: true, text: `每月 ${d} 日 ${hh}:${mm} 自动重启插件`, cron: `${m} ${h} ${d} * *`, error: '' };
  }
  if (mode === '4') {
    if (interPre === '1') {
      const iv = Number.isNaN(interMin) || interMin < 1 || interMin > 59 ? 10 : interMin;
      return { valid: true, text: `每隔 ${iv} 分钟自动重启插件`, cron: `*/${iv} * * * *`, error: '' };
    }
    if (interPre === '2') {
      const iv = Number.isNaN(interHour) || interHour < 1 || interHour > 23 ? 1 : interHour;
      return { valid: true, text: `每隔 ${iv} 小时（整点）自动重启插件`, cron: `0 */${iv} * * *`, error: '' };
    }
    const iv = Number.isNaN(interDay) || interDay < 1 || interDay > 30 ? 1 : interDay;
    return { valid: true, text: `每隔 ${iv} 天 ${hh}:${mm} 自动重启插件`, cron: `${m} ${h} */${iv} * *`, error: '' };
  }
  if (mode === '5') {
    const normalized = normalizeRuleCustomHours(cfg?.custom || '');
    if (!normalized) {
      return {
        valid: false,
        text: '',
        cron: '',
        error: '自定义小时格式不正确：请填写 0–23 之间的整数，多时间点用英文逗号分隔（如 8,10,15）。',
      };
    }
    return {
      valid: true,
      normalizedCustom: normalized,
      text: `每天 ${normalized} 点 ${mm} 分自动重启插件`,
      cron: `${m} ${normalized} * * *`,
      error: '',
    };
  }
  return { valid: true, text: '已关闭', cron: '', error: '' };
}

export function validateBackupFileName(fileName) {
  const raw = String(fileName || '').trim();
  if (!raw) return { ok: false, kind: '', error: '请先选择备份文件（支持 .json 或 .sh 格式）' };
  const base = raw.split(/[\\/]/).pop() || '';
  const dotIdx = base.lastIndexOf('.');
  const ext = dotIdx > 0 ? base.slice(dotIdx + 1).toLowerCase() : '';
  if (ext === 'json') return { ok: true, kind: 'json', label: '新版本 JSON 配置', uploadKey: 'ssconf_backup.json', error: '' };
  if (ext === 'sh') return { ok: true, kind: 'sh', label: '旧版兼容配置 (.sh)', uploadKey: 'ssconf_backup.sh', error: '' };
  return { ok: false, kind: '', error: `不支持的文件格式（.${ext || '未知'}），请选择 fancyss 导出的 .json 或 .sh 备份文件。` };
}
