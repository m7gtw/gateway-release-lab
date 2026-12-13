#!/usr/bin/env bash
# Verify the published identity and the navigable SARIF returned by GitHub.
set -euo pipefail
id=${1:?SARIF UUID};ref=${2:?expected ref};sha=${3:?expected commit};report=${4:?original}
[[ "$id" =~ ^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$ && "$sha" =~ ^[a-f0-9]{40}$ ]] || exit 1
[[ "$ref" == refs/heads/main || "$ref" =~ ^refs/pull/[1-9][0-9]*/merge$ ]] || exit 1
repo=m7gtw/gateway-release-lab
tool=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
gh api --method GET "repos/$repo/code-scanning/sarifs/$id" | jq -e '.processing_status=="complete" and ((.errors//[])|length==0)' >/dev/null
jq -e -f "$tool/full-go.jq" "$report" >/dev/null
counts=$(jq -ce '.runs[0]|{results:(.results|length),rules:([.tool.driver.rules[]?,.tool.extensions[]?.rules[]?]|length)}' "$report")
gh api --method GET "repos/$repo/code-scanning/analyses" -f sarif_id="$id" -f per_page=100 |
 jq -e --arg ref "$ref" --arg h "$sha" --arg s "$id" --argjson c "$counts" '
 select(length==1)|.[0]|select(.sarif_id==$s and .ref==$ref and .commit_sha==$h and
 .analysis_key==".github/workflows/codeql.yml:analyze" and .category=="/language:go" and
 (.environment|fromjson)=={"language":"go","build-mode":"manual"} and .tool.name=="CodeQL" and
 .tool.version=="2.27.6" and .error=="" and (.warning|type)=="string" and
 .rules_count==$c.rules and .results_count==$c.results)|{id,warning}' > "$tmp/analysis"
analysis=$(jq -er '.id|select(type=="number" and .>0 and floor==.)' "$tmp/analysis")
[[ "$analysis" =~ ^[1-9][0-9]*$ ]] || exit 1
warning=$(jq -er '.warning|select(.=="" or test("^[1-9][0-9]* relatedLocations were ignored\\z"))' "$tmp/analysis")
gh api --method GET "repos/$repo/code-scanning/analyses/$analysis" -H 'Accept: application/sarif+json' |
  head -c 67108865 > "$tmp/export"
[[ $(wc -c < "$tmp/export") -le 67108864 ]] || exit 1
jq -se --slurpfile original "$report" --arg warning "$warning" -f "$tool/export.jq" "$tmp/export" >/dev/null
