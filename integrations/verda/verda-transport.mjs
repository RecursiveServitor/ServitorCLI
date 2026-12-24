import {repetitionGuard,strategyWarning} from './verda-repetition.mjs';
import {compactReads} from './verda-context.mjs';
import { readFileSync, lstatSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { MODEL, ENDPOINT, GENERAL_OUTPUT, MAX_OUTPUT, TIMEOUT_MS, REASONING_OUTPUT, REASONING_TIMEOUT, ceiling, INPUT_BOUND, admit, reserve, settle } from './verda-request.mjs';

export const stateDirectory = join(homedir(), '.local/state/servitor/verda');
export const qualificationLedger = join(stateDirectory, 'qualification-lease.sqlite');
export function readVerdaKey() {
  const file=join(homedir(),'.config/servitor/secrets/verda.key');
  const st=lstatSync(file);
  if (!st.isFile() || st.uid!==process.getuid() || (st.mode&0o077)!==0)
    throw new Error('Key must be a private operator-owned regular file');
  const key=readFileSync(file,'utf8').trim();
  if (!/^[A-Za-z0-9._~+/-]+$/.test(key)) throw new Error('Unexpected key format');
  return key;
}

// The only live inference entry point in this integration. Pi never receives the key.
// All requests use this fixed model, endpoint, output cap and reservation policy.
export function meteredTransport({ledger=qualificationLedger, key, run, effort='none', onOmit, onRepetition=async()=>{}, beforeSend=async()=>{}, onUsage=async()=>{}, onUnknown=async()=>{}, fetchImpl=fetch}) {
  if (typeof key!=='string' || !key) throw new Error('Missing inference credential');
  if(!['none','low','high','max'].includes(effort))throw Error('Invalid Verda reasoning effort');
  // One transport per run. Preserve provider tool messages only in memory.
  const limit=effort==='none'?MAX_OUTPUT:run?.structured?GENERAL_OUTPUT:REASONING_OUTPUT;
  const history=new Map();
  let detect=run && repetitionGuard();
  let spent=0;
  const send=async ({messages,tools=[],json=false,signal}) => {
    const repetition=detect?.(messages);
    if(repetition){
      await onRepetition(repetition);
      if(repetition==='exhausted')throw Error('Repeated tool cycle after strategy warning');
    }
    const turns=messages.map(m=>history.get(m.tool_calls?.[0]?.id)??m);
    const payload={model:MODEL,messages:!run&&tools.length?compactReads(turns,undefined,onOmit):turns,max_tokens:limit,reasoning_effort:effort,temperature:0,stream:false};
    if (tools.length) payload.tools=tools;
    if (json) payload.response_format={type:'json_object'};
    if(repetition==='warning')payload.messages.push({role:'user',content:strategyWarning});
    const body=JSON.stringify(payload);
    if (!run && Buffer.byteLength(body)>1048576) throw new Error('Request exceeds 1 MiB');
    signal?.throwIfAborted();
    if(!run&&spent+ceiling(INPUT_BOUND,limit)>1000000)throw Error('Run cost reservation exceeds USD 1');
    // UTF-8 bytes plus template headroom, independent of the output cap.
    const options=run&&{...run,input:Buffer.byteLength(body)+4096+64*payload.messages.length};
    // The provider window bounds even a multi-megabyte UTF-8 prompt.
    if(run?.structured)options.input=Math.min(INPUT_BOUND,options.input);
    const id=run?await admit(ledger,limit,options,{signal}):reserve(ledger,Date.now(),limit);
    await beforeSend();
    let response,result;
    try {
      const timeout=AbortSignal.timeout(effort==='none'?TIMEOUT_MS:REASONING_TIMEOUT);
      response=await fetchImpl(ENDPOINT,{method:'POST',redirect:'error',
        headers:{Authorization:'Bearer '+key,'Content-Type':'application/json'},
        body,signal:signal?AbortSignal.any([signal,timeout]):timeout});
      result=await response.json();
    } catch {
      settle(ledger,id,null,options);
      await onUnknown();
      throw new Error('Verda request failed; reservation retained, no automatic retry');
    }
    const settlement=settle(ledger,id,result?.usage,options);
    if (!settlement) {
      await onUnknown();
      throw new Error('Missing usage; reservation retained, further calls blocked');
    }
    spent+=settlement.counters.cost_ceiling_microusd;
    await onUsage(settlement.counters);
    if (settlement.overrun) throw new Error('Provider exceeded reserved token bounds');
    if (!response.ok) throw new Error('Verda returned HTTP '+response.status);
    const msg=result?.choices?.[0]?.message;
    if(effort!=='none'&&msg?.tool_calls?.length&&typeof msg.reasoning_content==='string'){
      history.set(msg.tool_calls[0].id,{...msg});
    }
    if(msg)delete msg.reasoning_content;
    return {result,counters:settlement.counters,warning:repetition==='warning'?strategyWarning:undefined};
  };
  send.resetContext=()=>{history.clear();detect=run && repetitionGuard();};
  return send;
}
