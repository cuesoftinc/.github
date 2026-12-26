# Release guard

Production must only ship what CI and staging have already proved. Branch protection is not available on private repositories on the current plan, so the gate lives in the workflows.

## What it checks

[`release-guard.yml`](../.github/workflows/release-guard.yml) is a reusable workflow. Before any deploying job runs, it:

1. Reads the commit being shipped. If that commit skips CI (`[skip ci]`) it must be a single-parent release commit that changes only `release-files`: free text in `notes-files` (default `CHANGELOG.md`), version fields in JSON files, and top-level `version` lines in other files (for example `pubspec.yaml`; an indented dependency version is refused); CI is then read on its parent.
2. Waits until every check in `ci-checks` has succeeded on that commit (names in `skippable-checks` may also be skipped, for the tested-tree skip). Any other conclusion refuses the release at once.
   A name that appears on several check runs must pass on all of them.
3. Waits until every check in `staging-checks` has succeeded, on the released commit (`staging-on: released`, App Hosting auto-rollouts) or on the tested commit (`staging-on: tested`, push-triggered staging workflows).
4. Refuses a commit that is not on the default branch.

5. Reads every commit between the previous release and this one (`history`). A check whose run was cancelled because a newer push overtook it (concurrency `cancel-in-progress`) passes. The newer push must be to the same branch, for a commit that contains this one, and must have started while the run ran. Nothing in the run may have failed, timed out or needed action, and every job it lost must have been cancelled only after that newer run started. The released commit contains that commit, and its CI has passed. A roll-up check such as `CI done` reports such a run as failure; that is allowed only for checks named in `ci-checks`, only when another job was cancelled, and only when it finished after the newer run started. A cancel by hand made after a newer push had started looks the same and passes. Any API error blocks. `failures` (the default) refuses any other failed, timed-out or cancelled check (a run cancelled by hand, for example) and warns on missing or unfinished runs; `strict` refuses those too; `off` reads only the released commit. Version-only `[skip ci]` release commits are exempt.
6. Excuses an earlier commit's failed checks only through the exceptions list in `release-guard.yml` itself (`EXCEPTIONS`): one row per commit, with the repository, the full 40-character sha, the last day it applies (`YYYY-MM-DD`, UTC) and the reason. The list is part of the pinned guard, so a repository cannot add to it by editing its own files. A row reaches callers only when `v1` moves, which needs the owner's yes. Only an exact repository and sha match excuses a commit, and the released commit must still pass CI itself. A row excuses every failed check of that commit, not only the audit, so add one only after reading what failed. An expired row excuses nothing: to end an excuse early, set its date to yesterday rather than deleting the row, because an older tag would still carry it. A malformed or repeated row stops every guard, and `tests/guard/exceptions.sh` checks that the shipped list parses. Lines starting with `#` are comments. Callers must pin a release tag (the lint refuses `@main`), so a row merged here changes nothing until a tag moves. Use it only for a commit that can never go green again, such as one whose dependency audit failed on an advisory published after its pull request passed.

It gives up after `wait-minutes` (default 45). The job runs on `runner`, else the org variable `CI_RUNNER`, else `ubuntu-latest`.

## Using it

```yaml
jobs:
  guard:
    uses: cuesoftinc/.github/.github/workflows/release-guard.yml@v1
    permissions:
      actions: read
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

The guard job grants `actions: read`: the guard reads the run behind a cancelled check to tell a run superseded by a newer push from a real failure, and in a private repository the Actions API refuses that read without it. A caller must grant at least what the guard asks, or the run fails to start.

A run reads the caller's workflow file from its own commit, but resolves `@v1` when it starts, and a re-run resolves it again. So once `v1` asks for a permission, a release whose commit predates the caller granting it fails to start (`startup_failure`), and so does a re-run of any run made before that change; proved on a scratch ref on 23 Dec 2026 (start passed, re-run after the move failed to start, re-run after moving it back passed). To release such a commit, tag a commit that already grants the permission, or ask for `v1` to be put back for the one run.

Deploy jobs must build or check out exactly the commit the guard verified: `${{ needs.guard.outputs.sha }}` (the release tag's commit), never `main` or a `:latest` image.

Every job that declares an environment, requests an OIDC token (job or workflow level), pushes an image, or runs a rollout, publish or apply command must need `guard`, called at a release tag (`@v1`) or `@main`. A job whose `if:` uses `always()`, `failure()` or `cancelled()` must need `guard` directly and also test `needs.guard.result == 'success'`. A deploying job below a job that carries on past a skip (`always()` or `!cancelled()`, such as an `images` job after a build matrix that had nothing to build) must say when it runs, for example `if: ${{ !cancelled() && needs.guard.result == 'success' && needs.images.result == 'success' }}`: with no `if:`, its implicit `success()` sees the skipped job however far up, and the job never runs (a release run by hand found its images already pushed and deployed nothing).

## The check that fails the build

Add this job to the repository's CI workflow so a deploying job without the guard turns CI red:

```yaml
  release-guard-lint:
    uses: cuesoftinc/.github/.github/workflows/release-guard-lint.yml@v1
```

Run it locally with `python3 scripts/release_guard_lint.py <repo>/.github/workflows`. A workflow that deploys nothing can opt out with a comment line `# release-guard: exempt <reason>`; one job with `# release-guard: exempt-job <job-id> <reason>`.

A job that deploys, and every job of a workflow that a release or a pushed tag starts, must also name a GitHub-hosted runner (`runs-on: ubuntu-latest`), never `vars.CI_RUNNER`, another expression or a self-hosted label: a runner that can stop at any moment must not carry a release. Other jobs may use the variable. An `exempt-job` line excuses a job from the guard, not from this.

The lint fails on a directory with no workflow, since a lint that read nothing proved nothing.

Test the lint itself with `tests/lint/run.sh`, and the guard with `tests/guard/retry.sh`, `tests/guard/history.sh` and `tests/guard/exceptions.sh`.

## When a release is refused

Read the guard's log. A failed CI check means fix main and release again. A failed or missing staging rollout means re-run the staging rollout for the same commit and re-run the release workflow. Do not bypass the guard.
