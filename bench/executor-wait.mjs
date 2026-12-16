// Run with node bench/executor-wait.mjs. Only the provider and at daemon are simulated.
import { execFileSync, spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';

const cli = fileURLToPath(new URL('../bin/servitor', import.meta.url));
const file = fileURLToPath(import.meta.url);
const now = () => Number(process.hrtime.bigint() / 1000000n);
const put = (path, data) => writeFileSync(path, typeof data === 'string' ? data : JSON.stringify(data), {mode:0o700});
const read = path => readFileSync(path, 'utf8');
const digest = value => createHash('sha256').update(value).digest('hex');
const candidate = digest('candidate\n');
const expected = { candidate, job_exit:'7', evidence:digest('expected failure\n') };
const mode = process.env.TRIAL_MODE;

async function check(poll) {
    assert.equal(digest(read('candidate')), candidate);
    mkdirSync('started'); // Duplicate entry fails the experiment.
    put('started/time', now());
    const child = spawn('/bin/sh', ['-c', "sleep 9; echo 'expected failure'; exit 7"], {stdio:['ignore','pipe','inherit']});
    let output = '', reads = 0;
    child.stdout.on('data', data => output += data);
    const finished = new Promise((resolve, reject) => {
        child.on('error', reject);
        child.on('close', resolve);
    });
    let status;
    do {
        ++reads;
        let timer;
        const timeout = new Promise(resolve => {
            timer = setTimeout(resolve, poll ? 1000 : 15000, 'waiting');
        });
        try { status = await Promise.race([finished, timeout]); }
        finally { clearTimeout(timer); }
    } while (status === 'waiting');
    const refs = { candidate, job_exit:String(status), evidence:digest(output) };
    assert.deepEqual(refs, expected);
    put('checked', {reads, end:now()});
    return refs;
}

async function provider() {
    const start = now();
    read(0);
    const request = JSON.parse(execFileSync(cli, ['executor','context']));
    const independent = request.instance === 'other';
    let outcome = 'done', refs = {};
    if (!independent) {
        if (mode !== 'handoff') refs = await check(mode === 'poll');
        else if (!request.sequence) {
            outcome = 'test';
            refs = {candidate};
        } else {
            for (const [k,v] of Object.entries(expected)) assert.equal(request.refs[k], v);
            refs = expected;
        }
    }
    put(process.env.SERVITOR_USAGE_FILE, {credits:1});
    put(process.env.SERVITOR_RESULT_FILE, {outcome, refs});
    put(request.instance + request.sequence, {start, end:now()});
}

function trial(strategy) {
    const dir = mkdtempSync(tmpdir() + '/servitor-bench-');
    const env = { HOME:dir, XDG_STATE_HOME:dir+'/state', PATH:dir+':/usr/bin:/bin',
        TRIAL_MODE:strategy, NODE:process.execPath, BENCH:file };
    const call = (...args) => JSON.parse(execFileSync(cli, args, {env,encoding:'utf8'}).trim().split('\n').at(-1));
    const data = path => JSON.parse(read(path));
    const cwd = process.cwd();
    process.chdir(dir);
    try {
        mkdirSync('.servitor/providers', {recursive:true});
        // Return immediately, as at would, so that another task can contend for the slot.
        put('at', '#!/bin/sh\nset -eu\ncat > "$SERVITOR_RUN_ID.sh"\nsh "$SERVITOR_RUN_ID.sh" 9>&- </dev/null >"$SERVITOR_RUN_ID.log" 2>&1 &\necho "job 1 at now" >&2\n');
        put('.servitor/providers/scripted', '#!/bin/sh\nexec "$NODE" "$BENCH" provider\n');
        put('local-check', '#!/bin/sh\nexec "$NODE" "$BENCH" local\n');
        put('candidate', 'candidate\n');
        put('.servitor/resources.json', {version:1, providers:{scripted:'shared'},
            resources:{shared:{max_parallel:1}}, reports:{scripted:['credits']}});
        put('grant', {mode:'measured', objective:'Wait comparison', operation_id:'bench',
            allocations:[{resource:'shared',unit:'credits',amount:3}]});
        const run = call('authorization','create','--file','grant').authorization_id;
        put('definition', {initial:'work', states:['work','check','done'], terminal:['done'], transitions:[
            {from:'work',name:'test',to:'check',requires:['candidate']},
            {from:'check',name:'return',to:'work',requires:Object.keys(expected)},
            {from:'work',name:'finish',to:'done',requires:[]}]});
        put('policy', {definition:'flow',states:{
            work:{provider:'scripted',outcomes:{test:'test',done:'finish'}},
            check:{executor:dir+'/local-check',outcomes:{report:'return'}}}});
        call('workflow','definition','publish','--id','flow','--expected','0','--file','definition');
        const launch = id => call('workflow','instance','start','--id',id,'--definition','flow',
            '--revision','1','--authorization-id',run);
        const done = id => call('workflow','instance','show','--id',id).state === 'done';
        launch('main');
        const start = now();
        let other;
        while (true) {
            if (now()-start > 60000) throw Error('timeout');
            const r = call('step','--policy','policy');
            if (r.event === 'blocked') throw Error(JSON.stringify(r));
            if (!other && existsSync('started/time')) {
                other = now();
                launch('other');
            }
            if (existsSync('other0') && existsSync(strategy==='handoff' ? 'main2' : 'main0')
                && done('main') && done('other')) break;
        }
        const elapsed = now()-start;
        const balance = call('authorization','balance','--id',run).resources.shared;
        const job = data('checked'), independent = data('other0'), first = data('main0');
        const last = strategy === 'handoff' ? data('main2') : first;
        const history = call('workflow','transition','history','--id','main');
        for (const [k,v] of Object.entries(expected)) assert.equal(history.refs[k], v);
        assert.ok(independent.start >= data('started/time'));
        assert.equal(balance.pending, 0);
        assert.equal(balance.units.credits.reported, strategy === 'handoff' ? 3 : 2);
        return {strategy, elapsed_ms:elapsed, check_ms:job.end-data('started/time'),
            main_provider_ms:first.end-first.start+(last===first ? 0 : last.end-last.start),
            main_provider_reads:strategy==='handoff' ? 0 : job.reads,
            other_start_delay_ms:independent.start-other, other_finished_during_check:independent.end<job.end,
            total_credits:balance.units.credits.reported, evidence:history.refs.evidence};
    } finally {
        process.chdir(cwd);
        rmSync(dir,{recursive:true,force:true});
    }
}

if (process.argv[2] === 'provider') await provider();
else if (process.argv[2] === 'local') {
    assert.equal(JSON.parse(read(0)).refs.candidate, candidate);
    console.log(JSON.stringify({outcome:'report',refs:await check(false)}));
} else {
    for (const strategy of ['poll','bounded','handoff']) console.log(JSON.stringify(trial(strategy)));
}
