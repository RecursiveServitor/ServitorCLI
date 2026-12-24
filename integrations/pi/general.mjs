import {execFile} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import {promisify} from 'node:util';
const run = promisify(execFile);
// Redirect inside Landlock so output limits never interrupt the command.
// Only excerpts enter inference. Full output stays in the visit directory.
const capture=`
  umask 077
  mkdir -p "$TMPDIR/tool-logs" || exit 1
  log=$1
  shift
  "$@" </dev/null > "$log.out" 2> "$log.err"
  status=$?
  for stream in out err; do
    file="$log.$stream"
    if [ "$(wc -c < "$file")" -gt 16384 ]; then
      head -c 8192 "$file"
      printf '\\n[full output in %s]\\n' "$file"
      tail -c 8192 "$file"
    else
      cat "$file"
    fi
    if [ "$stream" = out ]; then exec 1>&2; fi
  done
  exit "$status"
`;

// Run every operation, including the convenience editor, under the same
// kernel restrictions. Shell output is untrusted and bounded.
export function generalTools({sandbox, scratch, write, source=process.env}) {
  if (sandbox[0] !== 'setpriv' || !scratch) throw Error('Missing tool sandbox');
  const env = {HOME:scratch,XDG_STATE_HOME:source.VERDA_STATE_HOME,TMPDIR:scratch,LANG:'C.UTF-8',GIT_TERMINAL_PROMPT:'0',
    GIT_AUTHOR_NAME:'Servitor',GIT_AUTHOR_EMAIL:'servitor@localhost',
    GIT_COMMITTER_NAME:'Servitor',GIT_COMMITTER_EMAIL:'servitor@localhost'};
  for (const k of ['PATH','SERVITOR_EXECUTOR_REQUEST','SERVITOR_EXECUTOR_SCOPE',
    'SERVITOR_CLI','SERVITOR_RUN_ID','SERVITOR_ATTEMPT_ID','SERVITOR_READ_ONLY',
    'SERVITOR_RECOVERY','SERVITOR_TEST_RUN_DIR','SERVITOR_CONTROL_PROJECT'])
    if (source[k]) env[k]=source[k];
  const tool=(name,description,keys,command)=>({name,label:name,description,
    parameters:{type:'object',properties:Object.fromEntries(keys.map(k=>[k,{type:'string'}])),
      required:keys,additionalProperties:false},
    async execute(id,args,signal) {
      let result;
      try {
        const {stdout,stderr}=await run(sandbox[0],[...sandbox.slice(1),'/bin/bash','--noprofile','--norc','-c',capture,'capture',
          scratch+'/tool-logs/'+randomUUID(),'timeout','-k','5',source.SERVITOR_TOOL_TIMEOUT_SECONDS||'0',...command(args)],
          {env,signal,maxBuffer:131072});
        result={exit:0,stdout,stderr};
      } catch(e) {
        result={exit:e.code??1,stdout:e.stdout??'',stderr:e.stderr||e.code||'Tool failed'};
      }
      return {content:[{type:'text',text:JSON.stringify(result)}],details:{exit:result.exit},isError:result.exit!==0};
    }});
  const tools=[tool('shell','Run a Bash command in the checkout. Use focused reads and bounded output. Commands start fresh.',['command'],
    a=>['/bin/bash','--noprofile','--norc','-o','pipefail','-c',a.command])];
  if(write) tools.push(tool('edit_file','Replace a unique literal string in a UTF-8 file. Read first.',
    ['path','search','replacement'],a=>[process.execPath,'-e',`
      const fs=require('node:fs'),[path,search,replacement]=process.argv.slice(1);
      const text=fs.readFileSync(path,'utf8'),i=text.indexOf(search);
      if(!search||i<0||i!==text.lastIndexOf(search)) throw Error('Expected exactly one match');
      fs.writeFileSync(path,text.slice(0,i)+replacement+text.slice(i+search.length));
    `,'--',a.path,a.search,a.replacement]));
  return tools;
}
