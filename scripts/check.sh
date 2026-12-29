#!/usr/bin/env bash
# Checks a pull request to main. One that changes anything in apps/ must be opened by Kargo and change
# exactly one file, apps/<team>/<app>/<staging|prod>.yaml, in the shape Kargo writes. The commits it names
# must be on main of their repositories: GitHub also serves commits of forks through the parent repository.
#
# Usage: check.sh <head-sha> <author>   (in a clone with main checked out that has the head commit; needs
# gh, yq and GITHUB_REPOSITORY)
set -euo pipefail

fail() {
  echo "::error::$1"
  exit 1
}

[[ $# -eq 2 ]] || fail "usage: check.sh <head-sha> <author>"
head=$1
author=$2

mapfile -d '' changed < <(git diff --name-only -z --no-renames "HEAD...${head}")
[[ ${#changed[@]} -gt 0 ]] || fail "the pull request changes nothing"

in_apps=0
for path in "${changed[@]}"; do [[ $path != apps/* ]] || in_apps=$((in_apps + 1)); done
if [[ $in_apps -eq 0 ]]; then
  echo "ok: no app changes"
  exit 0
fi

[[ ${#changed[@]} -eq 1 ]] || fail "one app and one environment per pull request, this one changes: ${changed[*]}"
file=${changed[0]}
path_re='^apps/([a-z][a-z0-9-]{1,18}[a-z0-9])/([a-z][a-z0-9-]{1,38}[a-z0-9])/(staging|prod)\.yaml$'
[[ $file =~ $path_re ]] || fail "${file} is not apps/<team>/<app>/<staging|prod>.yaml"
team=${BASH_REMATCH[1]}
app=${BASH_REMATCH[2]}
env=${BASH_REMATCH[3]}
# Staging needs no approval, so without this anyone with write access could deploy to any team's staging.
[[ $author == "bnidp-platform[bot]" ]] || fail "${file} is written by Kargo only, not by ${author}"

release=$(git show "${head}:${file}") || fail "${file} must not be deleted"
keys=$(yq 'keys | sort | join(" ")' <<<"$release")
[[ $keys == "appCommit chartCommit digest version" ]] || fail "${file} has the keys: ${keys}"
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

if [[ $env == prod ]]; then
  staging=$(git show "HEAD:${file%prod.yaml}staging.yaml") || fail "${app} has no release in staging"
  [[ $(yq -o json 'sort_keys(.)' <<<"$release") == "$(yq -o json 'sort_keys(.)' <<<"$staging")" ]] ||
    fail "staging runs $(yq .version <<<"$staging") with other commits or another digest than this ${version}"
  # Without the ruleset of the team, which Crossplane makes, nobody would have to approve.
  rule="[\"apps/${team}/*/prod.yaml\"]"
  rules=$(gh api --paginate "repos/${GITHUB_REPOSITORY}/rules/branches/main" --jq '.[]
    | select(.type == "pull_request") | .parameters.required_reviewers[]?
    | select(.minimum_approvals > 0) | .file_patterns | tojson') || fail "cannot read the rules of main"
  grep --quiet --line-regexp --fixed-strings "$rule" <<<"$rules" || fail "no ruleset makes team ${team} approve ${file}"
fi

echo "ok: ${file} ${version}"
