#!/usr/bin/env bash
# Runs the whole guard script against a stub gh that serves API-shaped JSON through the guard's own --jq filters: a
# release whose earlier commit c1 failed, timed out, was cancelled by hand, or was cancelled because a newer push
# superseded it (its roll-up check then reports failure).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); tmp=$(mktemp -d); rc=0
python3 -c "import yaml,sys; print(yaml.safe_load(open(sys.argv[1]))['jobs']['guard']['steps'][0]['run'])" \
  "$here/../../.github/workflows/release-guard.yml" > "$tmp/guard.sh"
cat > "$tmp/gh" <<'STUB'
#!/usr/bin/env bash
path="" expr=""; prev=""
for a in "$@"; do
  [ "$prev" = --jq ] && expr=$a
  case "$a" in repos/*) [ -n "$path" ] || path=$a ;; esac; prev=$a
done
msg() { printf '%s' "$1" | jq -Rs .; }
case "$path" in
  repos/o/r/commits/c3) echo '{"commit":{"message":"Ship it"},"parents":[{"sha":"c2"}]}'; exit 0 ;;
  repos/o/r/commits/c1/check-runs*) body="{\"check_runs\":[{\"name\":\"verify\",\"status\":\"completed\",\"conclusion\":\"$C1\",\"check_suite\":{\"id\":1}}]}" ;;
  repos/o/r/commits/c2/check-runs*) body='{"check_runs":[{"name":"verify","status":"completed","conclusion":"success","check_suite":{"id":2}}]}' ;;
  repos/o/r/commits/c3/check-runs*) body="{\"check_runs\":[{\"name\":\"verify\",\"status\":\"completed\",\"conclusion\":\"${C3:-success}\",\"check_suite\":{\"id\":3}}]}" ;;
  "repos/o/r/actions/runs?check_suite_id=1")
    [ "$RUN" = none ] && body='{"workflow_runs":[]}' || body="{\"workflow_runs\":[{\"id\":11,\"conclusion\":\"$RUN\",\"event\":\"${EVENT:-push}\",\"head_branch\":\"main\",\"workflow_id\":7,\"created_at\":\"2026-12-20T06:00:00Z\",\"updated_at\":\"2026-12-20T06:05:00Z\"}]}" ;;
  repos/o/r/actions/workflows/7/runs*) body="{\"workflow_runs\":[$NEWER]}" ;;
  repos/o/r/compare/c1...*) body="{\"status\":\"${AHEAD:-ahead}\"}" ;;
  repos/o/r/check-suites/1/check-runs*) [ "${JOBS_FAIL:-}" = 1 ] && { echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1; }; body="{\"check_runs\":[$JOBS]}" ;;
  "repos/o/r/releases?per_page=10") body='[{"tag_name":"v1.0.0","draft":false}]' ;;
  repos/o/r/compare/v1.0.0...c3)
    body="{\"status\":\"ahead\",\"commits\":[{\"sha\":\"c1\",\"commit\":{\"message\":$(msg a)}},{\"sha\":\"c2\",\"commit\":{\"message\":$(msg 'Release [skip ci]')}},{\"sha\":\"c3\",\"commit\":{\"message\":$(msg b)}}]}" ;;
  repos/o/r/compare/main...c3) body='{"status":"identical"}' ;;
  repos/o/r) body='{"default_branch":"main"}' ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
if [ -n "$expr" ]; then jq -r "$expr" <<<"$body"; else echo "$body"; fi
STUB
chmod +x "$tmp/gh"
job() { printf '{"name":"%s","conclusion":"%s","completed_at":"%s"}' "$1" "$2" "${3:-2026-12-20T06:03:00Z}"; }
newer() { printf '{"id":%s,"head_sha":"%s","created_at":"%s"}' "${3:-12}" "$1" "$2"; }
NEWER_OK=$(newer c2 2026-12-20T06:02:00Z)
# The superseded shape: run cancelled on a push, jobs cancelled after the newer run started, the roll-up failed.
ROLLUP="$(job verify failure),$(job unit cancelled),$(job lint success 2026-12-20T06:01:00Z)"
check() {  # label want_rc, then env assignments
  local label=$1 want=$2; shift 2
  env PATH="$tmp:$PATH" REPO=o/r SHA=c3 CI_CHECKS=verify HISTORY=failures C1=failure RUN=cancelled NEWER="$NEWER_OK" \
    JOBS="$ROLLUP" WAIT_MINUTES=1 GH_RETRY_SECONDS=0 "$@" bash "$tmp/guard.sh" >"$tmp/out" 2>&1; got=$?
  # A block must be the guard's own refusal, never a stub path the test forgot.
  if [ "$got" = "$want" ] && ! grep -q 'unexpected gh' "$tmp/out" \
    && { [ "$want" = 0 ] || grep -qE 'did not pass CI|concluded' "$tmp/out"; }; then echo "ok   $label"
  else echo "FAIL $label: rc=$got, want $want"; cat "$tmp/out"; rc=1; fi
}
check "earlier commit green"                              0 C1=success
check "earlier commit failed (run failed)"                1 RUN=failure JOBS="$(job verify failure),$(job unit failure)"
check "superseded by a newer push passes"                 0
check "superseded, cancelled check itself passes"         0 C1=cancelled JOBS="$(job verify cancelled)"
check "superseded passes under strict too"                0 HISTORY=strict
check "a job failed before the cancel blocks"             1 JOBS="$(job verify failure),$(job unit failure),$(job e2e cancelled)"
check "a job timed out before the cancel blocks"          1 JOBS="$(job verify failure),$(job unit timed_out)"
check "a timeout reported as cancelled, early, blocks"    1 JOBS="$(job verify failure),$(job unit cancelled 2026-12-20T06:01:00Z)"
check "the checked job itself failed, nothing cancelled"  1 JOBS="$(job verify failure),$(job lint success)"
check "the checked job failed early, a sibling cancelled"  1 JOBS="$(job verify failure 2026-12-20T06:01:00Z),$(job lint cancelled)"
check "a cancelled job with no completion time passes"    0 JOBS="$(job verify failure),$(job unit cancelled '')"
check "a job needing action blocks"                       1 JOBS="$(job verify failure),$(job unit action_required)"
check "cancelled by hand (no newer run) blocks"           1 NEWER=
check "a check cancelled by hand blocks (was a warning)"  1 C1=cancelled JOBS="$(job verify cancelled)" NEWER=
check "a newer run for the same commit doesn't count"     1 NEWER="$(newer c1 2026-12-20T06:02:00Z)"
check "a newer run not containing c1 doesn't count"       1 AHEAD=diverged
check "a cancelled schedule run blocks"                   1 EVENT=schedule
check "a suite with no workflow run blocks"               1 RUN=none
check "an API error reading the jobs blocks"              1 JOBS_FAIL=1
check "a timed-out check blocks"                          1 C1=timed_out RUN=timed_out
check "the released commit cancelled blocks"              1 C1=success C3=cancelled
check "history off ignores earlier failures"              0 HISTORY=off RUN=failure
rm -rf "$tmp"; exit $rc
