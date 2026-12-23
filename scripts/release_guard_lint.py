#!/usr/bin/env python3
"""Fail when a job that deploys or publishes does not wait for the release guard.

Usage: release_guard_lint.py [WORKFLOW_DIR]   (default .github/workflows)

A job deploys when it declares a GitHub environment, requests an OIDC token
(id-token: write), or runs a known rollout, publish or apply command. Every
such job in a workflow that can run outside a pull request must need the job
that calls cuesoftinc/.github/.github/workflows/release-guard.yml, directly or
through other jobs. A deploying job whose `if:` uses always(), failure() or
cancelled() would run even when the guard fails, so it must need the guard
directly and test needs.<guard>.result == 'success'.

The guard must be called at a release tag (@v1, @v1.2, @v1.2.3), never @main: its exceptions list reaches callers
only when a tag moves. The job that calls it must grant actions: read (the guard reads the run behind a cancelled
check; a caller that grants less than the guard asks fails to start).
A deploying job with no status function in its `if:` below a job that carries on past a skipped job (always(),
!cancelled()) never runs when that skip happens: its implicit success() sees the skipped job, however far up.
Such a job must say when it runs: if: ${{ !cancelled() && needs.<guard>.result == 'success' && ... }}.
A directory with no workflow fails: a lint that read nothing proved nothing. A workflow, or one job in it, that
deploys nothing can opt out with a comment line:
  # release-guard: exempt <reason>
  # release-guard: exempt-job <job-id> <reason>
"""
import pathlib
import re
import sys

import yaml

GUARD_PATH = "cuesoftinc/.github/.github/workflows/release-guard.yml"
GUARD = f"{GUARD_PATH}@v1"
GUARD_REF = re.compile(r"^v\d+(\.\d+){0,2}$")
SHIP = re.compile(
    r"apphosting:rollouts:create|gcloud run (deploy|services (update|replace))|gcloud run jobs (deploy|update|replace)"
    r"|gcloud functions deploy|firebase(-tools)?(@\S+)?[^\n]*?\sdeploy\b(?![-.])|npm publish|pnpm publish|yarn publish|msstore publish|snapcraft upload"
    r"|electron-builder\b.*--publish|fastlane|altool --upload|pulumi up|pulumi/actions"
    r"|actions/deploy-pages|deploy-cloudrun|action-hosting-deploy|upload-google-play|docker push|docker buildx build\b.*--push|gh release create"
)
STATUS_FN = re.compile(r"\b(always|failure|cancelled)\s*\(")
EXEMPT = re.compile(r"^#\s*release-guard:\s*exempt\s+\S", re.M)  # top-level comment only
EXEMPT_JOB = re.compile(r"^ {0,2}#\s*release-guard:\s*exempt-job\s+(\S+)\s+\S", re.M)  # top or jobs level


def grants_oidc(perms):
    return perms == "write-all" or (isinstance(perms, dict) and perms.get("id-token") == "write")


def triggers(doc):
    on = doc.get("on", doc.get(True))  # PyYAML reads a bare `on:` key as True
    if isinstance(on, str):
        return {on}
    return set(on or [])


def needs_of(job):
    needs = job.get("needs") or []
    return [needs] if isinstance(needs, str) else list(needs)


def grants_actions_read(perms):
    return perms in ("read-all", "write-all") or (isinstance(perms, dict) and perms.get("actions") in ("read", "write"))


def deploys(job, workflow_perms):
    if job.get("environment"):
        return "declares an environment"
    if grants_oidc(job.get("permissions", workflow_perms)):
        return "requests an OIDC token"
    for step in job.get("steps") or []:
        uses = str(step.get("uses", ""))
        push = str((step.get("with") or {}).get("push", "")).strip().lower()
        if uses.startswith("docker/build-push-action") and push not in ("", "false"):
            return "pushes an image with docker/build-push-action"
    text = re.sub(r"[ \t]+", " ", re.sub(r"\\\s*\n\s*", " ", yaml.safe_dump(job.get("steps") or [], width=10**6, default_style="|")))
    if job.get("uses") and job.get("secrets"):
        return f"calls {job['uses']} with secrets"
    match = SHIP.search(text)
    return f"runs '{match.group(0)}'" if match else None


def check(path):
    text = path.read_text()
    if EXEMPT.search(text):
        return []
    doc = yaml.safe_load(text) or {}
    if triggers(doc) <= {"pull_request", "pull_request_target", "merge_group"}:
        return []
    jobs = doc.get("jobs") or {}
    exempt = set(EXEMPT_JOB.findall(text))
    uses = {n: str(j.get("uses", "")) for n, j in jobs.items()}
    guarded_refs = {n: u.split("@", 1)[1] for n, u in uses.items() if u.startswith(GUARD_PATH + "@")}
    guards = {n for n, ref in guarded_refs.items() if GUARD_REF.match(ref)}
    problems = [f"{path}: job '{n}' calls the release guard at '{ref}'; call it at a release tag such as @v1"
                for n, ref in guarded_refs.items() if n not in guards]
    perms = doc.get("permissions")
    problems += [f"{path}: job '{n}' calls the release guard without permissions actions: read; the guard needs it to "
                 f"excuse a run cancelled by a newer push" for n in guarded_refs if not grants_actions_read(jobs[n].get("permissions", perms))]
    deploying = {n: r for n, j in jobs.items() if n not in guards and n not in exempt and (r := deploys(j, perms))}
    if not deploying:
        return problems
    if not guards:
        return problems + [f"{path}: job '{n}' {r}, but no job calls {GUARD}" for n, r in deploying.items()]

    def reaches(name, seen=()):
        return name in guards or any(reaches(n, seen + (name,)) for n in needs_of(jobs.get(name, {})) if n not in seen)

    def carries_on(name):
        # Jobs upstream of name (any depth) whose if: carries on past a skipped or failed job.
        seen, stack, found = set(), list(needs_of(jobs.get(name, {}))), set()
        while stack:
            n = stack.pop()
            if n in seen or not isinstance(jobs.get(n), dict):
                continue
            seen.add(n)
            if STATUS_FN.search(str(jobs[n].get("if", ""))):
                found.add(n)
            stack += needs_of(jobs[n])
        return found

    for name, reason in deploying.items():
        job = jobs[name]
        if not reaches(name):
            problems.append(f"{path}: job '{name}' {reason} but does not need the release guard")
            continue
        cond = str(job.get("if", ""))
        if not STATUS_FN.search(cond) and (carry := sorted(carries_on(name))):
            problems.append(f"{path}: job '{name}' {reason} but has no status function in its if:, so it is skipped "
                            f"whenever a job before {', '.join(carry)} is skipped (e.g. a build matrix with nothing to "
                            f"build); add if: ${{{{ !cancelled() && needs.<guard>.result == 'success' && ... }}}}")
        if STATUS_FN.search(cond):
            direct = [g for g in guards if g in needs_of(job)]
            guarded = any(re.search(rf"needs\.{re.escape(g)}\.result\s*==\s*'success'", cond) for g in direct)
            if not guarded or "||" in cond:
                problems.append(f"{path}: job '{name}' runs on if: {cond!r}, which bypasses a failed guard; "
                                f"need the guard directly and add needs.<guard>.result == 'success'")
    return problems


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".github/workflows")
    files = sorted(list(root.glob("*.yml")) + list(root.glob("*.yaml")))
    if not files:
        print(f"::error::release guard lint: no workflow found in {root}")
        return 1
    problems = [p for f in files for p in check(f)]
    for p in problems:
        print(f"::error::{p}")
    if problems:
        print(f"release guard lint: {len(problems)} problem(s) in {root}")
        return 1
    print(f"release guard lint: {len(files)} workflow(s) checked, every deploying job waits for the release guard")
    return 0


if __name__ == "__main__":
    sys.exit(main())
