// Safe inline rich-text tokenizer and lightweight syntax highlighter for HintModal.
// Zero raw HTML / v-html injection: every token is rendered as native Vue nodes.

export const HINT_SIZE_WIDTHS = Object.freeze({
  sm: 480,
  md: 620,
  lg: 740,
  xl: 840,
});

const INLINE_RE = /(`[^`]+`|\*\*[^*]+\*\*|\[[^\]]+\]\(https?:\/\/[^)\s]+\))/g;

/**
 * Parse inline markdown-lite (`code`, **bold**, [label](https://...)) into safe tokens.
 * @param {string} raw
 * @returns {Array<{ kind: 'text'|'code'|'strong'|'link', text: string, href?: string }>}
 */
export function parseInlineTokens(raw) {
  const str = String(raw ?? '');
  if (!str) return [];
  const out = [];
  let last = 0;
  let m;
  INLINE_RE.lastIndex = 0;
  while ((m = INLINE_RE.exec(str)) !== null) {
    if (m.index > last) {
      out.push({ kind: 'text', text: str.slice(last, m.index) });
    }
    const tok = m[0];
    if (tok.startsWith('`') && tok.endsWith('`')) {
      out.push({ kind: 'code', text: tok.slice(1, -1) });
    } else if (tok.startsWith('**') && tok.endsWith('**')) {
      out.push({ kind: 'strong', text: tok.slice(2, -2) });
    } else if (tok.startsWith('[')) {
      const sep = tok.indexOf('](');
      if (sep > 1 && tok.endsWith(')')) {
        const label = tok.slice(1, sep);
        const href = tok.slice(sep + 2, -1);
        if (/^https?:\/\//i.test(href)) {
          out.push({ kind: 'link', text: label, href });
        } else {
          out.push({ kind: 'text', text: tok });
        }
      } else {
        out.push({ kind: 'text', text: tok });
      }
    }
    last = m.index + tok.length;
  }
  if (last < str.length) {
    out.push({ kind: 'text', text: str.slice(last) });
  }
  return out;
}

function tokenizeJsonLine(line) {
  const trimmed = line.trim();
  if (trimmed.startsWith('//')) {
    return [{ cls: 'comment', text: line }];
  }
  const tokens = [];
  const re = /(\/\/.*$)|("(?:\\.|[^"\\])*")(\s*:)?|\b(true|false|null)\b|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|([{}\[\]:,])/g;
  let last = 0;
  let m;
  while ((m = re.exec(line)) !== null) {
    if (m.index > last) tokens.push({ cls: '', text: line.slice(last, m.index) });
    if (m[1]) {
      tokens.push({ cls: 'comment', text: m[1] });
    } else if (m[2]) {
      if (m[3]) {
        tokens.push({ cls: 'key', text: m[2] });
        tokens.push({ cls: 'punct', text: m[3] });
      } else {
        tokens.push({ cls: 'str', text: m[2] });
      }
    } else if (m[4]) {
      tokens.push({ cls: 'bool', text: m[4] });
    } else if (m[5]) {
      tokens.push({ cls: 'num', text: m[5] });
    } else if (m[6]) {
      tokens.push({ cls: 'punct', text: m[6] });
    }
    last = m.index + m[0].length;
  }
  if (last < line.length) tokens.push({ cls: '', text: line.slice(last) });
  return tokens.length ? tokens : [{ cls: '', text: '' }];
}

function tokenizeConfLine(line) {
  if (/^\s*#/.test(line)) {
    return [{ cls: 'comment', text: line }];
  }
  const hashIdx = line.indexOf(' #');
  const main = hashIdx >= 0 ? line.slice(0, hashIdx) : line;
  const comment = hashIdx >= 0 ? line.slice(hashIdx) : '';
  const eqIdx = main.indexOf('=');
  const tokens = [];
  if (eqIdx > 0) {
    tokens.push({ cls: 'key', text: main.slice(0, eqIdx) });
    tokens.push({ cls: 'punct', text: '=' });
    const val = main.slice(eqIdx + 1);
    const valRe = /(\/)|(\b\d{1,3}(?:\.\d{1,3}){3}(?:\/\d+)?(?::\d+)?\b|\b[0-9a-fA-F:]{3,}::[0-9a-fA-F:]*(?:\/\d+)?\b)/g;
    let last = 0;
    let m;
    while ((m = valRe.exec(val)) !== null) {
      if (m.index > last) tokens.push({ cls: 'str', text: val.slice(last, m.index) });
      if (m[1]) tokens.push({ cls: 'punct', text: m[1] });
      else if (m[2]) tokens.push({ cls: 'num', text: m[2] });
      last = m.index + m[0].length;
    }
    if (last < val.length) tokens.push({ cls: 'str', text: val.slice(last) });
  } else if (main) {
    tokens.push({ cls: '', text: main });
  }
  if (comment) tokens.push({ cls: 'comment', text: comment });
  return tokens.length ? tokens : [{ cls: '', text: '' }];
}

function tokenizeShellLine(line) {
  if (/^\s*#/.test(line)) {
    return [{ cls: 'comment', text: line }];
  }
  const tokens = [];
  const re = /(#.*$)|("(?:\\.|[^"\\])*"|'[^']*')|(^|\s)((?:sudo|ipconfig|dscacheutil|killall|systemd-resolve|resolvectl|dig|nslookup|curl|ping)\b)|(^|\s)(--?[a-zA-Z0-9_-]+|\/[a-zA-Z0-9_-]+)|(https?:\/\/\S+|\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b)/g;
  let last = 0;
  let m;
  while ((m = re.exec(line)) !== null) {
    if (m.index > last) tokens.push({ cls: '', text: line.slice(last, m.index) });
    if (m[1]) tokens.push({ cls: 'comment', text: m[1] });
    else if (m[2]) tokens.push({ cls: 'str', text: m[2] });
    else if (m[4]) {
      if (m[3]) tokens.push({ cls: '', text: m[3] });
      tokens.push({ cls: 'kw', text: m[4] });
    } else if (m[6]) {
      if (m[5]) tokens.push({ cls: '', text: m[5] });
      tokens.push({ cls: 'flag', text: m[6] });
    } else if (m[7]) tokens.push({ cls: 'num', text: m[7] });
    last = m.index + m[0].length;
  }
  if (last < line.length) tokens.push({ cls: '', text: line.slice(last) });
  return tokens.length ? tokens : [{ cls: '', text: '' }];
}

function tokenizeRuleLine(line) {
  if (/^\s*(?:#|\/\/)/.test(line)) {
    return [{ cls: 'comment', text: line }];
  }
  const commentMatch = line.match(/\s+(?:#|\/\/).*$/);
  const main = commentMatch ? line.slice(0, commentMatch.index) : line;
  const comment = commentMatch ? commentMatch[0] : '';
  const tokens = [];
  const re = /(✅|❌)|(\b(?:vless|vmess|trojan|ss|ssr|hysteria2|hy2|anytls|mierus?|tuic|socks5|https?|tls|tcp|udp):\/\/)|(\b\d{1,3}(?:\.\d{1,3}){3}(?:\/\d+)?(?::\d+)?\b|\b[0-9a-fA-F:]*::[0-9a-fA-F:]*(?:\/\d+)?\b|\b\d{1,5}-\d{1,5}\b|:\d{1,5}\b)|([\^$|()\[\]{},])/g;
  let last = 0;
  let m;
  while ((m = re.exec(main)) !== null) {
    if (m.index > last) tokens.push({ cls: 'str', text: main.slice(last, m.index) });
    if (m[1]) tokens.push({ cls: m[1] === '✅' ? 'ok' : 'err', text: m[1] });
    else if (m[2]) tokens.push({ cls: 'kw', text: m[2] });
    else if (m[3]) tokens.push({ cls: 'num', text: m[3] });
    else if (m[4]) tokens.push({ cls: 'op', text: m[4] });
    last = m.index + m[0].length;
  }
  if (last < main.length) tokens.push({ cls: 'str', text: main.slice(last) });
  if (comment) tokens.push({ cls: 'comment', text: comment });
  return tokens.length ? tokens : [{ cls: '', text: '' }];
}

/**
 * Lightweight zero-dependency syntax tokenizer for HintModal code blocks.
 * @param {string} code
 * @param {'json'|'conf'|'shell'|'rule'|'text'} [lang='text']
 * @returns {Array<Array<{ cls: string, text: string }>>}
 */
export function tokenizeCode(code, lang = 'text') {
  const lines = String(code ?? '').replace(/\r\n/g, '\n').split('\n');
  const mode = String(lang || 'text').toLowerCase();
  if (mode === 'json') return lines.map(tokenizeJsonLine);
  if (mode === 'conf' || mode === 'dnsmasq') return lines.map(tokenizeConfLine);
  if (mode === 'shell' || mode === 'sh' || mode === 'bash') return lines.map(tokenizeShellLine);
  if (mode === 'rule' || mode === 'regex') return lines.map(tokenizeRuleLine);
  return lines.map((l) => [{ cls: '', text: l }]);
}

/**
 * Normalize a hint entry from HINTS catalog into a uniform structure for HintModal.
 * Supports modern `{ size, blocks, tabs }` schema cleanly.
 */
export function normalizeHintContent(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const size = HINT_SIZE_WIDTHS[raw.size] ? raw.size : 'md';
  const tabs = Array.isArray(raw.tabs) && raw.tabs.length > 0
    ? raw.tabs.map((t, idx) => ({
      id: String(t.id || `tab_${idx}`),
      label: String(t.label || `说明 ${idx + 1}`),
      blocks: Array.isArray(t.blocks) ? t.blocks : [],
    }))
    : [];
  const blocks = Array.isArray(raw.blocks) ? raw.blocks : [];
  return {
    title: String(raw.title || '使用说明'),
    badge: raw.badge ? String(raw.badge) : '',
    size,
    widthPx: HINT_SIZE_WIDTHS[size],
    tabs,
    blocks,
  };
}

/**
 * Flatten all visible text inside a hint entry (for search / unit tests).
 */
export function extractHintPlainText(raw) {
  const norm = normalizeHintContent(raw);
  if (!norm) return '';
  const parts = [norm.title, norm.badge];
  const walkBlocks = (list) => {
    for (const b of list || []) {
      if (!b || typeof b !== 'object') continue;
      if (b.title) parts.push(b.title);
      if (b.text) parts.push(b.text);
      if (b.code) parts.push(b.code);
      if (Array.isArray(b.items)) {
        for (const it of b.items) {
          if (typeof it === 'string') parts.push(it);
          else if (it && typeof it === 'object') {
            if (it.label) parts.push(it.label);
            if (it.lead) parts.push(it.lead);
            if (it.text) parts.push(it.text);
            if (Array.isArray(it.steps)) parts.push(it.steps.join(' '));
          }
        }
      }
      if (Array.isArray(b.headers)) parts.push(b.headers.join(' '));
      if (Array.isArray(b.rows)) {
        for (const r of b.rows) {
          if (Array.isArray(r)) parts.push(r.join(' '));
        }
      }
    }
  };
  walkBlocks(norm.blocks);
  for (const t of norm.tabs) {
    parts.push(t.label);
    walkBlocks(t.blocks);
  }
  return parts.filter(Boolean).join('\n');
}
