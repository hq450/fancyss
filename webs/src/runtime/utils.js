// Pure, DOM-free utility helpers & diagnostic parsers for the unified fancyss Vue 3 runtime.

export function E(e) {
  if (typeof e === 'string') {
    return typeof document !== 'undefined' ? document.getElementById(e) : null;
  }
  return e || null;
}

export function isObjectEmpty(obj) {
  return !obj || Object.keys(obj).length === 0;
}

export function trimStr(v) {
  return String(v == null ? '' : v).trim();
}

export function isArray(v) {
  return Array.isArray(v);
}

export function htmlEscape(value) {
  return String(value == null ? '' : value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

const utf8Decoder = typeof TextDecoder !== 'undefined' ? new TextDecoder('utf-8') : null;
const utf8Encoder = typeof TextEncoder !== 'undefined' ? new TextEncoder() : null;

export function base64_encode_utf8(value) {
  const str = value === null || typeof value === 'undefined' ? '' : String(value);
  try {
    if (utf8Encoder && typeof btoa === 'function') {
      const bytes = utf8Encoder.encode(str);
      const chunkSize = 0x8000;
      let binary = '';
      for (let i = 0; i < bytes.length; i += chunkSize) {
        binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunkSize));
      }
      return btoa(binary).replace(/\n/g, '');
    }
  } catch (_) {}
  if (typeof Buffer !== 'undefined') {
    return Buffer.from(str, 'utf8').toString('base64');
  }
  return btoa(unescape(encodeURIComponent(str)));
}

export function base64_decode_utf8(value) {
  if (!value) return '';
  const cleaned = String(value).replace(/\s+/g, '');
  try {
    if (utf8Decoder && typeof atob === 'function') {
      const binary = atob(cleaned);
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i++) {
        bytes[i] = binary.charCodeAt(i);
      }
      return utf8Decoder.decode(bytes);
    }
  } catch (_) {}
  if (typeof Buffer !== 'undefined') {
    return Buffer.from(cleaned, 'base64').toString('utf8');
  }
  try {
    return decodeURIComponent(escape(atob(cleaned)));
  } catch (_) {
    return atob(cleaned);
  }
}

export const Base64 = {
  encode: base64_encode_utf8,
  decode: base64_decode_utf8,
};

export function compare(val1, val2) {
  return Number(val1) - Number(val2);
}

export function compfilter(obj1, obj2) {
  const newObj = {};
  const left = obj1 || {};
  const right = obj2 || {};
  Object.keys(right).forEach((key) => {
    if (left[key] !== right[key]) {
      newObj[key] = right[key];
    }
  });
  return newObj;
}

function parseSemverParts(v) {
  const s = String(v || '').trim().replace(/^v/i, '');
  const m = s.match(/^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/);
  if (!m) {
    const nums = s.split('.').map((x) => parseInt(x, 10) || 0);
    return { core: [nums[0] || 0, nums[1] || 0, nums[2] || 0], pre: [] };
  }
  return {
    core: [parseInt(m[1], 10) || 0, parseInt(m[2], 10) || 0, parseInt(m[3], 10) || 0],
    pre: m[4] ? m[4].split('.') : [],
  };
}

export function compareSemver(v1, v2) {
  const a = parseSemverParts(v1);
  const b = parseSemverParts(v2);
  for (let i = 0; i < 3; i++) {
    if (a.core[i] !== b.core[i]) return a.core[i] > b.core[i] ? 1 : -1;
  }
  if (!a.pre.length && !b.pre.length) return 0;
  if (!a.pre.length) return 1;
  if (!b.pre.length) return -1;
  const len = Math.max(a.pre.length, b.pre.length);
  for (let i = 0; i < len; i++) {
    if (i >= a.pre.length) return -1;
    if (i >= b.pre.length) return 1;
    const x = a.pre[i];
    const y = b.pre[i];
    if (x === y) continue;
    const xNum = /^\d+$/.test(x);
    const yNum = /^\d+$/.test(y);
    if (xNum && yNum) return Number(x) > Number(y) ? 1 : -1;
    if (xNum !== yNum) return xNum ? -1 : 1;
    return x > y ? 1 : -1;
  }
  return 0;
}

export function versionCompare(v1, v2) {
  return compareSemver(v1, v2) > 0;
}

export const UPDATE_MIRROR_OPTIONS = [
  { value: 'auto', label: '自动选择（推荐）' },
  { value: 'github', label: 'GitHub 官方直连' },
  { value: 'ghfast', label: 'ghfast.top 反代' },
  { value: 'ghproxy', label: 'gh-proxy.com 反代' },
  { value: 'custom', label: '自定义加速前缀' },
];

export const UPDATE_CHANNEL_OPTIONS = [
  { value: 'stable', label: '仅提醒正式版（推荐）' },
  { value: 'all', label: '提醒所有版本（含 Pre-release 测试版）' },
];

export function formatUpdateMirrorLabel(mirror, customMirror = '') {
  const key = String(mirror || 'auto').trim();
  const map = {
    auto: '自动选择',
    github: 'GitHub 官方直连',
    fastly: 'jsDelivr (Fastly)',
    gcore: 'jsDelivr (Gcore)',
    ghfast: 'ghfast.top 反代',
    ghproxy: 'gh-proxy.com 反代',
    custom: customMirror ? `自定义 (${String(customMirror).replace(/^https?:\/\//i, '').slice(0, 28)})` : '自定义加速前缀',
  };
  return map[key] || key || '自动选择';
}

export function formatDownloadChannelSummary(settings = {}) {
  const proxyLabel = settings.proxy === false ? '直连（不走代理）' : '插件代理（SOCKS5）';
  const mirrorLabel = formatUpdateMirrorLabel(settings.mirror || 'auto', settings.customMirror || '');
  return `${proxyLabel} · ${mirrorLabel}`;
}

export function isValidCustomMirrorUrl(raw) {
  const s = String(raw || '').trim();
  if (!s) return true;
  if (s.length > 256) return false;
  return /^https:\/\/[A-Za-z0-9._~:/?#@!%+,=-]+(\{url\}[A-Za-z0-9._~:/?#@!%+,=-]*)?$/.test(s);
}

export function isJSON(str) {
  if (typeof str !== 'string') return false;
  try {
    const obj = JSON.parse(str);
    return Boolean(obj && typeof obj === 'object');
  } catch (_) {
    return false;
  }
}

export function compact_node_json(value) {
  return String(value || '').replace(/"(?:\\.|[^"\\])*"|[ \t\r\n]+/g, (token) =>
    token.charAt(0) === '"' ? token : ''
  );
}

export function format_node_json(value) {
  if (!value) return '';
  const trimmed = String(value).trim();
  if (!trimmed) return '';
  try {
    return JSON.stringify(JSON.parse(trimmed), null, 2);
  } catch (_) {
    return value;
  }
}

export function get_str_utf8_byte_length(text) {
  const value = String(text || '');
  if (utf8Encoder) return utf8Encoder.encode(value).length;
  return unescape(encodeURIComponent(value)).length;
}

export function normalize_rule_custom_hours(raw) {
  const parts = String(raw || '').split(/[\s,，]+/).filter(Boolean);
  const seen = {};
  const nums = [];
  for (let i = 0; i < parts.length; i++) {
    if (!/^\d{1,2}$/.test(parts[i])) return null;
    const h = parseInt(parts[i], 10);
    if (h < 0 || h > 23) return null;
    if (!seen[h]) {
      seen[h] = true;
      nums.push(h);
    }
  }
  if (!nums.length) return null;
  nums.sort((a, b) => a - b);
  return nums.join(',');
}

export function downloadNodeJson(raw, name) {
  if (typeof document === 'undefined' || typeof URL === 'undefined') return;
  const url = URL.createObjectURL(new Blob([String(raw || '')], { type: 'application/json;charset=utf-8' }));
  const link = document.createElement('a');
  link.href = url;
  link.download = String(name || 'node').replace(/[\\/:*?"<>|\x00-\x1f]/g, '_') + '.json';
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  setTimeout(() => { try { URL.revokeObjectURL(url); } catch (_) {} }, 1000);
}

export function fallback_copy_text(text) {
  const val = String(text || '');
  if (typeof navigator !== 'undefined' && navigator.clipboard && navigator.clipboard.writeText) {
    return navigator.clipboard.writeText(val).then(() => true).catch(() => legacyCopy(val));
  }
  return Promise.resolve(legacyCopy(val));
}

function legacyCopy(val) {
  if (typeof document === 'undefined') return false;
  const ta = document.createElement('textarea');
  ta.value = val;
  ta.style.position = 'fixed';
  ta.style.left = '-9999px';
  ta.style.top = '0';
  document.body.appendChild(ta);
  ta.select();
  let ok = false;
  try { ok = document.execCommand('copy'); } catch (_) {}
  document.body.removeChild(ta);
  return ok;
}

// Strict RFC 4291 IPv4/IPv6/CIDR & domain validators aligned with ss_base.sh & ss_node_shunt.sh
export function fss_is_valid_ipv4_addr(addr) {
  const parts = String(addr || '').split('.');
  if (parts.length !== 4) return false;
  for (let i = 0; i < 4; i++) {
    if (!/^(0|[1-9]\d{0,2})$/.test(parts[i])) return false;
    const n = parseInt(parts[i], 10);
    if (Number.isNaN(n) || n < 0 || n > 255) return false;
  }
  return true;
}

export function fss_is_valid_ipv6_addr(addr) {
  const s = String(addr || '');
  if (!s || s === ':' || s.indexOf(':') === -1 || s.indexOf(':::') !== -1) return false;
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
      if (seg.indexOf('.') !== -1) {
        if (!allowIpv4Tail || i !== segs.length - 1 || !fss_is_valid_ipv4_addr(seg)) return -1;
        count += 2;
      } else {
        if (!/^[0-9A-Fa-f]{1,4}$/.test(seg)) return -1;
        count += 1;
      }
    }
    return count;
  };
  if (dcParts.length === 1) {
    return parseSide(dcParts[0], true) === 8;
  }
  const leftCnt = parseSide(dcParts[0], false);
  const rightCnt = parseSide(dcParts[1], true);
  if (leftCnt < 0 || rightCnt < 0) return false;
  return leftCnt + rightCnt <= 7;
}

export function fss_is_valid_wblist_domain(token) {
  const d = String(token || '').toLowerCase();
  if (!d || d.length > 253 || d.indexOf('.') === -1 || d.indexOf('..') !== -1) return false;
  const labels = d.split('.');
  for (let i = 0; i < labels.length; i++) {
    if (!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(labels[i])) return false;
  }
  const tld = labels[labels.length - 1];
  return /^([a-z]{2,63}|xn--[a-z0-9-]{2,59})$/.test(tld);
}

export function fss_validate_wblist_ip_line(rawLine) {
  const clean = String(rawLine || '').replace(/#.*$/, '');
  const token = clean.trim();
  if (!token) return { ok: true, normalized: rawLine };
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
    return { ok: false, reason: '请勿填写网址或路径；域名请改填到下方「域名白/黑名单」' };
  }
  const slashIdx = normToken.indexOf('/');
  const host = slashIdx >= 0 ? normToken.slice(0, slashIdx) : normToken;
  const prefixStr = slashIdx >= 0 ? normToken.slice(slashIdx + 1) : '';
  if (slashIdx >= 0 && !/^\d+$/.test(prefixStr)) {
    return { ok: false, reason: 'CIDR 前缀长度无效（示例：4.4.4.4/24 或 2001:db8::/32）' };
  }
  const prefix = slashIdx >= 0 ? parseInt(prefixStr, 10) : -1;
  if (fss_is_valid_ipv4_addr(host)) {
    if (slashIdx >= 0 && (prefix < 1 || prefix > 32)) {
      return {
        ok: false,
        reason: prefix === 0 ? 'ipset 不支持 /0 全网段，IPv4 前缀需为 /1 ~ /32' : 'IPv4 CIDR 前缀范围应为 /1 ~ /32',
      };
    }
    return { ok: true, normalized: bracketChanged ? rawLine.replace(token, normToken) : rawLine };
  }
  if (fss_is_valid_ipv6_addr(host)) {
    if (slashIdx >= 0 && (prefix < 1 || prefix > 128)) {
      return {
        ok: false,
        reason: prefix === 0 ? 'ipset 不支持 /0 全网段，IPv6 前缀需为 /1 ~ /128' : 'IPv6 CIDR 前缀范围应为 /1 ~ /128',
      };
    }
    return { ok: true, normalized: bracketChanged ? rawLine.replace(token, normToken) : rawLine };
  }
  if (slashIdx < 0 && fss_is_valid_wblist_domain(host)) {
    return { ok: false, reason: '检测到域名，请改填到下方「域名白/黑名单」' };
  }
  return { ok: false, reason: '不是有效的 IPv4/IPv6 地址或 CIDR（示例：2.2.2.2、4.4.4.4/24、2400:3200::1/64）' };
}

export function fss_validate_wblist_domain_line(rawLine) {
  const clean = String(rawLine || '').replace(/#.*$/, '');
  const token = clean.trim();
  if (!token) return { ok: true, normalized: rawLine };
  if (/[\s,，;；、]/.test(token)) {
    return { ok: false, reason: '一行请仅填写一个域名（勿含空格、逗号或中文标点）' };
  }
  if (/^https?:\/\//i.test(token)) {
    return { ok: false, reason: '请勿包含 http:// 或 https:// 协议头，仅填写纯域名' };
  }
  const ipCheck = fss_validate_wblist_ip_line(token);
  if (ipCheck.ok) {
    return { ok: false, reason: '检测到 IP/CIDR 地址，请改填到上方「IP/CIDR 白/黑名单」' };
  }
  if (token.indexOf('/') !== -1) {
    return { ok: false, reason: '请勿包含路径或斜杠，仅填写纯域名（如 example.com）' };
  }
  if (/:[0-9]+$/.test(token)) {
    return { ok: false, reason: '请勿包含端口号，仅填写纯域名' };
  }
  if (token.indexOf('*.') === 0 || token.charAt(0) === '.' || token.indexOf('*') !== -1) {
    return { ok: false, reason: '请勿添加通配符 * 或前导点，直接填写域名即可（如 google.com）' };
  }
  if (/[^\x00-\x7F]/.test(token)) {
    return { ok: false, reason: '包含中文或非 ASCII 字符，请填写标准英文或 Punycode 域名' };
  }
  if (!fss_is_valid_wblist_domain(token)) {
    return { ok: false, reason: '不是有效的域名格式（示例：google.com、openai.com）' };
  }
  return { ok: true, normalized: rawLine };
}

export function validateWblistFields(raw = {}) {
  const checks = [
    { key: 'whiteIp', label: 'IP / CIDR 白名单', fn: fss_validate_wblist_ip_line },
    { key: 'whiteDomain', label: '域名白名单', fn: fss_validate_wblist_domain_line },
    { key: 'blackIp', label: 'IP / CIDR 黑名单', fn: fss_validate_wblist_ip_line },
    { key: 'blackDomain', label: '域名黑名单', fn: fss_validate_wblist_domain_line },
  ];
  for (const c of checks) {
    const text = String(raw[c.key] || '');
    if (!text) continue;
    const lines = text.split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      const res = c.fn(lines[i]);
      if (!res.ok) {
        return `${c.label} 第 ${i + 1} 行格式无效（${lines[i].trim()}）：${res.reason}`;
      }
    }
  }
  return '';
}

// Mode & action titles matching legacy LoadingSSProgress (ss-menu.js)
export const ACTION_PROGRESS_META = {
  '0': { title: '正在关闭科学上网服务...', subtitle: '正在清理防火墙规则、DNS 配置并停止代理核心进程。' },
  '1': { title: 'gfwlist 模式启动中...', subtitle: '仅针对被墙名单走代理，国内及未收录站点直连。' },
  '2': { title: '大陆白名单模式启动中...', subtitle: '国内 IP 段经内核直连，海外目标自动走代理通道。' },
  '3': { title: '游戏模式启动中...', subtitle: '大陆白名单基础上启用全量 UDP 透明代理。' },
  '5': { title: '全局模式启动中...', subtitle: '除局域网与白名单外，所有外网流量均通过代理转发。' },
  '6': { title: '回国模式启动中...', subtitle: '国内目标经代理回流，海外直连。' },
  '7': { title: '正在检查并更新插件...', subtitle: '正在核验远程版本与安装包签名，请勿关闭页面。' },
  '8': { title: '正在更新规则库...', subtitle: '正在拉取最新 geosite / geoip 规则清单并更新本地缓存。' },
  '9': { title: '正在恢复备份配置...', subtitle: '正在导入备份文件并重建节点与分流运行环境。' },
  '10': { title: '正在清空所有插件配置...', subtitle: '正在停止服务并清理全部节点、黑白名单及分流档案。' },
  '11': { title: '正在打包离线安装包...', subtitle: '已自动脱敏：仅包含插件程序与规则库，不含节点与私密配置。' },
  '13': { title: '正在同步在线订阅...', subtitle: '正在拉取并解析订阅节点，完成后自动刷新列表。' },
  '15': { title: '正在更新 Xray 核心二进制...', subtitle: '正在下载并校验目标架构 Xray-core 可执行文件。' },
  '16': { title: '正在更新定时重启任务...', subtitle: '正在同步路由器 crontab 计划任务。' },
  '19': { title: '正在更新状态检测配置...', subtitle: '正在同步状态探测周期与故障转移参数。' },
  '21': { title: '正在重启 dnsmasq 服务...', subtitle: '正在重新加载 DNS 解析配置并清理本地缓存。' },
  '25': { title: '正在导出旧版兼容备份...', subtitle: '正在生成 .sh 备份脚本，准备完毕将自动开始下载。' },
  '26': { title: '正在导出 JSON 配置备份...', subtitle: '正在生成 v2 JSON 备份文件，准备完毕将自动开始下载。' },
  '28': { title: 'Xray 分流模式启动中...', subtitle: '正在同步内核预筛集合、Xray 多出站路由树与 DNS 服务。' },
};

export function getActionProgressMeta(actionCode) {
  const key = String(actionCode ?? '');
  return ACTION_PROGRESS_META[key] || {
    title: '正在执行插件操作...',
    subtitle: '请稍候，正在等待路由器返回实时执行日志。',
  };
}

// Parse ss_proc_status.sh structured text into dashboard sections
export function parseProcStatusOutput(rawText) {
  const text = String(rawText || '').replace(/\r/g, '').replace(/XU6J03M6\s*$/gm, '').trim();
  const notRunning = !text || text.indexOf('插件尚未启用') !== -1;
  const overview = [];
  const processes = [];
  const binaries = [];
  const iptablesV4 = [];
  const iptablesV6 = [];

  if (!text || notRunning) {
    return { notRunning, raw: text, overview, meta: overview, processes, binaries, iptablesV4, iptablesV6, sections: [] };
  }

  const lines = text.split('\n');
  let section = 'overview';
  let currentChain = null;

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const trimmed = line.trim();

    if (/^1️⃣/.test(trimmed) || trimmed.includes('检测当前相关进程工作状态')) {
      section = 'processes';
      currentChain = null;
      continue;
    }
    if (/^2️⃣/.test(trimmed) || trimmed.includes('插件主要二进制程序版本')) {
      section = 'binaries';
      currentChain = null;
      continue;
    }
    if (/^3️⃣/.test(trimmed) || trimmed.includes('检测iptables工作状态')) {
      section = 'ipt4';
      currentChain = null;
      continue;
    }
    if (/^4️⃣/.test(trimmed) || trimmed.includes('检测ip6tables工作状态')) {
      section = 'ipt6';
      currentChain = null;
      continue;
    }

    if (section === 'overview') {
      const m = /^🟠\s*([^：:]+)[：:]\s*(.*)$/.exec(trimmed);
      if (m) {
        overview.push({ label: m[1].trim(), value: m[2].trim() });
      }
      continue;
    }

    if (section === 'processes') {
      if (!trimmed || /^-{5,}$/.test(trimmed) || /^程序\s+状态/.test(trimmed)) continue;
      const parts = (trimmed.includes('\t') ? trimmed.split(/\t+/) : trimmed.split(/\s{2,}/)).map((p) => p.trim()).filter(Boolean);
      if (parts.length >= 2) {
        const running = parts[1].includes('运行中') || parts[1].includes('🟢');
        const role = parts[2] || '-';
        const pid = parts[3] || '-';
        const memory = parts[4] || '-';
        const uptime = parts[5] || '-';
        const detailParts = [role !== '-' ? role : '', memory !== '-' ? memory : '', uptime !== '-' ? uptime : ''].filter(Boolean);
        processes.push({
          name: parts[0],
          status: parts[1].replace(/[🟢🔴]/g, '').trim(),
          running,
          role,
          pid,
          memory,
          uptime,
          detail: detailParts.join(' · ') || '-',
        });
      }
      continue;
    }

    if (section === 'binaries') {
      if (!trimmed || /^-{5,}$/.test(trimmed) || /^程序\s+版本/.test(trimmed)) continue;
      const m = /^(\S+)\s+(\S+)(?:\s+(.*))?$/.exec(trimmed);
      if (m) {
        binaries.push({
          name: m[1],
          version: m[2],
          note: (m[3] || '').trim(),
        });
      }
      continue;
    }

    if (section === 'ipt4' || section === 'ipt6') {
      const targetArr = section === 'ipt4' ? iptablesV4 : iptablesV6;
      const chainHdr = /^-+\s*(\S+表\s+\S+\s*链)\s*-+$/.exec(trimmed);
      if (chainHdr) {
        currentChain = { title: chainHdr[1], lines: [] };
        targetArr.push(currentChain);
        continue;
      }
      if (/^-{20,}$/.test(trimmed)) {
        currentChain = null;
        continue;
      }
      if (currentChain && line.trim()) {
        currentChain.lines.push(line);
      }
    }
  }

  const sections = [];
  if (overview.length) sections.push({ title: '运行概览', lines: overview.map((o) => `${o.label}：${o.value}`) });
  if (processes.length) sections.push({ title: '相关进程状态', lines: processes.map((p) => `${p.name} | ${p.running ? '运行中' : '未运行'} | PID ${p.pid} | ${p.detail}`) });
  if (binaries.length) sections.push({ title: '组件二进制版本', lines: binaries.map((b) => `${b.name} ${b.version}${b.note ? ' ' + b.note : ''}`) });
  for (const c of iptablesV4) sections.push({ title: `IPv4 ${c.title}`, lines: c.lines });
  for (const c of iptablesV6) sections.push({ title: `IPv6 ${c.title}`, lines: c.lines });

  return { notRunning: false, raw: text, overview, meta: overview, processes, binaries, iptablesV4, iptablesV6, sections };
}

export function sanitizeProcStatusText(rawText) {
  let out = String(rawText || '');
  // Mask node name lines (keep protocol/type info, hide private airport/node name)
  out = out.replace(/(🟠\s*当前节点[：:]\s*)(.+)/g, '$1[已脱敏]');
  // Mask UUIDs
  out = out.replace(/\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b/g, '********-****-****-****-************');
  // Mask MAC addresses
  out = out.replace(/\b([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b/g, 'XX:XX:XX:XX:XX:XX');
  // Mask non-RFC1918 public IPv4 addresses while preserving RFC1918/loopback/0.0.0.0/CGNAT/known public DNS
  out = out.replace(/\b(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\b/g, (full, a, b) => {
    const n1 = +a; const n2 = +b;
    if (
      n1 === 0 || n1 === 10 || n1 === 127 ||
      (n1 === 172 && n2 >= 16 && n2 <= 31) ||
      (n1 === 192 && n2 === 168) ||
      (n1 === 100 && n2 >= 64 && n2 <= 127) ||
      n1 === 224 || n1 === 255
    ) {
      return full;
    }
    return `${a}.${b}.*.*`;
  });
  // Mask global unicast IPv6 (2000::/3) while leaving link-local/ULA/loopback intact
  out = out.replace(/\b(2[0-9a-fA-F]{3}:[0-9a-fA-F:]{2,35})\b/g, (full) => {
    const head = full.split(':')[0];
    return `${head}:****::****`;
  });
  return out;
}

export function formatDiagKb(kb) {
  const n = Number(kb || 0);
  if (!Number.isFinite(n) || n <= 0) return '0 KB';
  if (n < 1024) return `${Math.round(n)} KB`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} MB`;
  return `${(n / 1024 / 1024).toFixed(2)} GB`;
}

export function formatDiagBytes(bytes) {
  const n = Number(bytes || 0);
  if (!Number.isFinite(n) || n <= 0) return '0 B';
  if (n < 1024) return `${Math.round(n)} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / 1024 / 1024).toFixed(2)} MB`;
}

export function formatDiagDuration(totalSeconds) {
  const sec = Math.floor(Number(totalSeconds));
  if (!Number.isFinite(sec) || sec < 0) return '-';
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = sec % 60;
  const pad = (n) => String(n).padStart(2, '0');
  if (d > 0) return `${d}d ${pad(h)}h ${pad(m)}m`;
  if (h > 0) return `${h}h ${pad(m)}m ${pad(s)}s`;
  if (m > 0) return `${m}m ${pad(s)}s`;
  return `${s}s`;
}

// Structured sanitizer for v2 diagnostic JSON bundles (lite + net + probe)
export function sanitizeProcStatusData(lite, net, probe, sanitize = true) {
  if (!sanitize) {
    return { lite: lite || null, net: net || null, probe: probe || null };
  }
  const maskText = (s) => sanitizeProcStatusText(s);
  const maskList = (arr) => (Array.isArray(arr) ? arr.map((x) => maskText(x)) : []);

  let sLite = null;
  if (lite && typeof lite === 'object') {
    const rt = lite.runtime || {};
    const vn = rt.vnode ? {
      ...rt.vnode,
      name: '[已脱敏虚拟节点]',
      activeExitName: rt.vnode.activeExitTag ? `[${rt.vnode.activeExitTag} 已脱敏]` : '',
      lockedTargetName: rt.vnode.lockedTarget ? `[${rt.vnode.lockedTarget} 已脱敏]` : '',
    } : null;
    sLite = {
      ...lite,
      runtime: {
        ...rt,
        nodeName: rt.isVirtualNode ? `[虚拟节点 · ${vn?.strategyName || '自动'}]` : `[${rt.nodeType || '节点'} 已脱敏]`,
        vnode: vn,
        dns: rt.dns ? {
          ...rt.dns,
          wanDns: maskList(rt.dns.wanDns),
          wanDns6: maskList(rt.dns.wanDns6),
        } : rt.dns,
      },
      checks: Array.isArray(lite.checks) ? lite.checks.map((c) => ({ ...c, detail: maskText(c.detail) })) : [],
    };
  }

  let sNet = null;
  if (net && typeof net === 'object') {
    sNet = {
      ...net,
      policyRoutes: net.policyRoutes ? {
        ipv4Rules: maskList(net.policyRoutes.ipv4Rules),
        ipv6Rules: maskList(net.policyRoutes.ipv6Rules),
        tables: Array.isArray(net.policyRoutes.tables)
          ? net.policyRoutes.tables.map((t) => ({ ...t, lines: maskList(t.lines) }))
          : [],
      } : null,
      iptablesV4: Array.isArray(net.iptablesV4)
        ? net.iptablesV4.map((c) => ({ ...c, lines: maskList(c.lines) }))
        : [],
      iptablesV6: Array.isArray(net.iptablesV6)
        ? net.iptablesV6.map((c) => ({ ...c, lines: maskList(c.lines) }))
        : [],
    };
  }

  let sProbe = null;
  if (probe && typeof probe === 'object') {
    sProbe = {
      ...probe,
      probes: Array.isArray(probe.probes)
        ? probe.probes.map((p) => ({ ...p, detail: maskText(p.detail) }))
        : [],
      recentLogs: probe.recentLogs ? {
        pluginErrors: maskList(probe.recentLogs.pluginErrors),
        xrayErrors: maskList(probe.recentLogs.xrayErrors),
        vnodeEvents: maskList(probe.recentLogs.vnodeEvents),
      } : null,
    };
  }

  return { lite: sLite, net: sNet, probe: sProbe };
}

export function buildProcStatusMarkdownReport(liteIn, netIn, probeIn, opts = {}) {
  const sanitized = opts.sanitized !== undefined ? Boolean(opts.sanitized) : true;
  const { lite, net, probe } = sanitizeProcStatusData(liteIn, netIn, probeIn, sanitized);
  if (!lite) return '';
  const sys = lite.system || {};
  const rt = lite.runtime || {};
  const sh = rt.shunt || {};
  const dns = rt.dns || {};
  const nw = rt.network || {};
  const fw = lite.firewallSummary || {};
  const procs = lite.processes?.items || [];
  const bins = lite.binaries?.items || [];
  const checks = lite.checks || [];
  const lvlIcon = { ok: '✅', warn: '⚠️', err: '❌', info: 'ℹ️' };

  const lines = [
    `### fancyss 运行诊断报告 (${sanitized ? '已脱敏' : '原始未脱敏'})`,
    '',
    `- **设备与固件**：\`${sys.model || '-'}\` | ${sys.fwType || '-'} \`${sys.fwVer || '-'}\` | Kernel \`${sys.kernel || '-'}\` (\`${sys.arch || '-'}\`)`,
    `- **插件与状态**：\`${sys.pkgName || '-'} ${sys.pkgVersion || '-'}\` | 状态：**${lite.enabled ? '运行中' : '已关闭'}**${sys.pluginUptimeSec >= 0 ? `（持续 ${formatDiagDuration(sys.pluginUptimeSec)}）` : ''} | 通道：\`${opts.transport || '-'}\``,
    `- **系统资源**：内存已用 ${sys.mem?.usedPct ?? 0}%（可用 ${formatDiagKb(sys.mem?.availKb)} / 总计 ${formatDiagKb(sys.mem?.totalKb)}，fancyss 占 ${formatDiagKb(lite.processes?.totalRssKb)}） | \`/jffs\` 剩余 ${formatDiagKb(sys.jffs?.availKb)} | conntrack \`${sys.conntrack?.count ?? 0}/${sys.conntrack?.max ?? 0}\` | Load \`${sys.loadAvg || '-'}\``,
    `- **代理与分流**：${rt.modeName || '-'} | 核心 \`${rt.proxyCore || '-'}\` | 主出口：${rt.nodeName || '-'}（${rt.nodeType || '-'}）${rt.vnode ? ` | 健康成员 ${rt.vnode.healthyCount}/${rt.vnode.memberCount}` : ''}`,
    `- **Xray 与高级分流**：Xray \`${sh.xrayVersion || '-'}\` (\`${sh.xrayBuild || '-'}\`, \`${sh.xrayCaps || '-'}\`) | API ${sh.xrayApiReady ? '就绪' : '未就绪'} | 设备策略 ${sh.deviceGroupCount ?? 0} 组 / 分流规则 ${sh.ruleGroupCount ?? 0} 条 | \`routeOnly=${sh.routeOnly || '-'}\``,
    `- **DNS 与网络**：${dns.planName || '-'}（${dns.modeName || '-'}）| DNS 重定向 ${(dns.hijackMode === '0' || (!dns.hijackMode && !dns.hijack)) ? '关' : ((dns.hijackMode === '2' || dns.hijackPort === 53) ? '本机:53' : '分流:1053')} | UDP TPROXY ${nw.udpTproxy ? '开' : '关'} | IPv6 ${nw.ipv6Enabled ? (nw.ipv6Deferred ? '待就绪' : '开') : '关'} | 规则日期 \`${nw.ruleDate || '-'}\` | 节点 ${nw.nodeCount ?? 0} 个`,
    `- **入口包计数**：DNS 劫持 \`${fw.dnsHijackPkts || '0'}\` | TCP \`${fw.tcpProxyPkts || '0'}\` | UDP \`${fw.udpProxyPkts || '0'}\` | ipset \`${fw.ipsetCount ?? 0}\` | TPROXY 策略路由 v4=${(fw.tproxyV4Active !== undefined ? fw.tproxyV4Active : Boolean(nw.udpTproxy)) ? (fw.policyRuleV4Ready ? 'OK' : 'MISSING') : 'OFF'} v6=${fw.tproxyV6Active ? (fw.policyRuleV6Ready ? 'OK' : 'MISSING') : 'OFF'}`,
    '',
    '#### 自动体检结论',
    ...checks.map((c) => `- ${lvlIcon[c.level] || '•'} **${c.title}**：${c.detail}`),
    '',
    '#### 核心进程与端口',
    '| 程序 | 状态 | 职责 | PID | 监听端口 | 内存 RSS | 运行时长 |',
    '| :--- | :---: | :--- | :--- | :--- | ---: | ---: |',
    ...procs.map((p) => `| \`${p.name}\` | ${p.running ? '运行中' : '未运行'} | ${p.role} | \`${(p.pids || []).join(',') || '-'}\` | \`${(p.ports || []).map((x) => `:${x}`).join(' ') || '-'}\` | ${formatDiagKb(p.rssKb)} | ${p.running ? formatDiagDuration(p.uptimeSec) : '-'} |`),
    '',
  ];

  if (probe?.probes?.length) {
    lines.push('#### 本地通道自检', '| 检测项 | 端点 | 状态 | 耗时 | 说明 |', '| :--- | :--- | :---: | ---: | :--- |');
    for (const p of probe.probes) {
      lines.push(`| ${p.name} | \`${p.endpoint}\` | ${lvlIcon[p.status] || p.status} | ${p.latencyMs}ms | ${p.detail} |`);
    }
    lines.push('');
  }

  lines.push('<details><summary>组件版本清单 (' + bins.length + ' 项)</summary>', '', '| 组件 | 版本 | 能力/提交 | 说明 |', '| :--- | :--- | :--- | :--- |');
  for (const b of bins) {
    const cap = [b.extra, b.caps].filter(Boolean).join(' / ') || '-';
    const nameCell = b.url ? `[\`${b.name}\`](${b.url})` : `\`${b.name}\``;
    lines.push(`| ${nameCell} | \`${b.version}\` | \`${cap}\` | ${b.note} |`);
  }
  lines.push('', '</details>', '');

  if (net) {
    if (net.ipsets?.length) {
      lines.push(`<details><summary>ipset 规则集合 (${net.ipsets.length} 个)</summary>`, '', '| 集合名 | 类型 | 协议族 | 条目数 | 内存 | 引用 |', '| :--- | :--- | :---: | ---: | ---: | ---: |');
      for (const s of net.ipsets) {
        lines.push(`| \`${s.name}\` | \`${s.type}\` | ${s.family} | ${s.entries} | ${formatDiagBytes(s.memBytes)} | ${s.references} |`);
      }
      lines.push('', '</details>', '');
    }
    if (net.policyRoutes) {
      lines.push('<details><summary>策略路由 (ip rule / TPROXY table)</summary>', '', '```text');
      if (net.policyRoutes.ipv4Rules?.length) lines.push('# ip -4 rule', ...net.policyRoutes.ipv4Rules);
      if (net.policyRoutes.ipv6Rules?.length) lines.push('', '# ip -6 rule', ...net.policyRoutes.ipv6Rules);
      for (const t of net.policyRoutes.tables || []) {
        lines.push('', `# ${t.family} route table ${t.table}`, ...(t.lines || []));
      }
      lines.push('```', '</details>', '');
    }
    if (net.iptablesV4?.length) {
      lines.push(`<details><summary>IPv4 iptables 规则链 (${net.iptablesV4.length} 条链)</summary>`, '', '```text');
      for (const c of net.iptablesV4) {
        lines.push(`=== ${c.table} :: ${c.chain} (active ${c.activeRules}/${c.totalRules}, pkts=${c.packets}) ===`, ...(c.lines || []), '');
      }
      lines.push('```', '</details>', '');
    }
    if (net.iptablesV6?.length) {
      lines.push(`<details><summary>IPv6 ip6tables 规则链 (${net.iptablesV6.length} 条链)</summary>`, '', '```text');
      for (const c of net.iptablesV6) {
        lines.push(`=== ${c.table} :: ${c.chain} (active ${c.activeRules}/${c.totalRules}, pkts=${c.packets}) ===`, ...(c.lines || []), '');
      }
      lines.push('```', '</details>', '');
    }
  }

  if (probe?.recentLogs) {
    const { pluginErrors = [], xrayErrors = [], vnodeEvents = [] } = probe.recentLogs;
    if (pluginErrors.length || xrayErrors.length || vnodeEvents.length) {
      lines.push('<details><summary>近期日志摘录</summary>', '', '```text');
      if (pluginErrors.length) lines.push('# Plugin Log', ...pluginErrors, '');
      if (xrayErrors.length) lines.push('# Xray Log', ...xrayErrors, '');
      if (vnodeEvents.length) lines.push('# VNode Events', ...vnodeEvents, '');
      lines.push('```', '</details>', '');
    }
  }

  return lines.join('\n');
}

export function buildProcStatusHtmlReport(liteIn, netIn, probeIn, opts = {}) {
  const sanitized = opts.sanitized !== undefined ? Boolean(opts.sanitized) : (opts.sanitize !== undefined ? Boolean(opts.sanitize) : true);
  const { lite, net, probe } = sanitizeProcStatusData(liteIn, netIn, probeIn, sanitized);
  const esc = htmlEscape;
  const sys = lite?.system || {};
  const rt = lite?.runtime || {};
  const sh = rt.shunt || {};
  const dns = rt.dns || {};
  const nw = rt.network || {};
  const procs = lite?.processes?.items || [];
  const bins = lite?.binaries?.items || [];
  const checks = lite?.checks || [];

  const chkRows = checks.map((c) => `<div class="chk is-${esc(c.level)}"><b>${esc(c.title)}</b><span>${esc(c.detail)}</span></div>`).join('');
  const procRows = procs.map((p) => `<tr><td><code>${esc(p.name)}</code></td><td class="${p.running ? 'ok' : 'err'}">${p.running ? '运行中' : '未运行'}</td><td>${esc(p.role)}</td><td><code>${esc((p.pids || []).join(',') || '-')}</code></td><td><code>${esc((p.ports || []).map((x) => `:${x}`).join(' ') || '-')}</code></td><td>${esc(formatDiagKb(p.rssKb))}</td><td>${esc(p.running ? formatDiagDuration(p.uptimeSec) : '-')}</td></tr>`).join('');
  const binRows = bins.map((b) => {
    const nameHtml = b.url
      ? `<a href="${esc(b.url)}" target="_blank" rel="noopener noreferrer" style="color:#86d0ff;text-decoration:none;"><code>${esc(b.name)}</code> ↗</a>`
      : `<code>${esc(b.name)}</code>`;
    return `<tr><td>${nameHtml}</td><td><code>${esc(b.version)}</code></td><td><code>${esc([b.extra, b.caps].filter(Boolean).join(' / ') || '-')}</code></td><td>${esc(b.note)}</td></tr>`;
  }).join('');
  const ipsetRows = (net?.ipsets || []).map((s) => `<tr><td><code>${esc(s.name)}</code></td><td><code>${esc(s.type)}</code></td><td>${esc(s.family)}</td><td>${esc(s.entries)}</td><td>${esc(formatDiagBytes(s.memBytes))}</td><td>${esc(s.references)}</td></tr>`).join('');
  const probeRows = (probe?.probes || []).map((p) => `<tr><td>${esc(p.name)}</td><td><code>${esc(p.endpoint)}</code></td><td class="${p.status === 'ok' ? 'ok' : p.status === 'err' ? 'err' : 'warn'}">${esc(p.status.toUpperCase())}</td><td>${esc(p.latencyMs)}ms</td><td>${esc(p.detail)}</td></tr>`).join('');
  const netDump = [];
  if (net?.policyRoutes?.ipv4Rules?.length) netDump.push('=== ip -4 rule ===', ...net.policyRoutes.ipv4Rules, '');
  if (net?.policyRoutes?.ipv6Rules?.length) netDump.push('=== ip -6 rule ===', ...net.policyRoutes.ipv6Rules, '');
  for (const t of net?.policyRoutes?.tables || []) netDump.push(`=== ${t.family} route table ${t.table} ===`, ...(t.lines || []), '');
  for (const c of net?.iptablesV4 || []) netDump.push(`=== IPv4 ${c.table} :: ${c.chain} (${c.activeRules}/${c.totalRules}) ===`, ...(c.lines || []), '');
  for (const c of net?.iptablesV6 || []) netDump.push(`=== IPv6 ${c.table} :: ${c.chain} (${c.activeRules}/${c.totalRules}) ===`, ...(c.lines || []), '');

  return `<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>fancyss 诊断看板${sys.model ? ' - ' + esc(sys.model) : ''}</title>
<style>
  :root { color-scheme: dark; }
  body { margin:0; padding:24px; background:#0d1218; color:#eaf2f8; font:13px/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif; }
  .wrap { max-width:1040px; margin:0 auto; display:flex; flex-direction:column; gap:14px; }
  .head { display:flex; flex-wrap:wrap; align-items:center; justify-content:space-between; gap:10px; padding:16px 18px; border:1px solid rgba(76,181,255,.35); background:#141e28; border-radius:8px; }
  .head h1 { margin:0; font-size:18px; }
  .badge { display:inline-block; padding:3px 10px; border-radius:999px; font-size:11.5px; border:1px solid rgba(82,223,174,.4); background:rgba(34,197,94,.14); color:#77e7a9; }
  .grid { display:grid; grid-template-columns:repeat(auto-fit,minmax(220px,1fr)); gap:10px; }
  .kpi { padding:10px 12px; border:1px solid rgba(255,255,255,.10); background:#141b23; border-radius:6px; }
  .kpi small { display:block; color:#8fa4b3; font-size:11px; margin-bottom:4px; }
  .card { border:1px solid rgba(255,255,255,.11); background:#141b23; border-radius:8px; overflow:hidden; }
  .card h2 { margin:0; padding:10px 14px; font-size:13.5px; background:rgba(255,255,255,.035); border-bottom:1px solid rgba(255,255,255,.08); }
  .chks { padding:10px 14px; display:flex; flex-direction:column; gap:6px; }
  .chk { display:flex; flex-wrap:wrap; gap:8px; padding:7px 10px; border-radius:6px; border-left:3px solid #60a5fa; background:rgba(255,255,255,.03); font-size:12.5px; }
  .chk.is-ok { border-left-color:#34d399; }
  .chk.is-warn { border-left-color:#fbbf24; }
  .chk.is-err { border-left-color:#f87171; }
  .chk span { color:#9cb0bc; }
  table { width:100%; border-collapse:collapse; }
  th, td { padding:7px 12px; text-align:left; border-bottom:1px solid rgba(255,255,255,.06); font-size:12px; }
  th { color:#9cb0bc; font-weight:500; background:rgba(255,255,255,.02); }
  code { font-family:Menlo,Monaco,Consolas,monospace; font-size:11.5px; color:#86d0ff; }
  .ok { color:#77e7a9; font-weight:600; }
  .warn { color:#fbbf24; font-weight:600; }
  .err { color:#ff8d8d; font-weight:600; }
  pre { margin:0; padding:12px 14px; overflow:auto; max-height:480px; font:11.5px/1.45 Menlo,Monaco,Consolas,monospace; color:#d2e0ea; background:#090d12; }
</style>
</head>
<body>
<div class="wrap">
  <div class="head">
    <div>
      <h1>fancyss 运行诊断看板 · ${esc(sys.model || '-')}</h1>
      <div style="color:#9cb0bc;font-size:12px;margin-top:4px;">${esc(sys.pkgName || '-')} ${esc(sys.pkgVersion || '-')} · ${esc(sys.fwType || '-')} ${esc(sys.fwVer || '-')} · Kernel ${esc(sys.kernel || '-')} (${esc(sys.arch || '-')}) · 导出于 ${esc(new Date().toLocaleString())}</div>
    </div>
    <span class="badge">${sanitized ? '已脱敏 · 可直接用于反馈' : '未脱敏完整报告'}</span>
  </div>
  <div class="grid">
    <div class="kpi"><small>运行模式 / 核心</small><b>${esc(rt.modeName || '-')} · ${esc(rt.proxyCore || '-')}</b></div>
    <div class="kpi"><small>主出口 / 虚拟节点</small><b>${esc(rt.nodeName || '-')} (${esc(rt.nodeType || '-')})</b></div>
    <div class="kpi"><small>系统内存 / fancyss 占用</small><b>已用 ${esc(sys.mem?.usedPct ?? 0)}% · 插件 ${esc(formatDiagKb(lite?.processes?.totalRssKb))}</b></div>
    <div class="kpi"><small>/jffs 剩余 · conntrack</small><b>${esc(formatDiagKb(sys.jffs?.availKb))} · ${esc(sys.conntrack?.count ?? 0)}/${esc(sys.conntrack?.max ?? 0)}</b></div>
    <div class="kpi"><small>DNS 与透明代理</small><b>${esc(dns.planName || '-')}(${esc(dns.modeName || '-')}) · UDP ${nw.udpTproxy ? '开' : '关'} · IPv6 ${nw.ipv6Enabled ? '开' : '关'}</b></div>
    <div class="kpi"><small>Xray 能力 / 高级分流</small><b>${esc(sh.xrayVersion || '-')} [${esc(sh.xrayCaps || '-')}] · 设备 ${esc(sh.deviceGroupCount ?? 0)}组 / 规则 ${esc(sh.ruleGroupCount ?? 0)}条</b></div>
  </div>
  <div class="card"><h2>自动体检结论</h2><div class="chks">${chkRows || '<div class="chk">暂无体检数据</div>'}</div></div>
  <div class="card"><h2>核心进程与监听端口（合计内存 ${esc(formatDiagKb(lite?.processes?.totalRssKb))}）</h2><table><thead><tr><th>程序</th><th>状态</th><th>职责</th><th>PID</th><th>监听端口</th><th>内存 RSS</th><th>运行时长</th></tr></thead><tbody>${procRows || '<tr><td colspan="7">暂无进程数据</td></tr>'}</tbody></table></div>
  ${probeRows ? `<div class="card"><h2>本地通道自检</h2><table><thead><tr><th>项目</th><th>端点</th><th>状态</th><th>耗时</th><th>说明</th></tr></thead><tbody>${probeRows}</tbody></table></div>` : ''}
  ${ipsetRows ? `<div class="card"><h2>ipset 规则集合</h2><table><thead><tr><th>集合名</th><th>类型</th><th>协议族</th><th>条目数</th><th>内存</th><th>引用</th></tr></thead><tbody>${ipsetRows}</tbody></table></div>` : ''}
  <div class="card"><h2>组件版本清单</h2><table><thead><tr><th>程序</th><th>版本</th><th>提交 / 能力</th><th>说明</th></tr></thead><tbody>${binRows || '<tr><td colspan="4">暂无版本数据</td></tr>'}</tbody></table></div>
  ${netDump.length ? `<div class="card"><h2>策略路由与防火墙快照</h2><pre>${esc(netDump.join('\n'))}</pre></div>` : ''}
</div>
</body>
</html>`;
}

// Format plugin continuous uptime seconds into concise readable duration
export function formatPluginUptime(totalSeconds) {
  const sec = Math.floor(Number(totalSeconds));
  if (!Number.isFinite(sec) || sec < 0) return '';
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = sec % 60;
  const pad = (n) => String(n).padStart(2, '0');
  if (d > 0) return `${d}天 ${h}时 ${m}分`;
  if (h > 0) return `${h}时 ${m}分 ${pad(s)}秒`;
  if (m > 0) return `${m}分 ${pad(s)}秒`;
  return `${s}秒`;
}

// Parse legacy status text ("国外链接 【2026-12-23 11:09:04】 ✓ 206 ms") into structured D3 metric
export function parseProbeDisplay(rawText, kind, enabled) {
  const label = kind === 'ipv6' ? 'IPv6' : kind === 'china' ? '国内' : '国外';
  const text = String(rawText || '').trim();
  if (!enabled) {
    return { label, value: '--', unit: '', time: '', tone: 'off', raw: text || `${label}未开启` };
  }
  const timeMatch = text.match(/【(?:\d{4}-\d{2}-\d{2}\s+)?(\d{2}:\d{2}:\d{2})】/);
  const time = timeMatch ? timeMatch[1] : '';
  const msMatch = text.match(/(\d+(?:\.\d+)?)\s*ms/i);
  const isErr = /[×✗]|(?:\bX\b)|失败|异常|Problem|超时|timeout/i.test(text);
  const isOk = text.includes('✓') || (!!msMatch && !isErr);
  if (isOk && msMatch) {
    return { label, value: String(Math.round(Number(msMatch[1]))), unit: 'ms', time, tone: 'ok', raw: text };
  }
  if (isOk) {
    return { label, value: '正常', unit: '', time, tone: 'ok', raw: text };
  }
  if (isErr) {
    return { label, value: '异常', unit: '', time, tone: 'err', raw: text };
  }
  return { label, value: 'Waiting', unit: '', time, tone: 'wait', raw: text || `${label}等待探测...` };
}
