import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {mkdtempSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {repositoryTools} from './repository.mjs';

async function fixture(t){
  const root=mkdtempSync(join(tmpdir(),'pi-repo-test-'));
  t.after(()=>fs.rm(root,{recursive:true,force:true}));
  await fs.writeFile(join(root,'source.mjs'),'export const answer = 41;\n');
  await fs.writeFile(join(root,'test.mjs'),"import assert from 'node:assert/strict';\nimport {answer} from './source.mjs';\nassert.equal(answer,42);\nconsole.log('verified');\n");
  const spec={root,files:{'source.mjs':'write','test.mjs':'read','new.mjs':'write'},test:'test.mjs'};
  return {root,spec,repo:await repositoryTools(spec)};
}
async function invoke(repo,name,args={}) {
  const tool=repo.tools.find(t=>t.name===name);
  assert.ok(tool);
  return (await tool.execute('test-call',args)).details;
}
test('repository reads, revision checks, allowlist, and immutable verification source',async t=>{
  const {root,repo}=await fixture(t);
  const items=await invoke(repo,'list_files');
  assert.equal(items.files.length,3);
  const first=await invoke(repo,'read_file',{path:'source.mjs'});
  assert.equal(first.ok,true);
  assert.equal((await invoke(repo,'read_file',{path:'../private'})).ok,false);
  assert.equal((await invoke(repo,'write_file',{path:'test.mjs',expectedRevision:null,text:''})).ok,false);
  assert.equal((await invoke(repo,'write_file',{path:'source.mjs',expectedRevision:'wrong',text:'bad'})).error,'stale_revision');
  assert.equal((await invoke(repo,'write_file',{path:'source.mjs',expectedRevision:first.revision,text:'export const answer = 42;\n'})).ok,true);
  assert.equal(await fs.readFile(join(root,'source.mjs'),'utf8'),'export const answer = 42;\n');
  assert.equal((await invoke(repo,'write_file',{path:'new.mjs',expectedRevision:null,text:'export {};'})).ok,true);
  assert.equal((await invoke(repo,'write_file',{path:'new.mjs',expectedRevision:null,text:'overwrite'})).error,'stale_revision');
});
test('symlink, hardlink and read-only route enforcement',async t=>{
  const {root,spec,repo}=await fixture(t);
  await fs.symlink('/etc/passwd',join(root,'new.mjs'));
  assert.equal((await invoke(repo,'read_file',{path:'new.mjs'})).ok,false);
  await fs.unlink(join(root,'new.mjs'));
  await fs.link(join(root,'source.mjs'),join(root,'new.mjs'));
  assert.equal((await invoke(repo,'read_file',{path:'source.mjs'})).ok,false);
  const readOnly=await repositoryTools(spec,{readOnly:true});
  assert.equal(readOnly.tools.some(x=>x.name==='write_file'),false);
});
test('real isolated tests fail, pass after repair, and invalidate after a later edit',async t=>{
  const {root,repo}=await fixture(t);
  const failed=await invoke(repo,'run_tests');
  assert.equal(failed.ok,true);assert.equal(failed.passed,false);
  assert.match(failed.stderr,/41 !== 42/);
  const source=await invoke(repo,'read_file',{path:'source.mjs'});
  assert.equal((await invoke(repo,'write_file',{path:'source.mjs',expectedRevision:source.revision,text:'export const answer = 42;\n'})).ok,true);
  const passed=await invoke(repo,'run_tests');
  assert.equal(passed.passed,true,JSON.stringify(passed));
  assert.equal(await repo.verified(),true);
  await fs.writeFile(join(root,'source.mjs'),'export const answer = 43;\n');
  assert.equal(await repo.verified(),false);
});
test('generated test code cannot read host credentials, write source, launch subprocess or access network',async t=>{
  const {root,repo}=await fixture(t);
  await fs.writeFile(join(root,'source.mjs'),`import assert from 'node:assert/strict';
import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import net from 'node:net';
assert.equal(process.cwd(),'/work');
assert.throws(()=>fs.readFileSync('/home/debian/.config/servitor/secrets/verda.key'));
assert.throws(()=>fs.writeFileSync('/work/test.mjs','overwrite'));
assert.throws(()=>execFileSync('/bin/sh',['-c','true']));
assert.deepEqual(Object.keys(process.env).sort(),['HOME','LANG','OLDPWD','PATH','PWD','TMPDIR']);
await new Promise((resolve,reject)=>{
  const s=net.connect(443,'1.1.1.1');
  s.once('connect',()=>{s.destroy();reject(Error('network available'));});
  s.once('error',()=>resolve());
  s.setTimeout(500,()=>{s.destroy();resolve();});
});
export const answer=42;
`);
  const result=await invoke(repo,'run_tests');
  assert.equal(result.passed,true,JSON.stringify(result));
});

test('unchanged writes preserve inode and verification and stop a loop',async t=>{
  const {root,repo}=await fixture(t);
  const path='source.mjs',text='export const answer = 42;';
  await fs.writeFile(join(root,path),text);
  const before=await fs.stat(join(root,path));
  const {revision}=await invoke(repo,'read_file',{path});
  await invoke(repo,'run_tests');
  for(let i=0;i<3;i++){
    const result=await invoke(repo,'write_file',{path,text,expectedRevision:revision});
    assert.equal(result.error,'unchanged_content');
    assert.match(result.guidance,/Change approach/);
    assert.equal(repo.stopped,i===2);
  }
  assert.equal((await fs.stat(join(root,path))).ino,before.ino);
  assert.equal(await repo.verified(),true);
  await assert.rejects(invoke(repo,'list_files'),/without progress/);
});

test('best tested snapshot survives regressions and later untested writes',async t=>{
  const {root,repo}=await fixture(t);
  await fs.writeFile(join(root,'test.mjs'),"import {answer} from './source.mjs';console.log(answer,'failures out of 100');process.exitCode=Number(answer!==0)");
  for(const n of [10,2,7,0,9]){
    const path='source.mjs',text='export const answer = '+n+';';
    const {revision}=await invoke(repo,'read_file',{path});
    await invoke(repo,'write_file',{path,text,expectedRevision:revision});
    assert.equal(await repo.verified(),false);
    const r=await invoke(repo,'run_tests');
    assert.equal(r.regression,n===7||n===9);
    assert.equal(repo.best.failures,({10:10,2:2,7:2,0:0,9:0})[n]);
    assert.match(repo.best.items.find(i=>i.path===path).text,new RegExp('= '+repo.best.failures+';'));
  }
});

test('new edits reset the repetition guard and repeated tests exhaust it',async t=>{
  const {repo}=await fixture(t);
  const path='source.mjs';
  const {revision,text}=await invoke(repo,'read_file',{path});
  for(let i=0;i<2;i++)await invoke(repo,'write_file',{path,text,expectedRevision:revision});
  await invoke(repo,'write_file',{path,text:'export const answer = 42;',expectedRevision:revision});
  await invoke(repo,'run_tests');
  for(let i=0;i<3;i++){
    const r=await invoke(repo,'run_tests');
    assert.match(r.guidance,/Change approach/);
    assert.equal(repo.stopped,i===2);
  }
});

test('literal edits require a unique match and the latest revision',async t=>{
  const {root,repo}=await fixture(t);
  const path='source.mjs';
  const hit=await invoke(repo,'search_file',{path,search:'41'});
  assert.equal(hit.found,true);
  assert.equal(hit.multiple,false);
  const args={path,search:'41',replacement:'42',expectedRevision:hit.revision};
  const edit=a=>invoke(repo,'replace_text',{...args,...a});
  assert.equal((await edit({search:'none'})).error,'no_match');
  assert.equal((await edit({search:''})).ok,false);
  assert.equal((await edit({replacement:'41'})).error,'unchanged_content');
  assert.equal((await edit({replacement:'a'.repeat(131072)})).ok,false);
  const changed=await edit({});
  assert.equal(changed.changed,true);
  assert.equal((await edit({})).error,'stale_revision');
  assert.equal((await invoke(repo,'run_tests')).passed,true);
  const second=await edit({expectedRevision:changed.revision,search:'42',replacement:'$&aaa'});
  assert.equal(await repo.verified(),false);
  assert.equal((await edit({expectedRevision:second.revision,search:'aa'})).error,'ambiguous_match');
  assert.equal((await invoke(repo,'search_file',{path,search:'aa'})).multiple,true);
  assert.equal(await fs.readFile(join(root,path),'utf8'),'export const answer = $&aaa;\n');
  assert.equal((await edit({expectedRevision:second.revision,search:'$&',replacement:''})).ok,true);
});
test('targeted tools preserve allowlist and read-only restrictions',async t=>{
  const {repo,spec,root}=await fixture(t);
  const ro=await repositoryTools(spec,{readOnly:true});
  assert(!ro.tools.some(tool=>tool.name==='replace_text'));
  assert((await invoke(ro,'search_file',{path:'source.mjs',search:'41'})).found);
  await fs.symlink(join(root,'source.mjs'),join(root,'new.mjs'));
  for(const path of ['new.mjs','../other']){
    assert.equal((await invoke(repo,'search_file',{path,search:'41'})).ok,false);
  }
  for(const path of ['new.mjs','../other','test.mjs']){
    assert.equal((await invoke(repo,'replace_text',{path,expectedRevision:null,search:'41',replacement:'42'})).ok,false);
  }
});

test('one rollback is legitimate but cycling revisions exhausts the guard',async t=>{
  const {repo}=await fixture(t);
  const path='source.mjs';
  let {revision}=await invoke(repo,'read_file',{path});
  for(let i=0;i<5;i++){
    const [search,replacement]=i%2?['40','41']:['41','40'];
    const r=await invoke(repo,'replace_text',{path,expectedRevision:revision,search,replacement});
    assert.equal(r.changed,true);
    if(i>=2)assert.match(r.guidance,/cycling/);
    else assert.equal(r.guidance,undefined);
    revision=r.revision;
    assert.equal(repo.stopped,i===4);
  }
});

test('search and edit a file larger than the original 32 KiB cap', async t=>{
  const {root,repo}=await fixture(t);
  const path='source.mjs',search='target';
  await fs.writeFile(join(root,path),' '.repeat(110000)+search);
  const hit=await invoke(repo,'search_file',{path,search});
  assert.equal(hit.found,true);
  assert.equal((await invoke(repo,'replace_text',{path,expectedRevision:hit.revision,search,replacement:'done'})).changed,true);
  await fs.writeFile(join(root,path),'x'.repeat(131073));
  assert.equal((await invoke(repo,'read_file',{path})).ok,false);
});

test('batch edits use one revision, reject overlap, and preserve literal text',async t=>{
  const {root,repo,spec}=await fixture(t);
  const path='source.mjs',original=await fs.readFile(join(root,path),'utf8');
  const {revision}=await invoke(repo,'read_file',{path});
  const edit=(...edits)=>invoke(repo,'edit_file',{path,expectedRevision:revision,edits:edits.map(([search,replacement])=>({search,replacement}))});
  assert.equal((await edit(['answer','x'],['absent','y'])).error,'no_match');
  assert.equal((await edit(['answer','x'],['ans','y'])).error,'overlapping_edits');
  assert.equal((await edit([' ','x'])).error,'ambiguous_match');
  assert.equal((await edit(['answer','x'],['x123','y'])).error,'no_match');
  assert.equal(await fs.readFile(join(root,path),'utf8'),original);
  assert((await edit(['41','42'],['answer','$&41'])).changed);
  assert.equal(await fs.readFile(join(root,path),'utf8'),'export const $&41 = 42;\n');
  assert.equal((await edit(['42','43'])).error,'stale_revision');
  assert(!(await repositoryTools(spec,{readOnly:true})).tools.some(t=>t.name==='edit_file'));
});

test('range reads and repository search respect the manifest and pagination',async t=>{
  const {root,repo}=await fixture(t);
  await fs.writeFile(join(root,'other'),'needle');
  await fs.writeFile(join(root,'source.mjs'),'a\r\nneedle\r\nneedle');
  const read=await invoke(repo,'read_file',{path:'source.mjs',offset:2,limit:1});
  assert.equal(read.text,'needle\r\n');
  const search=offset=>invoke(repo,'search_repository',{search:'needle',limit:1,offset});
  const a=await search(1),b=await search(a.nextOffset);
  assert.equal(a.matches[0].revision,read.revision);
  assert.equal(a.matches[0].line,2);
  assert.equal(b.matches[0].line,3);
  assert.equal(b.nextOffset,null);
  assert.equal((await search(0)).ok,false);
});

test('omitted large reads can be refreshed without a repetition penalty',async t=>{
  const {root,repo}=await fixture(t);
  const path='source.mjs';
  await fs.writeFile(join(root,path),('x'.repeat(200)+'\n').repeat(300));
  const read=id=>repo.tools.find(t=>t.name==='read_file').execute(id,{path});
  const first=(await read('a')).details;
  assert.equal(first.text.length,201*200);
  assert.equal(first.totalLines,300);
  repo.forgetRead('a');
  assert.equal((await read('b')).details.guidance,undefined);
  repo.forgetRead('a');
  assert((await read('c')).details.guidance);
});

test('managed execution binds a detached worktree to its project, task and live receipt',async t=>{
  const {managedRoot}=await import('./repository.mjs');
  const {execFileSync}=await import('node:child_process');
  const {root}=await fixture(t);
  const project=join(root,'project'),cwd=join(root,'tree'),state=join(root,'state');
  const git=(...args)=>execFileSync('git',args,{encoding:'utf8'}).trim();
  git('init','-q',project);
  git('-C',project,'-c','user.name=Fixture','-c','user.email=test@example.invalid','commit','-qm','base','--allow-empty');
  git('-C',project,'worktree','add','-q','--detach',cwd);
  const marker=await fs.lstat(join(cwd,'.git'),{bigint:true});
  const identity=[marker.dev,marker.ino,git('-C',cwd,'rev-parse','--absolute-git-dir')].join(':');
  const task='fixture',request={task,cwd,work:{id:task}};
  const write=extra=>fs.writeFile(state,JSON.stringify({task,state:'open',identity,...extra}),{mode:0o600});
  await write({});
  assert.equal(await managedRoot(project,cwd,task,request),cwd);
  await assert.rejects(managedRoot(project,cwd,'different',request),/task mismatch/);
  await assert.rejects(managedRoot(root,cwd,task,request),/identity mismatch/);
  await write({identity:'replaced'});
  await assert.rejects(managedRoot(project,cwd,task,request),/identity mismatch/);
  await write({state:'removed'});
  await assert.rejects(managedRoot(project,cwd,task,request),/identity mismatch/);
  await write({});
  git('-C',cwd,'checkout','-qb','foreign');
  await assert.rejects(managedRoot(project,cwd,task,request),/identity mismatch/);
});

test('independent probes require explicit read-only delivery and cannot replace fixed tests',async t=>{
  const {root,spec}=await fixture(t);
  const opted={...spec,softwareDelivery:true,verificationProbes:true};
  for(const other of [await repositoryTools(opted),await repositoryTools({...spec,softwareDelivery:true},{readOnly:true})]){
    assert.ok(!other.tools.some(x=>x.name==='run_probe'));
  }
  const repo=await repositoryTools(opted,{readOnly:true});
  const probe=source=>invoke(repo,'run_probe',{source});
  const source="import assert from 'node:assert/strict'; import {answer} from './source.mjs'; assert.equal(answer,41)";
  const first=await probe(source);
  assert.ok(first.passed);
  assert.match(first.probe,/^[0-9a-f]{64}$/);
  assert.equal(repo.receipt,null);
  assert.equal(await repo.verified(),false);
  assert.equal((await invoke(repo,'run_tests')).passed,false);
  assert.equal(await repo.verified(),false);
  await fs.writeFile(join(root,'source.mjs'),'export const answer = 42;');
  assert.ok((await invoke(repo,'run_tests')).passed);
  assert.equal(await repo.verified(),false);
  const fixed=repo.receipt;
  const fail=await probe(source);
  assert.equal(fail.passed,false);
  assert.match(fail.stderr,/AssertionError/);
  assert.equal(await repo.verified(),false);
  const pass=await probe(source.replace('41','42'));
  assert.ok(pass.passed);
  assert.equal(pass.snapshot,fixed.snapshot);
  assert.notEqual(pass.probe,first.probe);
  assert.ok(await repo.verified());
  const write=await probe("import fs from 'node:fs'; fs.writeFileSync('source.mjs','wrong')");
  assert.equal(write.passed,false);
  assert.equal(await repo.verified(),false);
  assert.equal(repo.receipt,fixed);
  assert.equal(await fs.readFile(join(root,'source.mjs'),'utf8'),'export const answer = 42;');
  assert.equal((await fs.readdir(root)).length,2);
  assert.equal((await probe('x'.repeat(16385))).ok,false);
  assert.ok((await probe(source.replace('41','42'))).passed);
  assert.match((await probe(source)).error,/limit/);
  assert.equal(await repo.verified(),false);
});

test('fixed tests and probes have separate sandboxes and stable content digests',async t=>{
  const {root,spec}=await fixture(t);
  await fs.writeFile(join(root,'source.mjs'),'export const answer = 42;');
  await fs.writeFile(join(root,'test.mjs'),"import fs from 'node:fs'; if(fs.existsSync('/work/.verification-probe.mjs')||fs.existsSync('/tmp/probe-marker'))process.exit(1);");
  const repo=await repositoryTools({...spec,softwareDelivery:true,verificationProbes:true},{readOnly:true});
  const source=`import assert from 'node:assert/strict';
    import fs from 'node:fs';
    import {answer} from './source.mjs';
    assert.equal(answer,42);
    fs.writeFileSync('/tmp/probe-marker','x',{flag:'wx'});
    assert.throws(()=>fs.writeFileSync('test.mjs','overwrite'));
    assert.throws(()=>fs.readFileSync('/etc/passwd'));`;
  const first=await invoke(repo,'run_probe',{source});
  assert.equal(first.passed,true,first.stderr);
  assert.equal((await invoke(repo,'run_tests')).passed,true);
  const second=await invoke(repo,'run_probe',{source});
  assert.equal(second.passed,true,second.stderr);
  assert.equal(first.probe,second.probe);
  assert.equal(first.snapshot,repo.receipt.snapshot);
  assert.ok(await repo.verified());
  await fs.writeFile(join(root,'source.mjs'),'export const answer = 43;');
  assert.equal(await repo.verified(),false);
});

test('probe-first ordering defers source browsing until a probe executes',async t=>{
  const {spec}=await fixture(t);
  const repo=await repositoryTools({...spec,softwareDelivery:true,verificationProbes:true,probeFirst:true},{readOnly:true});
  const path='source.mjs';
  assert.ok((await invoke(repo,'read_file',{path:spec.test})).ok);
  for(const name of ['read_file','search_file','search_repository']){
    assert.match((await invoke(repo,name,{path,search:'answer'})).error,/independent probe/);
  }
  assert.equal((await invoke(repo,'run_probe',{source:' '})).ok,false);
  assert.equal((await invoke(repo,'read_file',{path})).ok,false);
  const failed=await invoke(repo,'run_probe',{source:"import {answer} from './source.mjs'; if(answer!==42)process.exit(1)"});
  assert.equal(failed.exit,1);
  assert.ok((await invoke(repo,'read_file',{path})).ok);
  assert.ok((await invoke(repo,'search_repository',{search:'answer'})).ok);
  assert.equal(await repo.verified(),false);
});
