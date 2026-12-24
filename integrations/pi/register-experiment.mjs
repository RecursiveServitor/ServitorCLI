// Operator-only setup for a fresh, disposable checkout. No inference or renewal.
import fs from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readManifest } from './repository.mjs';

process.umask(0o077);
const [id,input,...extra]=process.argv.slice(2);
if(!id||!input||extra.length||!/^[a-z0-9][a-z0-9-]{0,63}$/.test(id))
  throw Error('Usage: node register-experiment.mjs ID /path/to/operator-manifest.json (from disposable Git checkout)');
const root=await fs.realpath(process.cwd());
const spec=JSON.parse(await fs.readFile(resolve(input),'utf8'));
if(spec.root!==root)throw Error('Manifest root must equal the current checkout');
const state=join(homedir(),'.local/state/servitor/verda/experiments');
await fs.mkdir(state,{recursive:true,mode:0o700});
const manifest=join(state,id+'.json');
const config=join(root,'.servitor');
const adapter=join(dirname(fileURLToPath(import.meta.url)),'../../providers/verda');
const shellQuote=s=>"'"+s.replaceAll("'","'\"'\"'")+"'";
const created=[];
async function exclusive(file,contents,mode=0o600){
  await fs.writeFile(file,contents,{flag:'wx',mode});created.push(file);
}
try {
  await exclusive(manifest,JSON.stringify(spec,null,2)+'\n');
  await readManifest(manifest,{registration:true});
  await fs.mkdir(config,{mode:0o700});created.push(config);
  const providers=join(config,'providers');
  await fs.mkdir(providers,{mode:0o700});created.push(providers);
  await exclusive(join(providers,'verda'),'#!/bin/sh\nexec '+shellQuote(adapter)+' --experiment '+id+'\n',0o700);
  await exclusive(join(config,'resources.json'),JSON.stringify({
    version:1,providers:{verda:'verda-experiments'},
    resources:{'verda-experiments':{max_parallel:1,max_attempts:10}},
    reports:{verda:['input_tokens','output_tokens','cost_ceiling_microusd']}
  },null,2)+'\n');
  console.log(JSON.stringify({id,root,manifest,provider:join(providers,'verda')},null,2));
} catch(e) {
  // Remove only entries created by this invocation, in reverse order.
  for(const entry of created.reverse()){
    const st=await fs.lstat(entry).catch(()=>null);
    if(st)await (st.isDirectory()?fs.rmdir(entry):fs.unlink(entry)).catch(()=>{});
  }
  throw e;
}
