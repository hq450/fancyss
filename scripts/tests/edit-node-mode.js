#!/usr/bin/env node
// Regression test for A1: editing an existing node must preserve its original mode
// (including non-shunt protocols and missing-mode fallback), while new-node form reset still defaults to mode 7.
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");

const asp = fs.readFileSync(path.join(__dirname, "../../fancyss/webs/Module_shadowsocks.asp"), "utf8");

function extractDecl(src, startRe) {
	const m = startRe.exec(src);
	if (!m) throw new Error("Missing symbol: " + startRe);
	let i = m.index;
	let depth = 0;
	let inStr = null;
	let esc = false;
	let seenBrace = false;
	for (; i < src.length; i++) {
		const ch = src[i];
		if (inStr) {
			if (esc) { esc = false; continue; }
			if (ch === "\\") { esc = true; continue; }
			if (ch === inStr) inStr = null;
			continue;
		}
		if (ch === "'" || ch === '"' || ch === "`") { inStr = ch; continue; }
		if (ch === "{") { depth++; seenBrace = true; }
		else if (ch === "}") {
			depth--;
			if (seenBrace && depth === 0) {
				let end = i + 1;
				if (src[end] === ";") end++;
				return src.slice(m.index, end);
			}
		}
	}
	throw new Error("Unterminated symbol: " + startRe);
}

const snippet = [
	extractDecl(asp, /var NODE_EMPTY_DEFAULT_FIELDS_BY_TYPE\s*=/),
	extractDecl(asp, /function get_node_empty_default_map\s*\(/),
	extractDecl(asp, /function get_node_empty_default\s*\(/),
	extractDecl(asp, /function normalize_node_empty_default\s*\(/),
	extractDecl(asp, /function set_node_table_field_value\s*\(/),
	extractDecl(asp, /function is_node_table_shunt_supported\s*\(/),
	extractDecl(asp, /function get_node_table_shunt_block_message\s*\(/),
	extractDecl(asp, /function sync_node_table_mode_options\s*\(/),
	extractDecl(asp, /function edit_conf_table\s*\(/),
	extractDecl(asp, /function edit_ss_node_conf\s*\(/),
].join("\n\n");

function makeEl(id, selectOptions) {
	const isSelect = Array.isArray(selectOptions);
	const attrs = {};
	const el = {
		id,
		tagName: isSelect ? "SELECT" : "INPUT",
		style: {},
		checked: false,
		_value: "",
		options: isSelect ? selectOptions.map(v => ({ value: v, disabled: false })) : [],
		get value() { return this._value; },
		set value(v) {
			const s = String(v == null ? "" : v);
			if (isSelect) {
				const found = this.options.some(o => o.value === s);
				this._value = found ? s : "";
			} else {
				this._value = s;
			}
		},
		setAttribute(k, v) { attrs[k] = String(v); },
		getAttribute(k) { return Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null; },
		removeAttribute(k) { delete attrs[k]; }
	};
	return el;
}

function createHarness(pkgType, confs) {
	const elements = {};
	const selectOptionsById = {
		ss_node_table_mode: ["1", "2", "3", "5", "6", "7"],
		ss_node_table_ss_obfs: ["0", "http", "tls"]
	};
	function E(id) {
		if (!elements[id]) elements[id] = makeEl(id, selectOptionsById[id] || null);
		return elements[id];
	}
	const jq = function (sel) {
		if (typeof sel === "string" && sel.startsWith("#")) {
			const el = E(sel.slice(1));
			return {
				val(v) { if (arguments.length) { el.value = v; return this; } return el.value; },
				html() { return this; },
				css() { return this; },
				attr(k) { return el.getAttribute(k); },
				length: 1
			};
		}
		if (sel && sel.id) {
			return { attr(k) { return k === "id" ? sel.id : sel.getAttribute(k); } };
		}
		return { val() { return ""; }, html() { return this; }, length: 0 };
	};
	jq.trim = s => String(s == null ? "" : s).trim();
	jq.extend = Object.assign;
	const capturedPayloads = [];
	const alerts = [];
	let currentNodeId = "99";
	const tabToFlag = {
		0: "shadowsocks", 1: "shadowsocksR", 3: "v2ray", 4: "xray", 5: "trojan",
		6: "naive", 7: "tuic", 8: "hysteria2", 9: "anytls", 10: "chain", 11: "socks5"
	};

	const ctx = {
		PKG_TYPE: pkgType,
		E,
		$: jq,
		confs,
		db_ss: { ss_basic_enable: "0" },
		db_fss: {},
		fss_nodes_raw: {},
		nodeLatencyStateMap: {},
		invalidLatencyIds: {},
		edit_id: "",
		save_flag: "shadowsocks",
		alert: msg => alerts.push(msg),
		console: { log() {} },
		Base64: {
			encode: s => Buffer.from(String(s || ""), "utf8").toString("base64"),
			decode: s => Buffer.from(String(s || ""), "base64").toString("utf8")
		},
		do_js_beautify: s => s,
		format_node_json: s => s,
		compact_node_json: s => s,
		prepareXrayNetworkSelect() {},
		get_saved_current_node_id: () => currentNodeId,
		is_node_referenced_by_running_chain: () => false,
		getFieldValue: id => E(id).value,
		XdriveForm: { load() {}, read() { return null; } },
		XrayJson: { syncHy2FinalMaskButton() {} },
		Socks5Form: { parse() { return null; } },
		validateXrayOrdinaryForm: () => true,
		validate_hy2_ports: () => true,
		read_tuic_node_json: id => Buffer.from(E(id).value || '{"relay":{"server":"1.2.3.4"}}').toString("base64"),
		get_node_identity: id => "ident-" + id,
		get_node_storage_schema: () => 2,
		build_schema2_upsert_fields(ns, id, source, preserveExisting) {
			capturedPayloads.push({
				id: String(id),
				mode: ns["ssconf_basic_mode_" + id],
				name: ns["ssconf_basic_name_" + id],
				type: ns["ssconf_basic_type_" + id],
				relay: ns["ssconf_basic_chain_relay_id_" + id],
				landing: ns["ssconf_basic_chain_landing_id_" + id],
				relayIdent: ns["ssconf_basic_chain_relay_identity_" + id],
				landingIdent: ns["ssconf_basic_chain_landing_identity_" + id],
				preserveExisting
			});
			return {};
		},
		strip_legacy_node_fields() {},
		build_cfg_err_map_clear_fields: () => null,
		get_node_table_scroll_top: () => 0,
		get_compare_store: () => ({}),
		compfilter: (_old, ns) => Object.assign({}, ns),
		build_schema2_postsave_request: (id, fields) => ({ id, method: "ss_node_save.sh", params: [], fields }),
		tabclickhandler(tab) {
			ctx.save_flag = tabToFlag[tab];
			ctx.sync_node_table_mode_options();
		},
		open_node_editor_modal() {},
		show_add_node_panel() {},
		hide_add_node_panel() {},
		render_node_editor_cfg_err_notice() {},
		render_node_editor_cfg_err_notice_live() {},
		populate_chain_node_selects() {},
		reset_node_form() {},
		close_node_editor_modal() {},
		close_add_node_panel() {},
		refresh_table(cb) { if (cb) cb(); },
		refresh_node_panel(cb) { if (cb) cb(); },
		generate_node_info() {},
		refresh_html() {},
		cancel_add_node() {},
		set_node_table_scroll_top() {},
		schedule_schema2_webtest_warm() {},
		schedule_schema2_node_direct_refresh() {},
		show_node_table_toast() {}
	};
	jq.ajax = function (opts) {
		if (opts && opts.success) opts.success({ result: "ok" });
	};
	vm.runInNewContext(snippet, ctx);
	return { ctx, E, capturedPayloads, alerts };
}

// 1. SS without obfs across modes 1, 2, 3, 5, 6, 7: edit -> save -> reopen -> reapply
{
	const modes = ["1", "2", "3", "5", "6", "7"];
	const confs = {};
	modes.forEach((m, idx) => {
		confs[String(idx + 1)] = {
			type: "0", mode: m, name: "SS-" + m, server: "1.1.1.1", port: "8388",
			method: "aes-256-gcm", password: Buffer.from("pass").toString("base64"),
			ss_obfs: "0", ss_obfs_host: ""
		};
	});
	const { ctx, E, capturedPayloads, alerts } = createHarness("full", confs);
	modes.forEach((m, idx) => {
		const id = String(idx + 1);
		ctx.edit_conf_table(id);
		assert.strictEqual(E("ss_node_table_mode").value, m, `SS mode ${m} should remain ${m} on open`);
		E("ss_node_table_name").value = "SS-" + m + "-renamed";
		ctx.edit_ss_node_conf("shadowsocks");
		const saved = capturedPayloads[capturedPayloads.length - 1];
		assert.strictEqual(saved.id, id);
		assert.strictEqual(saved.mode, m, `SS mode ${m} must be preserved on save`);
		assert.strictEqual(saved.name, "SS-" + m + "-renamed");
		// Update in-memory conf and reopen + re-save (4-step roundtrip)
		confs[id].mode = saved.mode;
		confs[id].name = saved.name;
		ctx.edit_conf_table(id);
		assert.strictEqual(E("ss_node_table_mode").value, m, `SS mode ${m} preserved on reopen`);
		ctx.edit_ss_node_conf("shadowsocks");
		assert.strictEqual(capturedPayloads[capturedPayloads.length - 1].mode, m, `SS mode ${m} preserved on reapply`);
	});
	assert.strictEqual(alerts.length, 0, "Unexpected alerts: " + alerts.join("; "));
}

// 2. Non-shunt protocols: SS+TLS obfs (modes 1,2,3 and missing->2), Naive (modes 1,2 and missing->2), TUIC lite (mode 1 and missing->2)
{
	const confs = {
		"10": { type: "0", mode: "1", name: "SS-TLS-1", server: "2.2.2.2", port: "443", method: "aes-256-gcm", password: "", ss_obfs: "tls", ss_obfs_host: "a.com" },
		"11": { type: "0", mode: "", name: "SS-TLS-empty", server: "2.2.2.2", port: "443", method: "aes-256-gcm", password: "", ss_obfs: "tls", ss_obfs_host: "a.com" },
		"12": { type: "6", mode: "1", name: "Naive-1", naive_prot: "https", naive_server: "n.example", naive_port: "443", naive_user: "u", naive_pass: "" },
		"13": { type: "6", mode: "", name: "Naive-empty", naive_prot: "https", naive_server: "n.example", naive_port: "443", naive_user: "u", naive_pass: "" },
		"14": { type: "7", mode: "1", name: "TUIC-lite-1", tuic_json: Buffer.from('{"relay":{"server":"3.3.3.3"}}').toString("base64") },
		"15": { type: "7", mode: "", name: "TUIC-lite-empty", tuic_json: Buffer.from('{"relay":{"server":"3.3.3.3"}}').toString("base64") }
	};
	const { ctx, E, capturedPayloads, alerts } = createHarness("lite", confs);
	const cases = [
		["10", "shadowsocks", "1"],
		["11", "shadowsocks", "2"],
		["12", "naive", "1"],
		["13", "naive", "2"],
		["14", "tuic", "1"],
		["15", "tuic", "2"]
	];
	for (const [id, flag, expectMode] of cases) {
		ctx.edit_conf_table(id);
		assert.strictEqual(E("ss_node_table_mode").value, expectMode, `Node ${id} (${flag}) open mode`);
		ctx.edit_ss_node_conf(flag);
		const saved = capturedPayloads[capturedPayloads.length - 1];
		assert.strictEqual(saved.mode, expectMode, `Node ${id} (${flag}) saved mode`);
	}
	assert.strictEqual(alerts.length, 0, "Unexpected alerts: " + alerts.join("; "));
}

// 3. Chain node preserves mode, id, and relay/landing identities
{
	const confs = {
		"20": { type: "10", mode: "2", name: "Chain-2", chain_relay_id: "1", chain_landing_id: "2" }
	};
	const { ctx, E, capturedPayloads, alerts } = createHarness("full", confs);
	ctx.edit_conf_table("20");
	assert.strictEqual(E("ss_node_table_mode").value, "2");
	E("ss_node_table_name").value = "Chain-2-edited";
	ctx.edit_ss_node_conf("chain", true);
	const saved = capturedPayloads[capturedPayloads.length - 1];
	assert.strictEqual(saved.id, "20");
	assert.strictEqual(saved.mode, "2");
	assert.strictEqual(saved.relay, "1");
	assert.strictEqual(saved.landing, "2");
	assert.strictEqual(saved.relayIdent, "ident-1");
	assert.strictEqual(saved.landingIdent, "ident-2");
	assert.strictEqual(alerts.length, 0);
}

// 4. Verify reset_node_form still sets default mode 7 for newly created nodes
{
	assert(/function reset_node_form\s*\([\s\S]*?E\("ss_node_table_mode"\)\.value\s*=\s*"7"/.test(asp),
		"reset_node_form must still default new nodes to mode 7");
}

console.log("edit-node-mode.js passed: existing modes preserved across edit/save/reopen/reapply.");
