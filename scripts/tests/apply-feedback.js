#!/usr/bin/env node
// Exercise the authenticated worker result, independently of the browser's form diff.
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const source = fs.readFileSync(path.join(__dirname, "../../fancyss/res/ss-admin.js"), "utf8");

function save(hot, outcome, scope, otherLog = false) {
	const fields = {}, messages = [];
	let opened = 0, id;
	const page = {
		E: key => fields[key] || (fields[key] = {style:{}, value:"", checked:hot}),
		layer: {msg: text => messages.push(text), confirm: text => messages.push(text), close() {}},
		showSSLoadingBar() { opened++; },
		count_down_close() {},
		get_dbus_data() {},
		confs: {1:{name:"A"}, 2:{name:"B"}}, htmlEscape: String
	};
	vm.runInNewContext(source, page);
	const sendControl = page.fssAdminControl;
	page.base64_encode_utf8 = value => Buffer.from(value).toString("base64");
	page.fssAdminRequest = (request, params, success) => success({result:"FSS_JQ_UNAVAILABLE"});
	page.fssAdminControl = (request, args, form, accepted, failed) => {
		if (outcome === "no-jq") return sendControl(request, args, form, accepted, failed);
		id = request;
		if (outcome === "denied") { assert.strictEqual(failed(), true); return; }
		accepted();
	};
	page.fssAdminRead = (view, opts) => {
		if (view === "log-plugin") opts.success("【配置请求 #" + (otherLog ? 0 : id) + "】\n本次操作记录\nXU6J03M6\n");
		else {
			assert.strictEqual(view, "apply-result " + id);
			opts.success(outcome + " " + scope + " 123 123 proxy1 proxy2");
		}
	};
	page.fssApplySettings(hot ? "start_shunt_hot" : "start", {}, hot ? "B" : "");
	assert.strictEqual(page.fssApplyPending, false);
	if (hot) {
		assert.strictEqual(opened, 0);
		if (outcome === "no-jq") assert(messages.some(text => text.includes("jq") && text.includes("覆盖安装")));
		else assert(messages.some(text => text.includes("A → B") && text.includes("123")));
	} else {
		assert.strictEqual(opened, 1);
		assert.strictEqual(messages.length, 0);
		assert.strictEqual(fields.ok_button.style.display, "");
	}
	return fields;
}

assert(save(false, "ok", "full").log_content3.value.includes("本次操作记录"));
const unchanged = save(false, "ok", "unchanged");
assert.strictEqual(unchanged.ss_apply_restart.style.display, "");
assert.strictEqual(unchanged.ok_button1.value, "取消");
assert(save(false, "error", "checking").log_content3.value.includes("应用失败"));
assert(save(false, "denied").log_content3.value.includes("提交未获确认"));
assert(!save(false, "ok", "full", true).log_content3.value.includes("本次操作记录"));
assert(save(false, "no-jq").log_content3.value.includes("覆盖安装"));
save(true, "no-jq");
save(true, "ok", "shunt");
console.log("Log-only saves, unchanged actions, failed requests and hot-switch feedback passed");
