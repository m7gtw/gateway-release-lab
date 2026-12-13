#!/usr/bin/env bash
# Fetch the authenticated ZIP by ID, verify its digest and unpack one bounded file.
set -euo pipefail
repo=m7gtw/gateway-release-lab
language=${1:?analysis language}; id=${2:?artifact ID}; digest=${3:?artifact digest}; out=${4:?private directory}
case "$language" in go) entry=go.sarif;; javascript-typescript) entry=javascript.sarif;; *) exit 1;; esac
[[ "$id" =~ ^[1-9][0-9]*$ && "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || exit 1
mkdir -m 700 "$out"
gh api --method GET "repos/$repo/actions/artifacts/$id/zip" | head -c 16777217 > "$out/archive.zip"
[[ "$(wc -c < "$out/archive.zip")" -le 16777216 ]] || exit 1
[[ "$(sha256sum < "$out/archive.zip" | cut -d' ' -f1)" == "${digest#sha256:}" ]] || exit 1
test "$(unzip -Z1 "$out/archive.zip")" = "$entry"
unzip -p "$out/archive.zip" "$entry" | head -c 67108865 > "$out/report.sarif"
[[ "$(wc -c < "$out/report.sarif")" -le 67108864 ]] || exit 1
if [[ "$language" == go ]]; then
  jq -e -f scripts/codeql-original/full-go.jq "$out/report.sarif" >/dev/null
else
  jq -e '.version=="2.1.0" and (.runs|length==1) and (.runs[0]|.conversion==null and .tool.driver.name=="CodeQL" and ((.automationDetails.id // "/language:javascript-typescript/")|test("^/language:javascript-typescript/?$")))' "$out/report.sarif" >/dev/null
fi
