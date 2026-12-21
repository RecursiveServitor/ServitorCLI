#!/bin/bash
set -euo pipefail
oid=$(git rev-parse HEAD)
test "$(git hash-object crates.mjs)" = "$(git rev-parse HEAD:crates.mjs)"
actual=$(node crates.mjs 23 10)
test "$actual" = 'full=2 loose=3 crates=3'
printf 'commit %s\nnode crates.mjs 23 10\nexit 0\n%s\nBinary transport fixture follows\n' "$oid" "$actual"
node -e 'const b=Buffer.alloc(65536); for(let i=0;i<b.length;i++) b[i]=i%256; for(let i=0;i<128;i++) process.stdout.write(b)'
