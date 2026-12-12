#!/bin/sh
# Lab qualification only. Inspect headers on responses from the gateway's
# real handler with its test configuration. No external endpoint is contacted.
. "$(dirname "$0")/lib.sh"
ci_console
report="$RUNNER_TEMP/passive-headers.jsonl"
go test -count=1 -json -run '^TestBaselineSecurityHeadersOnEveryAnswer$' ./internal/gateway > "$report" || { tail -20 "$report"; exit 1; }
jq -es 'any(.[]; .Action=="pass" and .Test=="TestBaselineSecurityHeadersOnEveryAnswer" and .Package=="github.com/m7gtw/gateway/internal/gateway")' "$report"
