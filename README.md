# gitops

Which version of every app runs where on the bnidp platform, one branch per environment. Kargo writes
one small file per app; Argo CD runs Helm (`charts/app` of `bnidp/platform` with the `deploy/` values of
the app repository) at exactly the commits it names. Nobody edits these files by hand.

```yaml
version: v0.3.0
digest: sha256:...    # the image
chartCommit: ...      # bnidp/platform, charts/app
appCommit: ...        # the app repository, deploy/
```

## Layout

```
apps/<team>/<app>/release.yaml    what one app runs, on the branch of one environment
.github/              CODEOWNERS and the check of pull requests to prod
scripts/              the check
```

| Branch | Written by | How |
|---|---|---|
| `main` | people | pull request; holds `.github/`, `scripts/` and this README |
| `staging` | Kargo only | direct push of `release.yaml` after a release |
| `prod` | Kargo opens a pull request, a person of the owning team approves it | merge of that pull request |

`staging` and `prod` are created from `main`, not empty: GitHub reads `CODEOWNERS` and the
workflow from the base branch of a pull request, so both must contain `.github/` and `scripts/`.
Kargo must only add, replace or delete `apps/<team>/<app>/` and must keep everything else (no
whole-tree clear). When `main` changes,
`sync-prod.yaml` opens a pull request that brings everything outside `apps/` to `prod`. GitHub starts no
checks for a pull request opened by a workflow: close and reopen it, then approve.

## The check of pull requests to `prod`

`.github/workflows/check-prod.yaml` runs `scripts/check-prod.sh` and fails the pull request when

- it changes more than one app, or anything outside `apps/<team>/<app>/`,
- the app is left with anything but one well-formed `release.yaml`,
- the chart commit is not on `main` of `bnidp/platform`, or the app commit is not the one its version
  tag names on `main` of the app repository.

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
