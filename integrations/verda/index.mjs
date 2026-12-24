import fs from 'node:fs/promises';
import {join,dirname} from 'node:path';
import {randomUUID} from 'node:crypto';
import {initialize} from './verda-request.mjs';
import {stateDirectory,readVerdaKey,meteredTransport} from './verda-transport.mjs';
import metadata from './package.json' with {type:'json'};

export const version=metadata.version;
export * from './verda-request.mjs';
export * from './verda-transport.mjs';
export * from './verda-repetition.mjs';
export * from './verda-context.mjs';

// Each authorization has its own durable meter. Admission shares the operator window.
// The caller owns prompts, timeouts, tool permissions and subsequent workflow steps.
export async function openRun({id,budget,reported=0,attempt=randomUUID(),usage,effort,structured=true}) {
  if(!/^[a-f0-9-]{36}$/.test(id))throw Error('Invalid Verda authorization');
  if(!Number.isSafeInteger(reported)||reported<0)throw Error('Invalid Run accounting');
  if(!Number.isSafeInteger(budget)||budget<=0)throw Error('Invalid Run ceiling');
  const dir=join(stateDirectory,'runs');
  await fs.mkdir(dir,{recursive:true,mode:0o700});
  const ledger=join(dir,id+'.sqlite');
  try {
    initialize(ledger,{budget,expires:Number.MAX_SAFE_INTEGER,maxCalls:Number.MAX_SAFE_INTEGER});
  } catch(e) {if(e.code!=='EEXIST')throw e;}
  const run={structured,budget,reported,attempt,window:join(dir,'rate-window.sqlite')};
  const totals={input_tokens:0,output_tokens:0,cost_ceiling_microusd:0};
  const units=Object.keys(totals);
  let cacheKnown=true;
  const clear=async()=>{if(usage)await fs.rm(usage,{force:true});};
  async function writeUsage(){
    if(!usage)return;
    const tmp=join(dirname(usage),'.usage-'+randomUUID());
    await fs.writeFile(tmp,JSON.stringify(totals),{flag:'wx',mode:0o600});
    await fs.rename(tmp,usage);
  }
  // A refusal before the first send is known zero usage.
  await writeUsage();
  const transport=meteredTransport({key:readVerdaKey(),ledger,run,effort,beforeSend:clear,onUnknown:clear,
    onRepetition:async state=>{
      if(state==='warning')totals.repetition_warnings=(totals.repetition_warnings??0)+1;
      else totals.repetition_exhausted=1;
      await writeUsage();
    },
    onUsage:async counters=>{
      for(const key of units)totals[key]+=counters[key];
      if(counters.cached_input_tokens===undefined)cacheKnown=false;
      if(cacheKnown)totals.cached_input_tokens=(totals.cached_input_tokens??0)+counters.cached_input_tokens;
      else delete totals.cached_input_tokens;
      await writeUsage();
    }});
  return {transport,ledger,run,totals};
}
