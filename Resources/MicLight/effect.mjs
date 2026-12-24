// Shared Mic Light effect. The host supplies local credentials and any extra household exclusions.
import assert from 'node:assert/strict';
import {mkdtempSync, readFileSync, writeFileSync, mkdirSync, rmSync, existsSync} from 'node:fs';
import {homedir, hostname, tmpdir} from 'node:os';
import {api} from './bridge.mjs';
import {createInterface} from 'node:readline';
import {setTimeout as wait} from 'node:timers/promises';
import {roomAccent,selectAccents,protectedRoom} from './accent.mjs';
import {listen,handle} from './controls.mjs';

export async function main({runner, readConfig, policy={}, meter}) {
const root = modeRoot();
function modeRoot(){
  if(process.argv[2]==='--check')return mkdtempSync(tmpdir()+'/mic-lights-');
  return homedir()+'/Library/Application Support/HueMicTrial';
}
const active = root+'/active.json';
const [mode,seconds='30',...extra] = process.argv.slice(2);
// “Keep it on until I tell you to turn it off” applies independently of the Voice call. — GPT-6.3 Astra
const app=mode==='--hchat-meter';
const roomID=app?(process.env.MIC_LIGHT_ROOM??''):'';
const continuous = app || mode==='--live' && seconds==='--until-stopped';
const duration = continuous ? Infinity : Number(seconds)*1000;
const readJSON = path => JSON.parse(readFileSync(path,'utf8'));
const config = ['--live','--inspect','--hchat-lights','--hchat-rooms','--hchat-meter','--hchat-stop'].includes(mode) ?
  await readConfig() : null;
const hue = (resource,body) => api(config,resource,body);

if(mode==='--hchat-lights'){
  const {adjustLights,readLightCommand}=await import('./lights.mjs');
  const result=await adjustLights(await readLightCommand(),{hue,policy,root});
  process.stdout.write(JSON.stringify(result));
  return;
}

const brightness = lamp=>lamp.dimming?.brightness;
const xy = lamp=>lamp.color?.xy;
const close = (a,b)=>a && b && Math.hypot(a.x-b.x,a.y-b.y)<.008;
const same = (a,b)=>a?.on?.on===b.on.on && Math.abs(brightness(a)-brightness(b))<1 &&
  (b.color_temperature?.mirek!=null ? a.color_temperature?.mirek===b.color_temperature.mirek : close(xy(a),xy(b)));
const effect = l=>l.effects_v2?.status?.effect??l.effects?.status??'no_effect';
const snapshot=root+'/before.json';
async function inspect({preview=false,list=false,only=roomID}={}){
  const zone=await policy.zone?.(hue);
  assert(!(await hue('entertainment_configuration')).some(e=>e.status==='active'));
  assert(!(await hue('scene')).some(s=>s.status?.active==='dynamic_palette'));
  assert(!(await hue('smart_scene')).some(s=>s.state==='active'));
  const rooms=await hue('room'), radio=await hue('zigbee_connectivity'), lamps=await hue('light');
  assert(!lamps.some(l=>l.dynamics.status!=='none' || l.mode==='streaming' || effect(l)!=='no_effect'));
  // A read-only preview during playback must not treat the indicator as room lighting. — GPT-6.3 Astra
  let originals=[];
  if(preview && existsSync(active) && existsSync(snapshot)){
    const session=readJSON(active);
    // A different controller can own the lights while Home lists rooms.
    // Never import that controller’s snapshot or use its state to start a run.
    if (!list || session.runner===runner) {
      assert.equal(session.runner,runner);
      process.kill(session.pid,0);
      originals=readJSON(snapshot);
    }
  }
  const scene=lamps.map(l=>{
    const old=originals.find(o=>o.id===l.id);
    return old?{...l,color:old.color,color_temperature:old.color_temperature}:l;
  });
  const available=selectAccents(scene,zone,rooms,radio,policy);
  if(list)return rooms.map(r=>({id:r.id,name:r.metadata.name,protected:protectedRoom(r,policy),
    available:available.some(p=>p.roomID===r.id)}));
  const plans=only?available.filter(p=>p.roomID===only):available;
  assert(plans.length,'No eligible lamps');
  if(!app)console.log('Accents',JSON.stringify(plans.map(({room,lamp,kind,accent})=>({room,name:lamp.metadata.name,kind,accent}))));
  return {lamps,plans};
}

// A soft knee and slower release keep syllables visible between bridge updates. — GPT-6.3 Astra
function level(previous,db,dt){
  const ratio=Math.min(1,Math.max(0,(db+48)/29));
  const target=ratio*ratio*(3-2*ratio);
  return previous+(target-previous)*(1-Math.exp(-dt/(target>previous?40:310)));
}
function command(value,first,accent){
  return {dimming:{brightness:Math.round(12+value*74)},...(first?{color:{xy:accent}}:{}),
    dynamics:{duration:first?300:110}};
}
function restore(lamp){
  return {dimming:{brightness:brightness(lamp)},...(lamp.color_temperature?.mirek!=null ?
    {color_temperature:{mirek:lamp.color_temperature.mirek}}:{color:{xy:xy(lamp)}}),dynamics:{duration:350}};
}

// Only accept recent targets and intermediate fade levels. A manual change ends all writes, including restore. — GPT-6.3 Astra
function observe(e,history,stop,now=Date.now()){
  if(e.type==='entertainment_configuration' && e.status==='active')stop.abort('streaming');
  if(e.type!=='light')return;
  if(e.on?.on===false || e.dynamics?.status==='dynamic_palette' || e.mode==='streaming' ||
      effect(e)!=='no_effect')return stop.abort('light control');
  const h=history.get(e.id);
  if(!h){
    if(e.on || xy(e) || e.dimming || e.color_temperature?.mirek!=null)stop.abort('other lamp changed');
    return;
  }
  const recent=h.filter((v,i)=>i===h.length-1 || h[i+1].time>now-1350);
  if(xy(e) && !recent.some(v=>close(v.xy,xy(e))))stop.abort('colour changed');
  const values=recent.map(v=>v.b);
  if(brightness(e)<Math.min(...values)-1 || brightness(e)>Math.max(...values)+1)stop.abort('brightness changed');
}
// H Chat owns capture. Its pipe contains only dB values, never PCM or words.
function fromHChat(done,input=process.stdin){
  let value=0,last=0;
  const lines=createInterface({input});
  lines.on('line',line=>{
    if(!/^-?[0-9]{1,3}(\.[0-9]+)?$/.test(line))return;
    const db=Number(line),now=Date.now();
    if(db < -160 || db>0)return;
    value=level(value,db,last?now-last:30);last=now;
  });
  lines.once('close',()=>done.abort('meter ended'));
  input.once('error',()=>done.abort('meter disconnected'));
  return {proc:{kill(){lines.close();input.destroy()}},read:()=>Date.now()-last<950?value:null};
}
async function run({hue:send=hue,prepare=inspect,monitor=listen,openMeter=meter}={}){
  const stop=new AbortController(),done=new AbortController(),link=new AbortController();
  const ids=new Set(),history=new Map(),observed=new Map();
  const finish=reason=>done.abort(reason);
  for(const sig of ['SIGTERM','SIGINT','SIGHUP'])process.on(sig,()=>finish(sig));
  stop.signal.addEventListener('abort',()=>finish(stop.signal.reason));
  link.signal.addEventListener('abort',()=>stop.abort('monitor lost'));
  mkdirSync(root,{recursive:true,mode:0o700});
  const start=Date.now(),cancel=root+'/stop-'+start,ready=root+'/ready-'+start;
  writeFileSync(active,JSON.stringify({runner,host:hostname(),pid:process.pid,start,cancel,continuous,roomID,
    stop:'node "'+runner+'" --stop'}),{flag:'wx',mode:0o600});
  const timer=setInterval(()=>{if(existsSync(cancel))finish('requested')},50);
  let audio,before,chosen,plans,writes=0,started;
  try{
    await monitor(config,ids,stop,link,e=>observe(e,history,stop));
    ({lamps:before,plans}=await prepare());
    chosen=plans.map(p=>p.lamp);
    assert(chosen.length<=32);
    const targets=new Map(plans.map(p=>[p.lamp.id,p.accent]));
    for(const l of chosen)ids.add(l.id);
    audio=openMeter(done, level);
    while(audio.read()===null && !done.signal.aborted && Date.now()-start<12000)await wait(30);
    assert(audio.read()!==null,'No fresh microphone reading');
    const current=await send('light');
    assert(before.every(l=>same(current.find(c=>c.id===l.id),l)),'Lights changed during preparation');
    done.signal.throwIfAborted();
    // Keep an identical restoration snapshot intact across a controlled handover. — GPT-6.3 Astra
    const previous=existsSync(snapshot)?readJSON(snapshot):[];
    if(previous.length!==chosen.length || !chosen.every((l,i)=>previous[i].id===l.id &&
        previous[i].on.on===l.on.on && JSON.stringify(restore(previous[i]))===JSON.stringify(restore(l)))){
      writeFileSync(snapshot,JSON.stringify(chosen),{mode:0o600});
    }
    started=Date.now();
    console.log('LIVE',new Date(started).toISOString(),continuous?'until stopped':duration/1000+' seconds');
    let index=0,nextRead=0,reported=false;
    const seen=new Set();
    while(!done.signal.aborted && Date.now()-started<duration){
      const now=Date.now(),value=audio.read();
      if(value===null){finish('meter stale');break}
      const lamp=chosen[index++%chosen.length],id=lamp.id;
      const h=history.get(id)??[{time:0,b:brightness(lamp),xy:xy(lamp)}];
      const accent=targets.get(id);
      const body=command(value,!history.has(id),accent);
      if(!history.has(id) || Math.abs(brightness(body)-h.at(-1).b)>=4){
        h.push({time:now,b:brightness(body),xy:accent});
        history.set(id,h.slice(-20));
        await send('light/'+id,body);writes++;
      }
      if(Date.now()>=nextRead && !done.signal.aborted){
        nextRead=Date.now()+700;
        for(const l of await send('light')){
          if(!history.has(l.id))continue;
          handle(l,ids,stop);observe(l,history,stop);
          if(close(xy(l),targets.get(l.id))){
            seen.add(l.id);
            if(app && !reported && seen.size===chosen.length && !stop.signal.aborted){
              reported=true; writeFileSync(ready,JSON.stringify({start,roomID}),{mode:0o600,flag:'wx'});
            }
            const values=observed.get(l.metadata.name)??new Set();
            values.add(brightness(l));observed.set(l.metadata.name,values);
          }
        }
      }
      // One bridge write per 100 ms at most. Never queue stale samples. — GPT-6.3 Astra
      await wait(Math.max(0,100-(Date.now()-now)));
    }
  }finally{
    audio?.proc.kill();
    clearInterval(timer);
    if(!app)console.log('End',done.signal.reason??'timer',started?(Date.now()-started)/1000:0,'seconds',writes,'writes',audio?.stats);
    for(const [name,values] of observed)console.log(name,values.size,'accent levels',Math.min(...values),Math.max(...values));
    try{
      if(history.size && !stop.signal.aborted){
        const current=await send('light');
        for(const l of current)if(history.has(l.id)){handle(l,ids,stop);observe(l,history,stop)}
        for(const l of chosen){
          if(stop.signal.aborted || !history.has(l.id))continue;
          const h=history.get(l.id);
          // A restoring white lamp can report its original temperature immediately. — GPT-6.3 Astra
          ids.delete(l.id);
          h.push({time:Date.now(),b:brightness(l),xy:xy(l)});
          await send('light/'+l.id,restore(l));
        }
        const until=Date.now()+3000;
        do{
          const after=await send('light');
          const changed=before.filter(l=>!same(after.find(a=>a.id===l.id),l));
          if(!changed.length){console.log('Verified original state',before.length);break}
          if(stop.signal.aborted || Date.now()>=until){console.log('Changed',changed.map(l=>l.metadata.name));break}
          await wait(120);
        }while(true);
      }
      if(stop.signal.aborted)console.log('Relinquished',stop.signal.reason);
    }finally{
      link.abort();if(app)rmSync(ready,{force:true});rmSync(active,{force:true});rmSync(cancel,{force:true});
    }
  }
}

async function check(){
  const red={x:.648,y:.319};
  const gamut={red:{x:.6915,y:.3083},green:{x:.17,y:.7},blue:{x:.1532,y:.0475}};
  const bulb=(id,xy)=>({id,color:{xy,gamut,gamut_type:'C'},owner:{rid:id},on:{on:true},
    dimming:{brightness:80},mode:'normal',dynamics:{status:'none'}});
  const blue=bulb('a',{x:.2377,y:.2547}),sky=bulb('b',{x:.2636,y:.2508}),warm=bulb('c',red);
  const coolRoom=roomAccent([blue,sky]);
  assert.equal(coolRoom.kind,'complement');assert(coolRoom.accent.x>.38 && coolRoom.accent.y>.36);
  assert(roomAccent([warm]).accent.x<.24);
  const varied=roomAccent([blue,sky,warm]);
  assert.equal(varied.kind,'palette');assert.equal(varied.lamp.id,'c');assert.deepEqual(varied.accent,red);
  const eligible=[blue,sky,{...warm,on:{on:false}}];
  const group=eligible.map(l=>({rtype:'light',rid:l.id}));
  const plans=selectAccents(eligible,{children:group},[{metadata:{name:'Bedroom'},children:group}],
    eligible.map(l=>({owner:l.owner,status:l===blue?'disconnected':'connected'})));
  assert.equal(plans.length,1);assert.equal(plans[0].lamp.id,'b');
  assert.deepEqual(command(.1,true,coolRoom.accent).color.xy,coolRoom.accent);
  assert(!('color' in command(.9,false,coolRoom.accent)));
  const ids=new Set(['a']);
  for(const e of [{button:{button_report:{event:'initial_press'}}},{relative_rotary:{rotary_report:{action:'start'}}},
    {type:'scene',status:{active:'static',last_recall:'now'}},{on:{on:false}},{color:{xy:{x:.2,y:.3}}},
    {dimming:{brightness:95}},{color_temperature:{mirek:250}},{id:'b',dimming:{brightness:10}}]){
    const stop=new AbortController(),event={type:'light',id:'a',...e};
    const h=new Map([['a',[{time:0,xy:red,b:20},{time:10,xy:red,b:60}]]]);
    let writes=0;
    for(const report of [{type:'light',id:'a',dimming:{brightness:47}},event,{}]){
      handle(report,ids,stop);observe(report,h,stop,100);
      if(!stop.signal.aborted)writes++;
    }
    assert.equal(writes,1);
  }
  assert(level(0,-20,80)>.8 && level(1,-70,80)>.7 && level(1,-70,1100)<.05);
  const lamp={color:{xy:red},dimming:{brightness:43},on:{on:true}};
  assert(!('on' in command(.7,true,red)) && !('on' in restore(lamp)));
  assert.equal(restore(lamp).dimming.brightness,43);
  assert.equal(restore({...lamp,color_temperature:{mirek:320}}).color_temperature.mirek,320);
  const original={...lamp,id:'a',metadata:{name:'Test lamp'},color:{xy:{x:.24,y:.32}},type:'light'};
  for(const manual of [true,false]){
    let state=original,writes=0,interrupt;
    await run({
      prepare:async()=>({lamps:[original],plans:[{lamp:original,accent:coolRoom.accent}]}),
      monitor:async(_,ids,stop)=>{interrupt=()=>handle({type:'light',id:'a',on:{on:false}},ids,stop)},
      openMeter:()=>({read:()=>.7,proc:{kill(){}}}),
      hue:async(_,body)=>{
        if(!body)return [state];
        assert(!('on' in body));writes++;state={...state,...body};
        if(writes===1)assert.deepEqual(body.color.xy,coolRoom.accent);
        if(manual)interrupt();
        else if(writes===1)writeFileSync(readJSON(active).cancel,'');
      }
    });
    assert.equal(writes,manual?1:2);
    assert.equal(same(state,original),!manual);
  }
  // Dynamic rooms keep the bridge ID on a rename. Never use the hallway.
  const renamed={metadata:{name:'Study'},children:group,id:'r'};
  const radio=eligible.map(l=>({owner:l.owner,status:'connected'}));
  const picked=selectAccents(eligible,{children:group},[renamed,{...renamed,id:'hall',metadata:{archetype:'hallway'}}],radio);
  assert.equal(picked.length,1);assert.equal(picked[0].roomID,'r');
  const {PassThrough}=await import('node:stream');
  const input=new PassThrough(),done=new AbortController(),source=fromHChat(done,input);
  input.write('bad\n23\n-220\n');assert.equal(source.read(),null);
  input.write('-12.5\n');assert(source.read()>0);input.end();
  await wait(10);assert(done.signal.aborted);
  await assert.rejects(stopCurrent(0));
  for(const changed of [true,false]){
    const start=Date.now(),cancel=root+'/stop-'+start;
    writeFileSync(active,JSON.stringify({runner,host:hostname(),start,cancel,pid:process.pid,continuous:true}));
    writeFileSync(snapshot,JSON.stringify([original]));
    await assert.rejects(stopCurrent(start+1));
    assert(!existsSync(cancel));
    setTimeout(()=>{assert(existsSync(cancel));rmSync(active);rmSync(cancel)},20);
    const stop=stopCurrent(start,{send:async()=>changed?[]:[original]});
    if(changed)await assert.rejects(stop);else await stop;
  }
  console.log('Offline checks passed');
}
// A selection change may retire only the run that Home actually displayed.
// Verify the former colours before handing off. Never use a PID as a kill target.
async function stopCurrent(expected,{send=hue}={}){
  assert(Number.isSafeInteger(expected) && expected>0);
  const session=readJSON(active);
  assert.equal(session.runner,runner);assert.equal(session.host,hostname());
  assert.equal(session.start,expected);assert(session.continuous);
  assert.equal(session.cancel,root+'/stop-'+expected);
  process.kill(session.pid,0);
  const before=readJSON(snapshot);
  assert(Array.isArray(before)&&before.length);
  writeFileSync(session.cancel,'',{flag:'wx',mode:0o600});
  const deadline=Date.now()+13000;
  while(existsSync(active) && Date.now()<deadline){
    try{assert.equal(readJSON(active).start,expected)}catch(e){if(e.code!=='ENOENT')throw e}
    await wait(80);
  }
  assert(!existsSync(active));
  const current=await send('light');
  assert(before.every(l=>same(current.find(a=>a.id===l.id),l)));
  assert(!existsSync(active));
}
if(extra.length || (!continuous && (!Number.isInteger(duration) || duration<1000 || duration>90000)))throw Error('Expected 1–90 seconds or --live --until-stopped');
if(mode==='--check'){try{await check()}finally{rmSync(root,{recursive:true,force:true})}}
else if(mode==='--hchat-rooms'){
  const rooms=await inspect({preview:true,list:true});
  console.log(JSON.stringify({version:1,rooms}));
}
else if(mode==='--hchat-stop'){
  await stopCurrent(Number(process.env.MIC_LIGHT_START));
  console.log('MIC_LIGHT_RESTORED');
}
else if(app){
  assert(!roomID || /^[0-9a-f-]{36}$/.test(roomID));
  const done=new AbortController(),source=fromHChat(done);
  try{
    await run({openMeter:controller=>{
      if(done.signal.aborted)controller.abort('meter ended');
      else done.signal.addEventListener('abort',()=>controller.abort('meter ended'),{once:true});
      return source;
    }});
  }finally{source.proc.kill()}
}
else if(mode==='--inspect')await inspect({preview:true});
else if(mode==='--stop'){
  if(!existsSync(active))console.log('No active microphone lights');
  else{
    const info=readJSON(active);
    assert.equal(info.runner,runner);assert.equal(info.cancel,root+'/stop-'+info.start);
    writeFileSync(info.cancel,'',{mode:0o600});console.log('Stop requested');
  }
}else if(mode==='--live' && meter)await run();
else throw Error('Use --check, --inspect, --live <seconds>, --live --until-stopped or --stop');
}
