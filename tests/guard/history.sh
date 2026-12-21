#!/usr/bin/env bash
# Runs the whole guard script against a stub gh: a release whose earlier commit c1 failed, timed out, was cancelled by
# hand, or was cancelled because a newer push superseded it (its roll-up check then reports failure).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); tmp=$(mktemp -d); rc=0
python3 -c "import yaml,sys; print(yaml.safe_load(open(sys.argv[1]))['jobs']['guard']['steps'][0]['run'])" \
  "$here/../../.github/workflows/release-guard.yml" > "$tmp/guard.sh"
cat > "$tmp/gh" <<'STUB'
#!/usr/bin/env bash
path=""; for a in "$@"; do case "$a" in api|--paginate|--jq|-H) ;; repos/*) path=$a; break ;; esac; done
b64() { printf '%s' "$1" | base64 -w0; }
case "$path" in
  repos/o/r/commits/c3) echo '{"commit":{"message":"Ship it"},"parents":[{"sha":"c2"}]}' ;;
  repos/o/r/commits/c1/check-runs*)
    case "$*" in *check_suite*) printf 'verify\tS1\n' ;; *) printf 'verify\tcompleted\t%s\n' "$C1" ;; esac ;;
  repos/o/r/commits/c2/check-runs*) printf 'verify\tcompleted\tsuccess\n' ;;
  repos/o/r/commits/c3/check-runs*) printf 'verify\tcompleted\t%s\n' "${C3:-success}" ;;
  "repos/o/r/actions/runs?check_suite_id=S1") printf '%s\tpush\tmain\tW\t2026-12-20T06:00:00Z\t2026-12-20T06:05:00Z\t11\n' "$RUN" ;;
  repos/o/r/check-suites/S1/check-runs*) printf '%b' "$JOBS" ;;
  repos/o/r/actions/workflows/W/runs*) echo "$NEWER" ;;
  "repos/o/r/releases?per_page=10") echo v1.0.0 ;;
  repos/o/r/compare/v1.0.0...c3)
    case "$*" in *commits*) printf 'c1\t%s\nc2\t%s\nc3\t%s\n' "$(b64 'a')" "$(b64 'Release [skip ci]')" "$(b64 'b')" ;; *) echo ahead ;; esac ;;
  repos/o/r/compare/main...c3) echo identical ;;
  repos/o/r) echo main ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/gh"
# The superseded shape: the run was cancelled on a push, its jobs were cancelled, the roll-up failed, a newer run started.
ROLLUP='verify\tfailure\nunit\tcancelled\nlint\tsuccess\n'
check() {  # label history c1 run jobs newer want_rc [c3]
  PATH="$tmp:$PATH" REPO=o/r SHA=c3 CI_CHECKS=verify HISTORY=$2 C1=$3 RUN=$4 JOBS=$5 NEWER=$6 C3=${8:-success} \
    WAIT_MINUTES=1 GH_RETRY_SECONDS=0 bash "$tmp/guard.sh" >"$tmp/out" 2>&1; got=$?
  if [ "$got" = "$7" ]; then echo "ok   $1"; else echo "FAIL $1: rc=$got, want $7"; cat "$tmp/out"; rc=1; fi
}
check "earlier commit green"                          failures success   -         ''              0 0
check "earlier commit failed"                         failures failure   failure   'verify\tfailure\nunit\tfailure\n' 0 1
check "superseded by a newer push passes"             failures failure   cancelled "$ROLLUP"       1 0
check "superseded, cancelled check itself passes"     failures cancelled cancelled 'verify\tcancelled\n' 1 0
check "superseded passes under strict too"            strict   failure   cancelled "$ROLLUP"       1 0
check "a job failed before the cancel blocks"         failures failure   cancelled 'verify\tfailure\nunit\tfailure\n' 1 1
check "a job timed out before the cancel blocks"      failures failure   cancelled 'verify\tfailure\nunit\ttimed_out\n' 1 1
check "cancelled with no newer run (by hand) blocks"  failures cancelled cancelled 'verify\tcancelled\n' 0 1
check "cancelled by hand, roll-up failed, blocks"     failures failure   cancelled "$ROLLUP"       0 1
check "a run that failed, not cancelled, blocks"      failures failure   failure   "$ROLLUP"       1 1
check "a timed-out check blocks"                      failures timed_out timed_out 'verify\ttimed_out\n' 1 1
check "the released commit cancelled blocks"          failures success   -         ''              1 1 cancelled
check "history off ignores earlier failures"          off      failure   failure   ''              0 0
rm -rf "$tmp"; exit $rc
