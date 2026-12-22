#!/usr/bin/env bash
# Runs the whole guard script against a stub gh: a release whose earlier commit C1 failed CI, excused only by an exact,
# well-formed, unexpired row of the pinned exceptions list, and only while the released commit C3 still passes CI.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); tmp=$(mktemp -d); rc=0
wf="$here/../../.github/workflows/release-guard.yml"
python3 -c "import yaml,sys; print(yaml.safe_load(open(sys.argv[1]))['jobs']['guard']['steps'][0]['run'])" "$wf" > "$tmp/guard.sh"
shipped=$(python3 -c "import yaml,sys; print(yaml.safe_load(open(sys.argv[1]))['jobs']['guard']['steps'][0]['env']['EXCEPTIONS'])" "$wf")
C1=1111111111111111111111111111111111111111
C3=3333333333333333333333333333333333333333
cat > "$tmp/gh" <<STUB
#!/usr/bin/env bash
path="" expr=""; prev=""
for a in "\$@"; do
  [ "\$prev" = --jq ] && expr=\$a
  case "\$a" in repos/*) [ -n "\$path" ] || path=\$a ;; esac; prev=\$a
done
case "\$path" in
  repos/o/r/commits/$C3) echo '{"commit":{"message":"Ship it"},"parents":[{"sha":"$C1"}]}'; exit 0 ;;
  repos/o/r/commits/$C1/check-runs*) body='{"check_runs":[{"name":"verify","status":"completed","conclusion":"failure","check_suite":{"id":1}}]}' ;;
  repos/o/r/commits/$C3/check-runs*) body="{\"check_runs\":[{\"name\":\"verify\",\"status\":\"completed\",\"conclusion\":\"\${HEAD_CI:-success}\",\"check_suite\":{\"id\":3}}]}" ;;
  "repos/o/r/actions/runs?check_suite_id=1") body='{"workflow_runs":[{"id":11,"conclusion":"failure","event":"push","head_branch":"main","workflow_id":7,"created_at":"2026-12-20T06:00:00Z","updated_at":"2026-12-20T06:05:00Z"}]}' ;;
  "repos/o/r/releases?per_page=10") body='[{"tag_name":"v1.0.0","draft":false}]' ;;
  repos/o/r/compare/v1.0.0...$C3) body='{"status":"ahead","commits":[{"sha":"$C1","commit":{"message":"YQ=="}},{"sha":"$C3","commit":{"message":"Yg=="}}]}' ;;
  repos/o/r/compare/main...$C3) body='{"status":"identical"}' ;;
  repos/o/r) body='{"default_branch":"main"}' ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
if [ -n "\$expr" ]; then jq -r "\$expr" <<<"\$body"; else echo "\$body"; fi
STUB
chmod +x "$tmp/gh"
later=$(date -u -d '+30 days' +%F); today=$(date -u +%F); earlier=$(date -u -d '-1 day' +%F)
check() {  # label want_rc exceptions, then env assignments
  local label=$1 want=$2 rows=$3; shift 3
  env PATH="$tmp:$PATH" REPO=o/r SHA=$C3 CI_CHECKS=verify HISTORY=failures EXCEPTIONS="$rows" WAIT_MINUTES=1 \
    GH_RETRY_SECONDS=0 "$@" bash "$tmp/guard.sh" >"$tmp/out" 2>&1; got=$?
  # A block must be the guard's own refusal; a case named malformed must be refused as malformed, not by the failed commit.
  if [ "$got" = "$want" ] && ! grep -q 'unexpected gh' "$tmp/out" \
    && { [ "$want" = 0 ] || grep -qE 'did not pass CI|concluded|malformed exception row' "$tmp/out"; } \
    && { [[ "$label" != *malformed* ]] || grep -q 'malformed exception row' "$tmp/out"; }; then echo "ok   $label"
  else echo "FAIL $label: rc=$got, want $want"; cat "$tmp/out"; rc=1; fi
}
check "no exception: the failed commit blocks"            1 ""
check "exact repository and sha excuses it"               0 "o/r $C1 $later accepted advisory"
grep -q "excused by the pinned exceptions list: verify on 1111111: accepted advisory" "$tmp/out" \
  && echo "ok   the excuse is reported" || { echo "FAIL the excuse is not reported"; cat "$tmp/out"; rc=1; }
check "a row valid through today still excuses"           0 "o/r $C1 $today accepted advisory"
check "a row for another repository blocks"               1 "o/other $C1 $later accepted advisory"
check "a row for another commit blocks"                   1 "o/r 2222222222222222222222222222222222222222 $later reason"
check "a short sha is malformed and blocks"               1 "o/r ${C1:0:7} $later accepted advisory"
check "an expired row blocks"                             1 "o/r $C1 $earlier accepted advisory"
grep -q "ended on $earlier and excuses nothing" "$tmp/out" \
  && echo "ok   the expiry is reported" || { echo "FAIL the expiry is not reported"; cat "$tmp/out"; rc=1; }
check "an impossible date is malformed and blocks"        1 "o/r $C1 2027-02-30 accepted advisory"
check "a row without a reason is malformed and blocks"    1 "o/r $C1 $later"
check "an upper-case sha is malformed and blocks"         1 "o/r ${C1//1/A} $later reason"
check "a malformed row blocks even beside a good one"     1 "o/r $C1 $later accepted advisory
o/r nonsense"
check "a comment line is skipped"                         0 "# accepted advisories
o/r $C1 $later accepted advisory"
check "a repeated row is malformed and blocks"            1 "o/r $C1 $later accepted advisory
o/r $C1 $earlier accepted advisory"
check "the released commit must still pass CI"            1 "o/r $C1 $later accepted advisory" HEAD_CI=failure
check "the shipped list parses"                           0 "$shipped" HISTORY=off
rm -rf "$tmp"; exit $rc
