import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
const here=dirname(fileURLToPath(import.meta.url));
const root=process.cwd(),lab=dirname(root);
const git=(...args)=>execFileSync('git',args,{encoding:'utf8'}).trim();
const save=(file,data)=>fs.writeFileSync(join(lab,file),JSON.stringify(data,null,2),{flag:'wx',mode:0o600});
const managed=process.argv[2]==='managed';
const task=managed?JSON.parse(fs.readFileSync('../work.json')).id:undefined;
const files=git('ls-files','web/public').split('\n');
save('trial.json',{root,task,files,base:git('rev-parse','HEAD'),date:git('show','-s','--format=%cI')});
save('manifest.json',{root,managedTask:task,reasoning_effort:'low',files:{'check.mjs':'read',...Object.fromEntries(files.map(f=>[f,'write']))},test:'check.mjs'});
const states={},transitions=[];
function edge(from,name,to,...requires){transitions.push({from,name,to,requires});}
const spec=fs.readFileSync(join(here,'spec.txt'),'utf8');
for(let i=0;i<3;i++){
 const actor=i?'repair'+i:'implement',gate='verify'+i;
 states[actor]={provider:'verda',tags:['developer'],prompt:spec+(i?' Repair the current checkout using refs.feedback from the independent verifier. Unavailable takes precedence over truncated when both flags are true. A truncated event may lack text and timestamp.':'')+' Return outcome completed and refs.summary after the local tests pass.',outcomes:{completed:'submit'+i}};
 if(managed)states[actor].candidate_transition='submit'+i;
 edge(actor,'submit'+i,gate,'summary',...(managed?['candidate']:[]));
 states[gate]={executor:join(here,'gate.mjs'),outcomes:{pass:'accept'+i,fail:'reject'+i}};
 edge(gate,'accept'+i,'deliver',...(managed?['candidate','proof']:['tree','proof']));
 edge(gate,'reject'+i,i===2?'exhausted':'repair'+(i+1),'feedback');
}
states.deliver={executor:join(here,'gate.mjs'),outcomes:{published:'publish'}};
if(managed)states.deliver={publish_ref:'refs/heads/verified-feature',verification_ref:'proof',outcomes:{integrated:'publish'}};
edge('deliver','publish','delivered',...(managed?['candidate','verification','target_revision']:['commit']));
if(process.argv[2]==='replay'){delete states.implement;transitions.shift()}
save('definition.json',{initial:states.implement?'implement':'verify0',states:[...Object.keys(states),'delivered','exhausted'],terminal:['delivered','exhausted'],transitions});
save('policy.json',{definition:'activity',role_bindings:{rules:[{scope:'activity',all:['developer'],files:['.servitor/repair.md']}]},states});
