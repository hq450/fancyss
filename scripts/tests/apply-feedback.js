#!/usr/bin/env node
// Exercise the same sequence of progress/result reads as the management page.
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const source = fs.readFileSync(path.join(__dirname, "../../fancyss/res/ss-admin.js"), "utf8");

function save({hot, action = "start", states = [], rejected, expiredLog = false, mode = "7", savedMode = mode, names = ["A","B"]}) {
	const fields = {}, messages = [], confirms = [], displayed = [];
	const layers = [], ticks = new Set();
	let opened = 0, id, scheduled, now = 0;
	const page = {
		db_ss: {ss_basic_mode:savedMode, ss_basic_action:"8"},
		E: key => fields[key] || (fields[key] = {style:{}, value:key === "ss_basic_mode" ? mode : "", checked:hot}),
		layer: {
			msg(html, options) {
				assert.strictEqual(options.skin, "fss-apply-toast");
				messages.push(html);
				const index = messages.length, updates = [];
				const stage = {set textContent(text) { updates.push(text); }, get textContent() { return updates[updates.length - 1]; }};
				const clock = {};
				const shade = {classList:{add(name) { shade.skin = name; }}};
				fields["layui-layer-shade" + index] = shade;
				layers.push({updates, clock, shade, end:options.end});
				options.success([{querySelector: selector => selector === ".fss-notice-elapsed" ? clock : (html.includes("fss-notice-step") ? stage : null)}], index);
				return index;
			},
			confirm: text => confirms.push(text),
			close(index) { layers[index - 1].end(); }
		},
		performance: {now: () => now},
		setInterval(fn, ms) { assert.strictEqual(ms, 1000); ticks.add(fn); return fn; },
		clearInterval(fn) { ticks.delete(fn); },
		showSSLoadingBar() {
			opened++;
			const effectiveMode = action === "restart" ? savedMode : mode;
			assert.strictEqual(page.db_ss.ss_basic_action, action === "stop" ? "0" : (effectiveMode === "7" ? "28" : effectiveMode));
			page.E("loading_block3").textContent = "mode title";
			page.E("loading_block2").textContent = "mode instructions";
		}, count_down_close() {}, get_dbus_data() {},
		setTimeout(fn) { assert(!scheduled); scheduled = fn; },
		confs: {1:{name:names[0]}, 2:{name:names[1]}}, htmlEscape: value => String(value).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;")
	};
	vm.runInNewContext(source, page);
	const send = page.fssAdminControl;
	page.fssAdminRequest = (request, params, success) => success({result:"FSS_JQ_UNAVAILABLE"});
	page.fssAdminControl = (request, args, form, accepted, failed) => {
		id = request;
		if (rejected === "no-jq") return send(id, args, form, accepted, failed);
		if (rejected) { assert.strictEqual(failed(), true); return; }
		page.E("ss_basic_mode").value = "5"; // the form may be edited while the worker checks the request
		accepted();
	};
	page.fssAdminRead = (view, opts) => {
		if (view === "apply-log " + id) {
			opts.success(expiredLog ? "" : "本次操作记录\nXU6J03M6\n");
			displayed.push(fields.log_content3.value);
		} else {
			assert.strictEqual(view, "apply-result " + id);
			assert(states.length, "unexpected result poll");
			opts.success(states.shift());
		}
	};
	page.fssApplySettings(action, {}, action === "start_shunt_hot" ? names[1] : "");
	while (scheduled) { now += 1000; for (const tick of ticks) tick(); const next = scheduled; scheduled = null; next(); }
	assert.strictEqual(page.fssApplyPending, false);
	assert(displayed.every(text => !/配置请求 #|XU6J03M6/.test(text)));
	assert.strictEqual(ticks.size, 0);
	return {fields, messages, confirms, opened, layers, log:fields.log_content3 && fields.log_content3.value};
}
function logOnly(result) {
	assert.strictEqual(result.opened, 1);
	assert.strictEqual(result.fields.loading_block3.textContent, "mode title");
	assert.strictEqual(result.fields.loading_block2.textContent, "mode instructions");
	assert.deepStrictEqual(result.messages, []);
	assert.deepStrictEqual(result.confirms, []);
	assert.strictEqual(result.fields.ok_button.style.display, "");
	return result;
}
const checking = "running checking 123 - proxy1 -";
for (const hot of [false,true]) {
	for (const action of ["start","restart","stop"]) {
		const scope = action === "stop" ? "stop" : "full";
		const r = logOnly(save({hot, action, states:[checking,"running "+scope+" 123 - proxy1 -","ok "+scope+" 123 456 proxy1 proxy2"]}));
		assert.strictEqual(r.log, "本次操作记录");
	}
	const error = logOnly(save({hot, states:["error checking 123 - proxy1 -"]}));
	assert(error.log.includes("应用失败"));
	assert(logOnly(save({hot,rejected:true})).log.includes("提交未获确认"));
	assert(logOnly(save({hot,rejected:"no-jq"})).log.includes("覆盖安装"));
}
logOnly(save({hot:true, action:"restart", mode:"7", savedMode:"2", states:["ok full 123 456 proxy1 proxy1"]}));
assert(!logOnly(save({hot:true, states:["ok full 123 456 proxy1 proxy2"], expiredLog:true})).log.includes("本次操作记录"));
const hot = save({hot:true, action:"start_shunt_hot", states:[checking,"running shunt 123 - proxy1 - 生成分流配置","running shunt 123 - proxy1 - 生成分流配置","running shunt 123 - proxy1 - 向 Xray 载入分流规则","ok shunt 123 123 proxy1 proxy2"]});
assert.strictEqual(hot.opened, 0);
assert.strictEqual(hot.messages.length, 2);
const textOnly = html => html.replace(/<[^>]+>/g, "");
assert(hot.messages.every(m => textOnly(m).includes("A → B")));
assert.deepStrictEqual(hot.layers[0].updates, ["生成分流配置","向 Xray 载入分流规则"]);
assert.strictEqual(hot.layers[0].clock.textContent, "4 秒");
assert.strictEqual(hot.layers[1].clock.textContent, "4 秒");
assert.strictEqual(hot.layers[0].shade.skin, "fss-notice-shade-busy");
assert.strictEqual(hot.layers[1].shade.skin, "fss-notice-shade-done");
assert(!hot.messages[0].includes("Xray PID"));
assert(textOnly(hot.messages[1]).includes("Xray PID 123 保持不变"));
const named = save({hot:true, action:"start_shunt_hot", names:["A & B","<b>节点</b>"], states:["running shunt 123 - proxy1 -","ok shunt 123 123 proxy1 proxy2"]});
assert(named.messages.every(m => m.includes("<bdi>A &amp; B</bdi>") && m.includes("<bdi>&lt;b&gt;节点&lt;/b&gt;</bdi>")));
logOnly(save({hot:true, action:"start_shunt_hot", states:[checking,"ok full 123 456 proxy1 proxy2"]}));
logOnly(save({hot:true, action:"start_shunt_hot", states:["ok shunt 123 456 proxy1 proxy2"]}));
const partial = save({hot:true, states:["ok cron 123 123 proxy1 proxy1"]});
assert.strictEqual(partial.messages.length, 1);
assert(partial.messages[0].includes(">定时任务已更新</div>"));
const rolledBack = save({hot:true, states:["running shunt 123 - proxy1 - 恢复原分流配置","error restored 123 123 proxy1 proxy1"]});
assert.strictEqual(rolledBack.messages.length, 1);
assert.strictEqual(rolledBack.opened, 1);
assert(rolledBack.log.includes("已保留原运行配置"));
assert.strictEqual(save({hot:true, states:["ok unchanged 123 123 proxy1 proxy1"]}).confirms.length,1);

// The normal log tab uses HTTP snapshots or one WebSocket frame per line.
const http = {$:{extend:Object.assign}};
vm.runInNewContext(source, http);
http.fssAdminRead = (view, opts) => opts.success("【配置请求 #23】\n运行日志");
http.fssAdminFile({url:"/_temp/ss_log.txt", success:text=>assert.strictEqual(text,"【配置请求 #23】\n运行日志")});
let wire;
http.window = {location:{hostname:"router.test"}};
http.clearTimeout = () => {};
http.WebSocket = function() { wire = this; this.send = () => {}; };
http.$.ajax = opts => ({
	done(fn) { fn({result:JSON.parse(opts.data).id}); return this; }, fail() { return this; }
});
const socket = http.fssAdminSocket(), received = [];
socket.onmessage = event => received.push(event.data);
wire.onopen({}); socket.send("log-plugin"); wire.onmessage({data:"FSS-AUTH "+"a".repeat(32)});
const frames = ["【配置请求 #23】", "运行日志", "【20261207 22:12:07】: Xray PID 26325 → 11361。", "【配置请求 #24】\n启动完毕\nXU6J03M6"];
for (const data of frames) wire.onmessage({data});
assert.deepStrictEqual(received, frames);

// Session-cached FSS-OK skips re-granting on the same socket, and transient grant timeouts
// must not pop up the "unauthenticated" session hint.
{
	let grantCalls = 0, hints = 0, closed = 0, sent = [];
	const wsCtx = {
		window: {location:{hostname:"router.test"}},
		layer: {msg: () => { hints++; }},
		setTimeout: () => 1, clearTimeout: () => {},
		WebSocket: function() { wire = this; this.send = d => sent.push(d); this.close = () => { closed++; }; },
		$: {ajax: opts => { grantCalls++; return {done(fn) { fn({result:JSON.parse(opts.data).id}); return this; }, fail() { return this; }}; }}
	};
	vm.runInNewContext(source, wsCtx);
	const s = wsCtx.fssAdminSocket(), got = [];
	s.onmessage = e => got.push(e.data);
	wire.onopen({});
	s.send("status-cache");
	wire.onmessage({data:"FSS-OK " + "b".repeat(32)});
	wire.onmessage({data:"ok@@0"});
	wire.onmessage({data:"FSS-END " + "b".repeat(32)});
	assert.strictEqual(grantCalls, 0);
	assert.deepStrictEqual(got, ["ok@@0"]);
	assert.strictEqual(hints, 0);

	// Timeout on grant must not show session hint
	let failWire;
	wsCtx.WebSocket = function() { failWire = this; this.send = () => {}; this.close = () => {}; };
	wsCtx.$.ajax = () => ({done() { return this; }, fail(fn) { fn({status:0}, "timeout"); return this; }});
	const s2 = wsCtx.fssAdminSocket();
	failWire.onopen({});
	s2.send("status-cache");
	failWire.onmessage({data:"FSS-AUTH " + "c".repeat(32)});
	assert.strictEqual(hints, 0);
}

// When ws_flag == 1, fssApplySettings streams restart logs over a dedicated WS and closes it on completion.
{
	let applyWire, applyClosed = 0, applySent = [], httpReads = 0, countdowns = 0;
	const fields = {};
	const wsApply = {
		ws_flag: 1,
		window: {location:{hostname:"router.test"}},
		db_ss: {ss_basic_mode:"7", ss_basic_action:"28"},
		E: k => fields[k] || (fields[k] = {style:{}, value:k === "ss_basic_mode" ? "7" : "", checked:true}),
		layer: {msg: () => 1, close: () => {}, confirm: () => {}},
		performance: {now: () => 100},
		setInterval: () => 1, clearInterval: () => {},
		setTimeout: () => 1, clearTimeout: () => {},
		showSSLoadingBar: () => {},
		count_down_close: () => { countdowns++; },
		get_dbus_data: () => {},
		confs: {1:{name:"A"}}, htmlEscape: v => String(v),
		WebSocket: function() { applyWire = this; this.send = d => applySent.push(d); this.close = () => { applyClosed++; }; },
		$: {ajax: opts => ({done(fn) { fn({result:JSON.parse(opts.data).id}); return this; }, fail() { return this; }})}
	};
	vm.runInNewContext(source, wsApply);
	let reqId;
	wsApply.fssAdminControl = (id, args, form, accepted) => { reqId = id; accepted(); };
	wsApply.fssAdminRead = () => { httpReads++; };
	wsApply.fssApplySettings("restart", {});
	assert(applyWire, "expected dedicated apply WebSocket");
	applyWire.onopen({});
	assert.deepStrictEqual(applySent, ["apply-stream " + reqId]);
	applyWire.onmessage({data:"FSS-AUTH " + "d".repeat(32)});
	applyWire.onmessage({data:"__FSS_APPLY_LOG__ 第一行日志"});
	applyWire.onmessage({data:"__FSS_APPLY_LOG__ 第二行日志"});
	assert.strictEqual(fields.log_content3.value, "第一行日志\n第二行日志");
	applyWire.onmessage({data:"__FSS_APPLY_LOG__ XU6J03M6"});
	applyWire.onmessage({data:"__FSS_APPLY_STATE__ ok full 123 456 proxy1 proxy1"});
	assert.strictEqual(applyClosed, 1);
	assert.strictEqual(httpReads, 0);
	assert.strictEqual(wsApply.fssApplyPending, false);
	assert.strictEqual(countdowns, 1);
}
console.log("Hot reload, full/forced restart, request isolation and log-only failures passed");

// Concurrent update requests (ss_update.sh, ss_xray.sh, ss_rule_update.sh) must clear log timers,
// hide LoadingBar without refreshing, and show the busy toast when backend returns "busy".
const aspSource = fs.readFileSync(path.join(__dirname, "../../fancyss/webs/Module_shadowsocks.asp"), "utf8");
function extractAspFn(name) {
	const re = new RegExp(`function ${name}\\([^)]*\\)\\s*\\{[\\s\\S]*?\\n\\}`, "m");
	const m = aspSource.match(re);
	assert(m, `missing function ${name} in Module_shadowsocks.asp`);
	return m[0];
}
const pushSnippet = [
	"var realtimeLogStartTimer = null;",
	"var x = 0, checkss = 0;",
	extractAspFn("get_backend_action_profile"),
	extractAspFn("schedule_realtime_log_start"),
	extractAspFn("clear_realtime_log_start"),
	extractAspFn("dismiss_loading_bar_without_refresh"),
	extractAspFn("push_data")
].join("\n");

function runUpdatePush(script, busy) {
	const loadingBar = {style:{visibility:"hidden"}}, logBox = {value:"old"}, htmlEl = {style:{overflow:""}};
	const toasts = [], timers = new Map();
	let nextTimerId = 1, refreshed = 0, logStarted = 0, loadingShown = 0;
	const ctx = {
		E: key => key === "LoadingBar" ? loadingBar : (key === "log_content3" ? logBox : null),
		document: {getElementsByTagName: tag => tag === "html" ? [htmlEl] : []},
		layer: {msg: m => toasts.push(m)},
		showSSLoadingBar() { loadingShown++; loadingBar.style.visibility = "visible"; htmlEl.style.overflow = "hidden"; },
		refreshpage() { refreshed++; },
		get_realtime_log() { logStarted++; },
		setTimeout(fn) { const id = nextTimerId++; timers.set(id, fn); return id; },
		clearTimeout(id) { timers.delete(id); },
		$: {
			ajax(opts) {
				const req = JSON.parse(opts.data);
				opts.success({result: busy ? "busy" : req.id});
			}
		}
	};
	vm.runInNewContext(pushSnippet, ctx);
	ctx.push_data(script, "update", {ss_basic_action: "7"});
	for (const fn of Array.from(timers.values())) fn();
	return {loadingShown, loadingBar, htmlEl, toasts, refreshed, logStarted, timerCount: timers.size, timerVar: ctx.realtimeLogStartTimer};
}

for (const script of ["ss_update.sh", "ss_xray.sh", "ss_rule_update.sh"]) {
	const r = runUpdatePush(script, true);
	assert.strictEqual(r.loadingShown, 1);
	assert.strictEqual(r.loadingBar.style.visibility, "hidden");
	assert.strictEqual(r.htmlEl.style.overflow, "");
	assert.strictEqual(r.refreshed, 0);
	assert.strictEqual(r.logStarted, 0);
	assert.strictEqual(r.timerCount, 0);
	assert.strictEqual(r.timerVar, null);
	assert.deepStrictEqual(r.toasts, ["已有更新任务正在执行，请稍后重试。"]);
}
const acceptedUpdate = runUpdatePush("ss_update.sh", false);
assert.strictEqual(acceptedUpdate.loadingBar.style.visibility, "visible");
assert.strictEqual(acceptedUpdate.logStarted, 1);
assert.deepStrictEqual(acceptedUpdate.toasts, []);
console.log("Concurrent online update busy handling passed");

// Default-on Xray hot-reload eligibility across Mode 7 (shunt) and single-node Xray modes (1/2/3/5/6).
const hotSnippet = [
	'var SHUNT_DIRECT_TARGET = "DIRECT";',
	extractAspFn("is_shunt_direct_target"),
	extractAspFn("is_xray_client_node"),
	extractAspFn("should_use_shunt_hot_reload")
].join("\n");
const hotConfs = {
	"2": {type: "4"},
	"481": {type: "8"},
	"500": {type: "0", ss_obfs: "tls"},
	"510": {type: "10", chain_relay_id: "520", chain_landing_id: "2"},
	"520": {type: "9"},
	"530": {type: "7"},
	"540": {type: "6"},
	"550": {type: "1"}
};
function makeHotCtx(mode, prevNode, nextNode) {
	const ctx = {
		db_ss: {ss_basic_status: "1", ss_basic_mode: String(mode)},
		confs: hotConfs,
		ChainHelper: {resolveChainPair: c => ({valid: !!(c && c.chain_relay_id && c.chain_landing_id)})},
		E: key => ({
			ss_basic_enable: {checked: true},
			ss_basic_mode: {value: String(mode)},
			ssconf_basic_node: {value: String(nextNode || prevNode)}
		}[key] || null),
		resolve_node_id: v => String(v || ""),
		get_current_node_id: () => String(prevNode),
		is_shunt_supported_node: id => !!hotConfs[String(id)] && String(hotConfs[String(id)].type) !== "6" && String(hotConfs[String(id)].ss_obfs || "") !== "tls"
	};
	vm.runInNewContext(hotSnippet, ctx);
	return ctx;
}
// Mode 7 (shunt): default-on without any checkbox, supports AnyTLS/TUIC/SSR/Chain sidecars
const hot7 = makeHotCtx("7", "2", "481");
assert.strictEqual(hot7.should_use_shunt_hot_reload({
	fss_node_current: "481",
	fss_node_current_identity: "id-481",
	ss_basic_shunt_default_node: "481",
	ss_basic_shunt_default_node_identity: "id-481",
	ss_basic_shunt_rule_ts: "1796658331002"
}), true);
assert.strictEqual(hot7.should_use_shunt_hot_reload({
	fss_node_current: "520",
	ss_basic_shunt_default_node: "520"
}), true);
assert.strictEqual(hot7.should_use_shunt_hot_reload({
	fss_node_current: "999",
	ss_basic_shunt_default_node: "481"
}), false);
assert.strictEqual(hot7.should_use_shunt_hot_reload({
	fss_node_current: "481",
	ss_basic_shunt_default_node: "481",
	fss_node_481: "edited"
}), false);
// Mode 2 (single-node): hot-reload for Xray clients (VLESS/HY2/SS-TLS/Chain-with-AnyTLS), NOT pure AnyTLS/TUIC/Naive/SSR
const hot2 = makeHotCtx("2", "2", "481");
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "481", ssconf_basic_node: "481"}), true);
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "500", ssconf_basic_node: "500"}), true);
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "510", ssconf_basic_node: "510"}), true);
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "520", ssconf_basic_node: "520"}), false);
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "530", ssconf_basic_node: "530"}), false);
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "540", ssconf_basic_node: "540"}), false);
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "550", ssconf_basic_node: "550"}), false);
assert.strictEqual(hot2.should_use_shunt_hot_reload({fss_node_current: "481", fss_node_481: "edited"}), false);
const hot2FromAnytls = makeHotCtx("2", "520", "2");
assert.strictEqual(hot2FromAnytls.should_use_shunt_hot_reload({fss_node_current: "2", ssconf_basic_node: "2"}), false);
console.log("Xray hot-reload eligibility (Mode 7 + single-node Xray) passed");
