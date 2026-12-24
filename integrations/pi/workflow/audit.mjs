import fs from 'node:fs';
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
import {resolve} from 'node:path';

export function audit(dir){
  const read=f=>fs.readFileSync(resolve(dir,f),'utf8');
  const json=f=>JSON.parse(read(f));
  const rows=f=>read(f).trim().split('\n').map(JSON.parse);
  const git=(...args)=>execFileSync('git',args,{cwd:resolve(dir,'repo'),encoding:'utf8'}).trim();
  const auth=json('auth.json').authorization_id;
  assert.equal(json('closed.json').state,'closed');
  assert.equal(json('closed.json').authorization_id,auth);
  const history=rows('history'),actions=rows('actions');
  const usage=json('usage'),balance=json('balance').resources['verda-experiments'];
  assert.equal(balance.pending,0);
  assert.equal(balance.attempts,usage.entries.length);
  assert.deepEqual(usage.refusals,[]);
  const attempts=new Set();
  let cost=0;
  for(const a of actions){
    assert.equal(a.state,'applied');
    assert.equal(a.data.authorization_id,auth);
    if(!a.data.actual_provider)continue;
    assert.equal(a.data.actual_provider,'verda');
    assert(a.data.role_binding.files.some(f=>f.path==='.servitor/repair.md'));
    assert(!attempts.has(a.data.attempt_id));
    attempts.add(a.data.attempt_id);
  }
  assert.equal(attempts.size,usage.entries.length);
  for(const entry of usage.entries){
    assert.equal(entry.state,'reported');
    assert.equal(entry.authorization_id,auth);
    assert(attempts.delete(entry.attempt));
    cost+=entry.metrics.cost_ceiling_microusd;
  }
  assert.equal(cost,balance.units.cost_ceiling_microusd.reported);
  assert(cost<=balance.units.cost_ceiling_microusd.allocated);
  const delivery=history.at(-1),accepted=history.at(-2);
  assert.equal(delivery.destination,'delivered');
  assert.equal(accepted.destination,'deliver');
  assert.match(accepted.refs.proof,/^verify[0-2]$/);
  const receipt=json(accepted.refs.proof+'/receipt.json');
  assert(receipt.passed&&receipt.checks.length===2&&receipt.checks.every(c=>c.ok));
  const trial=json('trial.json');
  const commit=trial.task?delivery.refs.candidate:delivery.refs.commit;
  if(trial.task){
    assert.equal(receipt.candidate,commit);
    assert.equal(accepted.refs.candidate,commit);
    assert.equal(delivery.refs.target_revision,commit);
    assert.equal(delivery.refs.verification,accepted.refs.proof);
    assert.equal(git('rev-parse','HEAD'),trial.base);
    git('merge-base','--is-ancestor',trial.base,commit);
    assert(git('tag','--points-at',commit).split('\n').some(x=>x.startsWith('servitor/candidates/')));
  }else{
    assert.equal(receipt.tree,accepted.refs.tree);
    assert.equal(git('rev-parse','verified-feature^'),trial.base);
  }
  assert.equal(git('rev-parse','verified-feature'),commit);
  assert.equal(git('rev-parse','verified-feature^{tree}'),receipt.tree);
  git('diff','--check',receipt.base,'verified-feature');
  return {commit,steps:history.map(x=>x.name),attempts:usage.entries.length,cost_ceiling_microusd:cost};
}
