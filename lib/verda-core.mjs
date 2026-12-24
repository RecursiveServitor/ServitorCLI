// Standalone checkouts use their bundled source. Installed hosts explicitly opt in
// with a symlink. A missing or mismatched target must never silently fall back.
import {lstatSync} from 'node:fs';
import metadata from '../integrations/verda/package.json' with {type:'json'};
const link=new URL('../integrations/verda-installed',import.meta.url);
const installed=lstatSync(link,{throwIfNoEntry:false});
if(installed&&!installed.isSymbolicLink())throw Error('Expected Verda release link');
export const provider=installed
  ? await import(new URL('index.mjs',link.href+'/'))
  : await import('../integrations/verda/index.mjs');
if(provider.version!==metadata.version)throw Error('Verda release version mismatch');
export const {MODEL,validateResult,openRun}=provider;
