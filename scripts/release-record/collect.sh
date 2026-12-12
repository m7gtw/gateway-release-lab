#!/usr/bin/env bash
# Read the exact lab promotion and reconstruct its three policy and site files.
# generate writes only to an empty caller-owned directory. verify compares Git blobs.
set -euo pipefail
mode=${1:?generate or verify}; base=${2:?base SHA}; head=${3:?head SHA}; out=${4:?empty output directory}
repo=m7gtw/gateway-release-lab
tag=v0.1.8
version=0.1.8
post="site/landing/src/content/blog/en/m7gtw-${version//./-}.md"
baseline=scripts/release-content-baseline.json
[[ "$mode" == generate || "$mode" == verify ]]
[[ "$base" =~ ^[0-9a-f]{40}$ && "$head" =~ ^[0-9a-f]{40}$ ]]
[[ "$(git rev-parse HEAD)" == "$base" ]]
mkdir "$out"
read_api(){ gh api --method GET "repos/$repo/$1"; }
source_sha=$(read_api "git/ref/tags/$tag" | jq -er --arg ref "refs/tags/$tag" 'select(.ref==$ref and .object.type=="commit")|.object.sha|select(test("^[0-9a-f]{40}$"))')
[[ "$(git rev-parse "refs/tags/$tag^{commit}")" == "$source_sha" ]]
git merge-base --is-ancestor "$source_sha" "$base"
[[ "$(git show "$source_sha:release/next-version")" == "$version" ]]
[[ "$(git show "$base:release/next-version")" == "$version" ]]
# Locate the latest matching run, then pin both ID and successful attempt.
find_run(){
 local flow=$1 event=$2 branch=$3
 read_api "actions/workflows/$flow/runs?event=$event&branch=$branch&head_sha=$source_sha&per_page=100" |
  jq -er --arg repo "$repo" --arg p ".github/workflows/$flow" --arg sha "$source_sha" --arg event "$event" --arg branch "$branch" '
    select(.total_count==(.workflow_runs|length))|[.workflow_runs[]|select(.repository.full_name==$repo and .head_repository.full_name==$repo and .event==$event and .path==$p and .head_sha==$sha and .head_branch==$branch)]|max_by(.id)|select(.status=="completed" and .conclusion=="success" and .run_attempt==1)|.id|select(.>0)'
}
promotion=$(find_run release.yml push "$tag")
# A corrected candidate can come from another branch. Prove its exact
# parent, integrated PR, required CI jobs and the source of its build record.
source_parent=$(git show -s --format=%P "$source_sha")
[[ "$source_parent" =~ ^[0-9a-f]{40}$ ]]
candidate_run() {
  GOWORK=off GOTOOLCHAIN=local go run -mod=readonly ./scripts/check-integrated-ci \
    --candidate-base "$source_parent" --repository "$repo" --sha "$source_sha" --branches main
}
ci=$(candidate_run)
[[ "$ci" =~ ^[1-9][0-9]*$ ]]
read_api "actions/runs/$ci/artifacts?per_page=100" | jq -e --argjson ci "$ci" --arg sha "$source_sha" '
  select(.total_count==(.artifacts|length)) | [.artifacts[]|select(.name=="release-build-record")] |
  length==1 and (.[0]|.id>0 and .expired==false and .size_in_bytes>0 and (.digest|test("^sha256:[0-9a-f]{64}$")) and .workflow_run.id==$ci and .workflow_run.head_sha==$sha)' > /dev/null
read_api "actions/runs/$promotion/artifacts?per_page=100" > "$out/artifacts.json"
IFS=$'\t' read -r artifact hash < <(jq -er --argjson id "$promotion" --arg sha "$source_sha" '
 select(.total_count==(.artifacts|length))|[.artifacts[]|select(.name=="release-record")]|select(length==1)|.[0]|
 select(.expired==false and .size_in_bytes>0 and .size_in_bytes<=2097152 and .workflow_run.id==$id and .workflow_run.head_sha==$sha)|
 [.id,(.digest|select(test("^sha256:[0-9a-f]{64}$")))]|@tsv' "$out/artifacts.json")
[[ "$artifact" =~ ^[1-9][0-9]*$ ]]
read_api "actions/artifacts/$artifact/zip" > "$out/record.zip"
read_api "releases/tags/$tag" > "$out/page.json"
tool="$out/record-tool"
GOWORK=off GOTOOLCHAIN=local go build -mod=readonly -o "$tool" ./scripts/release-record
args=("$out/record.zip" "$out/page.json" "$hash" "$source_sha" "$promotion" "$ci")
"$tool" "${args[@]}" section > "$out/section"
"$tool" "${args[@]}" footer > "$out/footer"
for path in RELEASED.md "$baseline" "$post"; do
  [[ "$(git ls-tree "$base" -- "$path" | cut -d' ' -f1)" == 100644 ]]
done
git show "$base:RELEASED.md" > "$out/prior"
! grep -q '^## 0\.1\.8 (' "$out/prior" || exit 1
awk -v section="$out/section" '/^## / && !inserted {while ((getline line < section)>0) print line; close(section); inserted=1} {print} END {if (!inserted) exit 1}' "$out/prior" > "$out/RELEASED.md"
# Every referenced feature post and the release index were materialized by
# the candidate. Verify their exact tagged bytes, status, links and membership.
git diff --quiet "$source_sha" "$base" -- CHANGELOG.md site/landing/src/content/blog/en
PYTHONDONTWRITEBYTECODE=1 python3 -I - "$version" > "$out/feature-slugs" <<'FEATURES'
import importlib.util, pathlib, sys
root = pathlib.Path.cwd()
sys.path.insert(0, str(root / "scripts"))
import release_content as rc
spec = importlib.util.spec_from_file_location("record_content", root / "scripts/check-release-content.py")
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
version = sys.argv[1]
sections = rc.parse_changelog((root / "CHANGELOG.md").read_text(encoding="utf-8"))
if sum(section.name == version for section in sections) != 1:
    raise SystemExit("Missing unique tagged changelog section")
posts = rc.read_posts(root)
release = posts.get(rc.release_slug(version))
indices = [p for p in posts.values() if p.front.get("category") == "release" and p.front.get("version") == version]
if not release or indices != [release] or release.draft or not rc.links_release(release.body, version):
    raise SystemExit("Missing lab release post or version-specific link")
problems = gate.check_shipped(root, sections, posts, version)
if problems:
    raise SystemExit("\n".join(problems))
slugs = {slug for section in rc.shipped_sections(sections, version) for entry in section.entries for slug in entry.blog_slugs}
expected = {"cache-groups-one-suite-one-set-of-recordings", "cache-hit-savings-what-the-avoided-call-cost",
            "cache-only-requests-replay-and-never-spend"}
if not expected.issubset(slugs):
    raise SystemExit("The tagged changelog omits a required runtime feature post")
for slug in sorted(slugs):
    print(slug)
FEATURES
git show "$source_sha:$post" > "$out/post.md"
grep -Fxq 'draft: false' "$out/post.md"
printf '\n' >> "$out/post.md"
cat "$out/footer" >> "$out/post.md"
mkdir -p "$out/tag/internal/config"
# Validate the exact tagged sources before extracting them into a fresh private directory.
git ls-tree -z "$source_sha:internal/config" > "$out/config-entries"
while IFS= read -r -d '' entry; do
  file=${entry#*$'\t'}
  [[ "$file" == *.go ]] || continue
  [[ "$file" =~ ^[a-zA-Z0-9_]+\.go$ && "$entry" == '100644 blob '* ]]
done < "$out/config-entries"
git archive "$source_sha" -- ':(glob)internal/config/*.go' | tar -x -C "$out/tag"
"$tool" baseline "$out/tag" "$source_sha" > "$out/baseline.json"
if [[ "$mode" == verify ]]; then
  [[ "$(git show -s --format=%P "$head")" == "$base" ]]
  printf '%s\0' RELEASED.md "$baseline" "$post" | LC_ALL=C sort -z > "$out/want"
  git diff --no-renames --name-only -z "$base" "$head" > "$out/got"
  cmp "$out/want" "$out/got"
  for pair in "RELEASED.md:RELEASED.md" "$baseline:baseline.json" "$post:post.md"; do
    path=${pair%:*}
    [[ "$(git ls-tree "$head" -- "$path" | cut -d' ' -f1)" == 100644 ]]
    git show "$head:$path" | cmp - "$out/${pair#*:}"
  done
fi
[[ "$(candidate_run)" == "$ci" && "$(find_run release.yml push "$tag")" == "$promotion" ]]
[[ "$(read_api "git/ref/tags/$tag" | jq -er '.object.sha')" == "$source_sha" ]]
jq -n --arg repo "$repo" --arg t "$tag" --arg source "$source_sha" --argjson release "$promotion" --argjson ci "$ci" --argjson artifact "$artifact" --arg hash "$hash" '{repository:$repo,tag:$t,source_sha:$source,release_run_id:$release,candidate_ci_id:$ci,record_artifact_id:$artifact,record_artifact_digest:$hash}' > "$out/receipt.json"
