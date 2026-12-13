#!/usr/bin/env bash
# Offline fixture for the candidate-to-main handoff. Only this temporary Git tree is used.
set -euo pipefail
tool=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" GIT_CONFIG_NOSYSTEM=1 DATA="$dir" PATH="$dir:$PATH"
mkdir -p "$HOME" "$dir/tree"; cd "$dir/tree"
git init -q; git config user.name Fixture; git config user.email fixture@localhost
mkdir -p scripts/codeql-original
cp "$tool/full-go.jq" scripts/codeql-original/
git add .; git commit -qm base; base=$(git rev-parse HEAD)
echo 'package feature' > feature.go; git add feature.go; git commit -qm candidate; head=$(git rev-parse HEAD)
tree=$(git rev-parse 'HEAD^{tree}'); git checkout -q --detach "$base"
repo=m7gtw/gateway-release-lab; uuid=00000000-0000-0000-0000-000000000001
merge=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
cat > "$dir/gh" <<'GH'
#!/bin/sh
set -eu
[ "$1 $2 $3" = 'api --method GET' ] || exit 3
case "$4" in
  */pulls) f=prs;; */workflows/codeql.yml/runs) f=run;; */attempts/1/jobs) f=jobs;;
  */code-scanning/sarifs/*) f=state;; */code-scanning/analyses) f=analysis;;
  */git/commits/*) f=merge;; */runs/53/artifacts) f=artifacts;; */artifacts/17/zip) f=archive.zip;;
  *) exit 4;;
esac
cat "$DATA/$f"
GH
chmod +x "$dir/gh"
jq -cn --arg r "$repo" --arg h "$head" '[{state:"closed",merged_at:"2026-01-01T00:00:00Z",number:7,merge_commit_sha:$h,base:{repo:{full_name:$r},ref:"main"},head:{repo:{full_name:$r},ref:"candidate-0.1.9-full",sha:$h}}]' > "$dir/prs"
jq -cn --arg r "$repo" --arg h "$head" '{total_count:1,workflow_runs:[{id:53,run_attempt:1,status:"completed",conclusion:"success",repository:{full_name:$r},head_repository:{full_name:$r},path:".github/workflows/codeql.yml",head_branch:"candidate-0.1.9-full",head_sha:$h,event:"pull_request"}]}' > "$dir/run"
jq -cn --arg id "$uuid" 'def job($n;$s):{name:$n,run_id:53,run_attempt:1,conclusion:"success",steps:[$s[]|{name:.,conclusion:"success"}]};{total_count:2,jobs:[job("Capture complete Go analysis";["Analyze all Go queries without publishing","Keep the original Go report"]),job("CodeQL (go)";["Publish the original report for go","Processed full Go SARIF "+$id+" from artifact 17"])]}' > "$dir/jobs"
jq -cn '{processing_status:"complete",errors:null}' > "$dir/state"
jq -cn --arg id "$uuid" --arg m "$merge" '[{sarif_id:$id,ref:"refs/pull/7/merge",commit_sha:$m,analysis_key:".github/workflows/codeql.yml:analyze",category:"/language:go",environment:"{\"language\":\"go\",\"build-mode\":\"manual\"}",tool:{name:"CodeQL",version:"2.27.6"},error:"",warning:"",rules_count:1,results_count:0}]' > "$dir/analysis"
jq -cn --arg m "$merge" --arg b "$base" --arg h "$head" --arg t "$tree" '{sha:$m,parents:[{sha:$b},{sha:$h}],tree:{sha:$t}}' > "$dir/merge"
jq -cn '{version:"2.1.0",runs:[{automationDetails:{id:"/language:go/"},tool:{driver:{name:"CodeQL",semanticVersion:"2.27.6"},extensions:[{name:"codeql/go-queries",rules:[{id:"test-rule"}]}]},results:[]}]}' > "$dir/go.sarif"
mkdir "$dir/zip"; cp "$dir/go.sarif" "$dir/zip/"
(cd "$dir/zip"; git init -q; git add go.sarif; git archive --format=zip "$(git write-tree)" > "$dir/archive.zip")
digest=sha256:$(sha256sum < "$dir/archive.zip" | cut -d' ' -f1)
jq -cn --arg h "$head" --arg d "$digest" '{total_count:1,artifacts:[{name:("full-go-7-"+$h+"-1"),id:17,workflow_run:{id:53,head_sha:$h},digest:$d,expired:false,size_in_bytes:1000}]}' > "$dir/artifacts"
proof(){ bash "$tool/prove.sh" "$head" "$base" "$dir/$1"; }
proof good | grep -Fx 'artifact=17'
bash "$tool/receive.sh" go 17 "$digest" "$dir/received"
cmp "$dir/go.sarif" "$dir/received/report.sarif"
bash "$tool/processed.sh" "$uuid" refs/pull/7/merge "$merge" "$dir/go.sarif"
substitute(){ cp "$dir/$1" "$dir/prior"; jq "$2" "$dir/prior" > "$dir/$1"; }
case_id=0
for bad in 'merge|.tree.sha="other"' 'merge|.parents|=reverse' 'run|.workflow_runs[0].run_attempt=2' 'jobs|.jobs[1].steps[1].name|=sub("17$";"19")' 'analysis|.[0].tool.version="0"' 'prs|.[0].head.repo.full_name="foreign/repo"'; do
  f=${bad%%|*}; substitute "$f" "${bad#*|}"
  case_id=$((case_id+1))
  if proof "bad-$case_id"; then exit 10; fi
  mv "$dir/prior" "$dir/$f"
done
for change in '.runs[0].conversion={}' '.runs[0].properties.incrementalMode="diff-informed"' '.runs[0].tool.extensions+=[{name:"codeql-action/pr-diff-range"}]' '.runs[0].results=[{}]'; do
  if jq "$change" "$dir/go.sarif" | jq -e -f "$tool/full-go.jq" >/dev/null; then exit 11; fi
done
if bash "$tool/processed.sh" "$uuid" refs/heads/main "$head" "$dir/go.sarif"; then exit 12; fi
# Rehearsing a backend change uses the same protected origin and tree proof.
for ref in measure-backend-abc123 untrusted-ref; do
  jq --arg ref "$ref" '.[0].head.ref=$ref' "$dir/prs" > "$dir/next"; mv "$dir/next" "$dir/prs"
  jq --arg ref "$ref" '.workflow_runs[0].head_branch=$ref' "$dir/run" > "$dir/next"; mv "$dir/next" "$dir/run"
  if [[ "$ref" == measure-backend-abc123 ]]; then
    proof backend | grep -Fx 'artifact=17'
  elif proof untrusted; then exit 13; fi
done
echo 'Verified original handoff, source identity, negative receipts and processed ref.'
