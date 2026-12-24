#!/usr/bin/env node
import fs from 'node:fs';
import {execFileSync,spawnSync} from 'node:child_process';
import {join,dirname,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import assert from 'node:assert/strict';
process.umask(0o077);
const here=dirname(fileURLToPath(import.meta.url));
const r=JSON.parse(fs.readFileSync(process.env.SERVITOR_EXECUTOR_REQUEST));
const run=(cmd,args,opts={})=>execFileSync(cmd,args,{encoding:'utf8',...opts}).trim();
const root=r.task?dirname(run('git',['-C',r.cwd,'rev-parse','--path-format=absolute','--git-common-dir'])):fs.realpathSync(r.cwd), lab=dirname(root);
const cfg=JSON.parse(fs.readFileSync(join(lab,'trial.json')));
assert.equal(cfg.root,root);
process.chdir(root);

const git=(...args)=>run('git',args);
assert.equal(git('rev-parse','HEAD'),cfg.base);
assert.equal(r.task??undefined,cfg.task);
if(!r.task)assert.equal(git('remote'),'');
const output=(outcome,refs)=>console.log(JSON.stringify({outcome,refs}));
const branch='refs/heads/verified-feature';
const read=f=>fs.readFileSync(join(here,f+'.txt'),'utf8');
if(r.visit==='deliver'){
  const {tree,proof}=r.refs;
  assert.match(tree,/^[a-f0-9]{40}$/);
  assert.match(proof,/^verify[0-2]$/);
  assert(!r.task);
  const receipt=JSON.parse(fs.readFileSync(join(lab,proof,'receipt.json')));
  assert.equal(receipt.tree,tree);
  assert.equal(receipt.passed,true);
  assert.equal(receipt.base,cfg.base);
  const env={...process.env,GIT_AUTHOR_DATE:cfg.date,GIT_COMMITTER_DATE:cfg.date};
  const commit=run('git',['commit-tree',tree,'-p',cfg.base,'-m','Show advisory progress for long provider attempts'],{env});
  if(!git('branch','--list','verified-feature'))git('update-ref',branch,commit,'0'.repeat(40));
  assert.equal(git('rev-parse',branch),commit);
  assert.equal(git('rev-parse',branch+'^{tree}'),tree);
  output('published',{commit});
}else{
  assert.match(r.visit,/^verify[0-2]$/);
  const dir=join(lab,r.visit);
  fs.mkdirSync(dir,{recursive:true});
  const env={...process.env,GIT_INDEX_FILE:join(dir,'index')};
  const stage=(...args)=>run('git',args,{env});
  if(r.task){
    assert.match(r.refs.candidate,/^[a-f0-9]{40}$/);
    git('merge-base','--is-ancestor',cfg.base,r.refs.candidate);
    assert(git('tag','--points-at',r.refs.candidate).split('\n').some(t=>t.startsWith('servitor/candidates/')));
  }
  stage('read-tree',cfg.base);
  if(!r.task)stage('add','--',...cfg.files);
  const tree=r.task?git('rev-parse',r.refs.candidate+'^{tree}'):stage('write-tree');
  const changes=git('diff','--name-only',cfg.base,tree).split('\n').filter(Boolean);
  assert(changes.every(p=>cfg.files.includes(p)));
  const work=fs.mkdtempSync(join(dir,'work-')), jail=fs.mkdtempSync(join(dir,'jail-'));
  const archive=execFileSync('git',['archive',tree,'web/public','check.mjs']);
  execFileSync('tar',['-x','-C',work],{input:archive});
  fs.writeFileSync(join(work,'independent.mjs'),read('dom')+read('independent')+read('report'));
  const checks=['check.mjs','independent.mjs'].map((file,i)=>{
    const res=spawnSync(resolve(here,'../sandbox-node.sh'),[work,jail,process.execPath,file],{encoding:'utf8',timeout:40000,maxBuffer:65536,env:{PATH:'/usr/bin:/usr/sbin:/bin'}});
    if(res.error||![0,1].includes(res.status)||!res.stdout.includes('failures out of'))throw Error(res.error?.message||res.stderr.slice(-800)||'Invalid test result');
    return {file,status:res.status,log:res.stdout.trim(),ok:res.status===0&&res.stdout.trim()==='0 failures out of '+[7,48][i]+' []'};
  });
  const passed=changes.length>0&&checks.every(c=>c.ok);
  fs.writeFileSync(join(dir,'receipt.json'),JSON.stringify({tree,candidate:r.refs.candidate,base:cfg.base,changes,checks,passed},null,2));
  fs.writeFileSync(join(dir,'candidate.patch'),git('diff','--binary',cfg.base,tree)+'\n');
  if(passed)output('pass',r.task?{candidate:r.refs.candidate,proof:r.visit}:{tree,proof:r.visit});
  else output('fail',{feedback:JSON.stringify(checks.filter(c=>!c.ok).map(c=>c.log)).slice(0,3200)});
}
