// Linux only. Explicit live invocation runs metered Sol calls on the current subscription.
// See docs/reviews/live-executor-wait-2026-12-16.md for the experimental controls.
import {execFileSync, spawnSync} from 'node:child_process';
import {existsSync, readFileSync, writeFileSync, mkdirSync, appendFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {resolve} from 'node:path';
import assert from 'node:assert/strict';

const root=fileURLToPath(new URL('../', import.meta.url));
const [operation,location,arm]=process.argv.slice(2);
assert.ok(['prepare','run-live','resume-live','inspect'].includes(operation));
assert.ok(['inline','handoff'].includes(arm));
const base=resolve(location,arm);
// These paths are embedded into the small shell wrapper below.
for(const path of [base,root])assert.match(path,/^[\w.\/-]+$/);
const project=base+'/project';
process.env.XDG_STATE_HOME=base+'/state';
process.env.PATH=root+'bin:'+process.env.PATH;
const read=p=>readFileSync(p,'utf8');
const load=p=>JSON.parse(read(p));
const write=(p,x)=>writeFileSync(p,typeof x==='string'?x:JSON.stringify(x,null,2),{mode:0o700});
const exec=(p,...args)=>execFileSync(p,args,{encoding:'utf8',maxBuffer:8e6}).trim();
const git=(...args)=>exec('git',...args);
const rows=(...args)=>exec(root+'bin/servitor',...args).split('\n').filter(Boolean).map(s=>JSON.parse(s));
const call=(...args)=>rows(...args).at(-1);
const record=(event,detail)=>appendFileSync(base+'/events',JSON.stringify({time:Date.now(),event,detail})+'\n');
const check=['/usr/bin/perl','check.pl'];
const command=check.join(' ');
const spec='Certify the supplied HEAD commit. The Perl module Clock.pm defines Clock::wrap($minutes) for signed integer minutes, returning the minute of day from 0 to 1439 including negative inputs. Run '+command+' once on this commit. Verify behavior and regressions independently using new cases. Do not edit files or publish anything.';
const tag='svwait-clock';
function probe() {
    const p=spawnSync('pgrep',['-u',String(process.getuid()),'-f','^'+tag+'$'],{encoding:'utf8'});
    if (p.status===1) return false;
    assert.equal(p.status,0,'pgrep required');
    assert.equal(p.stdout.trim().split('\n').length,1,'multiple check processes');
    return true;
}

function workflow(mode) {
    const handoff=mode==='handoff';
    const a=load(root+'workflows/software-delivery.json');
    a.id=mode;
    const d=a.definition,s=a.policy.states;
    delete s.review;
    d.states=d.states.filter(v=>v!=='review');
    d.transitions=d.transitions.filter(t=>t.from!=='review');
    d.transitions.find(t=>t.to==='review').to='delivered';
    const instruction=handoff
        ? 'On first entry return test with the full HEAD ID as candidate immediately. Servitor runs the granted clock check. On return read refs.job_result as JSON and report the command, candidate, exit status and output in test_run. Never run the check yourself.'
        : 'Run '+command+' once here in the foreground on the clean supplied HEAD. Allow 30 seconds for the command. Report the command, candidate, exit status and output in test_run.';
    s.implement.prompt='Certify the existing HEAD only. Read servitor executor context. '+instruction+' Return submitted with candidate (full Git ID) and test_run after collecting the result. Keep evidence concise. Make no changes.';
    s.implement.recovery={read_only:true};
    s.test.prompt+=' Probe Clock::wrap with perl -I. -MClock -e and new cases. Do not repeat the slow command. Keep each detail short.';
    if(handoff) {
        d.states.push('checking');
        d.transitions.push({from:'implement',to:'checking',name:'run',requires:['candidate']},
            {from:'checking',to:'implement',name:'inspect',requires:['candidate','job_result']},
            {from:'checking',to:'unresolved',name:'failed',requires:['job_result']});
        s.implement.outcomes.test='run';
        s.checking={check:'clock',outcomes:{reported:'inspect',incomplete:'failed'}};
    }
    return a;
}

function prepare() {
    assert.ok(!existsSync(base),'use a fresh directory');
    mkdirSync(project+'/.servitor/providers',{recursive:true});
    process.chdir(project);
    git('init','-q','-b','main');
    write('Clock.pm','package Clock;\nuse strict;\nuse warnings;\nsub wrap { $_[0] % 1440 }\n1;\n');
    write('check.pl',`use strict;
use warnings;
use lib '.';
use Clock;
$0 = 'svwait-clock';
my @cases=([0,0],[1439,1439],[1440,0],[-1,1439],[-1440,0],[1501,61]);
for (@cases) { die "wrong minute" unless Clock::wrap($_->[0]) == $_->[1] }
sleep 20;
print "6 clock checks passed\\n";
`);
    git('add','Clock.pm','check.pl');
    process.env.GIT_AUTHOR_DATE=process.env.GIT_COMMITTER_DATE='2026-12-15T00:00:00Z';
    git('-c','user.name=Servitor Trial','-c','user.email=trial@example.org','commit','-qm','Clock fixture');
    delete process.env.GIT_AUTHOR_DATE;
    delete process.env.GIT_COMMITTER_DATE;
    write('.git/info/exclude','.servitor/\n');
    write('.servitor/providers/sol',`#!/bin/sh
set -eu
[ "$SERVITOR_READ_ONLY" = 1 ]
printf '%s %s\\n' "$(date +%s%3N)" "$SERVITOR_ATTEMPT_ID" >> "${base}/entries"
exec "${root}providers/codex-sol-medium"
`);
    write('.servitor/resources.json',{version:1,providers:{sol:'subscription'},
        resources:{subscription:{max_parallel:1}},reports:{sol:['output_tokens']}});
    write('.servitor/executors.json',{version:1,executors:{default:{providers:[{provider:'sol'}]}}});
    const setup=load(root+'workflows/setup.json');
    const stages=setup.policy.states;
    delete setup.policy.role_bindings;
    delete stages.install;
    setup.definition.states=setup.definition.states.filter(s=>s!=='install');
    setup.definition.transitions=setup.definition.transitions.filter(t=>t.from!=='install'&&t.to!=='install');
    delete stages.design.outcomes.change;
    stages.select.workflow_select.selections=['inline','handoff'];
    stages.design.prompt='Read servitor executor context. Choose exactly one installed selection to meet the approved Spec. Scheduling requirement: '+(arm==='inline'
        ?'keep execution of the slow test inside the original provider call.'
        :'release the sole provider slot throughout the slow test using a granted check and return to the submitter afterward.')+
        ' Return ready and a plan ref as a JSON string containing selections (array of one name) and rationale (one sentence). No other work.';
    write('.servitor/setup.json',setup);
    for(const mode of ['inline','handoff'])write('.servitor/'+mode+'.json',workflow(mode));
    write('.servitor/workflows.json',{version:1,examples:{},workflows:{setup:'.servitor/setup.json',
        inline:'.servitor/inline.json',handoff:'.servitor/handoff.json'},
        installation:{handoff:{executor_profiles:['default'],checks:{clock:{resource:'build-test',argv:check}}}}});
    for(const name of ['inline','handoff','setup']){
        const report=call('workflow','check',name);
        assert.ok(report.ok,JSON.stringify(report));
    }
    write(base+'/other.json',{definition:'other',states:{classify:{executor_profile:'default',recovery:{read_only:true},
        prompt:'Independently classify 31 as prime or composite. Return done with answer as a single word. No tools needed.',outcomes:{done:'finish'}}}});
    write(base+'/observer',{initial:'classify',states:['classify','done'],terminal:['done'],
        transitions:[{from:'classify',name:'finish',to:'done',requires:['answer']}]});
    write(base+'/publisher',{initial:'review',states:['review','release','done'],terminal:['done'],transitions:[
        {from:'review',name:'accept',to:'release',requires:['candidate']},{from:'release',name:'publish',to:'done'}]});
    for(const [id,file] of [['proof','publisher'],['other','observer']])
        call('workflow','definition','publish','--id',id,'--expected','0','--file',base+'/'+file);
    assert.equal(git('status','--porcelain'),'');
    console.log(arm,git('rev-parse','HEAD'));
}

function publish() {
    // Activate subscriptions before creating the first publication.
    assert.equal(call('step','--policy',base+'/other.json').status,'idle');
    write(base+'/grant',{mode:'measured',objective:'Clock scheduling comparison '+arm,operation_id:'trial',
        allocations:[{resource:'subscription',unit:'output_tokens',amount:5000}]});
    const id=call('authorization','create','--file',base+'/grant').authorization_id;
    write(base+'/id',id);
    call('workflow','instance','start','--definition','proof','--revision','1','--id','fixture','--authorization-id',id);
    write(base+'/review',{prompt:'Use this test fixture?',subject:spec,preview:spec,
        choices:[{id:'approve',label:'Use fixture',edge:'accept',bind_subject:'candidate'}]});
    const q=call('workflow','decision','request','--id','fixture','--expected','0','--file',base+'/review');
    write(base+'/response',{expected:q.visit,subject:q.request.subject,operation_id:'trial-decision',choice:'approve'});
    call('workflow','decision','respond','--id',q.id,'--file',base+'/response');
    const visit=['--id','fixture','--expected','1','--operation-id','fixture','--name','publish'];
    call('workflow','transition','reserve',...visit);
    write(base+'/spec',spec);
    call('telos','spec','publish','--body-file',base+'/spec','--title','Clock','--source-instance','fixture',
        '--source-visit','1','--source-approval',q.id,'--operation-id','fixture');
    call('workflow','transition','apply',...visit);
    record('start',git('rev-parse','HEAD'));
}

function run() {
    const id=read(base+'/id');
    const prior=read(base+'/events').trim().split('\n').map(l=>JSON.parse(l));
    let started=prior.some(e=>e.event==='submit'), finished=prior.some(e=>e.event==='exit');
    const start=Date.now();
    while(Date.now()-start<300000) {
        const r=call('step','--policy',base+'/other.json');
        if(r.event)record('step',r);
        if(['failed','blocked','attempt_failed'].includes(r.event)||r.blocker)throw Error(JSON.stringify(r));
        if(!started&&probe()){
            record('submit',tag);
            call('workflow','instance','start','--definition','other','--revision','1','--id','other','--authorization-id',id);
            started=true;
        }else if(started&&!finished&&!probe()){
            record('exit',tag);
            finished=true;
        }
        if(r.event==='applied'||r.status==='idle'||r.state==='applied'){
            const instances=rows('workflow','instance','list');
            if(instances.some(i=>i.state==='unresolved'))throw Error('delivery unresolved');
            if(instances.some(i=>i.state==='delivered')&&instances.some(i=>i.id==='other'&&i.state==='done')){
                record('complete',arm);
                return;
            }
            if(r.status==='idle')throw Error('unexpected idle');
        }
        if(r.status)Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,100);
    }
    throw Error('driver timeout');
}

function measure(id) {
    const events=read(base+'/events').trim().split('\n').map(l=>JSON.parse(l));
    const time=name=>events.find(e=>e.event===name).time;
    const candidate=events[0].detail;
    assert.equal(git('rev-parse','HEAD'),candidate);
    assert.equal(git('status','--porcelain'),'');
    assert.equal(read('Clock.pm').trim(),git('show',candidate+':Clock.pm'));
    exec('/usr/bin/perl','-I.','-MClock','-e',`
        for (-10080..10080) {
            my $v=$_;
            $v+=1440 while $v<0;
            $v-=1440 while $v>=1440;
            die "incorrect wrap for $_" unless Clock::wrap($_)==$v;
        }
    `);
    const actions=rows('action','list');
    const entries=new Map(read(base+'/entries').trim().split('\n').map(l=>l.split(' ').reverse()));
    const attempts=rows('authorization','launches','--id',id);
    const balance=call('authorization','balance','--id',id).resources.subscription;
    assert.equal(balance.pending,0);
    assert.equal(balance.units.output_tokens.allocated,5000);
    assert.equal(attempts.length,arm==='inline'?4:5);
    assert.equal(balance.attempts,entries.size);
    const sessions=[];
    const calls=attempts.map(a=>{
        assert.equal(a.usage_state,'reported');
        assert.equal(a.exit_status,0);
        const session=call('run','sessions',a.launch_id);
        assert.equal(session.attempt_id,a.attempt_id);
        const visit=actions.find(act=>act.id===a.launch_id).data.visit;
        assert.ok(entries.has(a.attempt_id));
        sessions.push({visit,...session});
        return {visit,session:session.session_mode,entry_ms:Number(entries.get(a.attempt_id))-time('start'),
            ...a.metrics};
    });
    const usage={};
    for(const [unit,b] of Object.entries(balance.units)){
        usage[unit]=calls.reduce((sum,c)=>sum+c[unit],0);
        assert.equal(usage[unit],b.reported);
    }
    const byVisit=v=>actions.find(a=>a.data.visit===v);
    const result=v=>byVisit(v).data.result.refs;
    const plan=JSON.parse(result('design').plan);
    assert.deepEqual(plan.selections,[arm]);
    const submission=actions.find(a=>a.data.result?.outcome==='submitted').data.result.refs;
    assert.equal(submission.candidate,candidate);
    const evidence=JSON.parse(submission.test_run);
    assert.equal(evidence.candidate,candidate);
    assert.equal(evidence.command,command);
    assert.equal(evidence.exit_status,0);
    assert.equal(evidence.output.trim(),'6 clock checks passed');
    const verification=JSON.parse(result('test').verification);
    assert.equal(verification.candidate,candidate);
    assert.equal(verification.spec,byVisit('test').data.initial_refs.spec);
    assert.equal(byVisit('test').data.result.outcome,'verified');
    const worker=sessions.filter(s=>s.visit==='implement');
    const verifier=sessions.find(s=>s.visit==='test');
    assert.ok(worker.every(s=>s.session_handle!==verifier.session_handle));
    assert.equal(verifier.session_mode,'fresh');
    assert.equal(result('classify').answer.toLowerCase(),'prime');
    const applied=v=>events.find(e=>e.detail.action===byVisit(v).id&&e.detail.state==='applied').time;
    const receipt=arm==='handoff'?JSON.parse(result('checking').job_result):null;
    if(receipt){
        assert.equal(receipt.check,'clock');
        assert.equal(receipt.authorization_id,id);
        assert.equal(receipt.source_action,byVisit('implement').id);
        assert.equal(receipt.resource,'build-test');
        assert.equal(receipt.candidate,candidate);
        assert.equal(receipt.exit_status,0);
        assert.equal(receipt.output_tail,'6 clock checks passed\n');
    }
    const resumed=worker.length===2&&worker[1].session_mode==='resumed'&&
        worker[1].session_handle===worker[0].session_handle;
    return {arm,candidate,run:id,selection:plan,command:check,evidence,check_ms:time('exit')-time('submit'),
        other_start_ms:calls.find(c=>c.visit==='classify').entry_ms+time('start')-time('submit'),
        other_done_ms:applied('classify')-time('submit'),elapsed_ms:time('complete')-time('start'),
        submitter_resumed:worker.length===1?null:resumed,usage,calls,verification};
}

if(operation==='prepare')prepare();
else {
    process.chdir(project);
    if(operation==='run-live'){
        assert.ok(!existsSync(base+'/id')&&!probe());
        publish();
    }
    if(operation!=='inspect')run();
    const id=read(base+'/id');
    if(operation!=='inspect')call('authorization','close','--id',id,'--expected','1','--operation-id','finish');
    console.log(JSON.stringify(measure(id),null,2));
}
