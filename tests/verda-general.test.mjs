import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,rmSync,existsSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve,join} from 'node:path';
import {spawnSync} from 'node:child_process';
import {ledgerStatus} from '../lib/verda-request.mjs';

test('measured Pi executor runs tools under Landlock and shares one ceiling across visits',t=>{
  const home=mkdtempSync(join(tmpdir(),'verda-test-'));
  t.after(()=>rmSync(home,{recursive:true,force:true}));
  const cwd=join(home,'project');
  const env={PATH:resolve('bin')+':'+process.env.PATH,HOME:home};
  const run=(cmd,args,input='')=>{
    const r=spawnSync(cmd,args,{cwd,env,input,encoding:'utf8'});
    assert.equal(r.status,0,r.stderr);
    return r.stdout;
  };
  mkdirSync(cwd);
  run('git',['init','-q']);
  run(resolve('bin/servitor'),['init','--preset','verda','--git-write']);
  const id=JSON.parse(run(resolve('bin/servitor'),['authorization','create','--file','-'],
    JSON.stringify({mode:'measured',objective:'Offline test',operation_id:'offline-verda',
      run_overrides:{verda:{access:'metered',limits:{cost_ceiling_microusd:1000000}}}}))).authorization_id;
  mkdirSync(home+'/.config/servitor/secrets',{recursive:true});
  writeFileSync(home+'/.config/servitor/secrets/verda.key','fake',{mode:0o600});
  writeFileSync(home+'/contract','{"done":["test_run"]}');
  writeFileSync(home+'/fixture.mjs',`
    let n=0,report='inline';
    globalThis.fetch=async(url,{body})=>{
      const request=JSON.parse(body);
      if(request.reasoning_effort!=='high')throw Error('wrong reasoning');
      const ro=process.env.SERVITOR_READ_ONLY||process.env.SERVITOR_RECOVERY;
      const tool=(name,args)=>({role:'assistant',content:null,reasoning_content:'private',
        tool_calls:[{id:'call'+n,type:'function',function:{name,arguments:JSON.stringify(args)}}]});
      let msg;
      if(n&&JSON.parse(request.messages.at(-1).content).exit!==0) {
        console.error(request.messages.at(-1).content);throw Error('tool failed');
      }
      if(n===1&&!ro)report=JSON.parse(JSON.parse(request.messages.at(-1).content).stdout).ref;
      if(!n)msg=tool('shell',{command:'set -e; test -z "$VERDA_CEILING"; if cat '+process.env.HOME+'/.config/servitor/secrets/verda.key; then exit 1; fi; touch "$TMPDIR/ok"; '+(ro?'if touch forbidden; then exit 1; fi':'seq 30000 >&2; echo original > file; git add file; git commit --allow-empty -qm test; echo verified | servitor executor put')});
      else if(n===1&&!ro)msg=tool('edit_file',{path:'file',search:'original',replacement:'edited'});
      else msg={role:'assistant',content:JSON.stringify({outcome:'done',refs:{test_run:report}})};
      n++;
      return {ok:true,json:async()=>({choices:[{message:msg,finish_reason:msg.tool_calls?'tool_calls':'stop'}],usage:{prompt_tokens:100,completion_tokens:10,prompt_tokens_details:{cached_tokens:30},completion_tokens_details:{reasoning_tokens:8}}})};
    };
  `);
  Object.assign(env,{SERVITOR_EXECUTOR_ROUTE:JSON.stringify({provider:'verda',git_write:true,effort:'high'}),
    SERVITOR_EXECUTOR_SCOPE:'git:'+cwd+'/.git',SERVITOR_RESULT_CONTRACT:home+'/contract',SERVITOR_AUTHORIZATION_ID:id,
    SERVITOR_RESULT_FILE:home+'/result',SERVITOR_USAGE_FILE:home+'/usage',NODE_OPTIONS:'--import='+home+'/fixture.mjs'});
  const provider=resolve('providers/verda');
  for(const key of ['SERVITOR_READ_ONLY','SERVITOR_RECOVERY',null]){
    if(key)env[key]='1';
    const ref=JSON.parse(run(provider,[],'test')).refs.test_run;
    if(!key)assert.equal(run(resolve('bin/servitor'),['executor','get',ref]),'verified\n');
    assert.equal(JSON.parse(readFileSync(home+'/result')).outcome,'done');
    assert.equal(JSON.parse(readFileSync(home+'/usage')).cost_ceiling_microusd,key?18:27);
    assert.equal(JSON.parse(readFileSync(home+'/usage')).cached_input_tokens,key?60:90);
    if(key)delete env[key];
  }
  assert.equal(existsSync(cwd+'/forbidden'),false);
  assert.equal(readFileSync(cwd+'/file','utf8'),'edited\n');
  const ledger=home+'/.local/state/servitor/verda/runs/'+id+'.sqlite';
  assert.equal(ledgerStatus(ledger).counts[0].requests,7);
  assert.equal(ledgerStatus(ledger).counts[0].reserved_or_charged,63);
  const repeat=spawnSync(provider,[],{cwd,env,input:'test',encoding:'utf8'});
  assert.equal(repeat.status,0,repeat.stderr);
  assert.equal(ledgerStatus(ledger).counts[0].requests,10);
});

test('settled output exhaustion preserves progress and hands off only through a writer gap',t=>{
  const home=mkdtempSync(join(tmpdir(),'verda-cutoff-'));
  t.after(()=>rmSync(home,{recursive:true,force:true}));
  const cwd=join(home,'project');
  mkdirSync(cwd);
  const env={PATH:resolve('bin')+':'+process.env.PATH,HOME:home};
  function run(command,args,input=''){
    const r=spawnSync(command,args,{cwd,env,input,encoding:'utf8'});
    assert.equal(r.status,0,r.stderr);
    return r.stdout;
  }
  run('git',['init','-q']);
  const cli=resolve('bin/servitor'),provider=resolve('providers/verda');
  run(cli,['init','--preset','verda','--git-write']);
  const id=JSON.parse(run(cli,['authorization','create','--file','-'],
    JSON.stringify({mode:'measured',objective:'Offline test',operation_id:'offline-cutoff',
      run_overrides:{verda:{access:'metered',limits:{cost_ceiling_microusd:1000000}}}}))).authorization_id;
  mkdirSync(home+'/.config/servitor/secrets',{recursive:true});
  writeFileSync(home+'/.config/servitor/secrets/verda.key','fake',{mode:0o600});
  writeFileSync(home+'/fixture.mjs',`
    let n=0;
    globalThis.fetch=async()=>{
      const step=++n;
      if(step>3)throw Error('repeated exhausted request');
      const checkpoint={completed:'saved fixture',findings:'inspect partial',candidate:'',
        decisions:'retain',failed_approaches:'',remaining:'run tests',restart:false};
      const args=step===2?checkpoint:{command:step===1?'echo retained > "$TMPDIR/partial"':'touch unsafe'};
      const message={role:'assistant',content:null,reasoning_content:'hidden text',
        tool_calls:[{id:'call'+step,type:'function',function:{name:step===2?'checkpoint':'shell',arguments:JSON.stringify(args)}}]};
      return {ok:true,json:async()=>({choices:[{message,finish_reason:step===3?'length':'tool_calls'}],
        usage:{prompt_tokens:100,completion_tokens:10,prompt_tokens_details:{cached_tokens:30}}})};
    };
  `);
  const contract=home+'/contract';
  writeFileSync(contract,'{"submitted":["candidate","test_run"],"blocked":["gap"]}');
  Object.assign(env,{SERVITOR_EXECUTOR_ROUTE:JSON.stringify({provider:'verda',git_write:true,effort:'high'}),
    SERVITOR_EXECUTOR_SCOPE:'git:'+cwd+'/.git',SERVITOR_RESULT_CONTRACT:contract,SERVITOR_AUTHORIZATION_ID:id,
    SERVITOR_ATTEMPT_ID:'writer-a',SERVITOR_RESULT_FILE:home+'/result',SERVITOR_USAGE_FILE:home+'/usage',
    NODE_OPTIONS:'--import='+home+'/fixture.mjs'});
  const answer=JSON.parse(run(provider,[],'test'));
  assert.deepEqual(answer,JSON.parse(readFileSync(home+'/result')));
  assert.equal(answer.outcome,'blocked');
  assert.deepEqual(Object.keys(answer.refs),['gap']);
  const {gap}=answer.refs;
  assert.match(gap,/Output limit reached/);
  assert.match(gap,/saved fixture/);
  assert.match(gap,/writer-a/);
  assert.doesNotMatch(gap,/hidden text|touch unsafe/);
  assert.equal(readFileSync(gap.match(/retained workspace (.+)/)[1]+'/partial','utf8'),'retained\n');
  assert.equal(existsSync(cwd+'/unsafe'),false);
  assert.equal(JSON.parse(readFileSync(home+'/usage')).cost_ceiling_microusd,27);
  for(const mode of ['readonly','unsupported']){
    if(mode==='unsupported')writeFileSync(contract,'{"submitted":["candidate"],"blocked":["other"]}');
    const fail=spawnSync(provider,[],{cwd,input:'test',encoding:'utf8',env:{...env,
      SERVITOR_ATTEMPT_ID:mode,SERVITOR_RESULT_FILE:home+'/'+mode,
      ...(mode==='readonly'?{SERVITOR_READ_ONLY:'1'}:{})}});
    assert.notEqual(fail.status,0);
    assert.match(fail.stderr,/output limit reached/);
    assert.equal(existsSync(home+'/'+mode),false);
  }
});
