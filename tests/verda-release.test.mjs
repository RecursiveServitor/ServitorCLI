import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,cpSync,writeFileSync,rmSync,chmodSync,symlinkSync,mkdirSync,unlinkSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {spawnSync} from 'node:child_process';
import metadata from '../integrations/verda/package.json' with {type:'json'};

test('Verda release is idempotent and both consumers resolve the same module',t=>{
  const home=mkdtempSync(join(tmpdir(),'verda-install-'));
  const dest=join(home,'.local/share/servitor/providers/verda',metadata.version);
  t.after(()=>{
    chmodSync(dest,0o700);
    rmSync(home,{force:true,recursive:true});
  });
  const exec=(...args)=>spawnSync(process.execPath,args,{cwd:home,env:{HOME:home},encoding:'utf8'});
  const check=(...args)=>{
    const r=exec(...args);
    assert.equal(r.status,0,r.stderr);
    return r.stdout.trim();
  };
  for(const name of ['integrations/install-verda.mjs','integrations/verda','lib/verda-core.mjs'])
    cpSync(new URL('../'+name,import.meta.url),join(home,name),{recursive:true});
  const install='integrations/install-verda.mjs';
  assert.equal(check(install),dest);
  assert.equal(check(install),dest);
  const link=join(home,'integrations/verda-installed');
  symlinkSync(dest,link);
  const probe="import {provider} from './lib/verda-core.mjs';import assert from 'node:assert/strict';assert.equal(provider,await import(process.argv[1]+'/index.mjs'));";
  check('--input-type=module','-e',probe,dest);
  writeFileSync(join(home,'integrations/verda/index.mjs'),'throw Error("modified")');
  assert.match(exec(install).stderr,/release differs/);
  check('--input-type=module','-e',probe,dest);
  unlinkSync(link);
  symlinkSync(join(home,'missing'),link);
  assert.match(exec('lib/verda-core.mjs').stderr,/ERR_MODULE_NOT_FOUND/);
  mkdirSync(join(home,'missing'));
  writeFileSync(join(home,'missing/index.mjs'),'export const version="0.0.0";');
  assert.match(exec('lib/verda-core.mjs').stderr,/version mismatch/);
});
