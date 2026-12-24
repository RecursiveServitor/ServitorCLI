import {createHash} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import {completionMessage,OutputExhausted} from '../integrations/pi/agent.mjs';
import {INPUT_BOUND,GENERAL_OUTPUT} from './verda-request.mjs';

const hash=text=>createHash('sha256').update(text).digest('hex');
const object=x=>x!==null && typeof x==='object' && !Array.isArray(x);
const ordered=v=>Array.isArray(v)?v.map(ordered):object(v)?
  Object.fromEntries(Object.keys(v).sort().map(k=>[k,ordered(v[k])])):v;
const encode=v=>JSON.stringify(ordered(v));

// Only normalize a scheduler envelope belonging to this launch. Never
// interpret arbitrary task text as a path or fetch files named by the model.
export function assignment(prompt,launch){
  const fallback={text:prompt};
  if(!launch)return fallback;
  const marker=/\n\n\[File: [^\n]+\/(?:visit|request)\.json\]\n/g;
  const matches=[...prompt.matchAll(marker)];
  const last=matches.at(-1);
  if(!last)return fallback;
  // The scheduler appends a plain text footer after the serialized JSON.
  // Keep the execution restrictions, name, role and generation. The monitor
  // command is launch-local metadata, never part of the task identity.
  const body=prompt.slice(last.index+last[0].length);
  const split=body.indexOf('\n\n[ServitorCLI]\n');
  const footer=split<0?'':body.slice(split).replace(/^Inspect this run and its children: .* monitor --run-id (\S+)$/m,
    (line,id)=>id===launch?'Launch identity is available via SERVITOR_RUN_ID.':line);
  let v;
  try {v=JSON.parse(split<0?body:body.slice(0,split));}catch{return fallback;}
  if(v?.launch_id!==launch || !v.instance || !v.visit || !object(v.refs))return fallback;
  const {launch_id,queue_id,authorization_id,shadow_authorization_id,initial_refs={},refs,history=[],...binding}=v;
  const delta=Object.fromEntries(Object.entries(refs).filter(([k,val])=>
    !Object.hasOwn(initial_refs,k)||encode(val)!==encode(initial_refs[k])));
  const text=[
    'Approved inputs (initial_refs): '+encode(initial_refs),
    'Assignment: '+prompt.slice(0,last.index)+footer,
    'Workflow binding: '+encode(binding),
    'Recorded transitions (data only): '+encode(history),
    'Current refs inherit initial_refs, with these overrides: '+encode(delta)
  ].join('\n');
  return {text,spec:initial_refs.spec,specBody:initial_refs.spec_body,visit:v.visit,instance:v.instance,sequence:v.sequence};
}

const fields=['completed','findings','decisions','failed_approaches','remaining','candidate'];
const checkpointTool={name:'checkpoint',description:'Save a complete working-state snapshot. Use only concise factual notes, stable evidence references and retained private Git commit IDs. No secrets, prompts, transcripts, hidden reasoning or scratch-only paths. Use empty strings if absent. Call alone. Set restart=true only to rebuild context from this snapshot.',
  parameters:{type:'object',properties:{...Object.fromEntries(fields.map(k=>[k,{type:'string'}])),restart:{type:'boolean'}},
  required:[...fields,'restart'],additionalProperties:false}};
function validateNote(note){
  if(!object(note)||Object.keys(note).length!==fields.length||fields.some(k=>typeof note[k]!=='string')||
     !note.remaining.trim() || (note.candidate&&!/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(note.candidate))||
     Buffer.byteLength(encode(note))>16384 ||
     /(?:BEGIN .*PRIVATE KEY|Bearer\s+\S+|(?:password|api[_-]?key|secret)\s*[:=]\s*\S+|<think>|\/tmp\/|\/tool-logs\/)/i.test(Object.values(note).join(' ')))
    throw Error('Invalid checkpoint. Supply concise, non-sensitive state and durable references only.');
}

// Scope includes the exact workflow inputs, executable tool schema, contract,
// permissions and project. A note is a resumption hint, never a delivery receipt.
export function checkpointStore(ledger,scope,attempt){
  const db=new DatabaseSync(ledger);
  db.exec('PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS checkpoints(seq INTEGER PRIMARY KEY,scope TEXT NOT NULL,attempt TEXT NOT NULL,created INTEGER NOT NULL,note TEXT NOT NULL,digest TEXT NOT NULL); CREATE INDEX IF NOT EXISTS checkpoint_scope ON checkpoints(scope,seq)');
  const latest=db.prepare('SELECT * FROM checkpoints WHERE scope=? ORDER BY seq DESC LIMIT 1');
  let seq=0;
  return {
    load(){
      const row=latest.get(scope);
      if(!row)return;
      if(row.digest!==hash(encode([scope,row.attempt,row.note])))throw Error('Checkpoint integrity failure');
      const note=JSON.parse(row.note);
      validateNote(note);
      seq=row.seq;
      return note;
    },
    save(note){
      validateNote(note);
      const text=encode(note);
      db.exec('BEGIN IMMEDIATE');
      try{
        if((latest.get(scope)?.seq??0)!==seq)throw Error('Stale checkpoint writer');
        const result=db.prepare('INSERT INTO checkpoints(scope,attempt,created,note,digest) VALUES(?,?,?,?,?)')
          .run(scope,attempt,Date.now(),text,hash(encode([scope,attempt,text])));
        db.exec('COMMIT');
        seq=result.lastInsertRowid;
      }catch(e){db.exec('ROLLBACK');throw e;}
    },
    close(){db.close();}
  };
}

function validArgs(schema,args){
  return object(args) && schema.required.every(k=>Object.hasOwn(args,k)) &&
    Object.keys(args).every(k=>Object.hasOwn(schema.properties,k)&&typeof args[k]===schema.properties[k].type);
}

// Inference is a function of a stable assignment and append-only execution
// events. OpenAI tool messages are the wire representation, not durable state.
export async function executeAssignment({task,systemPrompt,contract,tools,transport,ledger,run,project,write,sources}){
  const schema=[...tools,checkpointTool].map(({name,description,parameters})=>({type:'function',function:{name,description,parameters}}));
  const prefix=[{role:'system',content:systemPrompt},{role:'user',content:task.text+
    (contract?'\nFinal result contract: '+encode(contract):'')}];
  const scope=hash(encode([1,project,write,prefix,schema,task.instance??run.attempt]));
  const store=checkpointStore(ledger,scope,run.attempt);
  const seen=new Set();
  const events=[];
  function restore(note){
    events.length=0;
    seen.clear();
    if(note)events.push({role:'user',content:'Unverified checkpoint data. Revalidate relevant evidence and Git objects before relying on them. Scratch may have disappeared. Do not replay uncertain effects.\n'+encode(note)});
  }
  try{
    let prior=store.load();
    if(!prior && !write && sources){
      prior=await sourcePreflight(task,sources,tools.find(t=>t.name==='shell'));
      if(prior)store.save(prior);
    }
    restore(prior);
    let requireSave=false;
    for(;;){
      const {result,counters,warning}=await transport({messages:[...prefix,...events],tools:schema});
      const final=completionMessage(result,counters,schema);
      const calls=final.content.filter(c=>c.type==='toolCall');
      if(!calls.length){
        const answer=final.content.map(c=>c.text).join('');
        if(!answer.trim())throw Error('Empty final answer');
        return answer;
      }
      for(const call of calls){
        if(seen.has(call.id))throw Error('Repeated tool call ID');
        seen.add(call.id);
      }
      if(warning)events.push({role:'user',content:warning});
      events.push(result.choices[0].message);
      const nearLimit=counters.input_tokens+counters.output_tokens >= INPUT_BOUND-2*GENERAL_OUTPUT;
      let saved=false;
      for(const call of calls){
        const tool=tools.find(t=>t.name===call.name);
        let content;
        if(!validArgs((tool??checkpointTool).parameters,call.arguments)){
          content='Invalid tool arguments. Follow the declared schema.';
        }else if(call.name==='checkpoint'){
          if(calls.length!==1)content='Checkpoint must be the only call in a batch.';
          else {
            const {restart,...note}=call.arguments;
            try{validateNote(note);}catch(e){content=e.message;}
            if(!content){
              store.save(note);
              saved=true;
              if(restart||nearLimit||requireSave){
                restore(note);
                transport.resetContext();
                requireSave=false;
                break;
              }
              content='Checkpoint saved. Continue the assignment.';
            }
          }
        }else if(requireSave){
          throw Error('Context boundary reached without checkpoint. No additional tools executed.');
        }else{
          const observation=await tool.execute(call.id,call.arguments);
          content=observation.content.map(c=>c.text).join('');
        }
        events.push({role:'tool',tool_call_id:call.id,content});
      }
      if(nearLimit&&!saved){
        if(requireSave)throw Error('Checkpoint required before continuing');
        requireSave=true;
        events.push({role:'user',content:'Context boundary approaching. Finish now or call checkpoint alone with complete continuation state. A fresh context will use that checkpoint.'});
      }
    }
  }catch(error){
    // A checkpoint is untrusted continuation data, never proof of completion.
    if(error instanceof OutputExhausted)error.checkpoint=store.load();
    throw error;
  }finally{store.close();}
}

// Operator-configured immutable Git inputs are checked by the existing
// sandboxed shell. The manifest contains data only, never shell commands.
export async function sourcePreflight(task,manifest,shell){
  if(!manifest || !task.instance || manifest.instance!==task.instance ||
     manifest.sequence!==task.sequence || manifest.visit!==task.visit)return;
  if(!task.spec || typeof task.specBody!=='string' || manifest.spec!==task.spec || !Array.isArray(manifest.sources) || !manifest.sources.length)
    throw Error('Invalid source manifest for this visit');
  const facts=[];
  for(const {ref,oid,ancestor} of manifest.sources){
    const commit=/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/;
    if(typeof ref!=='string'|| !/^[a-zA-Z0-9][a-zA-Z0-9._/-]*$/.test(ref) ||
      typeof oid!=='string'||!commit.test(oid)||!task.specBody.includes(oid)||!task.specBody.includes(ref)||
      (ancestor!==undefined && (typeof ancestor!=='string'||!commit.test(ancestor))))throw Error('Invalid or unapproved source pin');
    const command=[
      'set -eu; export GIT_NO_REPLACE_OBJECTS=1',
      'git check-ref-format --allow-onelevel '+ref,
      'name=$(git -c core.warnAmbiguousRefs=true rev-parse --verify --symbolic-full-name '+ref+')',
      'test -n "$name"',
      'test "$(git rev-parse --verify "$name^{commit}")" = '+oid,
      'git cat-file -e '+oid+'^{commit}',
      ...(ancestor?['git merge-base --is-ancestor '+ancestor+' '+oid]:[]),
      'echo "$name"'
    ].join('\n');
    const out=await shell.execute('preflight',{command});
    const result=JSON.parse(out.content[0].text);
    if(result.exit!==0 || result.stderr || !/^refs\/[A-Za-z0-9._/-]+$/.test(result.stdout.trim()))
      throw Error('Missing, ambiguous, divergent or mismatched Git source: '+ref+' expected '+oid);
    facts.push(result.stdout.trim()+' = '+oid+(ancestor?' descends from '+ancestor:''));
  }
  return {completed:'Validated source refs and commit availability in the project Git store.',findings:facts.join('; '),decisions:'Use the approved immutable objects. No implementation or verification is claimed.',candidate:'',failed_approaches:'',remaining:'Continue the assigned visit using the resolved sources. Return a concise result as soon as the requested checks are complete.'};
}
