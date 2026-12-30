#!/usr/bin/env bash
# Checks a pull request to main. One that changes anything in apps/ must be opened by Kargo and change
# exactly one file, apps/<team>/<app>/<staging|prod>.yaml, in the shape Kargo writes, or only delete files of apps
# that are no longer in the catalog of bnidp/platform. The commits it names
# must be on main of their repositories: GitHub also serves commits of forks through the parent repository.
# The image must be the one that app-release.yaml signed for this version of this app: in a repository that
# apps share, everybody who can push to it can also push any image, also a signed one, under the name of another.
#
# Usage: check.sh <head-sha> <author>   (in a clone with main checked out that has the head commit; needs
# gh, yq, jq, cosign and GITHUB_REPOSITORY)
set -euo pipefail

fail() {
  echo "::error::$1"
  exit 1
}

# platform_file <path>: a file on main of bnidp/platform.
platform_file() {
  gh api "repos/bnidp/platform/contents/$1" --header 'Accept: application/vnd.github.raw+json' || fail "cannot read $1 of bnidp/platform"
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

# What left the catalog: a pull request that only deletes, by anyone. Argo CD reads these files no more.
mapfile -d '' deleted < <(git diff --name-only -z --no-renames --diff-filter=D "HEAD...${head}")
if [[ ${#deleted[@]} -eq ${#changed[@]} && $in_apps -eq ${#changed[@]} ]]; then
  teams=$(gh api repos/bnidp/platform/contents/catalog/teams --jq '.[].name') || fail "cannot list the catalog of bnidp/platform"
  for path in "${deleted[@]}"; do
    IFS=/ read -r _ team app _ <<<"$path"
    grep --quiet --line-regexp --fixed-strings "${team}.yaml" <<<"$teams" || continue
    apps=$(platform_file "catalog/teams/${team}.yaml" | yq '.apps[].name')
    ! grep --quiet --line-regexp --fixed-strings "$app" <<<"$apps" ||
      fail "${path} must not be deleted: the catalog of bnidp/platform still has ${app} of team ${team}"
  done
  echo "ok: ${#deleted[@]} files of apps that left the catalog"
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

# was_in_staging <file> <release>: now or earlier, so that prod can go back without touching staging.
was_in_staging() {
  local wanted commit
  wanted=$(yq -o json 'sort_keys(.)' <<<"$2")
  while IFS= read -r commit; do
    [[ $(git show "${commit}:$1" | yq -o json 'sort_keys(.)') != "$wanted" ]] || return 0
  done < <(git log --max-count 100 --diff-filter d --format=%H HEAD -- "$1")
  return 1
}

catalog=$(platform_file "catalog/teams/${team}.yaml")
entry=$(yq --output-format json <<<"$catalog" | jq --compact-output --arg app "$app" '.apps[] | select(.name == $app)')
[[ -n $entry ]] || fail "the catalog of bnidp/platform has no app ${app} of team ${team}"
# An app has a repository of its own, or a folder of one, where the tag also names the app.
repository=$(jq --raw-output '"bnidp/" + (.repository // .name)' <<<"$entry")
tag=$(jq --raw-output --arg version "$version" '(if .repository then .name + "-" else "" end) + $version' <<<"$entry")

on_main bnidp/platform "$chart"
on_main "$repository" "$values"
tagged=$(gh api "repos/${repository}/commits/${tag}" --jq .sha) || fail "${repository} has no tag ${tag}"
[[ $tagged == "$values" ]] || fail "appCommit ${values} is not the commit of ${tag} (${tagged})"

# is_signed: one signature says all of it. The releases of app-release.yaml that count are those of admission,
# and never "any": a fork's workflow is reachable through the parent repository.
is_signed() {
  local policy signer
  policy=$(platform_file policies/image-signatures.yaml)
  while IFS= read -r signer; do
    ! cosign verify "ghcr.io/bnidp/${app}@${digest}" \
      --certificate-oidc-issuer https://token.actions.githubusercontent.com \
      --certificate-identity "$signer" \
      --certificate-github-workflow-repository "$repository" \
      --certificate-github-workflow-ref "refs/tags/${tag}" \
      --certificate-github-workflow-sha "$values" >/dev/null || return 0
  done < <(yq '.spec.attestors[].cosign.keyless.identities[].subject' <<<"$policy")
  return 1
}
is_signed || fail "ghcr.io/bnidp/${app}@${digest} is not the image that app-release.yaml signed for ${tag} of ${repository}"

if [[ $env == prod ]]; then
  was_in_staging "${file%prod.yaml}staging.yaml" "$release" ||
    fail "this ${version} (digest and commits) never ran in staging: not among its last 100 releases"
  # Without the ruleset of the team, which Crossplane makes, nobody would have to approve.
  rule="[\"apps/${team}/*/prod.yaml\"]"
  rules=$(gh api --paginate "repos/${GITHUB_REPOSITORY}/rules/branches/main" --jq '.[]
    | select(.type == "pull_request") | .parameters.required_reviewers[]?
    | select(.minimum_approvals > 0) | .file_patterns | tojson') || fail "cannot read the rules of main"
  grep --quiet --line-regexp --fixed-strings "$rule" <<<"$rules" || fail "no ruleset makes team ${team} approve ${file}"
fi

echo "ok: ${file} ${version}"
