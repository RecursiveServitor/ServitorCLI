import fs from 'node:fs/promises';
import { constants } from 'node:fs';
import { createHash, randomUUID } from 'node:crypto';
import { join, dirname, resolve, isAbsolute, relative } from 'node:path';
import { tmpdir } from 'node:os';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
const runFile=promisify(execFile);
const sandbox=fileURLToPath(new URL('./sandbox-node.sh',import.meta.url));
const MAX_FILE=131072, MAX_FILES=100, MAX_SNAPSHOT=1048576;
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const validPath=p=>typeof p==='string' && p.length>0 && p.length<240 && !isAbsolute(p) &&
  p.split('/').every(s=>/^[A-Za-z0-9_][A-Za-z0-9_.-]*$/.test(s) && s!=='..' &&
    !/(^|[_.-])(secrets?|credentials?|tokens?|passwords?|api.?keys?)([_.-]|$)/i.test(s));
const object=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
const textDecoder=new TextDecoder('utf-8',{fatal:true,ignoreBOM:true});
export async function readManifest(file,{registration=false}={}) {
  const stat=await fs.lstat(file);
  if(!stat.isFile()||stat.uid!==process.getuid()||(stat.mode&0o077)!==0||stat.size>65536)
    throw Error('Experiment manifest must be a private operator-owned file');
  const spec=JSON.parse(await fs.readFile(file,'utf8'));
  if(!object(spec)||('reasoning_effort' in spec&&!['none','low','high','max'].includes(spec.reasoning_effort))||typeof spec.root!=='string'||!isAbsolute(spec.root)||
      !object(spec.files)||Object.keys(spec.files).length===0||Object.keys(spec.files).length>MAX_FILES||
      Object.entries(spec.files).some(([p,v])=>!validPath(p)||!['read','write'].includes(v))||
      !validPath(spec.test)||spec.files[spec.test]!=='read'||!spec.test.endsWith('.mjs'))
    throw Error('Invalid experiment manifest');
  if('verificationProbes' in spec && (typeof spec.verificationProbes!=='boolean'||spec.softwareDelivery!==true||spec.managedTask))
    throw Error('Verification probes require standalone software delivery');
  if('probeFirst' in spec && (typeof spec.probeFirst!=='boolean'||spec.verificationProbes!==true))
    throw Error('Probe-first ordering requires verification probes');
  const root=await fs.realpath(spec.root);
  if(root!==spec.root||
      (await fs.lstat(root)).uid!==process.getuid())
    throw Error('Experiment must run in its exact operator-approved checkout');
  // No manifest or control-plane path inside the writable checkout.
  if(!relative(root,await fs.realpath(file)).startsWith('../'))
    throw Error('Experiment manifest must be outside the checkout');
  const git=await fs.lstat(join(root,'.git'));
  if(!git.isDirectory()||git.isSymbolicLink())throw Error('Use a disposable standalone Git checkout');
  const cwd=await fs.realpath(process.cwd());
  if('managedTask' in spec && (typeof spec.managedTask!=='string'||!spec.managedTask))throw Error('Invalid managed task');
  if(registration||!spec.managedTask){
    if(cwd!==root)throw Error('Experiment checkout mismatch');
    return {...spec,root};
  }
  const request=JSON.parse(await fs.readFile(process.env.SERVITOR_EXECUTOR_REQUEST,'utf8'));
  return {...spec,root:await managedRoot(root,cwd,spec.managedTask,request)};
}

export async function managedRoot(project,cwd,task,request){
  if(request.task!==task||request.cwd!==cwd||project===cwd||request.work?.id!==task)
    throw Error('Managed task mismatch');
  const marker=await fs.lstat(join(cwd,'.git'),{bigint:true});
  if(!marker.isFile()||(await fs.lstat(cwd)).uid!==process.getuid())throw Error('Invalid managed checkout');
  const stateFile=join(dirname(cwd),'state');
  const st=await fs.lstat(stateFile);
  if(!st.isFile()||st.uid!==process.getuid()||(st.mode&0o077)!==0)throw Error('Invalid workspace receipt');
  const receipt=JSON.parse(await fs.readFile(stateFile,'utf8'));
  const git=async(...args)=>(await runFile('git',['-C',cwd,...args])).stdout.trim();
  const admin=await git('rev-parse','--absolute-git-dir');
  if(receipt.task!==task||receipt.state!=='open'||receipt.identity!==[marker.dev,marker.ino,admin].join(':')||
      await git('rev-parse','--show-toplevel')!==cwd||
      await git('rev-parse','--path-format=absolute','--git-common-dir')!==join(project,'.git')||
      await git('rev-parse','--abbrev-ref','HEAD')!=='HEAD'||
      (await fs.readFile(join(admin,'gitdir'),'utf8')).trim()!==join(cwd,'.git'))
    throw Error('Managed workspace identity mismatch');
  return cwd;
}

export async function repositoryTools(spec,{readOnly=false}={}) {
  const {root,files,test}=spec;
  const events=[];
  const probes=readOnly&&spec.softwareDelivery===true&&spec.verificationProbes===true;
  let testReceipt=null,probeReceipt=null,probeCount=0;
  let awaitingProbe=probes&&spec.probeFirst===true;
  let callCount=0, best=null, repeats=0, stopped=false;
  const seen=new Set();
  // Track consecutive edits to one file. A single rollback remains valid.
  let editPath, lastRevision;
  const transitions=new Set();
  const readKeys=new Map();
  function forgetRead(id){
    const key=readKeys.get(id);
    if(key)seen.delete(key);
    readKeys.delete(id);
  }
  function track(name,args,result,id) {
    if(result.changed){
      if(editPath!==args.path||lastRevision!==args.expectedRevision)transitions.clear();
      editPath=args.path;
      lastRevision=result.revision;
      const edge=args.expectedRevision+'>'+result.revision;
      if(transitions.has(edge)){
        repeats++;
        result.guidance='Repeated revision transition. Stop cycling between previous edits. Test and try a different correction.';
        if(repeats>=3)stopped=true;
        return;
      }
      transitions.add(edge);
      seen.clear();
    }
    const key=JSON.stringify([name,args.path,args.search,args.offset,args.limit,result.revision,result.currentRevision,result.snapshot,result.probe,result.error,result.files]);
    if(name==='read_file'&&result.ok)readKeys.set(id,key);
    if(seen.has(key)||result.error==='unchanged_content'){
      repeats++;
      result.guidance='No progress. Change approach. Review the failing cases and submit a materially different edit or finish if verified.';
      if(repeats>=3)stopped=true;
    }else if(result.ok) {
      seen.add(key);
      if(result.changed||(name==='run_tests'&&result.passed))repeats=0;
    }else seen.add(key);
  }
  async function checkedPath(p,{missing=false}={}) {
    if(!validPath(p)||!Object.hasOwn(files,p))throw Error('Path is not in the experiment allowlist');
    const parts=p.split('/');
    let target=root;
    for(const part of parts.slice(0,-1)){
      target=join(target,part);
      const st=await fs.lstat(target);
      if(!st.isDirectory()||st.isSymbolicLink())throw Error('Unsafe parent directory');
    }
    target=join(target,parts.at(-1));
    let st;
    try{st=await fs.lstat(target);}catch(e){if(missing&&e.code==='ENOENT')return target;throw e;}
    if(!st.isFile()||st.isSymbolicLink()||st.nlink!==1||st.size>MAX_FILE)
      throw Error('Expected a bounded ordinary file (no links)');
    return target;
  }
  async function read(p,optional=false) {
    const target=await checkedPath(p,{missing:optional});
    let handle;
    try{
      handle=await fs.open(target,constants.O_RDONLY|constants.O_NOFOLLOW);
      const st=await handle.stat();
      if(!st.isFile()||st.nlink!==1||st.size>MAX_FILE)throw Error('Unsafe file');
      const bytes=await handle.readFile();
      if(bytes.length>MAX_FILE)throw Error('File exceeds size limit');
      return {path:p,revision:hash(bytes),text:textDecoder.decode(bytes)};
    }catch(e){if(optional&&e.code==='ENOENT')return null;throw e;}
    finally{await handle?.close();}
  }
  async function snapshot(){
    const items=[];let total=0;
    for(const p of Object.keys(files).sort()){
      const item=await read(p,files[p]==='write');
      if(!item)continue;
      total+=Buffer.byteLength(item.text);
      if(total>MAX_SNAPSHOT)throw Error('Snapshot exceeds size limit');
      items.push(item);
    }
    return {items,digest:hash(JSON.stringify(items.map(({path,revision})=>[path,revision])))};
  }
  const schema=(properties,required)=>({type:'object',properties,required,additionalProperties:false});
  const pathParam={type:'string',enum:Object.keys(files)};
  const make=(name,description,parameters,fn)=>({name,label:name,description,parameters,
    async execute(id,args,signal){
      signal?.throwIfAborted();
      if(stopped)throw Error('Repeated actions without progress');
      if(++callCount>50)throw Error('Tool call limit');
      let result;
      try{
        if(awaitingProbe && (name==='search_repository'||(['read_file','search_file'].includes(name)&&args.path!==test)))
          throw Error('Run an independent probe before inspecting implementation. The public test is '+test);
        result=await fn(args,signal);
      }catch(e){result={ok:false,error:String(e.message).slice(0,2000)};}
      track(name,args,result,id);
      events.push({name,id,args,result});
      return {content:[{type:'text',text:JSON.stringify(result)}],details:result,isError:!result.ok};
    }});
  const offset={type:'integer',minimum:1};
  function page(a,maximum){
    const {offset=1,limit=maximum}=a;
    if(!Number.isSafeInteger(offset)||offset<1||!Number.isSafeInteger(limit)||limit<1||limit>maximum)
      throw Error('Invalid offset or limit');
    return {start:offset-1,limit};
  }
  const tools=[
    make('list_files','List the operator-approved source and test paths. No other paths are accessible.',schema({},[]),async()=>{
      const entries=[];
      for(const path of Object.keys(files).sort()){
        const entry=await read(path,files[path]==='write');
        entries.push({path,access:readOnly?'read':files[path],revision:entry?.revision??null});
      }
      return {ok:true,files:entries};
    }),
    make('read_file','Read a source file with its full revision. Use 1-based line offset and limit. Files over 32 KiB default to 200 lines. Check totalLines.',schema({path:pathParam,offset,limit:{...offset,maximum:MAX_FILE}},['path']),async a=>{
      const item=await read(a.path,files[a.path]==='write');
      if(item&&Buffer.byteLength(item.text)>32768&&a.limit===undefined)a={...a,limit:200};
      if(item&&(a.offset!==undefined||a.limit!==undefined)){
        const {start,limit}=page(a,MAX_FILE);
        const lines=item.text.split(/(?<=\n)/);
        return {ok:true,...item,text:lines.slice(start,start+limit).join(''),offset:start+1,totalLines:lines.length};
      }
      return {ok:true,...(item??{path:a.path,revision:null,text:null})};
    })
  ];
  async function write(a){
    if(!Object.hasOwn(files,a.path)||files[a.path]!=='write')throw Error('File is read-only');
    if(typeof a.text!=='string'||Buffer.byteLength(a.text)>MAX_FILE)throw Error('Source exceeds size limit');
    const current=await read(a.path,true);
    if((current?.revision??null)!==a.expectedRevision)return {ok:false,error:'stale_revision',currentRevision:current?.revision??null};
    const revision=hash(Buffer.from(a.text));
    if(current?.revision===revision)return {ok:false,error:'unchanged_content',changed:false,revision};
    const target=await checkedPath(a.path,{missing:true});
    const temp=join(dirname(target),'.pi-write-'+randomUUID());
    try{
      await fs.writeFile(temp,a.text,{flag:'wx',mode:0o600});
      const latest=await read(a.path,true);
      if((latest?.revision??null)!==a.expectedRevision)return {ok:false,error:'stale_revision',currentRevision:latest?.revision??null};
      await fs.rename(temp,target);
    }finally{await fs.unlink(temp).catch(()=>{});}
    testReceipt=null;
    return {ok:true,path:a.path,changed:true,revision};
  }
  const literal={type:'string',minLength:1,maxLength:MAX_FILE};
  tools.push(make('search_repository','Find lines containing a case-sensitive literal across approved files. Page by 1-based match offset, up to 50 results. Use line numbers with read_file.',
    schema({search:{...literal,maxLength:512},offset,limit:{...offset,maximum:50}},['search']),async a=>{
      const {start,limit}=page(a,50);
      if(typeof a.search!=='string'||!a.search.length||a.search.length>512||a.search.includes('\n'))throw Error('Use a single-line literal');
      const {items,digest}=await snapshot();
      const matches=[];
      let count=0;
      for(const {path,text,revision} of items){
        const lines=text.split('\n');
        for(let i=0;i<lines.length;i++){
          const at=lines[i].indexOf(a.search);
          if(at<0||count++<start)continue;
          if(matches.length===limit)return {ok:true,snapshot:digest,matches,nextOffset:count};
          matches.push({path,revision,line:i+1,excerpt:lines[i].slice(Math.max(0,at-80),at+a.search.length+100)});
        }
      }
      return {ok:true,snapshot:digest,matches,nextOffset:null};
    }));
  function positions(text,search){
    if(typeof search!=='string'||!search.length||Buffer.byteLength(search)>MAX_FILE)
      throw Error('Provide a nonempty literal search string within the file size limit');
    const first=text.indexOf(search);
    return {first,multiple:first>=0&&text.indexOf(search,first+1)>=0};
  }
  tools.push(make('search_file','Find literal text in one approved file. Returns the first match with context, uniqueness and the current revision.',
    schema({path:pathParam,search:literal},['path','search']),async a=>{
      const {revision,text}=await read(a.path);
      const {first,multiple}=positions(text,a.search);
      return {ok:true,revision,found:first>=0,multiple,context:first<0?'':text.slice(Math.max(0,first-100),first+Math.min(a.search.length,500)+100)};
    }));
  if(!readOnly){
    const revision={type:'string',pattern:'^[a-f0-9]{64}$'};
    const fields={search:literal,replacement:{type:'string',maxLength:MAX_FILE}};
    async function apply(a,edits){
      if(!Object.hasOwn(files,a.path)||files[a.path]!=='write')throw Error('File is read-only');
      const current=await read(a.path,true);
      if(!current||current.revision!==a.expectedRevision)
        return {ok:false,error:'stale_revision',currentRevision:current?.revision??null};
      if(!Array.isArray(edits)||!edits.length||edits.length>32)throw Error('Expected 1 to 32 edits');
      const spans=[];
      for(const [index,{search,replacement}] of edits.entries()){
        if(typeof replacement!=='string'||Buffer.byteLength(replacement)>MAX_FILE)throw Error('Invalid replacement');
        const {first,multiple}=positions(current.text,search);
        if(first<0||multiple)return {ok:false,error:multiple?'ambiguous_match':'no_match',index,revision:current.revision};
        spans.push({first,end:first+search.length,replacement});
      }
      let cursor=0,text='';
      for(const {first,end,replacement} of spans.sort((x,y)=>x.first-y.first)){
        if(first<cursor)return {ok:false,error:'overlapping_edits',revision:current.revision};
        text+=current.text.slice(cursor,first)+replacement;
        cursor=end;
      }
      return write({path:a.path,expectedRevision:a.expectedRevision,text:text+current.text.slice(cursor)});
    }
    tools.push(make('edit_file','Preferred for multiple changes in one file. Apply 1–32 disjoint exact literal replacements against ONE original revision, in a single write. Each search must be unique. Do not send parallel edits for the same file.',
      schema({path:pathParam,expectedRevision:revision,edits:{type:'array',minItems:1,maxItems:32,items:schema(fields,['search','replacement'])}},['path','expectedRevision','edits']),a=>apply(a,a.edits)));
    tools.push(make('replace_text','Replace one unique literal substring using the latest revision. For multiple edits use edit_file.',
      schema({path:pathParam,expectedRevision:revision,...fields},['path','expectedRevision','search','replacement']),a=>apply(a,[a])));
    tools.push(make('write_file','Create a new file or rewrite a whole file. Prefer replace_text for existing code.',
      schema({path:pathParam,expectedRevision:{anyOf:[revision,{type:'null'}]},text:{type:'string',maxLength:MAX_FILE}},['path','expectedRevision','text']),write));
  }

  async function runSnapshot(signal,source){
      const probe=source!==undefined;
      const entry=probe?'.verification-probe.mjs':test;
      const snap=await snapshot();
      const temp=await fs.mkdtemp(join(tmpdir(),'servitor-pi-test-'));
      try{
        const work=join(temp,'work'),jail=join(temp,'jail');
        await fs.mkdir(work);await fs.mkdir(jail);
        for(const item of snap.items){
          const dest=join(work,item.path);await fs.mkdir(dirname(dest),{recursive:true});
          await fs.writeFile(dest,item.text,{flag:'wx',mode:0o600});
        }
        if(probe)await fs.writeFile(join(work,entry),source,{flag:'wx',mode:0o600});
        let exit=0,stdout='',stderr='';
        try{
          ({stdout,stderr}=await runFile(sandbox,[work,jail,await fs.realpath(process.execPath),entry],
            {env:{PATH:'/usr/bin:/usr/sbin:/bin',LANG:'C.UTF-8'},signal,timeout:35000,maxBuffer:65536,encoding:'utf8'}));
        }catch(e){
          exit=typeof e.code==='number'?e.code:null;stdout=e.stdout??'';stderr=e.stderr??'';
          if(exit===null)return {ok:false,error:'sandbox execution failed or exceeded its limits',stdout:stdout.slice(-4000),stderr:stderr.slice(-4000)};
        }
        const current=await snapshot();
        const unchanged=current.digest===snap.digest;
        const passed=exit===0&&unchanged;
        const receipt={passed,exit,snapshot:snap.digest,unchanged};
        if(probe){
          awaitingProbe=false;
          probeReceipt={...receipt,probe:hash(source)};
          return {ok:true,...probeReceipt,stdout:stdout.slice(-4000),stderr:stderr.slice(-4000)};
        }
        testReceipt=receipt;
        // Diagnostics rank partial candidates only. They never authorize success.
        const match=/^(\d+) failures out of (\d+)\b/.exec(stdout);
        const failures=passed?0:Number(match?.[1]), total=Number(match?.[2]);
        const scored=exit===1&&Number.isSafeInteger(total)&&failures>0&&failures<=total;
        if(unchanged && (passed||scored) && (!best || (failures<best.failures && (passed||best.total===total)))){
          best={...testReceipt,failures,total:scored?total:null,items:snap.items};
        }
        return {ok:true,...testReceipt,bestFailures:best?.failures??null,regression:!!best && !passed && (!scored||best.total!==total||failures>best.failures),stdout:stdout.slice(-4000),stderr:stderr.slice(-4000)};
      }finally{await fs.rm(temp,{recursive:true,force:true});}
  }
  tools.push(make('run_tests','Run the fixed operator-approved test script on an isolated read-only snapshot of the allowed files. Returns ordinary test diagnostics.',
    schema({},[]),async(_,signal)=>{
      testReceipt=null;
      return runSnapshot(signal);
    }));
  if(probes)tools.push(make('run_probe',(awaitingProbe?'Read '+test+' and run a probe before implementation inspection. ':'')+'Run an independent Node ES module at repository root on a fresh isolated read-only copy. Use relative imports and node:assert/strict. No shell, external files or network. Up to six probes, 16 KiB each. Does not replace run_tests.',
    schema({source:{type:'string',minLength:1,maxLength:16384}},['source']),async({source},signal)=>{
      probeReceipt=null;
      if(++probeCount>6)throw Error('Probe limit reached');
      if(typeof source!=='string'||!source.trim()||Buffer.byteLength(source)>16384)throw Error('Expected nonempty probe up to 16 KiB');
      return runSnapshot(signal,source);
    }));
  async function verified(){
    if(!testReceipt?.passed)return false;
    if(probes&&(!probeReceipt?.passed||probeReceipt.snapshot!==testReceipt.snapshot))return false;
    return (await snapshot()).digest===testReceipt.snapshot;
  }
  return {tools,events,snapshot,forgetRead,verified,get best(){return best;},get stopped(){return stopped;},get receipt(){return testReceipt;}};
}
