# Release guard

Production must only ship what CI and staging have already proved. Branch protection is not available on private repositories on the current plan, so the gate lives in the workflows.

## What it checks

[`release-guard.yml`](../.github/workflows/release-guard.yml) is a reusable workflow. Before any deploying job runs, it:

1. Reads the commit being shipped. If that commit skips CI (`[skip ci]`) it must be a single-parent release commit that changes only `release-files`: free text in `notes-files` (default `CHANGELOG.md`), version fields in JSON files, and top-level `version` lines in other files (for example `pubspec.yaml`; an indented dependency version is refused); CI is then read on its parent.
2. Waits until every check in `ci-checks` has succeeded on that commit (names in `skippable-checks` may also be skipped, for the tested-tree skip). Any other conclusion refuses the release at once.
   A name that appears on several check runs must pass on all of them.
3. Waits until every check in `staging-checks` has succeeded, on the released commit (`staging-on: released`, App Hosting auto-rollouts) or on the tested commit (`staging-on: tested`, push-triggered staging workflows).
4. Refuses a commit that is not on the default branch.

5. Reads every commit between the previous release and this one (`history`). `failures` (the default) refuses the release when a CI check failed on any of them and warns on cancelled or missing runs; `strict` refuses those too, for repositories whose CI never cancels a run on the default branch; `off` reads only the released commit. Version-only `[skip ci]` release commits are exempt.

It gives up after `wait-minutes` (default 45). The job runs on `runner`, else the org variable `CI_RUNNER`, else `ubuntu-latest`.

## Using it

```yaml
jobs:
  guard:
    uses: cuesoftinc/.github/.github/workflows/release-guard.yml@v1
    permissions:
      checks: read
      contents: read
    with:
      ci-checks: |
        gate · tested tree
        web · verify
      skippable-checks: web · verify
      staging-checks: App Hosting - Rollout (sandbox-e306a/us-central1/<backend>)

  release:
    needs: guard
    # ...
```

Deploy jobs must build or check out exactly the commit the guard verified: `${{ needs.guard.outputs.sha }}` (the release tag's commit), never `main` or a `:latest` image.

Every job that declares an environment, requests an OIDC token (job or workflow level), pushes an image, or runs a rollout, publish or apply command must need `guard`, called at a release tag (`@v1`) or `@main`. A job whose `if:` uses `always()`, `failure()` or `cancelled()` must need `guard` directly and also test `needs.guard.result == 'success'`.

## The check that fails the build

Add this job to the repository's CI workflow so a deploying job without the guard turns CI red:

```yaml
  release-guard-lint:
    uses: cuesoftinc/.github/.github/workflows/release-guard-lint.yml@v1
```

Run it locally with `python3 scripts/release_guard_lint.py <repo>/.github/workflows`. A workflow that deploys nothing can opt out with a comment line `# release-guard: exempt <reason>`; one job with `# release-guard: exempt-job <job-id> <reason>`.

The lint fails on a directory with no workflow, since a lint that read nothing proved nothing.

Test the lint itself with `tests/lint/run.sh`, and the guard with `tests/guard/retry.sh` and `tests/guard/history.sh`.

## When a release is refused

Read the guard's log. A failed CI check means fix main and release again. A failed or missing staging rollout means re-run the staging rollout for the same commit and re-run the release workflow. Do not bypass the guard.
