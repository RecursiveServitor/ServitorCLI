import { setTimeout as sleep } from 'node:timers/promises';
import { DatabaseSync } from 'node:sqlite';
import { randomUUID } from 'node:crypto';
import { closeSync, openSync, statSync } from 'node:fs';

export const MODEL = 'deepseek-4-1-flash-1214';
export const ENDPOINT = 'https://inference.verda.com/v1/chat/completions';
export const INPUT_BOUND = 1048576;
export const MAX_OUTPUT = 2048;
export const TOKEN_WINDOW = 2400000;
export const REQUEST_WINDOW = 80;
export const TIMEOUT_MS = 25000;
// Verda Flash 1214 promotional price, 2026-12-23. Integer nano-USD per token.
export const rates=Object.freeze({input:75,cached:3,output:300});
const legacy={input:300,cached:300,output:1200};
function price(input,output,cached,tariff) {
  if (![input,output,cached].every(isCount) || cached>input) throw Error('Invalid token count');
  const nano=(input-cached)*tariff.input + cached*tariff.cached + output*tariff.output;
  if (!isCount(nano)) throw Error('Unsafe cost');
  return Math.ceil(nano/1000);
}
export function ceiling(input,output,cached=0) {
  return price(input,output,cached,rates);
}
function ensurePricing(db) {
  db.exec('CREATE TABLE IF NOT EXISTS pricing(id TEXT PRIMARY KEY, input INTEGER, cached INTEGER, output INTEGER, cached_tokens INTEGER)');
}
export const GENERAL_OUTPUT=131072;
export const REASONING_OUTPUT=32768;
export const REASONING_TIMEOUT=600000;
const isCount = n => Number.isSafeInteger(n) && n >= 0;
const validObject = x => x !== null && typeof x === 'object' && !Array.isArray(x);
function transaction(db, fn) {
  db.exec('BEGIN IMMEDIATE');
  try {
    const value = fn();
    db.exec('COMMIT');
    return value;
  } catch (error) {
    db.exec('ROLLBACK');
    throw error;
  }
}
function connect(file) {
  const stat = statSync(file);
  if (!stat.isFile() || (stat.mode & 0o077) !== 0 || stat.uid !== process.getuid())
    throw new Error('Ledger must be a private operator-owned file');
  const db = new DatabaseSync(file);
  db.exec('PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL;');
  return db;
}
export function initialize(file, { budget, expires, maxCalls, now = Date.now() }) {
  if (!isCount(budget) || budget <= 0 || !isCount(maxCalls) || maxCalls <= 0 ||
      !isCount(expires) || expires <= now)
    throw new Error('Invalid lease');
  // Explicit initialization only, never recreate an existing ledger.
  closeSync(openSync(file, 'wx', 0o600));
  const db = connect(file);
  try {
    transaction(db, () => {
      db.exec(`
        CREATE TABLE lease (id INTEGER PRIMARY KEY CHECK(id=1), budget INTEGER NOT NULL,
          expires INTEGER NOT NULL, max_calls INTEGER NOT NULL, last_clock INTEGER NOT NULL);
        CREATE TABLE requests (id TEXT PRIMARY KEY, admitted INTEGER NOT NULL,
          charge INTEGER NOT NULL, tokens INTEGER NOT NULL,
          status TEXT NOT NULL CHECK(status IN ('pending','settled','unknown','overrun')));
      `);
      db.prepare('INSERT INTO lease VALUES (1,?,?,?,?)').run(budget,expires,maxCalls,now);
    });
  } finally { db.close(); }
}
// General Runs share a rate window, but never a spending allocation.
// The attached database and Run ledger are updated in one transaction.
function attachWindow(db, path) {
  db.prepare('ATTACH DATABASE ? AS rate').run(path);
  db.exec('CREATE TABLE IF NOT EXISTS rate.window(id TEXT PRIMARY KEY, admitted INTEGER, tokens INTEGER)');
}

export async function admit(file,limit,options,{signal,clock=Date.now,wait=sleep}={}) {
  for (;;) {
    signal?.throwIfAborted();
    const now=clock();
    const next=reserve(file,now,limit,options);
    if(typeof next==='string')return next;
    await wait(Math.max(1,next.until-now),undefined,{signal});
  }
}

export function reserve(file, now = Date.now(), limit=MAX_OUTPUT, run) {
  if(![MAX_OUTPUT,REASONING_OUTPUT].includes(limit) && !(run && limit===GENERAL_OUTPUT))throw Error('Invalid output limit');
  const timeout=limit===MAX_OUTPUT?TIMEOUT_MS:REASONING_TIMEOUT;
  const input=run?.input??INPUT_BOUND;
  if(!isCount(input)||input===0)throw Error('Invalid input bound');
  const charge=ceiling(input,limit);
  const db = connect(file);
  try {
    if(run)attachWindow(db,run.window);
    return transaction(db, () => {
      const lease = db.prepare('SELECT * FROM lease WHERE id=1').get();
      if (!lease || now < lease.last_clock) throw new Error('Missing lease or clock regression');
      if (now >= lease.expires || now + timeout > lease.expires)
        throw new Error('Lease expired or insufficient time');
      if(run){
        if(!isCount(run.budget)||run.budget<lease.budget)throw Error('Stale authorization budget');
        if(run.budget>lease.budget)db.prepare('UPDATE lease SET budget=? WHERE id=1').run(run.budget);
        lease.budget=run.budget;
        db.exec('CREATE TABLE IF NOT EXISTS attempts(id TEXT PRIMARY KEY, attempt TEXT, input_bound INTEGER, output_bound INTEGER, input INTEGER, output INTEGER)');
      }
      const uncertain = run ? db.prepare("SELECT COUNT(*) AS n FROM requests WHERE status IN ('unknown','overrun') OR (status='pending' AND admitted < ?)").get(now-REASONING_TIMEOUT-5000).n : db.prepare("SELECT COUNT(*) AS n FROM requests WHERE status IN ('unknown','overrun') OR (status='pending' AND admitted + CASE WHEN tokens>? THEN ? ELSE ? END < ?)").get(INPUT_BOUND+MAX_OUTPUT,REASONING_TIMEOUT,TIMEOUT_MS,now-5000).n;
      if (uncertain) throw new Error('Unresolved usage; operator reconciliation required');
      const sums = db.prepare('SELECT COUNT(*) AS n, COALESCE(SUM(charge),0) AS charge FROM requests').get();
      if ((!run && sums.n >= lease.max_calls) || Math.max(sums.charge,run?.reported??0) + charge > lease.budget)
        throw new Error('Lease budget or call count exhausted');
      if(run){
        db.prepare('DELETE FROM rate.window WHERE admitted<=?').run(now-60000);
        const rows=db.prepare('SELECT admitted,tokens FROM rate.window ORDER BY admitted').all();
        let total=input+limit+rows.reduce((n,r)=>n+r.tokens,0);
        // Fallbacks reflect the provider headers observed at qualification.
        if(input+limit>3000000)throw Error('Request exceeds provider token window');
        let until;
        for(const [index,row] of rows.entries()){
          if(rows.length-index<100 && total<=3000000)break;
          total-=row.tokens;
          until=row.admitted+60000;
        }
        if(until)return {until};
      }else{
        const window = db.prepare('SELECT COUNT(*) AS n, COALESCE(SUM(tokens),0) AS tokens FROM requests WHERE admitted>?').get(now-60000);
        if (window.n >= REQUEST_WINDOW || window.tokens + INPUT_BOUND + limit > TOKEN_WINDOW)
          throw new Error('Local rate reservation refused');
      }
      const id = randomUUID();
      if(run){
        db.prepare('INSERT INTO rate.window VALUES(?,?,?)').run(id,now,input+limit);
        db.prepare('INSERT INTO attempts VALUES(?,?,?,?,NULL,NULL)').run(id,run.attempt,input,limit);
      }
      db.prepare("INSERT INTO requests VALUES (?,?,?,?,'pending')").run(id,now,charge,input+limit);
      ensurePricing(db);
      db.prepare('INSERT INTO pricing VALUES(?,?,?,?,NULL)').run(id,rates.input,rates.cached,rates.output);
      db.prepare('UPDATE lease SET last_clock=? WHERE id=1').run(now);
      return id;
    });
  } finally { db.close(); }
}
export function settle(file,id,usage,run) {
  const db = connect(file);
  try {
    if(run)attachWindow(db,run.window);
    return transaction(db, () => {
      const r=db.prepare('SELECT * FROM requests WHERE id=?').get(id);
      if (!r || r.status !== 'pending') throw new Error('Reservation is not pending');
      if (!validObject(usage) || !isCount(usage.prompt_tokens) || !isCount(usage.completion_tokens)) {
        db.prepare("UPDATE requests SET status='unknown' WHERE id=?").run(id);
        return null;
      }
      const input=usage.prompt_tokens, output=usage.completion_tokens;
      ensurePricing(db);
      const tariff=db.prepare('SELECT * FROM pricing WHERE id=?').get(id) ?? legacy;
      const cached=usage.prompt_tokens_details?.cached_tokens;
      const known=isCount(cached) && cached<=input;
      // Completion tokens already include reasoning. Missing cache evidence earns no discount.
      const charge=price(input,output,known?cached:0,tariff);
      if(known)db.prepare('UPDATE pricing SET cached_tokens=? WHERE id=?').run(cached,id);
      const bounds=run?db.prepare('SELECT input_bound,output_bound FROM attempts WHERE id=?').get(id):
        {input_bound:INPUT_BOUND,output_bound:r.tokens-INPUT_BOUND};
      const overrun=input>bounds.input_bound || output>bounds.output_bound || charge>r.charge;
      if(run){
        db.prepare('UPDATE attempts SET input=?,output=? WHERE id=?').run(input,output,id);
        db.prepare('UPDATE rate.window SET tokens=? WHERE id=?').run(input+output,id);
      }
      db.prepare('UPDATE requests SET status=?,charge=?,tokens=? WHERE id=?')
        .run(overrun?'overrun':'settled',charge,input+output,id);
      const counters={input_tokens:input,output_tokens:output,cost_ceiling_microusd:charge};
      if (known) counters.cached_input_tokens=cached;
      return {counters,overrun};
    });
  } finally { db.close(); }
}
export function ledgerStatus(file) {
  const db=connect(file);
  try {
    const lease=db.prepare('SELECT * FROM lease WHERE id=1').get();
    const counts=db.prepare('SELECT status,COUNT(*) AS requests,SUM(charge) AS reserved_or_charged FROM requests GROUP BY status').all();
    return {lease,counts};
  } finally {db.close();}
}
export function validateResult(contract,result) {
  if (!validObject(contract) || !Object.keys(contract).length) throw new Error('Invalid result contract');
  const name=/^[A-Za-z0-9_-]+$/;
  for (const [outcome,refs] of Object.entries(contract)) {
    if (!name.test(outcome) || !Array.isArray(refs) || new Set(refs).size!==refs.length ||
        refs.some(r=>typeof r!=='string'||!/^[A-Za-z0-9_][A-Za-z0-9_-]*$/.test(r)))
      throw new Error('Invalid result contract');
  }
  if (result === undefined) return;
  if (!validObject(result) || Object.keys(result).length!==2 || typeof result.outcome!=='string' || !Object.hasOwn(contract,result.outcome) ||
      !validObject(result.refs)) throw new Error('Invalid structured result');
  const expected=contract[result.outcome];
  if (Object.keys(result.refs).length!==expected.length ||
      expected.some(k=>!Object.hasOwn(result.refs,k)||typeof result.refs[k]!=='string'||!result.refs[k].length||result.refs[k].includes('\0')))
    throw new Error('Invalid structured references');
  return result;
}
