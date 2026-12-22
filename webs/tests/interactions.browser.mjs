// Node 22 + Chrome. Start the Vite demo first, then run:
// CHROME_BIN=/path/to/chrome node tests/interactions.browser.mjs
// A fresh browser profile keeps this test independent of existing preview tabs.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';

const url = process.env.FSS_PREVIEW_URL || 'http://127.0.0.1:5179/';
const chrome = process.env.CHROME_BIN;
assert(chrome, 'Set CHROME_BIN to a Chrome or chrome-headless-shell executable');
const dir = await mkdtemp(path.join(os.tmpdir(), 'fss-ui-'));
const proc = spawn(chrome, [
  '--headless', '--disable-gpu', '--no-first-run', '--disable-background-networking',
  '--remote-debugging-port=0', '--user-data-dir='+dir, 'about:blank',
], { stdio: 'ignore' });
let ws;
let seq = 0;
const calls = new Map();
async function poll(fn, what) {
  for (let i = 0; i < 100; i++) {
    if (await fn()) return;
    await sleep(60);
  }
  throw new Error('Timed out: ' + what);
}
function send(method, params = {}) {
  return new Promise((resolve, reject) => {
    const id = ++seq;
    const timer = setTimeout(() => reject(new Error('CDP timeout ' + method)), 8000);
    calls.set(id, msg => {
      clearTimeout(timer);
      if (msg.error) reject(new Error(msg.error.message));
      else resolve(msg.result);
    });
    ws.send(JSON.stringify({id, method, params}));
  });
}
async function evaluate(expression) {
  const msg = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
  if (msg.exceptionDetails) throw new Error(msg.exceptionDetails.exception?.description || msg.exceptionDetails.text);
  return msg.result.value;
}
async function reload() {
  const previous = await evaluate('performance.timeOrigin');
  await send('Page.reload');
  await poll(async () => {
    const current = await evaluate('performance.timeOrigin').catch(() => null);
    return current && previous !== current;
  },'reload navigation');
}
const element = (selector, i = 0) => 'document.querySelectorAll('+JSON.stringify(selector)+')['+i+']';
const order = selector => evaluate('[...document.querySelectorAll('+JSON.stringify(selector)+')].map(e=>e.innerText.trim())');
async function center(selector, i = 0) {
  await evaluate(element(selector, i)+'.scrollIntoView({block:"center",behavior:"instant"})');
  await sleep(60);
}
async function point(selector, i = 0, fraction = 0.5) {
  const b = await evaluate(element(selector,i)+'.getBoundingClientRect().toJSON()');
  return {x: b.x + b.width * fraction, y: b.y + b.height / 2};
}
async function press(p) {
  await send('Input.dispatchMouseEvent', { type: 'mousePressed', ...p, button:'left', buttons:1, clickCount:1 });
}
async function release(p) {
  await send('Input.dispatchMouseEvent', { type:'mouseReleased', ...p, button:'left', buttons:0, clickCount:1 });
  await sleep(40);
}
async function click(selector, i = 0, fraction = 0.5) {
  await center(selector, i);
  const p = await point(selector, i, fraction);
  await press(p);
  await release(p);
}
const valueOf = sel => evaluate(element(sel)+'.value');
const kernelMode = '#fss-card-kc_switch .fss-gate-mode button.fss-ingress-trigger';
const defaultMode = '#fss-card-default_kernel .fss-gate-mode button.fss-ingress-trigger';
const pc = '#fss-card-xc_pc ';
const pcMode = pc + '.fss-gate-mode button.fss-ingress-trigger';
const xrayMode = pc + '.fss-gate-ingress button.fss-ingress-trigger';
const kernelOptions = ['0','1','2','3','5','6','7'];
const xrayOptions = ['chnroute','on_demand','all'];
const defaultOptions = ['follow','0'];
// The menu may be teleported to body. Only one picker should be open.
const menu = '.fss-ingress-menu';
const item = menu + ' button.fss-ingress-item';

async function escapeKey() {
  for (const type of ['keyDown','keyUp']) {
    await send('Input.dispatchKeyEvent',{type,key:'Escape',code:'Escape',windowsVirtualKeyCode:27});
  }
}

async function activate(selector, touch, inMenu = false) {
  if (inMenu) {
    // Only reveal a clipped item inside its scrollable popup. Scrolling the
    // whole page to center a menu item can dismiss a fixed-position picker.
    await evaluate(element(selector)+'.scrollIntoView({block:"nearest",behavior:"instant"})');
    await sleep(40);
  } else await center(selector);
  const p = await point(selector);
  assert(await evaluate(element(selector)+'.contains(document.elementFromPoint('+p.x+','+p.y+'))'), selector+' obscured');
  if (touch) {
    await send('Input.dispatchTouchEvent',{type:'touchStart',touchPoints:[{...p,id:1}]});
    await sleep(55);
    await send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
  } else {
    await press(p);
    await release(p);
  }
}

async function openModes(trigger, expected, touch = false) {
  const selected = await valueOf(trigger);
  await activate(trigger,touch);
  await poll(()=>evaluate(element(trigger)+'.ariaExpanded === "true" && document.querySelectorAll("'+menu+'").length === 1'), 'open '+trigger);
  await evaluate('new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(()=>resolve(true))))');
  const choices = await evaluate(`[...document.querySelectorAll('${item}')].map(el=>{
    const sub = el.querySelector('.fss-ingress-item-sub');
    return {value:el.dataset.value,active:el.classList.contains('is-active') || el.classList.contains('active'),
      description:sub?.getBoundingClientRect().height > 0 ? sub.innerText.trim() : ''};
  })`);
  assert.deepEqual(choices.map(c=>c.value).sort(), [...expected].sort(), trigger+' options');
  assert.deepEqual(choices.filter(c=>c.active).map(c=>c.value), [selected], trigger+' active mode');
  assert(choices.every(c=>c.description),trigger+' missing mode description');
  const fits = await evaluate(`(() => {
    const el = document.querySelector('${menu}');
    const r = el.getBoundingClientRect(), v = visualViewport;
    return r.width > 0 && r.height > 0 && r.left >= v.offsetLeft - 1 && r.top >= v.offsetTop - 1 &&
      r.right <= v.offsetLeft + v.width + 1 && r.bottom <= v.offsetTop + v.height + 1 &&
      el.scrollWidth <= el.clientWidth + 1;
  })()`);
  assert(fits,trigger+' menu clipped or horizontally overflowing');
}

async function menuClosed(trigger) {
  await poll(()=>evaluate(element(trigger)+'.ariaExpanded === "false" && !document.querySelector("'+menu+'")'), 'close '+trigger);
}

async function chooseMode(trigger, value, options, touch = false) {
  await openModes(trigger,options,touch);
  await activate(item+'[data-value="'+value+'"]',touch,true);
  await menuClosed(trigger);
  // Xray global mode is committed only after the separate confirmation.
  if (value !== 'all') await poll(async()=>await valueOf(trigger) === value, trigger+' select '+value);
}

async function cancelModes(trigger, expected) {
  const before = await valueOf(trigger);
  await openModes(trigger,expected);
  await escapeKey();
  await menuClosed(trigger);
  assert.equal(await valueOf(trigger),before,'Escape must preserve the selected mode');
}

async function change(selector, value) {
  await evaluate(`(() => {
    const el = ${element(selector)};
    el.value = ${JSON.stringify(value)};
    el.dispatchEvent(new Event(el.tagName === 'SELECT' ? 'change' : 'input', { bubbles: true }));
  })()`);
  await sleep(30);
}
async function drag(selector, label, from, to, {cancel=false, touch=false} = {}) {
  const before = await order(label);
  await center(selector, from);
  const a = await point(selector, from);
  const b = await point(selector, to);
  const finger = (type, p) => send('Input.dispatchTouchEvent', {type, touchPoints: p ? [{...p, id:1}] : []});
  if (touch) await finger('touchStart', a);
  else await press(a);
  for (let i = 1; i <= 6; i++) {
    const p = {x:a.x + (b.x-a.x)*i/6, y:a.y + (b.y-a.y)*i/6};
    if (touch) await finger('touchMove', p);
    else await send('Input.dispatchMouseEvent',{type:'mouseMoved', ...p, button:'left', buttons:1});
  }
  assert(await evaluate('!!document.querySelector(".fss-sort-float")'), selector+' missing drag feedback');
  if (cancel) await send('Input.dispatchKeyEvent',{type:'keyDown',key:'Escape',code:'Escape',windowsVirtualKeyCode:27});
  if (touch) await finger('touchEnd');
  else await release(b);
  await sleep(100);
  if (!cancel) before.splice(to, 0, before.splice(from, 1)[0]);
  assert.deepEqual(await order(label), before, selector+' order');
  assert.equal(await evaluate('document.querySelectorAll(".fss-sort-float,.fss-sort-source,.fss-insert-after,.fss-insert-before,[role=dialog]").length'),0);
}
async function checkFlow(selector) {
  const offsets = () => evaluate('[...document.querySelectorAll('+JSON.stringify(selector)+')].map(e=>getComputedStyle(e).strokeDashoffset)');
  await poll(async () => (await offsets()).length > 0,selector);
  await sleep(150);
  const a = await offsets();
  await sleep(260);
  const b = await offsets();
  assert(a.every((v,i) => b[i] && b[i] !== v), selector+' is stationary');
}
try {
  await once(proc,'spawn');
  let port;
  await poll(async () => {
    port = await readFile(path.join(dir,'DevToolsActivePort'),'utf8').catch(()=>'');
    return port;
  }, 'Chrome startup');
  const targets = await (await fetch('http://127.0.0.1:'+port.split('\n')[0]+'/json/list')).json();
  ws = new WebSocket(targets.find(t=>t.type==='page').webSocketDebuggerUrl);
  ws.onmessage = event => {
    const msg = JSON.parse(event.data);
    calls.get(msg.id)?.(msg);
    calls.delete(msg.id);
  };
  await once(ws,'open');
  await send('Emulation.setDeviceMetricsOverride',{width:1280,height:960,deviceScaleFactor:1,mobile:false});
  await send('Emulation.setEmulatedMedia',{features:[{name:'prefers-reduced-motion',value:'no-preference'}]});
  await send('Page.navigate',{url});
  await poll(()=>evaluate('!!window.__FSS_PREVIEW_BRIDGE__?.isMock && !!document.querySelector(".fss-flow-path")'), 'demo');
  assert(!await evaluate('document.body.textContent.includes("确认迁移到高级分流")'));
  await click('.fss-topbar-actions button',0);
  await poll(()=>evaluate('!!document.querySelector(".fss-lib")'), 'preset library');
  await change('.fss-lib input', 'Office QA');
  await change('.fss-lib textarea','domain:work.test');
  await change('.fss-lib label:last-child textarea','2001:db8:15:2::2/128');
  await click('.fss-lib footer .fss-btn--primary');
  await poll(()=>evaluate('!document.querySelector(".fss-lib") && !!document.querySelector(".fss-flow-path")'), 'preset save');
  const customSet = await evaluate('window.__FSS_PREVIEW_BRIDGE__.getPresets().find(x=>x.label==="Office QA")');
  assert.equal(customSet.domains[0], 'domain:work.test');
  assert.equal(customSet.ips[0], '2001:db8:15:2::2/128');
  await click('.fss-topbar-actions button',0);
  await change('.fss-lib select',customSet.id);
  assert.equal(await valueOf('.fss-lib textarea'), 'domain:work.test');
  await click('.fss-lib header button');
  await evaluate('localStorage.clear()');
  await reload();
  await poll(()=>evaluate('!!document.querySelector(".fss-flow-path")'), 'fresh profile');
  console.log('PASS: create and reopen independent custom preset');
  const strip = '.fss-device-card .fss-strip';
  const deviceNames = strip + ' .fss-strip-name';
  const deviceIds = () => evaluate('[...document.querySelectorAll(".fss-device-card")].map(c=>c.id.slice(9))');
  const initial = ['kc_iot','kc_switch','xc_pc','xc_tv','xc_nas','remaining_xray'];
  assert.deepEqual(await deviceIds(),initial);
  assert.equal(await evaluate('document.querySelectorAll(".fss-card-stack").length'),1);
  assert.equal(await valueOf(pcMode),'7');
  const expanded = sel => evaluate('[...document.querySelectorAll("'+sel+' .fss-strip-main")].map(e=>e.ariaExpanded)');
  assert.equal(await evaluate('document.querySelectorAll(".fss-strip .fss-card-grip,.fss-strip .fss-caret,.fss-strip .fss-collapse-btn").length'), 0);
  await checkFlow('.fss-flow-path:not(.is-paused),.fss-cascade-path');
  await click('.fss-topbar-actions .fss-btn--primary');
  await click('.fss-modal .fss-link-mini');
  const dialogs = () => evaluate('document.querySelectorAll("[role=dialog]").length');
  assert.equal(await dialogs(),2);
  for (const n of [1,0]) {
    await escapeKey();
    await poll(async () => await dialogs() === n, 'Escape should close only the top dialog');
  }
  // The reverse lookup keeps logical bindings distinct even when the
  // physical proxy is shared. It also includes dormant references.
  await click('.fss-util-right button',3);
  const picker = '[role=dialog][aria-label="引用反查"] .fss-ref-picker';
  await poll(() => evaluate('!!document.querySelector('+JSON.stringify(picker)+')'), 'reference picker');
  await change(picker,'node:1@hk01');
  const refs = () => order('[aria-label="引用反查"] .fss-ref-row');
  assert.ok((await refs()).some(row => row.includes('跟随主节点')));
  assert.ok((await refs()).some(row => row.includes('固定节点') && row.includes('YouTube')));
  assert.ok((await refs()).some(row => row.includes('已暂停或休眠')));
  await change(picker,'preset:ai');
  assert.ok((await refs()).some(row => row.includes('规则集') && row.includes('AI 服务')));
  assert.ok((await refs()).every(row => !row.includes('固定节点')));
  await escapeKey();
  await poll(async () => await dialogs() === 0, 'Escape closes the reference picker');
  await click(pc+'.fss-strip',0,.49);
  assert.equal((await expanded(strip))[2],'false');
  await click(strip,1,.62);
  assert.equal((await expanded(strip))[1],'true');
  await checkFlow('.fss-zone--kernel .fss-flow-path,.fss-cascade-path');
  await click(strip,1,.49);
  await click(pc+'.fss-bar-btn--desk-only');
  assert.equal((await expanded(strip))[2],'false');
  await click(pc+'.fss-bar-btn--desk-only');
  // Cross the former boundary in both directions. The fallback is never a drop target.
  await drag(strip,deviceNames,2,0);
  assert.deepEqual(await deviceIds(),['xc_pc','kc_iot','kc_switch','xc_tv','xc_nas','remaining_xray']);
  await drag(strip,deviceNames,2,3);
  assert.deepEqual(await expanded(strip),Array(6).fill('false'));
  await click(pc+'.fss-strip',0,.58);
  const r = pc + '[data-fss-sort=rule]';
  const o = pc + '[data-fss-sort=outbound]';
  await drag(r, r+' .fss-rule-name', 1,3);
  await drag(r+' .fss-rule-name', r+' .fss-rule-name', 2,1);
  const rules = await order(r+' .fss-rule-name');
  await drag(o, o+' .fss-out-name', 1,4);
  assert.deepEqual(await order(r+' .fss-rule-name'),rules);
  await drag(r, r+' .fss-rule-name', 2,1,{cancel:true});
  // An ordinary click after a drag must still open the editor.
  await click(r+' .fss-rule-name',1);
  assert.equal(await dialogs(),1);
  await click('[role=dialog] .fss-icon-btn');
  assert.equal(await dialogs(),0);
  await click(strip,5,.62);
  assert.equal((await expanded(strip))[5],'true');
  await click(strip,5,.51);
  assert.equal(await evaluate('document.querySelector(".fss-device-card.is-remaining [data-fss-touch-drag]")'),null);
  await evaluate('document.querySelector("#stage").style.width="390px"');
  await poll(()=>evaluate('!!document.querySelector(".fss-list-mode")'), 'container breakpoint');
  await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});
  await send('Emulation.setTouchEmulationEnabled',{enabled:true,maxTouchPoints:1});
  await sleep(300);
  await drag('.fss-list-row .fss-drag-grip','.fss-list-name',0,2,{touch:true});
  await click(pc + '.fss-strip-path');
  assert.equal((await expanded(strip))[0],'false');
  await drag(deviceNames,deviceNames,1,0,{touch:true});
  assert.deepEqual(await deviceIds(),['kc_iot','xc_pc','xc_tv','kc_switch','xc_nas','remaining_xray']);
  await drag(deviceNames,deviceNames,2,3,{touch:true});
  // Chromium suppresses the first tap while a synthetic fling is settling.
  await sleep(550);
  // Exercise real touch taps in a narrow viewport. Open by stable ID after reordering.
  for (const id of ['kc_switch','xc_pc']) {
    const strip = '#fss-card-'+id+' .fss-strip-main';
    if (await evaluate(element(strip)+'.ariaExpanded !== "true"')) await activate(strip,true);
    await poll(()=>evaluate(element(strip)+'.ariaExpanded === "true"'), 'open '+id+' on touch');
  }
  await chooseMode(kernelMode,'5',kernelOptions,true);
  await chooseMode(xrayMode,'on_demand',xrayOptions,true);
  // Discard unsaved sorting and mode changes before testing draft persistence.
  await send('Emulation.setTouchEmulationEnabled',{enabled:false});
  await send('Emulation.setDeviceMetricsOverride',{width:1280,height:960,deviceScaleFactor:1,mobile:false});
  await reload();
  const sw = '#fss-card-kc_switch ';
  const gate = sw + '.fss-device-gate ';
  const board = () => evaluate(element(sw + '.fss-device-card-body')+'.innerText');
  await poll(()=>evaluate('!!document.querySelector("#fss-card-kc_switch") && !!document.querySelector(".fss-flow-path")'), 'fresh demo');
  assert.equal(await valueOf(xrayMode),'chnroute');
  const beforeRules = await order(pc + '.fss-rule-name');
  const beforeOut = await order(pc + '.fss-out-name');
  assert.equal(beforeRules.length >= 5,true);
  await evaluate('window.originalCard = document.querySelector("#fss-card-xc_pc"); window.originalGate = window.originalCard.querySelector(".fss-device-gate"); true');
  await chooseMode(pcMode,'2',kernelOptions);
  assert.equal(await evaluate('!!originalCard.querySelector(".fss-zone--kernel") && !originalCard.querySelector(".fss-zone--xray,.fss-gate-ingress")'),true);
  assert.match(await evaluate('originalCard.innerText'), /保留 5 条规则/);
  await chooseMode(pcMode,'7',kernelOptions);
  assert.equal(await evaluate('originalCard === document.querySelector("#fss-card-xc_pc") && originalGate === originalCard.querySelector(".fss-device-gate")'),true);
  assert.deepEqual(await order(pc + '.fss-rule-name'),beforeRules);
  assert.deepEqual(await order(pc + '.fss-out-name'),beforeOut);
  assert.deepEqual(await deviceIds(),initial);
  await cancelModes(xrayMode,xrayOptions);
  await openModes(xrayMode,xrayOptions);
  await activate(menu+' .fss-ingress-guide-link',false,true);
  await menuClosed(xrayMode);
  await poll(()=>evaluate('!!document.querySelector(".fss-guide-modal")'),'ingress guide');
  await escapeKey();
  await poll(async()=>await dialogs() === 0,'close ingress guide');
  await chooseMode(xrayMode,'on_demand',xrayOptions);
  for (const confirm of [false,true]) {
    await chooseMode(xrayMode,'all',xrayOptions);
    await poll(()=>evaluate('!!document.querySelector(".fss-confirm-modal")'),'global mode confirmation');
    assert.equal(await valueOf(xrayMode),'on_demand','global mode should wait for confirmation');
    await click('.fss-confirm-foot button',confirm ? 1 : 0);
    await poll(async()=>await dialogs() === 0,'close global mode confirmation');
    assert.equal(await valueOf(xrayMode),confirm ? 'all' : 'on_demand');
  }
  await chooseMode(xrayMode,'chnroute',xrayOptions);
  await click(sw + '.fss-bar-btn--more');
  await click(sw + '.fss-more-item',3);
  assert.match((await order(sw + '.fss-match-info'))[0],/IP \+ MAC/);
  assert.equal((await expanded(strip))[1],'false');
  await click(sw + '.fss-strip-name');
  await click(sw + '.fss-gate-edit');
  assert.equal(await dialogs(),1);
  const editorMode = '[role=dialog] .fss-ingress-trigger';
  await cancelModes(editorMode, kernelOptions);
  assert.equal(await dialogs(),1,'Escape closes the picker before the editor');
  assert.equal(await evaluate('document.activeElement === '+element(editorMode)),true);
  await openModes(editorMode, kernelOptions);
  for (const key of ['Home','ArrowDown','Enter']) {
    for (const type of ['keyDown','keyUp']) {
      await send('Input.dispatchKeyEvent',{ type, key, code:key, windowsVirtualKeyCode:({Home:36,ArrowDown:40,Enter:13})[key],
        ...(type === 'keyDown' && key === 'Enter' ? {text:'\r', unmodifiedText:'\r'} : {}) });
    }
  }
  await menuClosed(editorMode);
  assert.equal(await valueOf(editorMode),'1');
  await click('[role=dialog] .fss-icon-btn');
  assert.equal(await valueOf(kernelMode),'3');
  await cancelModes(kernelMode,kernelOptions);
  await change(gate + '.fss-gate-ports', 'custom');
  const custom = gate + '.fss-custom-row input';
  await change(custom,'65536');
  assert.equal(await evaluate(element(custom)+'.ariaInvalid'),'true');
  await click('.fss-savebar-actions .fss-btn--primary');
  await poll(async()=>await dialogs() === 1,'blocked preview');
  assert.equal(await evaluate(element('[role=dialog] .fss-modal-foot .fss-btn--primary')+'.disabled'),true);
  await click('[role=dialog] .fss-icon-btn');
  await change(custom,'80,443,8000-8100');
  await click(gate + '.fss-gate-checks input',0);
  await click(gate + '.fss-gate-checks input',1);
  assert.equal(await evaluate(element(gate + '.fss-gate-ingress')+' == null'),true);
  assert.match(await board(), /非代理 TCP 端口/);
  assert.match(await board(), /UDP 流量（未代理）/);
  assert.match(await board(), /内核屏蔽/);
  assert.match(await board(), /固定主节点/);
  await chooseMode(kernelMode,'0',kernelOptions);
  assert.match(await board(), /该设备全部流量/);
  assert.doesNotMatch(await board(), /内核屏蔽|Xray 入口/);
  assert.equal(await evaluate('document.querySelectorAll("#fss-card-kc_switch .fss-device-gate :is(input,select):disabled").length'),3);
  await chooseMode(kernelMode,'7',kernelOptions);
  const swIngress = gate + '.fss-gate-ingress .fss-ingress-trigger';
  await chooseMode(swIngress,'on_demand',xrayOptions);
  await change('#modeSel','2');
  assert.equal(await valueOf(kernelMode),'7');
  assert.match(await board(), /跳过此设备/);
  assert.equal(await evaluate(element(gate+'.fss-gate-ingress')+' == null'),true);
  const def = '#fss-card-default_kernel ';
  await click(def + '.fss-strip-main');
  await change(def + '.fss-gate-ports','web');
  assert.equal(await valueOf(defaultMode),'follow');
  await cancelModes(defaultMode,defaultOptions);
  await chooseMode(defaultMode,'0',defaultOptions);
  assert.equal(await evaluate(element(def+'.fss-gate-ports')+'.disabled'),true);
  await chooseMode(defaultMode,'follow',defaultOptions);
  assert.equal(await valueOf(def + '.fss-gate-ports'),'web');
  await change('#modeSel','7');
  assert.equal(await valueOf(swIngress),'on_demand');
  assert.equal(await valueOf(custom),'80,443,8000-8100');
  await chooseMode(pcMode,'5',kernelOptions);
  await click('.fss-util-right button',1);
  await drag(strip,deviceNames,2,0);
  const sortedIds = await deviceIds();
  await click('.fss-savebar-actions .fss-btn--primary');
  await poll(async()=>await dialogs() === 1,'draft preview');
  assert.match((await order('[role=dialog]'))[0],/顺位/);
  await click('[role=dialog] .fss-modal-foot [title^="仅保存"]');
  await poll(async()=>await dialogs() === 0,'draft saved');
  await reload();
  await poll(()=>evaluate('!!document.querySelector("#fss-card-kc_switch") && !!document.querySelector(".fss-savebar-actions")'), 'draft reloaded');
  assert.deepEqual(await deviceIds(),sortedIds);
  if (await evaluate(element(sw+'.fss-strip-main')+'.ariaExpanded !== "true"')) await click(sw+'.fss-strip-main');
  assert.equal(await valueOf(custom),'80,443,8000-8100');
  assert.deepEqual(await evaluate('[...document.querySelectorAll("#fss-card-kc_switch .fss-gate-checks input")].map(el=>el.checked)'),[false,true]);
  assert.equal(await valueOf(swIngress),'on_demand');
  const saved = await evaluate('window.__FSS_PREVIEW_BRIDGE__.loadProfiles()');
  const device = (p, id) => p.devices.find(c => c.id === id);
  assert.equal(saved.profiles.version,2);
  assert.equal(device(saved.profiles,'kc_switch').mode,7);
  assert.equal(saved.profiles.default_gate.ports,'web');
  assert.equal(device(saved.appliedProfiles,'kc_switch').mode,3);
  const savedPc = device(saved.profiles,'xc_pc');
  const runningPc = device(saved.appliedProfiles,'xc_pc');
  assert.equal(savedPc.mode,5);
  for (const field of ['rules','default_target','outbound_order','port_slot','ip','mac','ipv6_mode']) {
    assert.deepEqual(savedPc[field],runningPc[field], 'lost '+field);
  }
  await click(pc + '.fss-strip');
  await chooseMode(pcMode,'7',kernelOptions);
  assert.deepEqual(await order(pc + '.fss-rule-name'),beforeRules);
  assert.deepEqual(await order(pc + '.fss-out-name'),beforeOut);
  // In the unified editor an explicitly chosen fallback survives even if
  // the user saves while Xray is inactive, then switches back on the card.
  await click('.fss-topbar-actions .fss-btn--primary');
  assert.equal(await evaluate('document.querySelectorAll(".fss-engine-grid").length'),0);
  const form = '.fss-modal ';
  const modePicker = form + '.fss-gate-mode button';
  const submit = form + '.fss-modal-foot .fss-btn--primary';
  await click(form + '.fss-lan-item',5);
  assert.equal(await evaluate('document.querySelectorAll(".fss-modal .fss-form-row input[type=checkbox]").length'),0);
  await click(form + '.fss-match-mode button',2);
  assert.match((await order(form + '.fss-tip-line'))[0], /仅匹配 IPv4/);
  await click(form + '.fss-match-mode button',0);
  assert.match((await order(form + '.fss-tip-line'))[0], /IPv6 按 MAC/);
  assert.equal(await valueOf(modePicker),'2');
  await chooseMode(modePicker,'7',kernelOptions);
  await change(form + 'select.fss-flex-1', 'node:3@us01');
  await chooseMode(modePicker,'1',kernelOptions);
  await click(submit);
  await poll(async()=> (await deviceIds()).length === 7, 'new device saved');
  const added = (await deviceIds())[5];
  await poll(()=>evaluate('!!document.querySelector("#fss-card-'+added+' .fss-device-gate")'), 'new device expanded');
  await sleep(750);
  const addedRow = '#fss-card-'+added+' ';
  assert.equal(await valueOf(addedRow+'.fss-gate-mode button'),'1');
  await chooseMode(addedRow+'.fss-gate-mode button','7',kernelOptions);
  assert.match((await order(addedRow+'.fss-strip-route'))[0],/美国 AI 专线/);
  await click(addedRow + '.fss-gate-edit');
  await chooseMode(modePicker,'2',kernelOptions);
  await click(submit);
  await poll(async()=>await dialogs() === 0,'edited device');
  assert.equal(await valueOf(addedRow+'.fss-gate-mode button'),'2');
  assert.equal((await deviceIds())[5],added);
  assert.equal(await evaluate('!!document.querySelector("#fss-card-'+added+' .fss-zone--xray")'),false);
  await change('.fss-util-search', 'MacBook');
  assert.deepEqual(await deviceIds(),[added]);
  assert.equal(await evaluate('document.querySelectorAll(".fss-strip [data-fss-touch-drag]").length'),0);
  await change('.fss-util-search', '');
  assert.equal((await deviceIds())[6],'remaining_xray');
  await click('.fss-savebar-actions .fss-btn--primary');
  await poll(async()=>await dialogs() === 1,'apply preview');
  await click('[role=dialog] .fss-modal-foot .fss-btn--primary');
  await poll(async()=>await dialogs() === 0,'apply');
  const applied = await evaluate('window.__FSS_PREVIEW_BRIDGE__.loadProfiles()');
  assert.equal(applied.savedRev,applied.appliedRev);
  assert.equal(device(applied.appliedProfiles,added).mode,2);
  assert.equal(device(applied.appliedProfiles,added).ipv6_mode,'mac');
  assert.equal(device(applied.appliedProfiles,'xc_nas').ipv6_mode,'mac');
  assert.equal(device(applied.appliedProfiles,added).default_target.identity,'us01');
  assert.deepEqual(device(applied.appliedProfiles,'xc_pc').rules,runningPc.rules);
  // Put a broad IPv4 bypass above the PC, then move the exception to the top.
  await click('.fss-util-right button',1);
  await click('.fss-topbar-actions .fss-btn--primary');
  await click(form + '.fss-match-mode button',2); // IP / CIDR
  await change(form + '.fss-form-row input.fss-mono','192.168.3.0/24');
  await chooseMode(modePicker,'0',kernelOptions);
  await click(submit);
  await poll(async()=> (await deviceIds()).length === 8, 'CIDR row appended');
  await sleep(750);
  await click('.fss-util-right button',1);
  await drag(strip,deviceNames,6,0);
  assert.match((await order(pc + '.fss-strip-status'))[0], /IPv4/);
  await click('.fss-topbar-actions button',2);
  const source = await evaluate('[...document.querySelector(".fss-t-dev").options].find(o=>o.text.includes("书房主力 PC")).value');
  await change('.fss-t-dev',source);
  await click('.fss-tracer-grid .fss-btn--primary');
  const draftRoute = '.fss-diff-vals strong:last-child';
  assert.match((await order(draftRoute))[0], /内核直连/);
  await drag(strip,deviceNames,1,0);
  assert.equal((await order(draftRoute)).length,0,'reorder must invalidate stale simulation');
  await click('.fss-tracer-grid .fss-btn--primary');
  assert.match((await order(draftRoute))[0], /美国 AI 专线/);
  console.log('PASS: overlapping subnet priority changes the simulated PC route in both directions');
  console.log('PASS: unified new/edit dialog, hidden fallback, filtered list, simulated apply');
  console.log('PASS: one ordered device list, mixed sorting, in-place mode changes, dormant rule and node identity restoration');
  console.log('PASS: kernel, default and Xray mode descriptions, Escape, guide, global confirmation and narrow touch menus');
  console.log('PASS: device strip, inline kernel gates, direct mode, validation, main-mode switch and draft reload');
  console.log('PASS: idle flow, card toggles, mouse and touch reordering, pinned fallback, cancellation, list breakpoint');
} finally {
  ws?.close();
  if (proc.exitCode === null && proc.kill()) await once(proc,'exit');
  await rm(dir,{recursive:true,force:true});
}
