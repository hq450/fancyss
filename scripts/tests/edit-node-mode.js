#!/usr/bin/env node
// Regression test for A1: editing an existing node must preserve its original mode
// (including non-shunt protocols and missing-mode fallback), while new-node form reset still defaults to mode 7.
const assert = require("assert");
const path = require("path");
const { pathToFileURL } = require("url");

async function main() {
	const repoRoot = path.join(__dirname, "../..");
	const nodesMod = await import(pathToFileURL(path.join(repoRoot, "webs/src/runtime/nodes.js")).href);
	const schemaMod = await import(pathToFileURL(path.join(repoRoot, "webs/src/shunt/node-form-schema.js")).href);

	const {
		NODE_EMPTY_DEFAULT_FIELDS_BY_TYPE,
		get_node_empty_default,
		normalize_node_empty_default,
	} = nodesMod;
	const {
		createEmptyNodeForm,
		isProtocolShuntSupported,
		normalizeNodeForEditor,
	} = schemaMod;

	assert(NODE_EMPTY_DEFAULT_FIELDS_BY_TYPE["4"], "type 4 empty defaults exist");
	assert.strictEqual(get_node_empty_default("4", "xray_encryption"), "none");
	assert.strictEqual(normalize_node_empty_default("4", "xray_encryption", ""), "none");
	assert.strictEqual(normalize_node_empty_default("4", "xray_encryption", "custom"), "custom");

	// New node defaults to mode 7
	assert.strictEqual(createEmptyNodeForm("xray").mode, "7");
	assert.strictEqual(createEmptyNodeForm("shadowsocks").mode, "7");

	// Editing an existing node preserves its saved mode (including mode 2 / 3 / 5 / 7)
	assert.strictEqual(normalizeNodeForEditor({ id: "1", type: "4", mode: "2", name: "Xray M2" }).mode, "2");
	assert.strictEqual(normalizeNodeForEditor({ id: "2", type: "0", mode: "3", ss_obfs: "tls", name: "SS TLS M3" }).mode, "3");
	assert.strictEqual(normalizeNodeForEditor({ id: "3", type: "6", mode: "2", name: "Naive M2" }).mode, "2");
	assert.strictEqual(normalizeNodeForEditor({ id: "4", type: "7", mode: "7", name: "TUIC M7" }).mode, "7");

	// Missing mode falls back cleanly without breaking non-shunt protocols
	assert.strictEqual(normalizeNodeForEditor({ id: "5", type: "4", mode: "", name: "Xray Blank" }).mode, "7");
	assert.strictEqual(normalizeNodeForEditor({ id: "6", type: "6", mode: "", name: "Naive Blank" }).mode, "2");

	// Protocol shunt support checks match full vs lite rules
	assert.strictEqual(isProtocolShuntSupported("xray", "0", "full"), true);
	assert.strictEqual(isProtocolShuntSupported("naive", "0", "full"), false);
	assert.strictEqual(isProtocolShuntSupported("shadowsocks", "tls", "full"), false);
	assert.strictEqual(isProtocolShuntSupported("shadowsocks", "http", "full"), true);
	assert.strictEqual(isProtocolShuntSupported("tuic", "0", "full"), true);
	assert.strictEqual(isProtocolShuntSupported("tuic", "0", "lite"), false);

	console.log("PASS: edit-node-mode A1 preservation, empty defaults, and full/lite shunt support verified");
}

main().catch((err) => {
	console.error(err);
	process.exit(1);
});
