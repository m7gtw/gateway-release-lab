#!/usr/bin/env bash
# Check the actual GitHub Security result before naming a report reusable.
set -euo pipefail
id=${1:?SARIF UUID};ref=${2:?expected ref};sha=${3:?expected commit};report=${4:?original}
[[ "$id" =~ ^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$ && "$sha" =~ ^[a-f0-9]{40}$ ]]
[[ "$ref" == refs/heads/main || "$ref" =~ ^refs/pull/[1-9][0-9]*/merge$ ]]
repo=m7gtw/gateway-release-lab
gh api --method GET "repos/$repo/code-scanning/sarifs/$id" | jq -e '.processing_status=="complete" and ((.errors//[])|length==0)' >/dev/null
counts=$(jq -ce '.runs[0]|{results:(.results|length),rules:([.tool.driver.rules[]?,.tool.extensions[]?.rules[]?]|length)}' "$report")
gh api --method GET "repos/$repo/code-scanning/analyses" -f sarif_id="$id" -f per_page=100 |
 jq -e --arg ref "$ref" --arg h "$sha" --arg s "$id" --argjson c "$counts" '
 length==1 and (.[0]|.sarif_id==$s and .ref==$ref and .commit_sha==$h and
 .analysis_key==".github/workflows/codeql.yml:analyze" and .category=="/language:go" and
 (.environment|fromjson)=={"language":"go","build-mode":"manual"} and .tool.name=="CodeQL" and
 .tool.version=="2.27.6" and .error=="" and .warning=="" and .rules_count==$c.rules and .results_count==$c.results)' >/dev/null
