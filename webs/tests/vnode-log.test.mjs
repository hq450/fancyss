import test from 'node:test';
import assert from 'node:assert/strict';
import {
  VNODE_LOG_MODES,
  buildVNodeLogContext,
  formatVNodeEvent,
  parseVNodeLogText,
  vnodeEventsToPlainText,
} from '../src/shunt/vnode-log.js';

test('vnode-log formats fast_yield, compete, cooldown, tolerance, and manual events cleanly', () => {
  assert.equal(VNODE_LOG_MODES.length, 3);
  const ctx = buildVNodeLogContext({
    groups: [
      { id: 'grp_hk', name: '香港优选', strategy: 'least_load', members: [{ node_id: '5', label_snapshot: '🇭🇰 香港 05' }] },
      { id: 'grp_jp', name: '日本容灾', strategy: 'failover', members: [] },
    ],
    nodes: [
      { id: '1', name: '🇭🇰 香港 01' },
      { id: '2', name: '🇭🇰 香港 02' },
    ],
  });

  const raw = [
    JSON.stringify({ ts: 1798425600, bal: 'bal_grp_hk', strat: 'leastload', lvl: 1, ev: 'fast_yield', sub: 'c1', from: 'proxy1', to: 'proxy2', cnt: 3, lim: 3, tr: 41, td: 2, tf: 0, ta: 6, ts_s: 45 }),
    JSON.stringify({ ts: 1798425660, bal: 'bal_grp_hk', strat: 'leastload', lvl: 1, ev: 'compete', from: 'proxy2', to: 'proxy5', fr: 68, fd: 8, ff: 0, fa: 6, fs: 84, tr: 40, td: 3, tf: 0, ta: 6, ts_s: 46, tol: 30 }),
    JSON.stringify({ ts: 1798425700, bal: 'bal_grp_hk', strat: 'leastload', lvl: 2, ev: 'compete_cooldown', from: 'proxy5', to: 'proxy5', cand: 'proxy1', fr: 55, fd: 3, ff: 0, fa: 6, fs: 61, tr: 32, td: 1, tf: 0, ta: 6, ts_s: 34, tol: 30, rem: 112 }),
    JSON.stringify({ ts: 1798425720, bal: 'bal_grp_jp', strat: 'failover', lvl: 1, ev: 'failback', from: 'proxy2', to: 'proxy1', tr: 48 }),
  ].join('\n');

  const allHk = parseVNodeLogText(raw, ctx, { balancerTag: 'bal_grp_hk', newestFirst: false });
  assert.equal(allHk.length, 3);
  assert.match(allHk[0].plainLine, /虚拟节点「香港优选」 🇭🇰 香港 01 → 🇭🇰 香港 02，原因：主动让位（连续发生 3 次故障/);
  assert.match(allHk[1].plainLine, /竞争取代（🇭🇰 香港 05 40ms，抖动 3ms，0 失败，得分 46；原 🇭🇰 香港 02 68ms，抖动 8ms，0 失败，得分 84，领先 38 > 容差 30ms）/);
  assert.match(allHk[2].plainLine, /冷却期内，竞争取代未触发（剩余 112s/);

  const switchOnly = parseVNodeLogText(raw, ctx, { balancerTag: 'bal_grp_hk', switchOnly: true, newestFirst: true });
  assert.equal(switchOnly.length, 2);
  assert.equal(switchOnly[0].ev, 'compete');
  assert.equal(switchOnly[1].ev, 'fast_yield');

  const plain = vnodeEventsToPlainText(switchOnly);
  assert.equal(plain.split('\n').length, 2);

  const lockEv = formatVNodeEvent({ ts: 1798425800, bal: 'bal_grp_hk', ev: 'manual_lock', sub: 'lock', from: 'proxy2', to: 'proxy1' }, ctx);
  assert.equal(lockEv.isSwitch, true);
  assert.equal(lockEv.transitionText, '🇭🇰 香港 02 → 🇭🇰 香港 01');
  assert.match(lockEv.reasonText, /手动锁定出口至 🇭🇰 香港 01（原自动出口 🇭🇰 香港 02，暂停自动调度）/);

  const switchLockEv = formatVNodeEvent({ ts: 1798425810, bal: 'bal_grp_hk', ev: 'manual_lock', sub: 'switch', from: 'proxy1', to: 'proxy5' }, ctx);
  assert.equal(switchLockEv.transitionText, '🇭🇰 香港 01 → 🇭🇰 香港 05');
  assert.match(switchLockEv.reasonText, /手动切换固定出口（🇭🇰 香港 01 → 🇭🇰 香港 05）/);

  const unlockEv = formatVNodeEvent({
    ts: 1798425820, bal: 'bal_grp_hk', strat: 'leastload', ev: 'manual_unlock',
    from: 'proxy5', to: 'proxy2', tr: 43, td: 1, tf: 0, ta: 6, ts_s: 45,
  }, ctx);
  assert.equal(unlockEv.isSwitch, true);
  assert.equal(unlockEv.transitionText, '🇭🇰 香港 05 → 🇭🇰 香港 02');
  assert.match(unlockEv.reasonText, /解除手动锁定（原锁定 🇭🇰 香港 05），恢复自动调度 → 自动选定 🇭🇰 香港 02（43ms，抖动 1ms，0 失败，得分 45）/);

  const unlockMultiEv = formatVNodeEvent({ ts: 1798425830, bal: 'bal_grp_hk', strat: 'roundrobin', ev: 'manual_unlock', sub: 'multi', from: 'proxy5' }, ctx);
  assert.equal(unlockMultiEv.transitionText, '🇭🇰 香港 05 → 自动调度');
  assert.match(unlockMultiEv.reasonText, /恢复自动调度（多出口均衡）/);
});
