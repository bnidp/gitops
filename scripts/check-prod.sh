#!/usr/bin/env bash
# Checks a pull request to `prod`: it touches only apps/<team>/<app>/, only one app, and every image
# in the files it adds or changes is pinned by digest.
#
# Usage: check-prod.sh <base-sha> <head-sha>   (run in a clone that has both commits)
set -euo pipefail

fail() {
  echo "::error::$1"
  exit 1
}

[[ $# -eq 2 ]] || fail "usage: check-prod.sh <base-sha> <head-sha>"
base=$1
head=$2

path_re='^apps/([a-z][a-z0-9-]{1,18}[a-z0-9])/([a-z][a-z0-9-]*)/.+$'
image_re='^[[:space:]-]*image:[[:space:]]*(.*)$'
digest_re='^[^[:space:]@]+@sha256:[0-9a-f]{64}$'

mapfile -d '' changed < <(git diff --name-only -z --no-renames "${base}...${head}")
[[ ${#changed[@]} -gt 0 ]] || fail "the pull request changes nothing"

declare -A apps=()
for path in "${changed[@]}"; do
  [[ $path =~ $path_re ]] || fail "${path} is outside apps/<team>/<app>/"
  apps["${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"]=1
done
[[ ${#apps[@]} -eq 1 ]] || fail "one app per pull request, this one changes: ${!apps[*]}"

# Deleted files have no content to check.
mapfile -d '' present < <(git diff --name-only --diff-filter=d -z --no-renames "${base}...${head}")
for path in "${present[@]}"; do
  [[ $path == *.yaml || $path == *.yml ]] || continue
  while IFS= read -r line; do
    [[ $line =~ $image_re ]] || continue
    # strip optional quotes and a trailing comment
    image=${BASH_REMATCH[1]%%[[:space:]]#*}
    image=${image//\"/}
    image=${image//\'/}
    [[ $image =~ $digest_re ]] || fail "${path}: image '${image}' is not pinned by digest (<name>@sha256:<64 hex>)"
  done < <(git show "${head}:${path}")
done

echo "ok: ${!apps[*]}"
