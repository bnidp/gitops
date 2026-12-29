#!/usr/bin/env bash
# Checks a pull request to `prod`: it touches one app only, and leaves exactly one file for it,
# apps/<team>/<app>/release.yaml, in the shape Kargo writes. The commits it names must be on main of
# their repositories: GitHub also serves commits of forks through the parent repository.
#
# Usage: check-prod.sh <base-sha> <head-sha>   (in a clone that has both commits; needs gh and yq)
set -euo pipefail

fail() {
  echo "::error::$1"
  exit 1
}

[[ $# -eq 2 ]] || fail "usage: check-prod.sh <base-sha> <head-sha>"
base=$1
head=$2

path_re='^apps/([a-z][a-z0-9-]{1,18}[a-z0-9])/([a-z][a-z0-9-]{1,38}[a-z0-9])/.+$'
mapfile -d '' changed < <(git diff --name-only -z --no-renames "${base}...${head}")
[[ ${#changed[@]} -gt 0 ]] || fail "the pull request changes nothing"

# The checks themselves, brought over from main (sync-prod.yaml): no app may change along with them.
# CODEOWNERS sends everything outside apps/ to the platform team.
outside=0
for path in "${changed[@]}"; do [[ $path == apps/* ]] || outside=$((outside + 1)); done
if [[ $outside -eq ${#changed[@]} ]]; then
  echo "ok: no app changes"
  exit 0
fi

declare -A apps=()
for path in "${changed[@]}"; do
  [[ $path =~ $path_re ]] || fail "${path} is outside apps/<team>/<app>/"
  apps["${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"]=1
done
[[ ${#apps[@]} -eq 1 ]] || fail "one app per pull request, this one changes: ${!apps[*]}"
dir="apps/${!apps[*]}"
app=${dir##*/}

files=$(git ls-tree -r --name-only "$head" -- "$dir")
[[ $files == "${dir}/release.yaml" ]] || fail "${dir} must hold release.yaml only, it has: ${files:-nothing}"
release=$(git show "${head}:${dir}/release.yaml")

keys=$(yq 'keys | sort | join(" ")' <<<"$release")
[[ $keys == "appCommit chartCommit digest version" ]] || fail "release.yaml has the keys: ${keys}"
version=$(yq .version <<<"$release")
digest=$(yq .digest <<<"$release")
chart=$(yq .chartCommit <<<"$release")
values=$(yq .appCommit <<<"$release")
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version '${version}' is not v<major>.<minor>.<patch>"
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "digest '${digest}' is not sha256:<64 hex>"

# on_main <repository> <commit>
on_main() {
  local status
  [[ $2 =~ ^[0-9a-f]{40}$ ]] || fail "'$2' is not a full commit id"
  status=$(gh api "repos/$1/compare/main...$2" --jq .status) || fail "cannot compare $2 with main of $1"
  [[ $status == behind || $status == identical ]] || fail "$2 is not on main of $1 (${status})"
}
on_main bnidp/platform "$chart"
on_main "bnidp/${app}" "$values"
tagged=$(gh api "repos/bnidp/${app}/commits/${version}" --jq .sha) || fail "bnidp/${app} has no tag ${version}"
[[ $tagged == "$values" ]] || fail "appCommit ${values} is not the commit of ${version} (${tagged})"

echo "ok: ${dir} ${version}"
