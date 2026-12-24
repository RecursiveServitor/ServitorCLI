import {audit} from './audit.mjs';
import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
import {resolve} from 'node:path';
import {createHash} from 'node:crypto';

export function promote(dir){
  const read=f=>fs.readFileSync(resolve(dir,f),'utf8');
  const save=(f,data)=>fs.writeFileSync(resolve(dir,f),JSON.stringify(data,null,2));
  const {root,task,base}=JSON.parse(read('trial.json'));
  assert(task);
  assert.equal(root,resolve(dir,'repo'));
  const {commit}=audit(dir);
  const run=(cmd,...args)=>execFileSync(cmd,args,{cwd:root,encoding:'utf8'}).trim();
  const git=(...args)=>run('git',...args);
  const cli=(...args)=>run('servitor',...args);
  const remote=resolve(dir,'remote.git'),ref='refs/heads/verified-feature';
  assert.equal(fs.realpathSync(remote),remote);
  assert.equal(git('remote','get-url','--push','--all','origin'),remote);
  assert.equal(git('remote','get-url','--all','origin'),remote);
  const refs=()=>new Map(git('ls-remote','--refs',remote).split('\n').map(line=>line.split('\t').reverse()));
  const before=refs();
  const retained=[...before].filter(([name,id])=>name.startsWith('refs/tags/servitor/candidates/')&&id===commit);
  assert(retained.length);
  if(before.get(ref)!==commit){
    assert.equal(before.get(ref),base,'Remote branch moved');
    git('merge-base','--is-ancestor',base,commit);
    git('push','--quiet','--force-with-lease='+ref+':'+base,remote,commit+':'+ref);
  }
  assert.equal(refs().get(ref),commit);
  const work=JSON.parse(cli('telos','work','show','--id',task));
  if(work.state!=='accepted'&&work.status!=='accepted'){
    const accepted=read('history').trim().split('\n').map(JSON.parse).at(-2);
    const evidence=cli('telos','evidence','list','--work-id',task).split('\n').map(JSON.parse)
      .find(x=>x.execution_id===accepted.operation_id);
    assert(evidence&&fs.existsSync(evidence.ref));
    cli('telos','work','accept','--id',task,'--expected','1','--evidence',evidence.id,
      '--rationale-file',resolve(dir,accepted.refs.proof,'receipt.json'));
  }
  const workspace=()=>JSON.parse(cli('workspace','list'));
  for(let i=0;i<3&&workspace().state!=='removed';i++){
    const step=JSON.parse(cli('step','--policy',resolve(dir,'policy.json')));
    if(step.event==='blocked')throw Error(step.detail);
  }
  const final=workspace();
  assert.equal(final.task,task);
  assert.equal(final.state,'removed');
  const after=refs();
  const digest=createHash('sha256').update(JSON.stringify(task)).digest('hex');
  assert(!after.has('refs/heads/servitor/tasks/'+digest));
  assert.equal(after.get(ref),commit);
  for(const [name,id] of retained)assert.equal(after.get(name),id);
  const receipt={commit,base,ref,retained,workspace:final};
  save('promotion.json',receipt);
  return receipt;
}
