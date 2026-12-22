#!/usr/bin/env bash
# The wake-staging action: behaviour against a fake gcloud, and the two guards that keep it from hanging a release.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
action="$here/../../.github/actions/wake-staging/action.yml"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
python3 -c "import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))['runs']['steps'][0]['run'])" "$action" > "$tmp/wake.sh"
mkdir "$tmp/bin"; cp "$here/gcloud" "$tmp/bin/gcloud"; chmod +x "$tmp/bin/gcloud"
export PATH="$tmp/bin:$PATH" FAKE_DIR="$tmp" PROJECT=p WAKE_POLL_SECONDS=1 WAKE_LIMIT_SECONDS=3 WAKE_VM_SETTLE_SECONDS=1
fail() { echo "FAIL: $*" >&2; exit 1; }
run() { : > "$tmp/calls"; bash "$tmp/wake.sh" > "$tmp/out" 2>&1; }

# Guard: every gcloud call is wrapped in timeout 120, and the wait has a deadline that ends in an error.
grep -E 'gcloud' "$tmp/wake.sh" | grep -v 'timeout 120 gcloud' | grep -q . && fail "a gcloud call is not wrapped in timeout 120"
grep -q 'deadline=' "$tmp/wake.sh" && grep -q '::error::' "$tmp/wake.sh" || fail "the wait lost its deadline"
grep -q 'sleep "\$SETTLE"' "$tmp/wake.sh" || fail "the VM wait lost its settle pause"

# No office-hours jobs: a no-op.
: > "$tmp/jobs"; run || fail "no jobs should succeed"
grep -q 'scheduler jobs run' "$tmp/calls" && fail "ran a job in a project without any"

# A list that fails (no permission, a timeout) stops the job: never "nothing to wake" and a blind deploy.
printf 'x-stg-pg-office-start\n' > "$tmp/jobs"
FAKE_LIST_FAILS=1 run && fail "a failed job list must fail the action"
grep -q '::error::Could not list Cloud Scheduler jobs' "$tmp/out" || { cat "$tmp/out"; fail "no clear error for a failed list"; }
grep -q 'nothing to wake' "$tmp/out" && fail "a failed list was read as nothing to wake"

# One Cloud SQL job and one VM job: both run and both are waited for.
printf 'x-stg-pg-office-start\nx-stg-valkey-office-start\nother-job\n' > "$tmp/jobs"
echo 'https://sqladmin.googleapis.com/v1/projects/p/instances/x-stg-pg' > "$tmp/uri-x-stg-pg-office-start"
echo 'https://compute.googleapis.com/compute/v1/projects/p/zones/us-central1-a/instances/x-stg-valkey/start' > "$tmp/uri-x-stg-valkey-office-start"
run || { cat "$tmp/out"; fail "healthy run should succeed"; }
grep -q 'scheduler jobs run x-stg-pg-office-start' "$tmp/calls" || fail "did not run the SQL job"
grep -q 'scheduler jobs run x-stg-valkey-office-start' "$tmp/calls" || fail "did not run the VM job"
grep -q 'scheduler jobs run other-job' "$tmp/calls" && fail "ran a job that is not an office-start"
grep -q 'sql instances describe x-stg-pg' "$tmp/calls" || fail "did not wait for the instance"
grep -q 'compute instances describe x-stg-valkey --zone us-central1-a' "$tmp/calls" || fail "did not wait for the VM"

# RUNNABLE and ALWAYS but the start operation still running: keep waiting until it is done, then succeed.
grep -q 'sql operations list' "$tmp/wake.sh" || fail "the wait lost its operations check"
rm -f "$tmp/pending"; FAKE_PENDING=2 run || { cat "$tmp/out"; fail "should succeed once the operation finishes"; }
[ "$(grep -c 'sql operations list' "$tmp/calls")" -ge 3 ] || fail "stopped waiting while an operation was still running"
rm -f "$tmp/pending"; FAKE_PENDING=99 run && fail "a start operation that never ends should fail"
grep -q '::error::Cloud SQL x-stg-pg did not come up' "$tmp/out" || fail "no clear error for a stuck operation"
rm -f "$tmp/pending"

# A resource that never comes up: fails with a clear error, in bounded time.
FAKE_DOWN=1 run && fail "a resource that stays down should fail"
grep -q '::error::Cloud SQL x-stg-pg did not come up' "$tmp/out" || { cat "$tmp/out"; fail "no clear error"; }
echo "wake-staging: ok"
