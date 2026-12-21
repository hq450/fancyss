// Deliberately invalid transfers are confined to the disposable profile socket.
export async function rejectMatrix(options,digest,expire) {
  const opts=options('a'), passed=[];
  const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  async function probe(kind,hold=false) {
    const id='negative_'+kind, op='loadProfiles';
    const text=JSON.stringify({method:op,requestId:id})+' '.repeat(1900);
    const bytes=new TextEncoder().encode(text), sha=digest(bytes);
    return new Promise((resolve,reject)=>{
      const w=opts.connect(), watchdog=setTimeout(()=>finish(false),12000);
      let done=false, sent=false;
      function finish(ok){
        if(done)return;done=true;clearTimeout(watchdog);
        if(!hold || !ok)w.close();
        if(ok)resolve(w);else reject(Error('negative '+kind));
      }
      w.onerror=()=>finish(false);
      w.onopen=()=>{
        w.send('profile '+op);
        w.send(['BEGIN',id,kind==='limit'?1048577:bytes.length,kind==='count'?684:2,sha].join(' '));
      };
      w.onmessage=async e=>{
        const line=String(e.data);
        if(line==='FSS-DENIED')return finish(sent || ['limit','count','parallel'].includes(kind));
        const m=/^PROFILE-AUTH open ([a-f0-9]{32})$/.exec(line);
        if(m){
          if(hold)return finish(true);
          if(['limit','count','parallel'].includes(kind))return finish(false);
          try{
            if(kind==='expire')await expire(m[1],'time');
            await opts.grant(m[1],'open',op,id,sha,opts.client);
            if(kind==='expire')return finish(false);
          }catch{ return finish(kind==='expire'); }
          w.send('confirm open '+m[1]);return;
        }
        if(!line.startsWith('PROFILE-READY '))return finish(false);
        const nonce=line.split(' ')[1];
        if(kind==='ttl')await expire(nonce,'born');
        const data=btoa(text);
        sent=true;
        if(kind!=='missing'){
          const first=kind==='order'?1:0;
          w.send('PART '+first+' '+(kind==='hash'?'AAAA'+data.slice(4,2048):data.slice(0,2048)));
          if(kind==='duplicate')w.send('PART 0 '+data.slice(0,2048));
          w.send('PART 1 '+data.slice(2048));
        }
        w.send('END '+nonce);
      };
    });
  }
  for(const key of ['limit','count','missing','order','duplicate','hash',...(expire?['expire','ttl']:[])]){
    await probe(key);passed.push(key);
  }
  // Allow the browser to complete the previous WebSocket close handshake.
  await wait(500);
  const sockets=[];
  try {
    for(let i=0;i<4;i++)sockets.push(await probe('hold'+i,true));
    await probe('parallel');
    passed.push('parallel');
  }finally{sockets.forEach(w=>w.close())}
  await wait(400);
  return passed;
}
