import assert from 'node:assert/strict';
import test from 'node:test';
import {existsSync, mkdtempSync, writeFileSync, readFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {adjustLights} from '../Resources/MicLight/lights.mjs';

function fixture(t) {
  const root = mkdtempSync(tmpdir()+'/hue-voice-');
  t.after(()=>rmSync(root,{force:true,recursive:true}));
  const lamps = Array.from({length:8},(_,i)=>({
    id:'abcdef00-0000-0000-0000-00000000000'+i,owner:{rid:'device'+i},
    on:{on:i!==2},mode:'normal',dynamics:{status:i===6?'dynamic_palette':'none'},
    dimming:{brightness:i===0?25:98},color:{xy:{x:0.46,y:0.33},
      gamut:{red:{x:0.69,y:0.3},green:{x:0.17,y:0.72},blue:{x:0.15,y:0.05}}}
  }));
  lamps[1].color_temperature={mirek:325,mirek_valid:true};
  lamps[7].effects={status:'fire'};
  const data={
    light:lamps,
    room:lamps.map((l,i)=>({metadata:{archetype:i===3?'hallway':'office'},children:[{rid:l.owner.rid,rtype:'device'}]})),
    zigbee_connectivity:lamps.map((l,i)=>({owner:l.owner,status:i===4?'disconnected':'connected'})),
    entertainment_configuration:[],scene:[],smart_scene:[]
  };
  const writes=[];
  const policy={zone:async()=>({children:lamps.filter(l=>l!==lamps[5]).map(l=>({rtype:'light',rid:l.id}))})};
  const hue=async(key,body)=>{
    assert(!key.includes('grouped_light'));
    if (!body) return structuredClone(data[key]);
    assert(existsSync(root+'/active.json'));
    writes.push(body);
    const l=lamps.find(l=>'light/'+l.id===key);
    assert([lamps[0],lamps[1]].includes(l));
    if(body.color)delete l.color_temperature;
    if(body.color_temperature)l.color_temperature=body.color_temperature;
    if(body.dimming)l.dimming=body.dimming;
    if(body.color)l.color.xy=body.color.xy;
    return [{rid:l.id}];
  };
  const apply=(command,options={})=>adjustLights({control:'brightness',expires:10,...command},{root,policy,hue,now:()=>100,...options});
  return {root,lamps,data,apply,writes,hue};
}
test('Signed changes are per light, clamped and verified without waking or recolouring lamps', async t=>{
  const {lamps,writes,apply,root}=fixture(t);
  assert.deepEqual(await apply({control:'inspect'}),{status:'ok',count:2});
  assert.equal(writes.length,0);
  const up=await apply({delta:10});
  assert.equal(up.status,'ok');
  assert.deepEqual(writes,[{dimming:{brightness:35}},{dimming:{brightness:100}}]);
  const down=await apply({delta:-50});
  assert.deepEqual(down.after.map(l=>l.level),[1,50]);
  const encoded=rows=>rows.map(l=>({...l,id:l.id.toUpperCase()}));
  const undo=await apply({expected:encoded(down.after),target:encoded(down.before)});
  assert.deepEqual(undo.after,up.after);
  lamps[0].dimming.brightness=65;
  assert.equal((await apply({expected:up.after,target:up.before})).status,'changed');
  assert.equal((await apply({level:45})).count,2);
  assert.equal(writes.length,8);
  assert(!existsSync(root+'/active.json'));
});
test('Named colour, colour wheel and undo preserve brightness and restore white temperature',async t=>{
  const {apply,writes,lamps}=fixture(t);
  const colour=await apply({control:'colour',xy:[.02,.94]});
  assert.equal(colour.status,'ok');
  assert(writes.every(w=>w.color && !w.dimming && !w.on && w.color.xy.y<.72));
  const shifted=await apply({control:'colour',delta:10});
  assert.notDeepEqual(shifted.after,colour.after);
  assert.deepEqual((await apply({control:'colour',expected:shifted.after,target:shifted.before})).after,colour.after);
  assert.deepEqual((await apply({control:'colour',expected:colour.after,target:colour.before})).after,colour.before);
  assert.equal(lamps[1].color_temperature.mirek,325);
});
test('A live writer, a stale request, an empty group or a manual change blocks dispatch',async t=>{
  const {root,lamps,writes,apply,hue}=fixture(t);
  assert.equal((await apply({delta:5,expires:0})).status,'expired');
  let n=0;
  assert.equal((await apply({delta:10},{now:()=>++n<3?100:12000})).status,'expired');
  let reads=0;
  assert.equal((await apply({delta:1},{hue:(k,b)=>{
    if(k==='light' && ++reads===2)lamps[0].dimming.brightness=64;
    return hue(k,b);
  }})).status,'changed');
  lamps.forEach(l=>l.on.on=false);
  assert.equal((await apply({level:40})).status,'empty');
  writeFileSync(root+'/active.json','another writer');
  assert.equal((await apply({level:40})).status,'busy');
  assert.equal(readFileSync(root+'/active.json','utf8'),'another writer');
  assert.equal(writes.length,0);
});
test('Missing readback or a partial failure stays unconfirmed, with no retry',async t=>{
  const {root,apply,hue}=fixture(t);
  let attempts=0;
  const result=await apply({delta:10},{hue:async(k,b)=>{
    if (b) { attempts++; if (attempts===1) throw Error('transport'); return []; }
    return hue(k);
  }});
  assert.equal(result.status,'unknown');
  assert.equal(attempts,2);
  assert.equal((await apply({level:60},{hue:(k,b)=>b?[]:hue(k)})).status,'unknown');
  assert(!existsSync(root+'/active.json'));
});
test('Only suitable lamps participate and a change in membership invalidates undo',async t=>{
  const {apply,lamps,data,writes}=fixture(t);
  delete lamps[1].color;
  const shade=await apply({control:'colour',xy:[.155,.065]});
  assert.equal(shade.count,1);
  assert.equal(writes.length,1);
  const dim=await apply({delta:-10});
  assert.equal(dim.count,2);
  lamps[2].on.on=true;
  assert.equal((await apply({expected:dim.after,target:dim.before})).status,'changed');
  for (const [key,active] of [['scene',{status:{active:'dynamic_palette'}}],
    ['smart_scene',{state:'active'}],['entertainment_configuration',{status:'active'}]]) {
    data[key]=[active];
    assert.equal((await apply({level:20})).status,'busy');
    data[key]=[];
  }
  assert.equal(writes.length,3);
});
