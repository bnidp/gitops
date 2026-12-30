# gitops

Which version of every app runs where on the bnidp platform, one small file per app and environment. Kargo
writes them; Argo CD runs Helm (`charts/app` of `bnidp/platform` with the `deploy/` values of the app
repository) at exactly the commits a file names. Nobody edits these files by hand.

```yaml
version: v0.3.0
digest: sha256:...    # the image
chartCommit: ...      # bnidp/platform, charts/app
appCommit: ...        # the app repository, deploy/
```

## Layout

```
apps/<team>/<app>/staging.yaml    what the app runs in staging
apps/<team>/<app>/prod.yaml       what the app runs in prod
.github/                          CODEOWNERS, the rulesets and the workflow of the check
scripts/                          the check
```

There is one branch, `main`, and everything reaches it by pull request:

| Change | Opened by | Merged |
|---|---|---|
| `staging.yaml` | Kargo, after a release | by Kargo, as soon as the check passes |
| `prod.yaml` | Kargo, when someone promotes | by a person, after a member of the owning team approves |
| anything outside `apps/` | people | after the platform team approves |

To take a version back, promote the older one to prod again in Kargo. It was in staging before, so it need not go there again.

## The check

`.github/workflows/check.yaml` runs `scripts/check.sh` on every pull request to `main`. One that touches
nothing in `apps/` passes, and so does one that only deletes files of apps that are no longer in the catalog of
`bnidp/platform`. Any other fails unless

- Kargo opened it,
- it changes one file only: one app, one environment,
- the file has exactly the four fields above, well-formed,
- the chart commit is on `main` of `bnidp/platform`, and the app commit is the one its version tag names on
  `main` of the app repository. Which repository that is says the catalog of `bnidp/platform`; where apps share
  one, the tag is `<app>-v<version>`,
- the image has a signature that `app-release.yaml` made for that tag, commit and repository, at a commit that
  admission accepts too (`policies/image-signatures.yaml` of `bnidp/platform`),
- for prod: the release is or was in `staging.yaml` of the app on `main`, so a rollback is possible, and a ruleset makes the team approve.

The script is always the one on `main`, so a pull request that edits it is judged by the version before the
edit. The workflow file is the one of the pull request, as GitHub does it. What protects both is that any
change outside `apps/` needs the platform team, whatever the check says.

## Rulesets

`.github/rulesets/` holds what the platform team applies by hand, with
`gh api --method PUT repos/bnidp/gitops/rulesets/<id> --input <file>` (`POST` without an ID creates one).

| Ruleset | Demands | Bypass |
|---|---|---|
| `main` | pull request, the check, squash merge, no force push, no deletion | nobody |
| `main: platform files` | approval by the code owner, which is the platform team for everything outside `apps/` | organization admins, in a pull request |
| `prod: team <team>` | approval by the team for `apps/<team>/*/prod.yaml`; made by Crossplane from the catalog of `bnidp/platform` | nobody |
| `branches` | only Kargo and the platform team create or update other branches | those two |

The bypass is there because the platform team has one member, who cannot approve their own pull requests. It
means that an admin alone can change the check, `CODEOWNERS` and this page; it does not reach the check
itself or the approval of prod. Remove it when the team has a second member.

`branches` protects the check: a workflow on any branch of this repository could report a passed `check` for a
pull request. A team needs write access for its approval to count, but it has nothing to push here.
