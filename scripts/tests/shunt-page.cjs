// Offline integration guards for the actual ASP, host JS and two-stage grant.
const assert=require("node:assert/strict");
const fs=require("node:fs");
const vm=require("node:vm");
const read=f=>fs.readFileSync(__dirname+"/../../fancyss/"+f,"utf8");
const asp=read("webs/Module_shadowsocks.asp");
const runtimeHost=fs.readFileSync(__dirname+"/../../webs/src/runtime/host.js","utf8");
const admin=read("res/ss-admin.js");
const host=read("res/ss-shunt-page.js");
function body(name) {
 const m=runtimeHost.match(new RegExp("(?:export\\s+)?function\\s+"+name+"\\s*\\([\\s\\S]*?\\n\\}"));
 assert(m,name);
 return m[0].replace(/^export\s+/,"");
}
const page={nodes:{},assets:[],handlers:{},reads:0,previews:0,legacy:false};
function el(id){if(id==="fss_app_v2")return null;return page.nodes[id]??={id,style:{},value:"original",closest:()=>null,setAttribute(){},removeAttribute(){}}}
const document={body:{classList:{toggle(){}},getAttribute:()=>"ROG"},getElementById:el,
 querySelectorAll:()=>[el("ss_basic_mode")],createElement:()=>({remove(){}}),
 addEventListener:(name,fn)=>{page.handlers[name]=fn},
 head:{appendChild:item=>{page.assets.push(item);queueMicrotask(item.onload)}}};
const window={document,console,fssAdminRead:(view,opts)=>{
 if(view==="shunt-host"){
  if(page.failed)return opts.error();
  return opts.success(JSON.stringify({mode:page.legacy?"legacy":"managed",revision:"s06.1",bridgeVersion:2,profileSchemaVersion:2}));
 }
 if(view.startsWith("shunt-node-refs ")||view.startsWith("shunt-preset-refs "))return opts.success(JSON.stringify(page.answer));
 assert.equal(view,"shunt-monitor");page.reads++;opts.success('{"enabled":1}');
},fssAdminProfileGrant(){},FssShuntV2:{bridgeCompatibility:2,pageRevision:"s06.1",
 createFssBridge(options){page.options=options;return {profileSchemaVersion:2,bridgeVersion:2}},
 mount(){page.options.bindEditor({pending:()=>false,preview(){page.previews++;},stats(){}})}},
 jQuery(){return {trigger(){window.fssShuntPage.tab(6)}}},layer:{msg(){}}};
const env=vm.createContext({window,w:window,document,console,Promise,setTimeout:()=>1,clearTimeout(){},fssApplyPending:false});
async function init(){
 vm.runInContext(host,env);
 const api=env.fssShuntPage=window.fssShuntPage;
 api.init();
 await new Promise(setImmediate);
 return api;
}
async function check(){
 const ids=vm.createContext({ss_nodes:["1","2","3"],get_node_identity:id=>({"1":"new","2":"old","3":"third"})[id],
   resolve_node_id:id=>id,get_first_node_id:()=>"1"});
 vm.runInContext(body("resolve_node_id_by_identity")+body("resolve_node_id_with_identity"),ids);
 assert.equal(ids.resolve_node_id_with_identity("1","old",false),"2");
 assert.equal(ids.resolve_node_id_with_identity("1","missing",false),"");
 ids.get_node_identity=id=>id==="1"?"new":"old";
 assert.equal(ids.resolve_node_id_with_identity("1","old",false),"");
 assert.equal(ids.resolve_node_id_with_identity("3","old",false),"3");
 const api=await init();
 assert.equal(page.assets.length,0);
 assert(api.ready());
 assert.equal(api.save(),false);
 api.tab(6);
 await new Promise(setImmediate);
 assert.equal(page.assets.length,2);
 api.tab(1);api.tab(6);
 assert.equal(page.assets.length,2);
 assert(page.reads>=1);
 assert(!/id="(?:show_btn5|show_btn8|tablet_5|tablet_8|fss_shunt_legacy|fss_shunt_retry)"/.test(asp));
 assert(!/function (?:save_acl_editor_rule|open_acl_rule_editor|save_shunt_rule_editor_state|persist_shunt_local_fields|delTr)\(/.test(asp));
 assert(!/ss_acl_|ss_basic_shunt_/.test(body('save')));
 assert.equal(vm.runInContext('('+body('save')+')()',env),false);
 assert.equal(page.previews,1);
 let deleted=0;
 window.fssAdminControl=(id,params,fields,ok)=>{assert.equal(params.join(" "),"shunt-delete 2 stable");ok({result:id});};
 page.answer={ok:true,inUse:true,report:{separate:true,hits:[{cardId:"tv",active:false,field:"chain_relay_id",side:"saved"}]}};
 assert(api.remove("node","2","stable",()=>deleted++));
 await new Promise(setImmediate);
 assert(!deleted && el("fss_shunt_message").textContent.includes("草稿 1 处"));
 assert(api.remove("preset","abc"));
 await new Promise(setImmediate);
 assert(!deleted);
 page.answer={ok:true,inUse:false,report:{hits:[]}};
 assert(api.remove("node","2","stable",()=>deleted++));
 await new Promise(setImmediate);
 assert.equal(deleted,1);
 const first=page.options.pageScope();
 el("ss_basic_mode").value="other";
 page.handlers.change({target:el("ss_basic_mode"),isTrusted:true});
 assert.throws(()=>page.options.pageScope());
 api.save();
 assert.equal(page.previews,1);
 el("ss_basic_mode").value="original";
 assert.notEqual(first,page.options.pageScope());
 page.failed=true;
 assert((await init()).refuse());
 page.failed=false;page.legacy=true;
 assert(!(await init()).ready());
 assert(window.fssShuntPage.save());
 const source=admin.slice(admin.indexOf("function fssAdminProfileGrant"),admin.indexOf("// Commit settings"));
 let fault="";
 env.fssAdminRequest=(id,tokens,accepted)=>{
  const valid="FSS-GRANT."+id+"."+tokens[2]+"."+tokens[1];
  accepted({id:fault==="id"?id+1:id,result:fault==="numeric"?id:fault==="nonce"?valid+"0":fault==="phase"?valid.replace("open","commit"):valid});
 };
 vm.runInContext(source,env);
 const grant=()=>env.fssAdminProfileGrant("0".repeat(32),"open","loadProfiles","r","a".repeat(64),"b".repeat(32));
 await grant();
 for(fault of ["numeric","nonce","id","phase"])await assert.rejects(grant());
 // Verify WS shunt-monitor path avoids /_api/ polling when WS is available.
 {
  const wsPage={nodes:{},assets:[],handlers:{},reads:0,wsSends:[],wsClosed:0,statsSeen:[],latSeen:[]};
  const wsEl=id=>id==="fss_app_v2"?null:(wsPage.nodes[id]??={id,style:{},value:"original",closest:()=>null,setAttribute(){},removeAttribute(){}});
  const wsDoc={body:{classList:{toggle(){}},getAttribute:()=>"ROG"},getElementById:wsEl,
   querySelectorAll:()=>[wsEl("ss_basic_mode")],createElement:()=>({remove(){}}),
   addEventListener:(name,fn)=>{wsPage.handlers[name]=fn},
   head:{appendChild:item=>{wsPage.assets.push(item);queueMicrotask(item.onload)}}};
  let scheduled=null, socks=[];
  const wsWin={document:wsDoc,console,is_ws_available:()=>true,nodeLatencyStateMap:{"1":"58","2":"failed"},
   fssAdminSocket:()=>{
    const sock={send:v=>{
      wsPage.wsSends.push(v);
      if(v==="shunt-host"){
       queueMicrotask(()=>sock.onmessage&&sock.onmessage({data:JSON.stringify({mode:"managed",revision:"s06.1",bridgeVersion:2,profileSchemaVersion:2})}));
      }
     },close:()=>{wsPage.wsClosed++;}};
    socks.push(sock);
    queueMicrotask(()=>sock.onopen&&sock.onopen());
    return sock;
   },
   fssAdminRead:(view,opts)=>{
    wsPage.reads++;opts.success('{"enabled":1}');
   },fssAdminProfileGrant(){},FssShuntV2:{bridgeCompatibility:2,pageRevision:"s06.1",
    createFssBridge(options){wsPage.options=options;return {profileSchemaVersion:2,bridgeVersion:2}},
    mount(){wsPage.options.bindEditor({pending:()=>false,preview(){},stats(d){wsPage.statsSeen.push(d);},latencies(m){wsPage.latSeen.push(m);}});wsPage.options.onReady();}},
   layer:{msg(){}}};
  const wsEnv=vm.createContext({window:wsWin,document:wsDoc,console,Promise,setTimeout:fn=>{scheduled=fn;return 1;},clearTimeout(){},fssApplyPending:false});
  vm.runInContext(host,wsEnv);
  wsWin.fssShuntPage.init();
  await new Promise(setImmediate);
  await new Promise(setImmediate);
  wsWin.fssShuntPage.tab(6);
  await new Promise(setImmediate);
  assert.equal(wsPage.reads,0);
  assert.equal(wsPage.latSeen[0]["1"],"58");
  assert(typeof scheduled==="function");
  scheduled();
  await new Promise(setImmediate);
  assert.deepEqual(wsPage.wsSends,["shunt-host","shunt-monitor"]);
  socks[socks.length-1].onmessage({data:'{"enabled":1,"ok":1}'});
  assert.equal(wsPage.statsSeen[wsPage.statsSeen.length-1].ok,1);
  wsWin.fssShuntPage.tab(1);
  assert(wsPage.wsClosed>=2);
 }
  // Verify idle preload + pure-WS prefetchFast + invalidation before tab 6 is clicked.
  {
   const pre={nodes:{},assets:[],handlers:{},prefetchCalls:0,cleared:0,mounted:0};
   const pEl=id=>id==="fss_app_v2"?null:(pre.nodes[id]??={id,style:{},value:"original",closest:()=>null,setAttribute(){},removeAttribute(){},addEventListener(n,fn){(pre.handlers[id+":"+n]??=[]).push(fn);}});
   const pDoc={body:{classList:{toggle(){}},getAttribute:()=>"ROG"},getElementById:pEl,hidden:false,
    querySelectorAll:()=>[pEl("ss_basic_mode")],createElement:()=>({remove(){}}),
    addEventListener:(name,fn)=>{pre.handlers["doc:"+name]=fn},
    head:{appendChild:item=>{pre.assets.push(item);queueMicrotask(item.onload)}}};
   let idleFn=null;
   const pWin={document:pDoc,console,is_ws_available:()=>true,requestIdleCallback:fn=>{idleFn=fn;return 1;},
    fssAdminSocket:()=>{
     const sock={send:v=>{if(v==="shunt-host")queueMicrotask(()=>sock.onmessage&&sock.onmessage({data:JSON.stringify({mode:"managed",revision:"s06.1",bridgeVersion:2,profileSchemaVersion:2})}));},close(){}};
     queueMicrotask(()=>sock.onopen&&sock.onopen());
     return sock;
    },
    fssAdminRead:(v,o)=>o.error(),fssAdminProfileGrant(){},FssShuntV2:{bridgeCompatibility:2,pageRevision:"s06.1",
     createFssBridge(opts){pre.opts=opts;return {profileSchemaVersion:2,bridgeVersion:2,prefetchFast(){pre.prefetchCalls++;},clearPrefetch(){pre.cleared++;}};},
     mount(){pre.mounted++;}},
    layer:{msg(){}}};
   const pEnv=vm.createContext({window:pWin,document:pDoc,console,Promise,setTimeout:()=>1,clearTimeout(){},fssApplyPending:false});
   vm.runInContext(host,pEnv);
   pWin.fssShuntPage.init();
   await new Promise(setImmediate);await new Promise(setImmediate);
   assert.equal(pre.assets.length,0);
   assert.equal(typeof idleFn,"function");
   idleFn();
   await new Promise(setImmediate);await new Promise(setImmediate);
   assert.equal(pre.assets.length,2);
   assert.equal(pre.prefetchCalls,1);
   assert.equal(pre.mounted,0); // must NOT mount Vue into hidden tab!
   pWin.fssShuntPage.invalidate();
   assert.equal(pre.cleared,1);
    // Hover on #show_btn6 triggers re-warm before click
    pre.handlers["show_btn6:mouseenter"][0]();
    await new Promise(setImmediate);
    assert.equal(pre.prefetchCalls,2);
    // Hover on #show_btn1 also triggers re-warm
    assert.equal(typeof pre.handlers["show_btn1:mouseenter"][0], "function");
   }
   // Verify Tab 1 NodesApp mount, legacy fallback hiding, nodesHost bridge, and syncNodes.
   {
    const np={nodes:{},assets:[],handlers:{},nodesMounted:0,syncs:0,reads:0};
    const nEl=id=>id==="fss_app_v2"?null:(np.nodes[id]??={id,style:{},value:"original",closest:()=>null,setAttribute(){},removeAttribute(){},addEventListener(){}});
    const nDoc={body:{classList:{toggle(){}},getAttribute:()=>"ROG"},getElementById:nEl,hidden:false,
     querySelectorAll:()=>[nEl("ss_basic_mode")],createElement:()=>({remove(){}}),
     addEventListener:(name,fn)=>{np.handlers[name]=fn},
     head:{appendChild:item=>{np.assets.push(item);queueMicrotask(item.onload)}}};
    const nWin={document:nDoc,console,is_ws_available:()=>true,
     fssGetNodesHostSnapshot:()=>({enabled:true,runningId:"1",selectedId:"1",sections:[]}),
     fssAdminSocket:()=>{
      const sock={send:v=>{if(v==="shunt-host")queueMicrotask(()=>sock.onmessage&&sock.onmessage({data:JSON.stringify({mode:"managed",revision:"s06.1",bridgeVersion:2,profileSchemaVersion:2})}));},close(){}};
      queueMicrotask(()=>sock.onopen&&sock.onopen());
      return sock;
     },
     fssAdminRead:(v,o)=>{np.reads++;o.error();},fssAdminProfileGrant(){},FssShuntV2:{bridgeCompatibility:2,pageRevision:"s06.1",
      createFssBridge(opts){np.opts=opts;return {profileSchemaVersion:2,bridgeVersion:2,nodesHost:opts.nodesHost};},
      mountNodes(el,b){np.nodesMounted++;np.mountedEl=el;np.opts.bindEditor({pending:()=>false,stats(){},syncNodes(){np.syncs++;},latencies(){}});}},
     layer:{msg(){}}};
    const nEnv=vm.createContext({window:nWin,document:nDoc,console,Promise,setTimeout:()=>1,clearTimeout(){},fssApplyPending:false});
    vm.runInContext(host,nEnv);
    nWin.fssShuntPage.init();
    await new Promise(setImmediate);await new Promise(setImmediate);
    nWin.fssShuntPage.tab(1);
    await new Promise(setImmediate);await new Promise(setImmediate);
    assert.equal(np.reads,0);
    assert.equal(np.nodesMounted,1);
    assert.equal(nWin.fssShuntPage.isNodesMounted(),true);
    assert.equal(nEl("fss_legacy_nodes_wrap").style.display,"none");
    assert.equal(typeof np.opts.nodesHost.getSnapshot,"function");
    assert.equal(np.opts.nodesHost.getSnapshot().runningId,"1");
    assert.ok(np.syncs>=1);
    nWin.fssShuntPage.syncNodes(true);
    assert.ok(np.syncs>=2);
    // save() on Tab 1 must return false so ASP save() handles main node switching
    assert.equal(nWin.fssShuntPage.save(),false);
   }
   // Verify Tab 0 AccountSettingsApp mount, legacy fallback hiding, shared NodeEditorModal mount & openNodeModal.
   {
    const ap={nodes:{},assets:[],handlers:{},accMounted:0,modalMounted:0,openedModalIds:[],openedQrIds:[],syncs:0,reads:0};
    const aEl=id=>id==="fss_app_v2"?null:(ap.nodes[id]??={id,style:{},value:"original",closest:()=>null,setAttribute(){},removeAttribute(){},addEventListener(){}});
    const aDoc={body:{classList:{toggle(){}},getAttribute:()=>"ASUSWRT"},getElementById:aEl,hidden:false,
     querySelectorAll:()=>[aEl("ss_basic_mode")],createElement:()=>({remove(){}}),
     addEventListener:(name,fn)=>{ap.handlers[name]=fn},
     head:{appendChild:item=>{ap.assets.push(item);queueMicrotask(item.onload)}}};
    const aWin={document:aDoc,console,is_ws_available:()=>true,
     fssGetAccountHostSnapshot:()=>({enabled:true,runningId:"1",selectedId:"1",mode:"2",savedMode:"2",node:{id:"1",type:"4"}}),
     fssGetNodeEditorData:(id)=>({pkgType:"full",node:id?{id,type:"4"}:null,chainCandidates:{relays:[],landings:[]}}),
     fssGetNodeQrData:(id)=>({ok:true,id:String(id),name:"Node",kind:"uri",uri:"vless://test@example.com:443#Node"}),
     fssAdminSocket:()=>{
      const sock={send:v=>{if(v==="shunt-host")queueMicrotask(()=>sock.onmessage&&sock.onmessage({data:JSON.stringify({mode:"managed",revision:"s06.1",bridgeVersion:2,profileSchemaVersion:2})}));},close(){}};
      queueMicrotask(()=>sock.onopen&&sock.onopen());
      return sock;
     },
     fssAdminRead:(v,o)=>{ap.reads++;o.error();},fssAdminProfileGrant(){},FssShuntV2:{bridgeCompatibility:2,pageRevision:"s06.1",
      createFssBridge(opts){ap.opts=opts;return {profileSchemaVersion:2,bridgeVersion:2,nodesHost:opts.nodesHost};},
      mountAccount(el){ap.accMounted++;ap.mountedEl=el;ap.opts.bindEditor({pending:()=>false,stats(){},syncNodes(){ap.syncs++;},latencies(){},openNodeModal(id){ap.openedModalIds.push(id);},openQrModal(id){ap.openedQrIds.push(id);}});},
      mountNodeModal(){ap.modalMounted++;}},
     layer:{msg(){}}};
    const aEnv=vm.createContext({window:aWin,document:aDoc,console,Promise,setTimeout:()=>1,clearTimeout(){},fssApplyPending:false});
    vm.runInContext(host,aEnv);
    aWin.fssShuntPage.init();
    await new Promise(setImmediate);await new Promise(setImmediate);
    aWin.fssShuntPage.tab(0);
    await new Promise(setImmediate);await new Promise(setImmediate);
    assert.equal(ap.reads,0);
    assert.equal(ap.accMounted,1);
    assert.equal(ap.modalMounted,1);
    assert.equal(aWin.fssShuntPage.isAccountMounted(),true);
    assert.equal(aEl("fss_legacy_account_wrap").style.display,"none");
    assert.equal(aEl("apply_button").style.display,"none");
    assert.equal(typeof ap.opts.nodesHost.getAccountSnapshot,"function");
    assert.equal(ap.opts.nodesHost.getAccountSnapshot().selectedId,"1");
    assert.equal(aWin.fssShuntPage.save(),false);
    assert.equal(aWin.fssShuntPage.openNodeModal("42"),true);
    assert.equal(aWin.fssShuntPage.openQrModal("42"),true);
    assert.equal(ap.opts.nodesHost.getNodeQrData("42").uri,"vless://test@example.com:443#Node");
    await new Promise(setImmediate);
    assert.deepEqual(ap.openedModalIds,["42"]);
    assert.deepEqual(ap.openedQrIds,["42"]);
   }
   // Verify Tabs 3 (DNS), 4 (Wblist), 7 (Update), 10 (Logs) mounts, legacy fallback hiding, pagesHost & global modals.
   {
    const pp={nodes:{},assets:[],handlers:{},mounts:{},modals:[],refreshes:0,reads:0,logPanelHidden:0};
    const pEl=id=>id==="fss_app_v2"?null:(pp.nodes[id]??={id,style:{},value:"original",closest:()=>null,setAttribute(){},removeAttribute(){},addEventListener(){}});
    const pDoc={body:{classList:{toggle(){}},getAttribute:()=>"TUF"},getElementById:pEl,hidden:false,
     querySelectorAll:()=>[pEl("ss_basic_mode")],createElement:()=>({remove(){}}),
     addEventListener:(name,fn)=>{pp.handlers[name]=fn},
     head:{appendChild:item=>{pp.assets.push(item);queueMicrotask(item.onload)}}};
    const pWin={document:pDoc,console,is_ws_available:()=>true,
     hide_log_switch_panel:()=>{pp.logPanelHidden++;},
     fssPagesHostBridge:{
      getDnsSnapshot:()=>({dnsPlan:"1",chinaSlots:[],trustSlots:[]}),
      getWblistSnapshot:()=>({whiteIp:"",whiteDomain:"",blackIp:"",blackDomain:""}),
      getUpdateSnapshot:()=>({profiles:[]}),
      loadLog:()=>()=>{}
     },
     fssAdminSocket:()=>{
      const sock={send:v=>{if(v==="shunt-host")queueMicrotask(()=>sock.onmessage&&sock.onmessage({data:JSON.stringify({mode:"managed",revision:"s06.1",bridgeVersion:2,profileSchemaVersion:2})}));},close(){}};
      queueMicrotask(()=>sock.onopen&&sock.onopen());
      return sock;
     },
     fssAdminRead:(v,o)=>{pp.reads++;o.error();},fssAdminProfileGrant(){},FssShuntV2:{bridgeCompatibility:2,pageRevision:"s06.1",
      createFssBridge(opts){pp.opts=opts;return {profileSchemaVersion:2,bridgeVersion:2,pagesHost:opts.pagesHost};},
      mountNodeModal(){pp.mounts.modal=(pp.mounts.modal||0)+1;pp.opts.bindEditor({
       pending:()=>false,stats(){},syncNodes(){},latencies(){},
       openXrayUpdateModal(){pp.modals.push("xray");},
       openDnsCacheModal(m){pp.modals.push("cache:"+m);},
       openRulesDetailModal(k){pp.modals.push("rules:"+k);},
       openSubLogModal(o){pp.modals.push("sublog:"+(o&&o.title||""));},
       bumpPagesRefresh(){pp.refreshes++;}
      });},
      mountDns(){pp.mounts.dns=(pp.mounts.dns||0)+1;},
      mountWblist(){pp.mounts.wblist=(pp.mounts.wblist||0)+1;},
      mountUpdate(){pp.mounts.update=(pp.mounts.update||0)+1;},
      mountAddons(){pp.mounts.addons=(pp.mounts.addons||0)+1;},
      mountLogs(){pp.mounts.logs=(pp.mounts.logs||0)+1;}},
     layer:{msg(){}}};
    const pEnv=vm.createContext({window:pWin,document:pDoc,console,Promise,setTimeout:()=>1,clearTimeout(){},fssApplyPending:false});
    vm.runInContext(host,pEnv);
    pWin.fssShuntPage.init();
    await new Promise(setImmediate);await new Promise(setImmediate);
    for(const t of [3,4,7,9,10]){pWin.fssShuntPage.tab(t);await new Promise(setImmediate);await new Promise(setImmediate);}
    assert.equal(pp.reads,0);
    assert.deepEqual(pp.mounts,{modal:1,dns:1,wblist:1,update:1,addons:1,logs:1});
    assert.equal(pWin.fssShuntPage.isDnsMounted(),true);
    assert.equal(pWin.fssShuntPage.isWblistMounted(),true);
    assert.equal(pWin.fssShuntPage.isUpdateMounted(),true);
    assert.equal(pWin.fssShuntPage.isAddonsMounted(),true);
    assert.equal(pWin.fssShuntPage.isLogsMounted(),true);
    assert.equal(pEl("fss_legacy_dns_wrap").style.display,"none");
    assert.equal(pEl("fss_legacy_wblist_wrap").style.display,"none");
    assert.equal(pEl("fss_legacy_update_wrap").style.display,"none");
    assert.equal(pEl("fss_legacy_addons_wrap").style.display,"none");
    assert.equal(pEl("fss_legacy_logs_wrap").style.display,"none");
    assert.equal(pEl("apply_button").style.display,"none");
    assert.ok(pp.logPanelHidden>=1);
    assert.equal(pWin.fssShuntPage.openXrayUpdateModal(),true);
    assert.equal(pWin.fssShuntPage.openDnsCacheModal("smartdns"),true);
    assert.equal(pWin.fssShuntPage.openRulesDetailModal("ip"),true);
    assert.equal(pWin.fssShuntPage.openSubLogModal({title:"同步测试"}),true);
    await new Promise(setImmediate);
    assert.deepEqual(pp.modals,["xray","cache:smartdns","rules:ip","sublog:同步测试"]);
    pWin.fssShuntPage.tab(10);
    assert.ok(pp.refreshes>=1);
   }
   // Verify multi-chunk WS JSON assembly (split mid-string + onend) and tab-switch race during asset load.
   {
    const rp={nodes:{},assets:[],handlers:{},mounts:{},reads:0};
    let releaseAssets=null;
    const rEl=id=>id==="fss_app_v2"?null:(rp.nodes[id]??={id,style:{},value:"original",closest:()=>null,setAttribute(){},removeAttribute(){},addEventListener(){}});
    const rDoc={body:{classList:{toggle(){}},getAttribute:()=>"TS"},getElementById:rEl,hidden:false,
     querySelectorAll:()=>[rEl("ss_basic_mode")],createElement:()=>({remove(){}}),
     addEventListener:(name,fn)=>{rp.handlers[name]=fn},
     head:{appendChild:item=>{rp.assets.push(item);}}};
    const rWin={document:rDoc,console,is_ws_available:()=>true,
     fssAdminSocket:()=>{
      const sock={send:v=>{
       if(v==="shunt-host"){
        queueMicrotask(()=>sock.onmessage&&sock.onmessage({data:JSON.stringify({mode:"managed",revision:"s06.1",bridgeVersion:2,profileSchemaVersion:2})}));
       }else if(v==="rule-summary"){
        // Simulate websocketd splitting a single JSON line mid-string across 3 frames + onend
        queueMicrotask(()=>{
         sock.onmessage&&sock.onmessage({data:'{"date":"2026-12-18","site":{"red'});
         sock.onmessage&&sock.onmessage({data:'dit":{"total":15},"gfw":{"total":5120}},"ip":{"cn":{"ipv4":83'});
         sock.onmessage&&sock.onmessage({data:'00}}}'});
         sock.onend&&sock.onend("rule-summary");
        });
       }
      },close(){}};
      queueMicrotask(()=>sock.onopen&&sock.onopen());
      return sock;
     },
     fssAdminRead:(v,o)=>{rp.reads++;o.error();},fssAdminProfileGrant(){},FssShuntV2:{bridgeCompatibility:2,pageRevision:"s06.1",
      createFssBridge(opts){rp.opts=opts;return {profileSchemaVersion:2,bridgeVersion:2,pagesHost:opts.pagesHost};},
      mountNodeModal(){},
      mountNodes(){rp.mounts.nodes=(rp.mounts.nodes||0)+1;},
      mountDns(){rp.mounts.dns=(rp.mounts.dns||0)+1;}},
     layer:{msg(){}}};
    const rEnv=vm.createContext({window:rWin,document:rDoc,console,Promise,setTimeout:()=>1,clearTimeout(){},fssApplyPending:false});
    vm.runInContext(host,rEnv);
    rWin.fssShuntPage.init();
    await new Promise(setImmediate);await new Promise(setImmediate);
    // Test multi-chunk WS JSON view
    const summary=await rWin.fssShuntPage.readJsonView("rule-summary");
    assert.equal(rp.reads,0);
    assert.equal(summary.date,"2026-12-18");
    assert.equal(summary.site.reddit.total,15);
    assert.equal(summary.ip.cn.ipv4,8300);
    // Test tab-switch race: click Tab 1 (assets pending), immediately click Tab 3 before assets finish loading
    rWin.fssShuntPage.tab(1);
    rWin.fssShuntPage.tab(3);
    assert.equal(rp.assets.length,2);
    rp.assets.forEach(a=>a.onload());
    await new Promise(setImmediate);await new Promise(setImmediate);await new Promise(setImmediate);
    assert.equal(rWin.fssShuntPage.isNodesMounted(),true);
    assert.equal(rWin.fssShuntPage.isDnsMounted(),true);
   }
  console.log("ASP guards, lazy loading, idle preload/prefetch, WS monitor, Tabs 0/1/2/3/4/6/7/10 mounts, modals, multi-chunk WS JSON, tab race, settings conflicts, recovery, retired editor guards and grant binding passed");
}
check().catch(e=>{console.error(e);process.exitCode=1});
