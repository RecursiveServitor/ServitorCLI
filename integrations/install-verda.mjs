// Install one self-contained, read-only release. Never replace an existing version.
import {mkdirSync,mkdtempSync,readFileSync,writeFileSync,readdirSync,renameSync,rmSync,chmodSync} from 'node:fs';
import {homedir} from 'node:os';
import {join} from 'node:path';
import metadata from './verda/package.json' with {type:'json'};

const source=join(import.meta.dirname,'verda');
const root=join(homedir(),'.local/share/servitor/providers/verda');
const version=metadata.version;
if(!/^\d+\.\d+\.\d+$/.test(version))throw Error('Invalid release version');
mkdirSync(root,{recursive:true,mode:0o700});
const target=join(root,version);
const files=readdirSync(source).filter(n=>n==='package.json'||n.endsWith('.mjs')).sort();
const temp=mkdtempSync(join(root,'.install-'));
try {
  for(const name of files)writeFileSync(join(temp,name),readFileSync(join(source,name)),{mode:0o444});
  try {renameSync(temp,target);}
  catch(e) {
    if(!['ENOTEMPTY','EEXIST'].includes(e.code))throw e;
    if(JSON.stringify(readdirSync(target).sort())!==JSON.stringify(files)||
       files.some(n=>!readFileSync(join(target,n)).equals(readFileSync(join(temp,n)))))
      throw Error('Verda release differs. Bump the version before installing.');
  }
  chmodSync(target,0o555);
  console.log(target);
} finally {rmSync(temp,{recursive:true,force:true});}
