import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {execFileSync} from 'node:child_process';
import {openDelivery} from './bridge.mjs';

test('retain only a tested Git snapshot and pin both read-only visits',async t=>{
  const root=fs.mkdtempSync(join(tmpdir(),'stock-delivery-'));
  t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  const git=(...args)=>execFileSync('git',args,{cwd:root,encoding:'utf8'}).trim();
  git('init','-q');
  git('config','user.name','trial');
  git('config','user.email','trial@example.org');
  fs.writeFileSync(join(root,'code.mjs'),'export default 0');
  fs.writeFileSync(join(root,'check.mjs'),"import value from './code.mjs'; if(value!==1)process.exit(1); console.log('passed')");
  git('add','.');
  git('commit','-qm','base');
  const head=git('rev-parse','HEAD');
  fs.writeFileSync(join(root,'code.mjs'),'operator data');
  const spec={root,softwareDelivery:true,files:{'code.mjs':'write','check.mjs':'read'},test:'check.mjs'};
  const request={visit:'implement',initial_refs:{spec:'ref',spec_body:'Fix code'},refs:{}};
  const open=async(r,ro)=>{
    const session=await openDelivery(spec,r,ro);
    t.after(session.cleanup);
    return session;
  };
  const impl=await open(request,false);
  const call=async(session,name,args={})=>(await session.repository.tools.find(x=>x.name===name).execute(name,args)).details;
  assert.equal((await call(impl,'run_tests')).passed,false);
  await assert.rejects(impl.submit(),/verified/);
  const path='code.mjs';
  const {revision}=await call(impl,'read_file',{path});
  assert.ok((await call(impl,'write_file',{path,text:'export default 1',expectedRevision:revision})).ok);
  assert.ok((await call(impl,'run_tests')).passed);
  const {refs}=await impl.submit();
  impl.cleanup();
  const report=JSON.parse(refs.test_run);
  assert.equal(report.candidate,refs.candidate);
  assert.equal(report.status,0);
  assert.match(report.stdout,/passed/);
  assert.equal(git('rev-parse',refs.candidate+'^'),head);
  assert.equal(git('diff','--name-only',head,refs.candidate),path);
  for(const visit of ['test','review']){
    const r={...request,visit,refs,delivery_check:{kind:'git_commit',test_run:{candidate:refs.candidate}}};
    await assert.rejects(open(r,false));
    await assert.rejects(open({...r,refs:{candidate:head}},true));
    const check=await open(r,true);
    assert.ok(!check.repository.tools.some(x=>/edit|replace|write/.test(x.name)));
    assert.ok((await call(check,'run_tests')).passed);
  }
  assert.equal(git('rev-parse','HEAD'),head);
  assert.equal(fs.readFileSync(join(root,path),'utf8'),'operator data');
  assert.equal(git('diff','--cached','--name-only'),'');
});
