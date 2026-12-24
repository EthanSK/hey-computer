// The signed app provides one credential over an inherited pipe. The only
// further input is a light adjustment or, in meter mode, mic levels in dB.
import assert from 'node:assert/strict';
import {readSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {local,pair} from './bridge.mjs';
import {main} from './effect.mjs';

function readConfig(){
  const input=Buffer.alloc(1024);
  for(let i=0;i<input.length;++i){
    assert.equal(readSync(0,input,i,1,null),1);
    if(input[i]!==10)continue;
    const {bridge_ip,certificate,app_key}=JSON.parse(input.toString('utf8',0,i));
    assert(local(bridge_ip) && typeof certificate==='string' && certificate.length===95);
    assert(typeof app_key==='string' && app_key.length>=10);
    return {bridge_ip,certificate,app_key};
  }
  throw Error('No bridge connection');
}
const mode=process.argv[2];
if(mode==='--hchat-pair'){
  const link=await pair(process.env.MIC_LIGHT_BRIDGE);
  process.stdout.write(JSON.stringify(link));
}else{
  assert(['--check','--hchat-lights','--hchat-meter','--hchat-stop','--hchat-rooms'].includes(mode));
  if(mode==='--check'){
    for(const host of ['192.168.0.2','10.0.0.34','172.31.10.2','hue-bridge.local'])assert(local(host));
    for(const host of ['localhost','127.0.0.1','172.32.0.1','https://192.168.1.1','room.local.net','::1'])assert(!local(host));
  }
  await main({runner:fileURLToPath(import.meta.url),readConfig});
}
