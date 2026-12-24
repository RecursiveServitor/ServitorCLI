import {promote} from './promote.mjs';
import {audit} from './audit.mjs';
import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
const raw=(...args)=>execFileSync('servitor',args,{encoding:'utf8',maxBuffer:8000000});
const call=(...args)=>JSON.parse(raw(...args));
const auth=JSON.parse(fs.readFileSync('../auth.json')).authorization_id;
const end=Date.now()+1800000;
let state,last;
try{
 while(Date.now()<end){
  state=call('workflow','instance','show','--id','activity');
  if(state.state!==last)console.log(state.sequence,state.state);
  last=state.state;
  if(state.terminal)break;
  const r=call('step','--policy','../policy.json');
  fs.appendFileSync('../steps.jsonl',JSON.stringify(r)+'\n');
  if(r.event==='blocked'||r.blocker||r.status==='blocked')throw Error(JSON.stringify(r).slice(0,400));
  if(r.status)await new Promise(resolve=>setTimeout(resolve,2000));
 }
 if(!state.terminal)throw Error('deadline');
}finally{
 for(const [name,args] of Object.entries({history:['workflow','transition','history','--id','activity'],actions:['action','list','--instance','activity'],usage:['resource','usage'],balance:['authorization','balance','--id',auth]}))fs.writeFileSync('../'+name,raw(...args));
}
fs.writeFileSync('../closed.json',raw('authorization','close','--id',auth,'--expected','1','--operation-id','close-activity'));
if(state.state!=='delivered')throw Error('No delivery');
console.log(JSON.stringify(audit('..')));
if(JSON.parse(fs.readFileSync('../trial.json')).task)console.log(JSON.stringify(promote('..')));
