#!/usr/bin/env node
// Run standalone for UI assertions, or via webtest.sh for UI -> RPC -> worker.
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const {spawnSync} = require("child_process");
const src = process.argv[2] || path.join(__dirname, "../../fancyss");
const runner = process.argv[3];
const repoRoot = path.join(__dirname, "../..");
const runtimeNodes = fs.readFileSync(path.join(repoRoot, "webs/src/runtime/nodes.js"), "utf8");
const runtimeHost = fs.readFileSync(path.join(repoRoot, "webs/src/runtime/host.js"), "utf8");
const admin = fs.readFileSync(path.join(src, "res/ss-admin.js"), "utf8");
const nodeFunctions = [
    "encode_node_id_spec", "is_latency_transient_state", "is_latency_terminal_state",
    "is_pure_socks_node_conf", "parse_webtest_complete", "parse_webtest_lines"
];
const hostFunctions = [
    "reset_latency_reads", "reconcile_latency_nodes", "latency_results_incomplete",
    "write_webtest", "read_webtest_file_ws", "load_latency_cache", "finish_latency_batch",
    "test_latency_group"
];
function extract(text, name) {
    const match = text.match(new RegExp("^(?:export\\s+)?(\\t?)function " + name + "\\([\\s\\S]*?^\\1\\}", "m"));
    assert(match, name);
    return match[0].replace(/^export\s+/, "");
}
const code = nodeFunctions.map(name => extract(runtimeNodes, name))
    .concat(hostFunctions.map(name => extract(runtimeHost, name)))
    .concat(["fssAdminControl", "fssAdminRequest"].map(name => extract(admin, name))).join("\n");
const noop = () => {};
const $ = () => ({length:0, html:noop, width:noop, text:noop});
$.isNumeric = s => /^\d+$/.test(s);
const reads = [], messages = [], calls = [];
const page = {
    $, jq: () => $, w: null,
    document:{getElementById:()=>null},
    fssUi:{msg:msg => messages.push(msg)},
    layer:{msg:msg => messages.push(msg)},
    is_latency_feature_enabled:()=>true, should_run_node_latency_live:()=>true, is_ws_available:()=>false,
    close_latency_ws:noop, cancel_schema2_postchange_jobs:noop,
    notify_vue_nodes_sync:noop, syncGlobalsToWindow:noop, get_fss_data:noop,
    get_node_cfg_err_info:()=>null, get_chain_broken_badge_info:()=>null,
    start_latency_ws:()=>true, fssAdminFile:req=>reads.push(req),
    base64_encode_utf8:s=>Buffer.from(s).toString("base64"),
    trimStr:s=>String(s == null ? "" : s).trim(),
    compare:(a, b)=>Number(a) - Number(b),
    batch_test_running:false, batch_stop_pending:false, single_test_running:false,
    batch_test_group_key:"", batch_test_group_label:"", batchLatencyPollSeq:0,
    schema2NodeDeleteInFlight:false, schema2NodeDeleteQueue:[], nodeLatencyStateMap:{}, db_ss:{},
    latencyReadEpoch:0, invalidLatencyIds:{}, webtestFileWsCache:{}, webtestFileWsPending:{},
    confs:{}, ss_nodes:[]
};
page.w = page;
vm.runInNewContext(code, page);
function setNodes(ids) {
    const prev = page.confs;
    page.confs = {};
    for (const id of ids) page.confs[id] = {node:String(id), server:"same"};
    page.ss_nodes = Object.keys(page.confs);
    page.reconcile_latency_nodes(prev);
}
function states() { return Object.assign({}, page.nodeLatencyStateMap); }
setNodes([1,2,3,4]);
page.write_webtest([[1,"12"],[2,"waiting..."],[3,"testing"],[7,"45"]]);
page.nodeLatencyStateMap[99] = "17"; // same size as the live set
page.finish_latency_batch();
assert.deepStrictEqual(states(),{1:"12"});
assert.strictEqual(reads.length,1);
reads.shift().success("1>80\n2>timeout\n3>queued\n7>32\nstop>stop");
assert.deepStrictEqual(states(),{1:"12",2:"timeout"});
reads.shift().success("1>99\n2>45\n3>14\n4>failed\nstop>stop");
assert.deepStrictEqual(states(),{1:"12",2:"timeout",3:"14",4:"failed"});
page.finish_latency_batch();
assert.strictEqual(reads.length,0);
page.load_latency_cache();
setNodes([4,3,1]);
const previous = page.confs;
page.confs = Object.assign({},previous,{3:{node:"3",server:"changed"}});
page.reconcile_latency_nodes(previous);
reads.shift().success("1>777\n3>888\nstop>stop");
page.write_webtest([[2,"76"],[3,"14"]]); // delayed snapshot of the old nodes
assert.deepStrictEqual(states(),{1:"12",4:"failed"});
page.finish_latency_batch();
reads.shift().success("1>51\n3>14\nstop>stop");
reads.shift().success("3>14\nstop>stop");
assert.deepStrictEqual(states(),{1:"12",4:"failed"});
page.get_node_card_sections = () => [{key:"g", label:"Group", nodes:page.ss_nodes.map(id=>({conf:page.confs[id]}))}];
$.ajax = opts => opts.success({result:"busy"});
page.test_latency_group("g");
assert.deepStrictEqual(states(),{1:"12",4:"failed"});
assert(messages.pop().includes("后台"));
reads.length = 0;
// A delayed WebSocket file read cannot consume the next request's callbacks.
const sockets = [], delivered = [];
page.is_ws_available = () => true;
page.fssAdminSocket = () => { const s = {}; sockets.push(s); return s; };
page.setTimeout = page.clearTimeout = noop;
const file = "/tmp/upload/webtest.txt";
page.read_webtest_file_ws(file, value => delivered.push(value));
page.reset_latency_reads();
page.read_webtest_file_ws(file, value => delivered.push(value));
sockets[0].onmessage({data:"3>1"});
sockets[0].onclose();
assert.deepStrictEqual(delivered,[]);
sockets[1].onmessage({data:"3>27"});
sockets[1].onclose();
assert.deepStrictEqual(delivered,["3>27\n"]);
page.is_ws_available = () => false;
console.log("Latency completion, selective recovery, edits, deleted IDs and late responses passed");

function rpc(id,wire,deny) {
    if (fs.existsSync("response")) fs.unlinkSync("response");
    const cmd = runner.split(" ");
    const result = spawnSync(cmd.shift(), cmd.concat(["scripts/ss_admin.sh",String(id),wire]),{encoding:"utf8"});
    assert.strictEqual(result.status,deny ? 1 : 0, wire.slice(0,32) + " " + result.stderr);
    const reply = fs.readFileSync("response","utf8").trim();
    if (deny) assert.strictEqual(reply,"FSS_DENIED");
    return reply;
}
$.ajax = opts => {
    const req = JSON.parse(opts.data);
    const wire = req.params[0];
    assert(wire.length < 600);
    calls.push(wire);
    const action = wire.split(",")[0];
    const result = runner ? rpc(req.id,wire) : action === "begin" ? "a".repeat(32) : req.id;
    opts.success({result});
};
function group(ids,staged) {
    setNodes(ids);
    page.batch_test_running = false;
    calls.length = 0;
    page.test_latency_group("g");
    assert.strictEqual(messages.length,0);
    assert.strictEqual(page.batch_test_running,true);
    assert.strictEqual(calls[0].split(",")[0],staged ? "begin" : "run");
    assert.strictEqual(calls.filter(w=>/^(commit|run),/.test(w)).length,1);
    assert(ids.every(id=>page.nodeLatencyStateMap[id] === "waiting"));
    if (runner) {
        for (let i=0; i<500 && fs.existsSync("webtest.lock"); i++)
            Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,10);
        assert(!fs.existsSync("webtest.lock"));
        assert.strictEqual(fs.readFileSync("ids","utf8").trim(),ids.join("\n"));
    }
}
group([1,3,4],false);
group(Array.from({length:2002},(_,i)=>1+i),false);
assert(calls[0].endsWith("1-2001.2002"));
group(Array.from({length:500},(_,i)=>1001+i*2),true);
assert.strictEqual(calls.length,9);
page.batch_test_running = false;
setNodes(Array.from({length:20001},(_,i)=>1+i));
page.test_latency_group("g");
assert(messages.pop().includes("上限"));
assert.strictEqual(calls.length,9);
if (runner) {
    const before = fs.readFileSync("writes","utf8");
    const token = rpc(50,"begin,2,test-group");
    rpc(51,"part,"+token+",0,eyJpZHMiOiIxIn0=");
    rpc(52,"commit,"+token+",test-group",true);
    rpc(53,"run,test-group",true);
    rpc(54,"begin,172,test-group",true);
    for (const ids of ["", "0", "10-3", "9..1", "1-2002", "1\n", "01", "3-8-9", "1-2001.".repeat(10)+"2"])
        rpc(55,"apply,"+page.base64_encode_utf8(JSON.stringify({ids}))+",test-group",true);
    rpc(56,"apply,"+page.base64_encode_utf8('{"ids":"3","ss_basic_enable":"0"}')+",test-group",true);
    assert.strictEqual(fs.readFileSync("writes","utf8"),before);
    assert.strictEqual(fs.readdirSync("forms").length,0);
}
console.log("Group size limits, 2002 consecutive IDs and 500 sparse IDs passed" + (runner ? " through the shell RPC" : ""));
