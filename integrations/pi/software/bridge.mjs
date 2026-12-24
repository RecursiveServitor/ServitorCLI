// Explicit opt-in for standalone Git experiments. The agent never invokes Git.
import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import {dirname,join} from 'node:path';
import {tmpdir} from 'node:os';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
import {repositoryTools} from '../repository.mjs';

export async function openDelivery(spec,request,readOnly){
  assert(spec.softwareDelivery===true&&!spec.managedTask);
  const {visit,refs,initial_refs:initial}=request;
  const implement=visit==='implement';
  assert(implement||['test','review'].includes(visit));
  assert.equal(readOnly,!implement);
  assert(initial?.spec&&initial.spec_body);
  const root=spec.root;
  const git=(args,options={})=>execFileSync('git',args,{cwd:root,encoding:'utf8',...options});
  const rev=(name)=>git(['rev-parse','--verify',name]).trim();
  const head=rev('HEAD');
  const base=refs.candidate??head;
  assert.match(base,/^[a-f0-9]{40,64}$/);
  assert.equal(rev(base+'^{commit}'),base);
  git(['merge-base','--is-ancestor',head,base]);
  if(base!==head)assert(git(['for-each-ref','--points-at',base,'--format=%(refname)','refs/heads/servitor-verda/']).trim());
  if(!implement){
    assert.equal(request.delivery_check?.kind,'git_commit');
    assert.equal(request.delivery_check.test_run?.candidate,base);
    assert.equal(refs.candidate,base);
  }
  const tmp=fs.mkdtempSync(join(tmpdir(),'verda-delivery-'));
  const cleanup=()=>fs.rmSync(tmp,{recursive:true,force:true});
  const work=join(tmp,'files');
  const modes=new Map();
  function extract(commit,dir){
    for(const path of Object.keys(spec.files)){
      const record=git(['ls-tree',commit,'--',path]);
      const match=/^(100644|100755) blob ([a-f0-9]+)\t/.exec(record);
      if(!match)throw Error('Expected tracked regular file: '+path);
      modes.set(path,match[1]);
      const data=git(['cat-file','blob',match[2]],{encoding:null,maxBuffer:131072});
      fs.mkdirSync(dirname(join(dir,path)),{recursive:true});
      fs.writeFileSync(join(dir,path),data,{flag:'wx',mode:0o600});
    }
  }
  try{
    extract(base,work);
    const repository=await repositoryTools({...spec,root:work},{readOnly});
    async function submit(){
      if(!implement||!await repository.verified())throw Error('Expected verified implementation');
      const snapshot=await repository.snapshot();
      assert.equal(snapshot.digest,repository.receipt.snapshot);
      const index=(args)=>git(args,{env:{...process.env,GIT_INDEX_FILE:join(tmp,'index')}});
      index(['read-tree',base]);
      for(const {path,text} of snapshot.items){
        if(spec.files[path]!=='write')continue;
        const blob=git(['hash-object','-w','--stdin'],{input:text}).trim();
        index(['update-index','--cacheinfo',modes.get(path),blob,path]);
      }
      const tree=index(['write-tree']).trim();
      const candidate=git(['commit-tree',tree,'-p',base,'-m','Implement approved software delivery']).trim();
      const replay=join(tmp,'replay');
      extract(candidate,replay);
      const checker=await repositoryTools({...spec,root:replay},{readOnly:true});
      const {details}=await checker.tools.find(t=>t.name==='run_tests').execute('commit-check',{});
      assert(details.passed&&details.snapshot===snapshot.digest);
      assert.equal(rev('HEAD'),head);
      git(['update-ref','refs/heads/servitor-verda/'+randomUUID(),candidate,'0'.repeat(candidate.length)]);
      const test_run=JSON.stringify({candidate,command:'node '+spec.test,status:details.exit,
        stdout:details.stdout,stderr:details.stderr,snapshot:details.snapshot,scope:Object.keys(spec.files)});
      return {outcome:'submitted',refs:{candidate,test_run}};
    }
    return {repository,cleanup,submit,implement,base};
  }catch(error){cleanup();throw error}
}
