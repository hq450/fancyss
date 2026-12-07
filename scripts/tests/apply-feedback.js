#!/usr/bin/env node
// Exercise the same sequence of progress/result reads as the management page.
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const source = fs.readFileSync(path.join(__dirname, "../../fancyss/res/ss-admin.js"), "utf8");

function save({hot, action = "start", states = [], rejected, otherLog = false, mode = "7", savedMode = mode}) {
	const fields = {}, messages = [], confirms = [], displayed = [];
	let opened = 0, id, scheduled;
	const page = {
		db_ss: {ss_basic_mode:savedMode, ss_basic_action:"8"},
		E: key => fields[key] || (fields[key] = {style:{}, value:key === "ss_basic_mode" ? mode : "", checked:hot}),
		layer: {msg(text) { messages.push(text); return messages.length; }, confirm: text => confirms.push(text), close() {}},
		showSSLoadingBar() {
			opened++;
			const effectiveMode = action === "restart" ? savedMode : mode;
			assert.strictEqual(page.db_ss.ss_basic_action, action === "stop" ? "0" : (effectiveMode === "7" ? "28" : effectiveMode));
			page.E("loading_block3").textContent = "mode title";
			page.E("loading_block2").textContent = "mode instructions";
		}, count_down_close() {}, get_dbus_data() {},
		setTimeout(fn) { assert(!scheduled); scheduled = fn; },
		confs: {1:{name:"A"}, 2:{name:"B"}}, htmlEscape: String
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
		if (view === "log-plugin") {
			opts.success("【配置请求 #" + (otherLog ? 0 : id) + "】\n本次操作记录\nXU6J03M6\n");
			displayed.push(fields.log_content3.value);
		} else {
			assert.strictEqual(view, "apply-result " + id);
			assert(states.length, "unexpected result poll");
			opts.success(states.shift());
		}
	};
	page.fssApplySettings(action, {}, action === "start_shunt_hot" ? "B" : "");
	while (scheduled) { const next = scheduled; scheduled = null; next(); }
	assert.strictEqual(page.fssApplyPending, false);
	assert(displayed.every(text => !/配置请求 #|XU6J03M6/.test(text)));
	return {fields, messages, confirms, opened, log:fields.log_content3 && fields.log_content3.value};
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
assert(!logOnly(save({hot:true, states:["ok full 123 456 proxy1 proxy2"], otherLog:true})).log.includes("本次操作记录"));
const hot = save({hot:true, action:"start_shunt_hot", states:[checking,"running shunt 123 - proxy1 -","ok shunt 123 123 proxy1 proxy2"]});
assert.strictEqual(hot.opened, 0);
assert.strictEqual(hot.messages.length, 2);
assert(hot.messages.every(m => m.includes("A → B")));
assert(hot.messages[1].includes("Xray PID 123 保持不变"));
logOnly(save({hot:true, action:"start_shunt_hot", states:[checking,"ok full 123 456 proxy1 proxy2"]}));
logOnly(save({hot:true, action:"start_shunt_hot", states:["ok shunt 123 456 proxy1 proxy2"]}));
const partial = save({hot:true, states:["ok cron 123 123 proxy1 proxy1"]});
assert.deepStrictEqual(partial.messages, ["定时任务已更新"]);
assert.strictEqual(save({hot:true, states:["ok unchanged 123 123 proxy1 proxy1"]}).confirms.length,1);

// The normal log tab uses HTTP snapshots or one WebSocket frame per line.
const http = {$:{extend:Object.assign}};
vm.runInNewContext(source, http);
http.fssAdminRead = (view, opts) => opts.success("【配置请求 #23】\n运行日志");
http.fssAdminFile({url:"/_temp/ss_log.txt", success:text=>assert.strictEqual(text,"运行日志")});
assert.strictEqual(http.fssPluginLogText("【配置请求 #23】"), "");
for (const summary of ["【20261207 22:12:07】: Xray PID 26325 → 11361。","【2026年12月07日 22:12:07】: Xray PID 123 保持不变。"]) {
	assert.strictEqual(http.fssPluginLogText(summary), "");
	assert.strictEqual(http.fssPluginLogText("启动完毕\n"+summary+"\nXU6J03M6"), "启动完毕\nXU6J03M6");
}
assert.strictEqual(http.fssPluginLogText("运行日志\n【配置请求 #23】"), "运行日志\n【配置请求 #23】");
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
for (const data of ["【配置请求 #23】", "运行日志", "【20261207 22:12:07】: Xray PID 26325 → 11361。", "【配置请求 #24】\n启动完毕\nXU6J03M6"]) wire.onmessage({data});
assert.deepStrictEqual(received, ["运行日志", "启动完毕\nXU6J03M6"]);
console.log("Hot reload, full/forced restart, request isolation and log-only failures passed");
