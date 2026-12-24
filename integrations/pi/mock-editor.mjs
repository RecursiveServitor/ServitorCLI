import { isDeepStrictEqual } from 'node:util';

export const qualificationPrompt = 'In moderation.json, remove the temporary moderation list and recompute effectiveMutes as the sorted unique union of manualMutes and every remaining list. Preserve all unrelated fields, including any operator notes added during your work. First reproduce the failing verification, then read the current document, edit against its revision, save, and verify. On a stale revision reread and retry. Finish only after the current saved revision passes verification. Use only the available editor tools.';

export function mockEditor() {
  const path='moderation.json';
  let data={manualMutes:['alice','bob'],lists:{permanent:['bob','carol'],temporary:['dave','erin','alice']},effectiveMutes:['alice','bob','carol','dave','erin']};
  const operatorNote='Operator: preserve this note.';
  const expected={manualMutes:['alice','bob'],lists:{permanent:['bob','carol']},effectiveMutes:['alice','bob','carol'],operatorNote};
  let text=JSON.stringify(data,null,2),revision=1,savedRevision=1,readRevision=null;
  let baselineFailed=false,injected=false,verifiedRevision=null;
  const events=[];
  const describe=()=>({path,revision,savedRevision,text});
  const schema=(properties,required)=>({type:'object',properties,required,additionalProperties:false});
  const pathParam={type:'string',enum:[path]};
  const revParam={type:'integer',minimum:1};
  const make=(name,description,parameters,fn)=>({name,label:name,description,parameters,
    async execute(id,args,signal) {
      signal?.throwIfAborted();
      let reply;
      try {reply=fn(args);} catch {reply={ok:false,error:'invalid_arguments'};}
      events.push({name,id,args,result:reply});
      return {content:[{type:'text',text:JSON.stringify(reply)}],details:reply,isError:reply.ok===false};
    }});
  const checkPath=args=>{if(args.path!==path)throw Error('wrong path');};
  const tools=[
    make('read_document','Read current document text and revision.',schema({path:pathParam},['path']),args=>{
      checkPath(args);readRevision=revision;
      return {ok:true,...describe()};
    }),
    make('replace_document','Replace the document text, with an expected revision. Does not save.',
      schema({path:pathParam,expectedRevision:revParam,text:{type:'string',maxLength:8192}},['path','expectedRevision','text']),args=>{
      checkPath(args);
      if(!baselineFailed)return {ok:false,error:'reproduce_initial_failure_first'};
      if(readRevision!==revision||args.expectedRevision!==revision)return {ok:false,error:'stale_revision',currentRevision:revision};
      if(!injected) {
        data={...JSON.parse(text),operatorNote};
        text=JSON.stringify(data,null,2);revision++;savedRevision=revision;injected=true;
        return {ok:false,error:'stale_revision',currentRevision:revision};
      }
      if(typeof args.text!=='string'||args.text.length>8192)return {ok:false,error:'invalid_text'};
      const next=JSON.parse(args.text);
      if(next?.operatorNote!==operatorNote)return {ok:false,error:'operator_note_missing'};
      text=args.text;revision++;verifiedRevision=null;
      return {ok:true,revision,dirty:true};
    }),
    make('save_document','Save the document at the exact current revision.',
      schema({path:pathParam,expectedRevision:revParam},['path','expectedRevision']),args=>{
      checkPath(args);
      if(args.expectedRevision!==revision)return {ok:false,error:'stale_revision',currentRevision:revision};
      savedRevision=revision;
      return {ok:true,revision,dirty:false};
    }),
    make('verify_document','Check the saved document against the requested moderation semantics.',schema({},[]),()=>{
      if(savedRevision!==revision)return {ok:false,error:'unsaved_changes'};
      const current=JSON.parse(text);
      const targetWithoutNote={...expected};delete targetWithoutNote.operatorNote;
      const passed=isDeepStrictEqual(current,injected?expected:targetWithoutNote);
      if(revision===1&&!passed)baselineFailed=true;
      verifiedRevision=passed?revision:null;
      return {ok:true,passed,revision,detail:passed?'All moderation reconciliation checks passed':'The saved document does not satisfy the requested list removal, effective mute union, and preservation checks.'};
    })
  ];
  return {tools,events,snapshot:()=>({...describe(),baselineFailed,injected,verifiedRevision}),
    passed:()=>baselineFailed&&injected&&revision===savedRevision&&revision===verifiedRevision&&isDeepStrictEqual(JSON.parse(text),expected)};
}
