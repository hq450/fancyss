export async function scenario(create, options, progress, changePage) {
  const ok=(v,label)=>{if(!v)throw new Error(label)};
  const call=(x)=>JSON.parse(JSON.stringify(x));
  const a=create(options('a')), b=create(options('b'));
  const first=await a.loadProfiles();
  ok(first.ok && first.appliedRev===7 && first.savedRev===7,'load');
  ok(a.getNodes().length===4 && a.getCurrentNode().id==='1' && a.getLimits().maxDevices>0 && a.getMainMode()===7,'context');
  ok(!JSON.stringify(first).match(/anytls_pass|password|privateKey/),'private');
  const host={nodes:a.getNodes().length,arch:a.getCapabilities().arch,lan:a.getLanDevices().length,
    presets:a.getPresets().length,limits:a.getLimits().maxDevices,memory:a.getTrafficStats().summary.memory_kb>0};
  progress('load');
  const data=call(first.profiles);
  const tv=data.devices[0];
  tv.name='保存未应用';
  data.devices[1].rules=[{...call(tv.rules[0]),id:'sleep',enabled:false,
    custom_domains:Array.from({length:3200},(_,i)=>'full:sample-'+i+'.private.test')}];
  const size=new TextEncoder().encode(JSON.stringify(data)).length;
  const plan=await a.planChanges({baseRev:7,profiles:data});
  ok(plan.ok && plan.planId && plan.baseRev===7 && plan.tier===0,'plan '+(plan.errors?.[0]?.code||plan.status));
  const request=(p,profiles,requestId)=>({requestId,profiles,baseRev:p.baseRev,planId:p.planId,candidateDigest:p.candidateDigest});
  const one=request(plan,data,'draft_a'),two=request(plan,data,'draft_b');
  if(changePage){
    await changePage('changed');
    ok((await a.saveProfiles({...one,requestId:'concurrent_settings'})).conflict,'stale whole-page preview');
    const unchanged=await a.loadProfiles();
    ok(unchanged.savedRev===7 && unchanged.appliedRev===7,'no prior write on page conflict');
    await changePage('original');
    progress('whole page conflict verified');
  }
  const stale=call(one); stale.profiles.devices[0].name='不匹配'; stale.requestId='wrong_digest';
  ok((await a.saveProfiles(stale)).conflict,'wrong digest');
  const both=await Promise.all([a.saveProfiles(one),b.saveProfiles(two)]);
  ok(both.filter(r=>r.ok && r.savedRev===8).length===1 && both.filter(r=>r.conflict).length===1,'concurrency');
  const replay=both[0].ok?await a.saveProfiles(one):await b.saveProfiles(two);
  ok(replay.savedRev===8,'save replay');
  const saved=await b.loadProfiles();
  ok(saved.appliedRev===7 && saved.savedRev===8 && saved.profiles.devices[1].rules[0].custom_domains.length===3200,'draft');
  progress('large draft race and replay');
  ok((await a.discardDraft({baseRev:7})).conflict,'stale discard');
  const discarded=await a.discardDraft({baseRev:8});
  ok(discarded.savedRev===9 && discarded.appliedRev===9,'discard');
  const active=(await a.loadProfiles()).profiles;
  const card=active.devices[0];
  card.gate.ports='443';card.name='pending';
  card.rules[0].custom_domains=['full:beta.test'];
  card.rules[1].custom_ips.push('198.51.100.98/32');
  for(const row of card.rules){ row.target.node_id='3';row.target.identity='test-3'; }
  const candidate=await a.planChanges({profiles:active,baseRev:9});
  ok(candidate.ok && candidate.tier===3,'replan');
  const submit=request(candidate,active,'apply_lost');
  progress('apply');
  const cut=create(options('a',true));
  let lost=false;
  try{await cut.applyChanges(submit)}catch{lost=true}
  ok(lost,'disconnect');
  let answer, polls=0;
  for(;polls<48;polls++){
    await new Promise(r=>setTimeout(r,700));
    answer=await a.getApplyStatus(submit.requestId);
    if(answer.done)break;
  }
  ok(answer?.result?.status==='applied' && answer.result.appliedRev===10 && answer.result.planId===submit.planId &&
    answer.result.candidateDigest===submit.candidateDigest && answer.result.baseRev===9,'recover');
  let denied=false;
  try{await b.getApplyStatus(submit.requestId)}catch{denied=true}
  ok(denied,'cross session');
  const duplicate=await a.applyChanges(submit);
  ok(duplicate.appliedRev===10 && duplicate.status==='applied','replay');
  const conflict=call(submit);conflict.profiles.devices[0].name='collision';
  ok((await a.applyChanges(conflict)).conflict,'id mismatch');
  const last=await a.loadProfiles();
  ok(last.savedRev===10 && last.appliedRev===10 && last.appliedProfiles.devices[0].name==='pending','final');
  return {host,size,parts:Math.ceil(size/1536),saved:8,concurrent:both.map(r=>r.status),discarded:9,applied:10,polls:polls+1,lost,denied,duplicate:true};
}
