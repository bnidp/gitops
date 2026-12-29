# gitops

The rendered manifests of every app on the bnidp platform, one branch per environment. Kargo
renders an app's chart (`charts/app` of `bnidp/platform` with the `deploy/` values of the app
repository) and commits plain YAML here; Argo CD syncs it into the tenant namespaces. Nobody edits
the app directories by hand.

## Layout

```
apps/<team>/<app>/    rendered manifests of one app, on the branch of one environment
.github/              CODEOWNERS and the check of pull requests to prod
scripts/              the check
```

| Branch | Written by | How |
|---|---|---|
| `main` | people | pull request; holds `.github/`, `scripts/` and this README |
| `staging` | Kargo only | direct push of the rendered `apps/<team>/<app>/` after a release |
| `prod` | Kargo opens a pull request, a person of the owning team approves it | merge of that pull request |

`staging` and `prod` are created from `main`, not empty: GitHub reads `CODEOWNERS` and the
workflow from the base branch of a pull request, so both must contain `.github/` and `scripts/`.
Kargo must only add, replace or delete `apps/<team>/<app>/` and must keep everything else (no
whole-tree clear). When `main` changes `.github/` or `scripts/`, merge `main` into `staging`
directly and into `prod` through a pull request.

## The check of pull requests to `prod`

`.github/workflows/check-prod.yaml` runs `scripts/check-prod.sh` and fails the pull request when

- a changed path is not under `apps/<team>/<app>/`,
- the pull request changes more than one app,
- an `image:` in an added or changed YAML file is not pinned by digest (`<name>@sha256:<64 hex>`).

Its job is called `check`. Changes to the workflow, the script and `CODEOWNERS` need the platform
team (see `CODEOWNERS`), so a team approval cannot weaken the check.

## Rulesets to create on GitHub

Nothing here creates them. They need the Kargo GitHub App, installed on this repository with
Contents and Pull requests read and write, and the teams `platform` and `<team>` of the
organization.

**`main`**

- pull request required, one approval, review by code owners required
- block force pushes and deletion, linear history

**`staging`** (Kargo writes it)

- restrict updates: the only bypass actor is the Kargo GitHub App, which pushes directly
- block force pushes and deletion
- no other bypass; people change it by reverting through Kargo, not by pushing

**`prod`** (Kargo proposes, a team decides)

- pull request required, one approval, review by code owners required, stale approvals dismissed
  on new commits, approval of the most recent push required (the author cannot approve their own
  pull request, so the App's pull request always needs a person)
- required status check: `check` (the job of `check-prod.yaml`)
- block force pushes and deletion
- no bypass actors at all: the Kargo App opens pull requests from its own branches and cannot merge
  without an approval
- squash merge only

## CODEOWNERS

`*` belongs to `@bnidp/platform`. For every team add the line
`/apps/<team>/  @bnidp/<team> @bnidp/platform` when the team enters the catalog, on `main`, then
bring it to `prod`. The team name equals the team of the catalog and the GitHub team.
