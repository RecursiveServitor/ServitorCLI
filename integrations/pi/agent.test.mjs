import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {runAgent} from './agent.mjs';
import {initialize,ledgerStatus} from '../../lib/verda-request.mjs';
import {meteredTransport} from '../../lib/verda-transport.mjs';

const counters={input_tokens:100,output_tokens:10,cost_ceiling_microusd:11};
const answer=text=>({result:{choices:[{finish_reason:'stop',message:{role:'assistant',content:text}}]},counters});
const call=(name,args={},id='call1',finish='tool_calls')=>({result:{choices:[{finish_reason:finish,message:{role:'assistant',content:null,tool_calls:[{id,type:'function',function:{name,arguments:JSON.stringify(args)}}]}}]},counters});
function tool(execute){
  return {name:'read_document',label:'Read',description:'Read the fixture',parameters:{type:'object',properties:{path:{type:'string'}},required:['path'],additionalProperties:false},execute};
}
const base={prompt:'Read fixture',systemPrompt:'Use available tools only'};

test('Pi dispatches only declared tools and returns tool results to the transport',async()=>{
  let requests=0,effects=0;
  const result=await runAgent({...base,tools:[tool(async(id,args)=>{
    assert.equal(id,'call1');assert.equal(args.path,'fixture');
    effects++;return {content:[{type:'text',text:'fixture contents'}],details:{}};
  })],transport:async wire=>{
    requests++;
    assert.deepEqual(wire.tools.map(t=>t.function.name),['read_document']);
    if(requests===1)return call('read_document',{path:'fixture'});
    assert.equal(wire.messages.at(-1).role,'tool');
    assert.equal(wire.messages.at(-1).tool_call_id,'call1');
    assert.equal(wire.messages.at(-1).content,'fixture contents');
    return answer('Completed');
  },maxCalls:2});
  assert.equal(result.answer,'Completed');assert.equal(requests,2);assert.equal(effects,1);
});
test('undeclared tools and truncated calls fail without dispatch',async()=>{
  for(const response of [call('run_shell'),call('read_document',{path:'fixture'},'call1','length')]){
    let effects=0,requests=0;
    await assert.rejects(runAgent({...base,tools:[tool(async()=>{effects++;throw Error('must not execute');})],
      transport:async()=>{requests++;return response;}}));
    assert.equal(requests,1);assert.equal(effects,0);
  }
});
test('request cap prevents another transport invocation',async()=>{
  let requests=0;
  await assert.rejects(runAgent({...base,maxCalls:1,
    tools:[tool(async()=>({content:[{type:'text',text:'read'}],details:{}}))],
    transport:async()=>{requests++;return call('read_document',{path:'fixture'});}
  }),/request limit/);
  assert.equal(requests,1);
});
test('transport errors never trigger implicit retries',async()=>{
  let requests=0;
  await assert.rejects(runAgent({...base,transport:async()=>{requests++;throw Error('transport unavailable');}}),/transport unavailable/);
  assert.equal(requests,1);
});
function temporaryLease(t) {
  const directory=mkdtempSync(join(tmpdir(),'pi-metering-'));
  t.after(()=>rmSync(directory,{recursive:true,force:true}));
  const ledger=join(directory,'lease.sqlite');
  initialize(ledger,{budget:1000000,maxCalls:3,expires:Date.now()+1200000});
  return ledger;
}
test('real metering adapter reserves before fetch and settles every Pi request',async t=>{
  const ledger=temporaryLease(t);
  const receipts=[];
  const transport=meteredTransport({ledger,key:'fake-key',onUsage:async u=>receipts.push(u),
    fetchImpl:async(url,options)=>{
      assert.equal(url,'https://inference.verda.com/v1/chat/completions');
      assert.equal(options.headers.Authorization,'Bearer fake-key');
      assert.equal(options.redirect,'error');
      assert.equal(ledgerStatus(ledger).counts[0].status,'pending');
      const body=JSON.parse(options.body);
      assert.equal(body.model,'deepseek-4-1-flash-1214');
      assert.equal(body.max_tokens,2048);
      assert.equal(body.stream,false);
      assert.ok(!options.body.includes('fake-key'));
      return {ok:true,json:async()=>({...answer('Done').result,usage:{prompt_tokens:100,completion_tokens:10}})};
    }});
  const result=await runAgent({...base,transport,maxCalls:1});
  assert.equal(result.answer,'Done');
  assert.equal(receipts.length,1);
  assert.equal(ledgerStatus(ledger).counts[0].reserved_or_charged,11);
  assert.ok(!JSON.stringify(result.messages).includes('fake-key'));
});
test('missing usage prevents another paid request',async t=>{
  const ledger=temporaryLease(t);let calls=0;
  const transport=meteredTransport({ledger,key:'fake-key',fetchImpl:async()=>{
    calls++;return {ok:true,json:async()=>answer('Unmetered').result};
  }});
  await assert.rejects(runAgent({...base,transport}),/Missing usage/);
  await assert.rejects(runAgent({...base,transport}),/Unresolved usage/);
  assert.equal(calls,1);
});
test('reasoning effort and tool history stay on the provider wire',async t=>{
  const ledger=temporaryLease(t);
  assert.throws(()=>meteredTransport({ledger,key:'fake',effort:'invalid'}),/effort/);
  let count=0;
  const transport=meteredTransport({ledger,key:'fake',effort:'low',fetchImpl:async(url,options)=>{
    const body=JSON.parse(options.body);
    assert.equal(body.reasoning_effort,'low');
    assert.equal(body.max_tokens,32768);
    if(count++) assert.equal(body.messages.at(-2).reasoning_content,'fixture-marker');
    const data=count===1?call('read_document',{path:'fixture'}):answer('Done');
    data.result.choices[0].message.reasoning_content='fixture-marker';
    return {ok:true,json:async()=>({...data.result,usage:{prompt_tokens:100,completion_tokens:10}})};
  }});
  const result=await runAgent({...base,transport,tools:[tool(async()=>({content:[{type:'text',text:'ok'}],details:{}}))]});
  assert.equal(count,2);
  assert.equal(result.answer,'Done');
  assert(!JSON.stringify(result.messages).includes('fixture-marker'));
});

test('reasoning accepts larger requests and stops before exceeding the run ceiling',async t=>{
  const directory=mkdtempSync(join(tmpdir(),'pi-large-'));
  t.after(()=>rmSync(directory,{recursive:true,force:true}));
  const ledger=join(directory,'lease.sqlite');
  initialize(ledger,{budget:2000000,maxCalls:50,expires:Date.now()+3600000});
  let sent=0;
  const transport=meteredTransport({ledger,key:'fake',effort:'low',fetchImpl:async(url,options)=>{
    sent++;
    assert.equal(JSON.parse(options.body).max_tokens,32768);
    return {ok:true,json:async()=>({...answer('ok').result,usage:{prompt_tokens:1048576,completion_tokens:32768}})};
  }});
  const send=n=>transport({messages:[{role:'user',content:'x'.repeat(n)}]});
  await assert.rejects(send(1048576),/1 MiB/);
  // Advance the rate window without changing the cumulative spend.
  const {DatabaseSync}=await import('node:sqlite');
  const db=new DatabaseSync(ledger);
  for(let i=0;i<11;i++){
    await send(70000);
    db.exec('UPDATE requests SET admitted=admitted-61000');
  }
  db.close();
  await assert.rejects(send(70000),/USD 1/);
  assert.equal(sent,11);
  assert.equal(ledgerStatus(ledger).counts[0].requests,11);
});

import {compactReads} from '../../lib/verda-context.mjs';
test('compaction preserves fresh reads, call IDs, tests and original evidence',()=>{
  const pair=(name,id,data)=>[{role:'assistant',tool_calls:[{id,function:{name}}]},{role:'tool',tool_call_id:id,content:JSON.stringify(data)}];
  const info={path:'a',ok:true,revision:'v1',text:'x'.repeat(5000)};
  const msgs=[...pair('read_file','1',info),...pair('run_tests','2',{passed:false}),...pair('read_file','3',info)];
  assert.deepEqual(compactReads(msgs),msgs);
  const slim=compactReads(msgs,1);
  assert.equal(slim[1].tool_call_id,'1');
  assert(JSON.parse(slim[1].content).omitted);
  assert.deepEqual(slim.slice(2),msgs.slice(2));
  assert.equal(JSON.parse(msgs[1].content).text,info.text);
  const changed=compactReads([...msgs,...pair('edit_file','4',{ok:true,path:'a',revision:'v2'})]);
  assert.match(JSON.parse(changed[5].content).omitted,/Superseded/);
});

test('latest valid stale receipt supersedes earlier reads only for the affected file',()=>{
  function pair(id,name,args,data){
    return [{role:'assistant',tool_calls:[{id,function:{name,arguments:args}}]},
      {role:'tool',tool_call_id:id,content:JSON.stringify(data)}];
  }
  const read=path=>pair(path,'read_file',JSON.stringify({path}),{ok:true,path,revision:'old',text:'original'});
  const reads=[...read('a'),...read('b')];
  for(const name of ['edit_file','write_file','replace_text']){
    const failure=(currentRevision,args='{"path":"a"}',error='stale_revision')=>
      pair('edit-'+currentRevision,name,args,{ok:false,error,currentRevision});
    for(const revision of ['new',null]){
      const input=[...reads,...failure(revision)];
      const original=structuredClone(input),omitted=[];
      const result=compactReads(input,524288,id=>omitted.push(id));
      assert.deepEqual(omitted,['a']);
      assert.equal(result[1].tool_call_id,'a');
      const data=JSON.parse(result[1].content);
      assert.equal(data.text,undefined);
      assert.match(data.omitted,/Superseded/);
      assert.deepEqual(result.slice(2),original.slice(2));
      assert.deepEqual(input,original);
    }
    for(const sequence of [failure('old'),failure('new','{'),failure(undefined),
      failure('new',undefined,'other'),[...failure('new'),...failure('old')],
      [...pair('w','write_file','{"path":"a"}',{ok:true,path:'a',revision:'new'}),...failure('old')]]){
      const input=[...reads,...sequence];
      assert.deepEqual(compactReads(input),input);
    }
  }
});
