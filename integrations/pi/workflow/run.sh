#!/bin/bash
set -euo pipefail
umask 077
mode=full
if [[ $# == 1 && $1 == --managed ]]; then
  mode=managed
elif [[ $# == 2 && $1 == --replay ]]; then
  mode=replay
  patch=$(realpath "$2")
elif [[ $# != 0 ]]; then echo "Usage: run.sh [--managed | --replay operator.patch]" >&2; exit 2; fi
here=$(dirname "$(realpath "$0")")
source_repo=$(git -C "$here" rev-parse --show-toplevel)
export PATH="$source_repo/bin:$PATH"
lab=$(mktemp -d "$HOME/servitor-activity.XXXXXXXX")
echo "$lab"
id="activity-$(basename "$lab" | cut -d. -f2 | tr A-Z a-z)"
git clone -q --no-local --no-checkout "$source_repo" "$lab/repo"
cd "$lab/repo"
git remote remove origin
git checkout -qb trial 873db8e82a11a0118084d780618c94aac77e9282
echo .servitor/ >>.git/info/exclude
cat "$here"/{dom,visible,report}.txt >check.mjs
git add check.mjs
git commit -qm 'Fixture for execution activity acceptance'
refs=()
if [[ $mode == managed ]]; then
  git init -q --bare "$lab/remote.git"
  git remote add origin "$lab/remote.git"
  git branch verified-feature HEAD
  git push -q origin verified-feature
  servitor telos spec publish --title "Attempt activity" --body-file "$here/spec.txt" >../spec.json
  servitor telos work create --spec-id "$(node -p "require('../spec.json').id")" --spec-revision 1 --instructions-file "$here/spec.txt" --criteria-file "$here/spec.txt" >../work.json
  refs=(--ref "work=$(node -p "require('../work.json').ref")")
fi
if [[ $mode == replay ]]; then
  git apply --include="web/public/*" "$patch"
  git diff --check
  if git diff --quiet; then echo "Empty replay" >&2; exit 1; fi
fi
node "$here/configure.mjs" "$mode"
node "$here/../register-experiment.mjs" "$id" "$lab/manifest.json" >../registration.json
cp "$here/repair.md" .servitor/
if [[ $mode == managed ]]; then echo '{"provider":"git","options":{"remote":"origin"}}' >.servitor/workspace.json; fi
echo '{"version":1,"recovery":{"provider":"verda"}}' >.servitor/workflows.json
echo '{"mode":"measured","objective":"Activity workflow","operation_id":"'$id'","allocations":[{"resource":"verda-experiments","unit":"cost_ceiling_microusd","amount":1000000}]}' >../grant.json
servitor authorization create --file ../grant.json >../auth.json
auth=$(node -p "require('../auth.json').authorization_id")
servitor workflow definition publish --id activity --expected 0 --file ../definition.json >../published.json
servitor workflow instance start --id activity --definition activity --revision 1 --authorization-id "$auth" "${refs[@]}" >../start.json
node "$here/drive.mjs"
