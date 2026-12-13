#!/usr/bin/env bash
# Runs only from the previous protected main commit. Read-only REST calls.
# A nonzero exit leaves the original main analysis selected.
set -euo pipefail
repo=m7gtw/gateway-release-lab
path=.github/workflows/codeql.yml
tool=$(cd "$(dirname "$0")" && pwd)
head=${1:?integrated head}; base=${2:?previous protected head}; dir=${3:?private receipt directory}
[[ "$head" =~ ^[a-f0-9]{40}$ && "$base" =~ ^[a-f0-9]{40}$ && "$(git rev-parse HEAD)" == "$base" ]] || exit 1
[[ "$(git show -s --format=%P "$head")" == "$base" ]] || exit 1
git diff --quiet "$base" "$head" -- .github scripts/codeql-original scripts/ci-changes scripts/ci-local scripts/ci-tools.lock.json scripts/security-inputs.lock.json .gitattributes ':(glob)**/.gitattributes' .gitmodules go.mod go.sum go.work go.work.sum vendor ':(glob)**/go.mod' ':(glob)**/go.work' ':(glob)**/go.sum' ':(glob)**/go.work.sum'
mkdir -m 700 "$dir"
api(){ gh api --method GET "repos/$repo/$1" "${@:2}"; }
api "commits/$head/pulls" -f per_page=100 > "$dir/prs"
IFS=$'\t' read -r pr branch < <(jq -er --arg r "$repo" --arg h "$head" '
 select(length<100)|[.[]|select(.merged_at!=null and .state=="closed" and .base.repo.full_name==$r and .base.ref=="main" and .head.repo.full_name==$r and .head.sha==$h and .merge_commit_sha==$h)]|
 select(length==1)|.[0]|[(.number|select(type=="number" and .>0)),(.head.ref|select(test("^candidate-0[.]1[.](9|10)-full(-[a-z0-9]+)?$") or test("^measure-backend-[a-z0-9]+$")))]|@tsv' "$dir/prs")
[[ "$pr" =~ ^[1-9][0-9]*$ && -n "$branch" ]] || exit 1
if [[ "$branch" == candidate-* ]]; then
  version=$(git show "$head:release/next-version")
  [[ "$version" == 0.1.9 || "$version" == 0.1.10 ]] || exit 1
  suffix=${branch#"candidate-$version-full"}
  [[ "$suffix" != "$branch" && ( -z "$suffix" || "$suffix" =~ ^-[a-z0-9]+$ ) ]] || exit 1
fi
latest(){
 api actions/workflows/codeql.yml/runs -f event=pull_request -f head_sha="$head" -f branch="$branch" -f per_page=100 |
 jq -er --arg r "$repo" --arg h "$head" --arg path "$path" --arg branch "$branch" '
 select(.total_count==(.workflow_runs|length))|[.workflow_runs[]|select(.repository.full_name==$r and .head_repository.full_name==$r and .path==$path and .head_branch==$branch and .head_sha==$h and .event=="pull_request")]|max_by(.id)|select(.conclusion=="success" and .status=="completed" and .run_attempt==1)|.id|select(type=="number" and .>0)'
}
run=$(latest)
api "actions/runs/$run/attempts/1/jobs" -f per_page=100 > "$dir/jobs"
# GitHub records step names from the official uploader's separate job runner.
# Its UUID identifies the exact, completely processed analysis.
IFS=$'\t' read -r sarif uploaded < <(jq -er --argjson run "$run" '
 def checked($n): any(.steps[]; .name==$n and .conclusion=="success");
 select(.total_count==(.jobs|length))|.jobs |
 select(any(.[]; .name=="Capture complete Go analysis" and .run_id==$run and .run_attempt==1 and .conclusion=="success" and checked("Analyze all Go queries without publishing") and checked("Keep the original Go report"))) |
 [.[]|select(.name=="CodeQL (go)" and .run_id==$run and .run_attempt==1 and .conclusion=="success" and checked("Publish the original report for go"))|.steps[]|select(.conclusion=="success")|.name|capture("^Processed full Go SARIF (?<id>[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}) from artifact (?<artifact>[1-9][0-9]*)$")]|select(length==1)|.[0]|[.id,.artifact]|@tsv' "$dir/jobs")
api "code-scanning/sarifs/$sarif" | jq -e '.processing_status=="complete" and ((.errors//[])|length==0)' >/dev/null
api code-scanning/analyses -f sarif_id="$sarif" -f per_page=100 > "$dir/analysis"
merge=$(jq -er --arg ref "refs/pull/$pr/merge" --arg sarif "$sarif" '
 select(length==1)|.[0]|select(.sarif_id==$sarif and .ref==$ref and .analysis_key==".github/workflows/codeql.yml:analyze" and .category=="/language:go" and (.environment|fromjson)=={"language":"go","build-mode":"manual"} and .tool.name=="CodeQL" and .tool.version=="2.27.6" and .error=="" and .rules_count>0)|.commit_sha|select(test("^[a-f0-9]{40}$"))' "$dir/analysis")
tree=$(git rev-parse "$head^{tree}")
api "git/commits/$merge" | jq -e --arg b "$base" --arg h "$head" --arg t "$tree" --arg m "$merge" '.sha==$m and .tree.sha==$t and [.parents[].sha]==[$b,$h]' >/dev/null
api "actions/runs/$run/artifacts" -f per_page=100 > "$dir/artifacts"
IFS=$'\t' read -r artifact expected < <(jq -er --arg h "$head" --argjson run "$run" --arg n "full-go-$pr-$head-1" '
 select(.total_count==(.artifacts|length))|[.artifacts[]|select(.name==$n)]|select(length==1)|.[0]|select(.workflow_run.id==$run and .workflow_run.head_sha==$h and .expired==false and .size_in_bytes>0 and .size_in_bytes<=16777216)|[(.id|select(.>0)),(.digest|select(test("^sha256:[a-f0-9]{64}$")))]|@tsv' "$dir/artifacts")
[[ "$artifact" == "$uploaded" ]] || exit 1
bash "$tool/receive.sh" go "$artifact" "$expected" "$dir/original"
bash "$tool/processed.sh" "$sarif" "refs/pull/$pr/merge" "$merge" "$dir/original/report.sarif"
[[ "$(latest)" == "$run" ]] || exit 1
printf 'artifact=%s\nrun=%s\ndigest=%s\n' "$artifact" "$run" "$expected"
