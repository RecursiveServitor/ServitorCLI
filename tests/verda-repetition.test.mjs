import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {repetitionGuard} from '../lib/verda-repetition.mjs';
import {meteredTransport} from '../lib/verda-transport.mjs';
import {initialize,ledgerStatus} from '../lib/verda-request.mjs';
import {runAgent} from '../integrations/pi/agent.mjs';

const turn=(id,cmd,out='missing')=>[
  {role:'assistant',tool_calls:[{id,function:{name:'shell',arguments:JSON.stringify({command:cmd})}}]},
  {role:'tool',tool_call_id:id,content:out}
];
test('cycles across multiple rounds and generated capture paths',()=>{
  const detect=repetitionGuard();
  const states=Array.from({length:8},(_,n)=>detect(turn(String(n),n%2?'read':'search',
    '[full output in /tmp/tool-logs/'+String(n).padStart(36,'0')+'.out]')));
  assert.deepEqual(states.filter(Boolean),['warning','exhausted']);
});
test('changing results are progress and a different action resets the warning',()=>{
  const detect=repetitionGuard();
  for(let n=0;n<40;n++)assert.equal(detect(turn(String(n),'check',String(n))),undefined);
  for(const state of [undefined,undefined,'warning'])assert.equal(detect(turn('a','read')),state);
  assert.equal(detect(turn('b','list')),undefined);
  assert.equal(detect(turn('c','read')),undefined);
});
for(const escape of [true,false])test(escape?'planner changes strategy and completes':'ignoring warning stops before another paid request',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'verda-loop-'));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const ledger=join(dir,'ledger');
  const budget=1000000;
  initialize(ledger,{budget,maxCalls:50,expires:Date.now()+3600000});
  let sent=0,receipts=0;
  const events=[];
  const transport=meteredTransport({key:'fixture',ledger,effort:'high',run:{attempt:'test',window:ledger+'.window',budget},
    onRepetition:async value=>events.push(value),onUsage:async()=>receipts++,
    fetchImpl:async(url,{body})=>{
      const {messages}=JSON.parse(body);
      sent++;
      if(sent===4){
        assert.equal(messages.at(-1).role,'user');
        assert.match(messages.at(-1).content,/Change strategy/);
      }
      const done=sent===5;
      const msg=done?{role:'assistant',content:'ready'}:{role:'assistant',content:null,reasoning_content:'hidden',tool_calls:[
        {id:'call'+sent,type:'function',function:{name:'shell',arguments:JSON.stringify({command:sent===4&&escape?'read registry':'guess path'})}}]};
      return {ok:true,json:async()=>({choices:[{finish_reason:done?'stop':'tool_calls',message:msg}],usage:{prompt_tokens:100,completion_tokens:10}})};
    }});
  const tools=[{name:'shell',label:'shell',description:'fixture',parameters:{type:'object',properties:{command:{type:'string'}},required:['command']},
    execute:async(id,args)=>({content:[{type:'text',text:args.command==='read registry'?'found':'missing'}],details:{}})}];
  const result=runAgent({prompt:'plan',systemPrompt:'test',tools,transport});
  if(escape)assert.equal((await result).answer,'ready');
  else await assert.rejects(result,/Repeated tool cycle/);
  assert.deepEqual(events,escape?['warning']:['warning','exhausted']);
  assert.equal(sent,escape?5:4);
  assert.equal(receipts,sent);
  assert.equal(ledgerStatus(ledger).counts[0].requests,sent);
});
