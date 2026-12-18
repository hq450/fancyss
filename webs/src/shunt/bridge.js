// Bridge adapter connecting the Vue 3 Advanced Shunting app to either:
// 1. Live window.FssBridge provided by Module_shadowsocks.asp on the router, OR
// 2. Rich standalone mock bridge for local Vite dev / automated visual verification.

import { normalizeProfiles } from './schema.js';

export function createMockBridge() {
  const listeners = new Set();
  let skin = 'ASUSWRT';
  let mainMode = 7;

  const nodes = [
    { id: '1', name: '🇭🇰 香港 BGP 01', identity: 'hk01', group: '极速机场', type: 4, typeName: 'VLESS', cfgErr: '', shuntSupported: true },
    { id: '2', name: '🇸🇬 新加坡 流媒体', identity: 'sg01', group: '极速机场', type: 4, typeName: 'VLESS', cfgErr: '', shuntSupported: true },
    { id: '3', name: '🇺🇸 美国 AI 专线', identity: 'us01', group: '极速机场', type: 4, typeName: 'VLESS', cfgErr: '', shuntSupported: true },
    { id: '4', name: '🇯🇵 日本 东京 02', identity: 'jp02', group: '备用机场', type: 8, typeName: 'Hysteria2', cfgErr: '', shuntSupported: true },
    { id: '5', name: '🛡️ 自建 VPS (洛杉矶)', identity: 'vps1', group: '手动节点', type: 4, typeName: 'VLESS-REALITY', cfgErr: '', shuntSupported: true },
  ];

  const presets = [
    { id: 'openai', name: 'AI 服务', group: '代理与平台', sampleDomains: ['chatgpt.com', 'openai.com', 'claude.ai', 'gemini.google.com'] },
    { id: 'streaming', name: '流媒体合集', group: '流媒体与娱乐', sampleDomains: ['netflix.com', 'disneyplus.com', 'hulu.com', 'youtube.com'] },
    { id: 'youtube', name: 'YouTube', group: '流媒体与娱乐', sampleDomains: ['youtube.com', 'youtu.be', 'googlevideo.com'] },
    { id: 'github', name: 'GitHub', group: '网络与工具', sampleDomains: ['github.com', 'githubusercontent.com'] },
    { id: 'crypto', name: '加密货币', group: '代理与平台', sampleDomains: ['binance.com', 'okx.com', 'coinbase.com'] },
    { id: 'telegram', name: 'Telegram', group: '代理与平台', sampleDomains: ['t.me', 'telegram.org'] },
    { id: 'google', name: 'Google', group: '代理与平台', sampleDomains: ['google.com', 'googleapis.com'] },
    { id: 'apple', name: 'Apple 服务', group: '直连推荐', sampleDomains: ['apple.com', 'icloud.com'] },
    { id: 'ads', name: '广告拦截', group: '网络与工具', sampleDomains: ['doubleclick.net', 'googlesyndication.com'] },
  ];

  const lanDevices = [
    { name: '客厅 Apple TV', ip: '192.168.3.22', mac: 'A4:83:E7:11:22:33', online: true },
    { name: '书房主力 PC', ip: '192.168.3.10', mac: 'D8:BB:C1:44:55:66', online: true },
    { name: '群晖 NAS', ip: '192.168.3.88', mac: '00:11:32:77:88:99', online: true },
    { name: 'Nintendo Switch', ip: '192.168.3.55', mac: '98:B6:E9:AA:BB:CC', online: true },
    { name: '小米扫地机器人', ip: '192.168.3.120', mac: '64:90:C1:DD:EE:FF', online: true },
  ];

  let profiles = normalizeProfiles({
    version: 1,
    ingress_mode: 'chnroute',
    default_gate: { ports: 'common', custom_ports: '', udp: true, quic_block: true },
    default_acl_mode: 2,
    kernel_cards: [
      {
        id: 'kc_iot',
        enabled: true,
        name: '小米扫地机器人 (IoT)',
        match_mode: 'mac',
        ip: '',
        mac: '64:90:C1:DD:EE:FF',
        mode: 0,
        ports: 'common',
        udp: false,
        quic_block: false,
        outbound_policy: 'follow_shunt',
      },
      {
        id: 'kc_switch',
        enabled: true,
        name: 'Nintendo Switch',
        match_mode: 'ip_mac',
        ip: '192.168.3.55',
        mac: '98:B6:E9:AA:BB:CC',
        mode: 3,
        ports: 'all',
        udp: true,
        quic_block: false,
        outbound_policy: 'follow_shunt',
      },
    ],
    xray_cards: [
      {
        id: 'xc_pc',
        enabled: true,
        name: '书房主力 PC',
        icon: 'pc',
        ip: '192.168.3.10',
        mac_hint: 'D8:BB:C1:44:55:66',
        gate: { ports: 'all', custom_ports: '', udp: true, quic_block: true },
        rules: [
          { id: 'r_pc_ads', enabled: true, name: '广告拦截', match_type: 'preset', preset_id: 'ads', network: 'tcp,udp', port: '', target: { kind: 'block' } },
          { id: 'r_pc_ai', enabled: true, name: 'AI 服务', match_type: 'preset', preset_id: 'openai', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '3', identity: 'us01' } },
          { id: 'r_pc_crypto', enabled: true, name: '加密货币', match_type: 'preset', preset_id: 'crypto', network: 'tcp', port: '443', target: { kind: 'node', node_id: '4', identity: 'jp02' } },
          { id: 'r_pc_yt', enabled: true, name: 'YouTube', match_type: 'preset', preset_id: 'youtube', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '1', identity: 'hk01' } },
          { id: 'r_pc_bt', enabled: false, name: 'P2P 下载', match_type: 'protocol', protocol: ['bittorrent'], network: 'tcp,udp', port: '', target: { kind: 'direct' } },
        ],
        default_target: { kind: 'node', node_id: '5', identity: 'vps1' },
        outbound_order: ['direct', 'block', 'node:3', 'node:4', 'node:1', 'node:5'],
      },
      {
        id: 'xc_tv',
        enabled: true,
        name: '客厅 Apple TV',
        icon: 'tv',
        ip: '192.168.3.22',
        mac_hint: 'A4:83:E7:11:22:33',
        gate: { ports: 'all', custom_ports: '', udp: true, quic_block: true },
        rules: [
          { id: 'r_tv_stream', enabled: true, name: '流媒体合集', match_type: 'preset', preset_id: 'streaming', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '2', identity: 'sg01' } },
        ],
        default_target: { kind: 'direct' },
        outbound_order: ['direct', 'block', 'node:2'],
      },
      {
        id: 'xc_nas',
        enabled: true,
        name: '群晖 NAS',
        icon: 'nas',
        ip: '192.168.3.88',
        mac_hint: '00:11:32:77:88:99',
        gate: { ports: 'all', custom_ports: '', udp: true, quic_block: false },
        rules: [
          { id: 'r_nas_bt', enabled: true, name: 'BitTorrent', match_type: 'protocol', protocol: ['bittorrent'], network: 'tcp,udp', port: '', target: { kind: 'direct' } },
          { id: 'r_nas_gh', enabled: true, name: 'GitHub', match_type: 'preset', preset_id: 'github', network: 'tcp', port: '443', target: { kind: 'node', node_id: '2', identity: 'sg01' } },
        ],
        default_target: { kind: 'direct' },
        outbound_order: ['direct', 'block', 'node:2'],
      },
    ],
    remaining_xray: {
      rules: [
        { id: 'r_rem_ai', enabled: true, name: 'AI 服务', match_type: 'preset', preset_id: 'openai', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '3', identity: 'us01' } },
        { id: 'r_rem_stream', enabled: true, name: '流媒体合集', match_type: 'preset', preset_id: 'streaming', network: 'tcp,udp', port: '', target: { kind: 'node', node_id: '2', identity: 'sg01' } },
      ],
      default_target: { kind: 'main' },
      outbound_order: ['direct', 'block', 'main', 'node:3', 'node:2'],
    },
  });

  const stats = {
    traffic_ready: 1,
    summary: {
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
    },
  };

  const emit = () => listeners.forEach((fn) => fn());

  return {
    isMock: true,
    getSkin: () => skin,
    setSkin(next) {
      skin = next;
      emit();
    },
    getMainMode: () => mainMode,
    setMainMode(next) {
      mainMode = Number(next);
      emit();
    },
    getCurrentNode: () => nodes[0],
    getNodes: () => nodes,
    getPresets: () => presets,
    getLanDevices: () => lanDevices,
    getLimits: () => ({ maxRules: 64, maxTargets: 16, isLite: false }),
    async loadProfiles() {
      return JSON.parse(JSON.stringify(profiles));
    },
    async saveProfiles(next) {
      profiles = normalizeProfiles(next);
      return { ok: true, message: '配置已暂存（预览模式）' };
    },
    async applyChanges(next) {
      profiles = normalizeProfiles(next);
      return { ok: true, mode: mainMode === 7 ? 'hot' : 'acl', message: mainMode === 7 ? '已通过 Xray 热重载生效' : '已热更新内核直控规则' };
    },
    getTrafficStats: () => stats,
    onUpdate(cb) {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    openCustomPresetManager() {
      alert('在路由器端将打开自定义规则合集管理器');
    },
    openNodeEditor(nodeId) {
      alert(`在路由器端将跳转编辑节点 #${nodeId}`);
    },
  };
}

export function resolveBridge(customBridge) {
  if (customBridge) return customBridge;
  if (typeof window !== 'undefined' && window.FssBridge) return window.FssBridge;
  return createMockBridge();
}
