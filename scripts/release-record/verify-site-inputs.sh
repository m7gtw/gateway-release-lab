#!/usr/bin/env bash
# Used by the collector running from the protected base. The last argument is
# the private output directory where that collector reconstructed the record.
set -euo pipefail
source_sha=${1:?tag commit}
base=${2:?base commit}
head=${3:?proposed record commit}
proof=${4:?generated record directory}
for commit in "$source_sha" "$base" "$head"; do [[ "$commit" =~ ^[0-9a-f]{40}$ ]]; done
[[ "$(git rev-parse HEAD)" == "$base" && "$(git show -s --format=%P "$head")" == "$base" ]]
# Compare all tracked files and modes, including dotfiles, workflows, lockfiles
# and generators, with the source of the actual first Pages deployment.
git merge-base --is-ancestor "$source_sha" "$base"
[[ "$(git rev-parse "$source_sha^{tree}")" == "$(git rev-parse "$base^{tree}")" ]]
printf '%s\0' RELEASED.md scripts/release-content-baseline.json > "$proof/expected-paths"
git diff --ignore-submodules=none --no-renames --name-only -z "$base" "$head" > "$proof/record-paths"
cmp "$proof/expected-paths" "$proof/record-paths"
for pair in RELEASED.md:RELEASED.md scripts/release-content-baseline.json:baseline.json; do
  path=${pair%:*}
  for commit in "$base" "$head"; do
    [[ "$(git ls-tree "$commit" -- "$path" | cut -d' ' -f1)" == 100644 ]]
  done
  git cat-file blob "$head:$path" | cmp - "$proof/${pair#*:}"
done
