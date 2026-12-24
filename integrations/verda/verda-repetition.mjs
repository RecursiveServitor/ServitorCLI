import {createHash} from 'node:crypto';

// Keep only fingerprints outside the rolling context. Ignore generated call
// IDs and capture filenames, but retain arguments, exit codes and output.
function fingerprint(messages) {
  const end=messages.length;
  let start=end;
  while(start && messages[start-1].role==='tool') start--;
  const turn=messages[start-1];
  if(start===end || turn?.role!=='assistant' || turn.tool_calls?.length!==end-start) return;
  const results=new Map(messages.slice(start).map(m=>[m.tool_call_id,m.content]));
  const batch=[];
  for(const {id,function:fn} of turn.tool_calls){
    if(!results.has(id))return;
    const output=results.get(id).replace(/(\[full output in [^\]\n]*\/tool-logs\/)[a-f0-9-]{36}(\.(?:out|err)\])/g,'$1capture$2');
    batch.push([fn.name,fn.arguments,output]);
  }
  return createHash('sha256').update(JSON.stringify(batch)).digest('hex');
}

export function repetitionGuard(){
  const recent=[];
  let warned=0;
  return messages=>{
    const key=fingerprint(messages);
    if(!key){recent.length=0;warned=0;return;}
    recent.push(key);
    if(recent.length>32)recent.shift();
    if(warned){
      if(key!==recent.at(-1-warned)){warned=0;recent.splice(0,recent.length-1);return;}
      if(recent.length===4*warned)return 'exhausted';
      return;
    }
    for(let n=1;n<=8 && 3*n<=recent.length;n++){
      if(recent.slice(-2*n).every((x,i)=>x===recent.at(i-3*n))){
        warned=n;
        recent.splice(0,recent.length-3*n);
        return 'warning';
      }
    }
  };
}

export const strategyWarning='You repeated the same tool sequence three times with identical results. Stop repeating it. Change strategy now or give the best supported final response under the contract. For missing paths inspect the tracked tree and follow the registry at the pinned revision instead of guessing filenames. Another identical cycle will end this attempt for escalation.';
