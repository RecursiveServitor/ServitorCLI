import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync,mkdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {spawnSync} from 'node:child_process';
import {assignment,executeAssignment,checkpointStore} from '../lib/verda-state.mjs';
import {initialize} from '../lib/verda-request.mjs';
import {meteredTransport} from '../lib/verda-transport.mjs';

const note={completed:'checked source',findings:'fixture',decisions:'retain',failed_approaches:'guess',candidate:'',remaining:'test'};
const envelope=(launch,candidate='b')=>{
  const initial_refs={spec_body:'Unique approved content',candidate:'a'};
  return 'Plan\n\n[File: /work/'+launch+'/visit.json]\n'+JSON.stringify({instance:'i',sequence:0,visit:'plan',initial_refs,refs:{...initial_refs,candidate},launch_id:launch,queue_id:launch});
};
test('retry shares stable inputs, only redundant refs disappear',()=>{
  const a=assignment(envelope('a'),'a'),b=assignment(envelope('b'),'b');
  assert.deepEqual(a,b);
  assert.equal(a.text.match(/Unique approved content/g).length,1);
  assert.match(a.text,/"candidate":"b"/);
  assert.notDeepEqual(a,assignment(envelope('a','c'),'a'));
  assert.equal(assignment(envelope('x'),'other').text,envelope('x'));
});
function fixture(t){
  const dir=mkdtempSync(join(tmpdir(),'assignment-'));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const ledger=join(dir,'ledger'),budget=2000000;
  initialize(ledger,{budget,maxCalls:100,expires:Date.now()+3600000});
  return {ledger,run:{structured:true,attempt:'old',window:ledger+'.window',budget},task:assignment(envelope('one'),'one'),write:false,project:'p',systemPrompt:'test',
    tools:[{name:'read',description:'fixture',parameters:{type:'object',properties:{},required:[]},
    execute:async()=>({content:[{text:'evidence'.repeat(80000)}]})}]};
}
test('durable CAS, scope isolation, tamper detection and recovery without scratch',t=>{
  const {ledger}=fixture(t),scratch=ledger+'-scratch';
  mkdirSync(scratch);
  const a=checkpointStore(ledger,'one','first'),b=checkpointStore(ledger,'one','second');
  assert.equal(b.load(),undefined);
  assert.throws(()=>a.save({...note,findings:'Bearer test'}));
  assert.throws(()=>a.save({...note,raw:'unknown'}));
  a.save(note);a.close();
  assert.throws(()=>b.save(note),/Stale/);b.close();
  rmSync(scratch,{recursive:true});
  const c=checkpointStore(ledger,'other','new');assert.equal(c.load(),undefined);c.close();
  const child=spawnSync(process.execPath,['--input-type=module','-e',`import {checkpointStore} from './lib/verda-state.mjs';const db=checkpointStore(process.argv[1],'one','new');console.log(JSON.stringify(db.load()));db.close()`,ledger],{encoding:'utf8'});
  assert.equal(child.status,0,child.stderr);assert.deepEqual(JSON.parse(child.stdout),note);
  const db=new DatabaseSync(ledger);db.exec("UPDATE checkpoints SET note='{}'");db.close();
  const d=checkpointStore(ledger,'one','new');assert.throws(()=>d.load(),/integrity/);d.close();
});
function transport(f,steps,bodies){
  return meteredTransport({...f,key:'test',effort:'high',fetchImpl:async(url,{body})=>{
    const payload=JSON.parse(body);
    bodies.push(payload);
    assert.equal(payload.max_tokens,131072);
    const step=steps.shift();
    assert.ok(step);
    const msg=step.tool?{role:'assistant',content:null,reasoning_content:'private reasoning',tool_calls:[{id:'id'+bodies.length,type:'function',function:{name:step.tool,arguments:JSON.stringify(step.args??{})}}]}:{role:'assistant',content:'done'};
    return {ok:true,json:async()=>({choices:[{message:msg,finish_reason:step.reason??(step.tool?'tool_calls':'stop')}],usage:{prompt_tokens:step.tokens??100,completion_tokens:10}})};
  }});
}
test('append-only above both old cutoffs, checkpoint-only restart and interrupted retry',async t=>{
  const f=fixture(t),b=[];
  const steps=[{tool:'read'},{tool:'read'},{tool:'checkpoint',args:{...note,restart:true}},{reason:'length'}];
  await assert.rejects(executeAssignment({...f,transport:transport(f,steps,b)}),/output limit/);
  assert.ok(JSON.stringify(b[1]).length>524288);
  for(let n=1;n<3;n++)assert.deepEqual(b[n].messages.slice(0,b[n-1].messages.length),b[n-1].messages);
  assert.match(JSON.stringify(b[3]),/checked source/);
  assert.doesNotMatch(JSON.stringify(b[3]),/evidenceevidence|private reasoning/);
  f.run.attempt='retry';f.task=assignment(envelope('two'),'two');
  assert.equal(await executeAssignment({...f,transport:transport(f,[{}],b)}),'done');
  assert.deepEqual(b[4],b[3]);
  f.task=assignment(envelope('two','new'),'two');
  await executeAssignment({...f,transport:transport(f,[{}],b)});
  assert.doesNotMatch(JSON.stringify(b[5]),/checked source/);
});
test('reported usage triggers checkpoint before another round of tools',async t=>{
  const f=fixture(t),b=[];
  f.task.text='x'.repeat(800000);
  f.tools[0].execute=async()=>({content:[{text:'small output'}]});
  await executeAssignment({...f,transport:transport(f,[{tool:'read',tokens:790000},{tool:'checkpoint',args:{...note,restart:false}},{}],b)});
  assert.match(b[1].messages.at(-1).content,/Context boundary/);
  assert.match(b[2].messages.at(-1).content,/checked source/);
  assert.doesNotMatch(JSON.stringify(b[2]),/small output/);
});
test('live scheduler footer keeps restrictions and excludes the launch-specific monitor path',()=>{
  const input=id=>envelope(id)+'\n\n\n[ServitorCLI]\nGeneration: 0\nCountdown: 0\nInspect this run and its children: /bin/servitor monitor --run-id '+id+'\nThis is a leaf. Finish the task yourself.\nName: (unnamed)\nRole: operator\n';
  const a=assignment(input('run1'),'run1');
  assert.equal(a.visit,'plan');
  assert.deepEqual(a,assignment(input('run2'),'run2'));
  assert.match(a.text,/This is a leaf/);
  assert.match(a.text,/Role: operator/);
  assert.doesNotMatch(a.text,/run1/);
});
import {sourcePreflight} from '../lib/verda-state.mjs';
import {execFileSync} from 'node:child_process';
test('source checkpoint pins approved objects and rejects ambiguous or moved refs',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'git-check-'));t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const git=(...args)=>execFileSync('git',['-C',dir,...args],{encoding:'utf8'}).trim();
  git('init','-q','-b','main');
  git('-c','user.name=fixture','-c','user.email=a@example.org','commit','-qm','base','--allow-empty');
  const oid=git('rev-parse','HEAD'),ref='review/test';
  git('branch',ref);
  const task={instance:'i',sequence:0,visit:'plan',spec:'one',specBody:ref+' '+oid};
  const manifest={...task,sources:[{ref,oid}]};
  const shell={execute:async(id,{command})=>{
    const {status:exit,stdout,stderr}=spawnSync('bash',['-c',command],{cwd:dir,encoding:'utf8'});
    return {content:[{text:JSON.stringify({exit,stdout,stderr})}]};
  }};
  assert.match((await sourcePreflight(task,manifest,shell)).findings,/refs\/heads\/review\/test/);
  assert.equal(await sourcePreflight({...task,sequence:1},manifest,shell),undefined);
  git('tag',ref);
  await assert.rejects(sourcePreflight(task,manifest,shell),/ambiguous/);
  git('tag','-d',ref);
  git('-c','user.name=fixture','-c','user.email=a@example.org','commit','-qm','next','--allow-empty');
  git('branch','-f',ref,'HEAD');
  await assert.rejects(sourcePreflight(task,manifest,shell),/mismatched/);
});
