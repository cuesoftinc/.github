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

A workflow that ships nothing to any environment can opt out with a line:
  # release-guard: exempt <reason>
"""
import pathlib
import re
import sys

import yaml

GUARD = "cuesoftinc/.github/.github/workflows/release-guard.yml@"
SHIP = re.compile(
    r"apphosting:rollouts:create|gcloud run (deploy|services (update|replace))|gcloud run jobs (deploy|update|replace)"
    r"|gcloud functions deploy|firebase deploy|npm publish|pnpm publish|yarn publish|msstore publish|snapcraft upload"
    r"|electron-builder\b.*--publish|fastlane|altool --upload|pulumi up|pulumi/actions"
    r"|actions/deploy-pages|deploy-cloudrun|action-hosting-deploy|upload-google-play|docker push|gh release create"
)
STATUS_FN = re.compile(r"\b(always|failure|cancelled)\s*\(")
EXEMPT = re.compile(r"^#\s*release-guard:\s*exempt\s+\S", re.M)


def triggers(doc):
    on = doc.get("on", doc.get(True))  # PyYAML reads a bare `on:` key as True
    if isinstance(on, str):
        return {on}
    return set(on or [])


def needs_of(job):
    needs = job.get("needs") or []
    return [needs] if isinstance(needs, str) else list(needs)


def deploys(job):
    if job.get("environment"):
        return "declares an environment"
    perms = job.get("permissions")
    if isinstance(perms, dict) and perms.get("id-token") == "write":
        return "requests an OIDC token"
    text = yaml.safe_dump(job.get("steps") or [], width=10**6) + str(job.get("uses", ""))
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
    guards = {n for n, j in jobs.items() if str(j.get("uses", "")).startswith(GUARD)}
    deploying = {n: r for n, j in jobs.items() if n not in guards and (r := deploys(j))}
    if not deploying:
        return []
    if not guards:
        first = next(iter(deploying.items()))
        return [f"{path}: job '{first[0]}' {first[1]}, but no job calls {GUARD}<ref>"]

    def reaches(name, seen=()):
        return name in guards or any(reaches(n, seen + (name,)) for n in needs_of(jobs.get(name, {})) if n not in seen)

    problems = []
    for name, reason in deploying.items():
        job = jobs[name]
        if not reaches(name):
            problems.append(f"{path}: job '{name}' {reason} but does not need the release guard")
            continue
        cond = str(job.get("if", ""))
        if STATUS_FN.search(cond):
            direct = [g for g in guards if g in needs_of(job)]
            if not any(re.search(rf"needs\.{re.escape(g)}\.result\s*==\s*'success'", cond) for g in direct):
                problems.append(f"{path}: job '{name}' runs on if: {cond!r}, which bypasses a failed guard; "
                                f"need the guard directly and add needs.<guard>.result == 'success'")
    return problems


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".github/workflows")
    files = sorted(list(root.glob("*.yml")) + list(root.glob("*.yaml")))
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
