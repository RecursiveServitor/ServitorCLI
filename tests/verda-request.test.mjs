import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {spawn} from 'node:child_process';
import {initialize,reserve,settle,ledgerStatus,ceiling,INPUT_BOUND,MAX_OUTPUT,validateResult} from '../lib/verda-request.mjs';

const NOW=1700000000000;
const COST=ceiling(INPUT_BOUND,MAX_OUTPUT);
function lease(t,options={}) {
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'verda-lease-'));
  t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
  const file=path.join(dir,'lease.sqlite');
  initialize(file,{budget:COST*2,maxCalls:100,now:NOW,expires:NOW+3600000,...options});
  return file;
}
test('missing ledger and duplicate initialization fail closed',t=>{
  const file=lease(t);
  assert.throws(()=>reserve(file+'-missing',NOW));
  assert.throws(()=>initialize(file,{budget:1000000,maxCalls:20,now:NOW,expires:NOW+100000}));
});
test('reservation precedes spending; settled usage frees excess',t=>{
  const file=lease(t,{budget:COST});
  const first=reserve(file,NOW);
  assert.throws(()=>reserve(file,NOW),/budget/);
  const x=settle(file,first,{prompt_tokens:100,completion_tokens:10,prompt_tokens_details:{cached_tokens:30}});
  assert.deepEqual(x,{counters:{input_tokens:100,output_tokens:10,cost_ceiling_microusd:9,cached_input_tokens:30},overrun:false});
  assert.throws(()=>settle(file,first,{prompt_tokens:0,completion_tokens:0}),/not pending/);
  assert.throws(()=>reserve(file,NOW),/budget/); // even 9 spent makes the full next reservation too large.
});
test('unknown outcome keeps reservation and blocks future admissions',t=>{
  const file=lease(t);
  const id=reserve(file,NOW);
  assert.equal(settle(file,id,null),null);
  assert.throws(()=>reserve(file,NOW+1),/reconciliation/);
  assert.equal(ledgerStatus(file).counts[0].reserved_or_charged,COST);
});
test('crashed invocation never refunds its pending charge',t=>{
  const file=lease(t);
  reserve(file,NOW);
  assert.throws(()=>reserve(file,NOW+31000),/reconciliation/);
  assert.equal(ledgerStatus(file).counts[0].reserved_or_charged,COST);
});
test('provider token bound violation poisons lease',t=>{
  const file=lease(t);
  const id=reserve(file,NOW);
  const x=settle(file,id,{prompt_tokens:INPUT_BOUND+1,completion_tokens:MAX_OUTPUT});
  assert.equal(x.overrun,true);
  assert.throws(()=>reserve(file,NOW+1),/reconciliation/);
});
test('absolute expiration, clock regression, and max calls',t=>{
  const file=lease(t,{maxCalls:1});
  assert.throws(()=>reserve(file,NOW-1),/clock/);
  assert.throws(()=>reserve(file,NOW+3590000),/expired/);
  settle(file,reserve(file,NOW),{prompt_tokens:2,completion_tokens:1});
  assert.throws(()=>reserve(file,NOW+1),/call count/);
});
test('shared rolling token window rejects third full reservation',t=>{
  const file=lease(t,{budget:COST*10});
  const a=reserve(file,NOW), b=reserve(file,NOW);
  assert.throws(()=>reserve(file,NOW),/rate reservation/);
  settle(file,a,{prompt_tokens:2,completion_tokens:1});
  assert.doesNotThrow(()=>reserve(file,NOW+1));
  settle(file,b,{prompt_tokens:2,completion_tokens:1});
});
test('rolling request window rejects 81st request',t=>{
  const file=lease(t,{budget:COST*100,maxCalls:100});
  for(let i=0;i<80;i++)settle(file,reserve(file,NOW+i),{prompt_tokens:1,completion_tokens:1});
  assert.throws(()=>reserve(file,NOW+80),/rate reservation/);
  assert.doesNotThrow(()=>reserve(file,NOW+60000));
});
test('independent processes cannot overspend admission ledger',async t=>{
  const file=lease(t,{budget:COST});
  const moduleUrl=new URL('../lib/verda-request.mjs',import.meta.url).href;
  const results=await Promise.all(Array.from({length:8},()=>new Promise((resolve,reject)=>{
    const code='import {reserve} from '+JSON.stringify(moduleUrl)+'; try {reserve('+JSON.stringify(file)+','+NOW+');} catch(e) {process.exit(1)}';
    const child=spawn(process.execPath,['--input-type=module','-e',code],{stdio:'ignore'});
    child.on('error',reject);child.on('exit',resolve);
  })));
  assert.equal(results.filter(x=>x===0).length,1);
  assert.equal(ledgerStatus(file).counts[0].reserved_or_charged,COST);
});
test('structured contract rejects missing, extra, malformed or unexpected refs',()=>{
  const contract={completed:['value'],failed:[]};
  const good={outcome:'completed',refs:{value:'42'}};
  assert.deepEqual(validateResult(contract,good),good);
  for(const bad of [{outcome:'other',refs:{}},{outcome:'completed',refs:{}},{outcome:'completed',refs:{value:'42',extra:'x'}},{outcome:'completed',refs:{value:42}},{outcome:'completed',refs:{value:''}},{outcome:'failed',refs:{},extra:1}]){
    assert.throws(()=>validateResult(contract,bad));
  }
});

test('reasoning reservations enforce their own budget, deadline and settlement cap',t=>{
  const wide=32768, cost=ceiling(INPUT_BOUND,wide);
  assert.throws(()=>reserve(lease(t,{budget:cost-1}),NOW,wide),/budget/);
  assert.throws(()=>reserve(lease(t,{expires:NOW+60000}),NOW,wide),/expired/);
  const file=lease(t,{budget:cost*3});
  const first=reserve(file,NOW,wide);
  assert.equal(ledgerStatus(file).counts[0].reserved_or_charged,cost);
  const second=reserve(file,NOW+31000);
  assert.equal(settle(file,first,{prompt_tokens:2,completion_tokens:wide}).overrun,false);
  assert.equal(settle(file,second,{prompt_tokens:2,completion_tokens:MAX_OUTPUT+1}).overrun,true);
  assert.throws(()=>reserve(file,NOW,123),/limit/);
});

import {admit,REASONING_OUTPUT} from '../lib/verda-request.mjs';
import {meteredTransport} from '../lib/verda-transport.mjs';

test('general runs wait once for a shared window without a second model call',async t=>{
  const a=lease(t,{budget:2000000}), b=lease(t,{budget:2000000});
  const run={window:a+'.window',attempt:'first',input:1500000,budget:2000000};
  const first=reserve(a,NOW,REASONING_OUTPUT,run);
  let now=NOW+1234;
  const waits=[];
  const id=await admit(b,REASONING_OUTPUT,{...run,attempt:'second'},{
    clock:()=>now,wait:async ms=>{waits.push(ms);now+=ms;}
  });
  assert.deepEqual(waits,[58766]);
  assert.equal(ledgerStatus(b).counts[0].requests,1);
  assert.ok(id&&first);
});

test('general admission honors increases, removes visit limits and preserves receipts on refusal',async t=>{
  const ledger=lease(t,{budget:250000,maxCalls:1,now:Date.now(),expires:Date.now()+3600000});
  const run={window:ledger+'.window',attempt:'visit',budget:500000};
  let receipt=0,cleared=0,sent=0;
  const call=meteredTransport({key:'fixture',ledger,run,effort:'high',
    beforeSend:async()=>{cleared++;receipt=0;},
    onUsage:async u=>{receipt=u.cost_ceiling_microusd;},
    fetchImpl:async()=>{sent++;return {ok:true,json:async()=>({usage:{prompt_tokens:1200000,completion_tokens:10}})};}});
  const req={messages:[{role:'user',content:'x'.repeat(1200000)}]};
  await call(req);
  await call(req);
  // Expire the local rate window for the remaining calls in this offline fixture.
  const {DatabaseSync}=await import('node:sqlite');
  const db=new DatabaseSync(run.window);
  db.exec('DELETE FROM window');
  db.close();
  await call(req);
  await call(req);
  const last=receipt;
  await assert.rejects(call({messages:[{role:'user',content:'x'.repeat(2000000)}]}),/budget/);
  assert.equal(receipt,last);
  assert.equal(cleared,4);
  assert.equal(sent,4);
  assert.equal(ledgerStatus(ledger).lease.budget,500000);
});

test('general rate waits respect cancellation and do not spend',async t=>{
  const file=lease(t,{budget:2000000});
  const run={window:file+'.window',attempt:'x',input:1800000,budget:2000000};
  reserve(file,NOW,REASONING_OUTPUT,run);
  const c=new AbortController();
  const waiting=admit(file,REASONING_OUTPUT,run,{signal:c.signal,clock:()=>NOW});
  c.abort();
  await assert.rejects(waiting,{name:'AbortError'});
  assert.equal(ledgerStatus(file).counts[0].requests,1);
});

test('1214 prices input once, cached subset and reasoning inclusive, rounded per request',()=>{
  assert.equal(ceiling(1000000,0),75000);
  assert.equal(ceiling(1000000,0,1000000),3000);
  assert.equal(ceiling(0,1000000),300000);
  assert.equal(ceiling(205565605,423691,198293710),1267381);
  assert.throws(()=>ceiling(20,1,21));
});
test('settlement uses reserved rates and treats impossible cache details as unknown',async t=>{
  const file=lease(t), id=reserve(file,NOW);
  const {DatabaseSync}=await import('node:sqlite');
  const db=new DatabaseSync(file);
  db.exec('UPDATE pricing SET input=300,output=1200');
  const x=settle(file,id,{prompt_tokens:100,completion_tokens:10,prompt_tokens_details:{cached_tokens:101}});
  assert.equal(x.counters.cost_ceiling_microusd,42);
  assert.equal(x.counters.cached_input_tokens,undefined);
  const next=reserve(file,NOW);
  db.exec('DROP TABLE pricing');
  db.close();
  assert.equal(settle(file,next,{prompt_tokens:100,completion_tokens:10}).counters.cost_ceiling_microusd,42);
});
