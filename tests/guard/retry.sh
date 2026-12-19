#!/usr/bin/env bash
# Exercises the guard's retrying gh wrapper against a stub gh: partial output, 404, 422, 5xx.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); tmp=$(mktemp -d); rc=0
python3 -c "import yaml,sys; r=yaml.safe_load(open(sys.argv[1]))['jobs']['guard']['steps'][0]['run']; i=r.index('gh() {'); j=r.index('\n}\n', i)+3; print(r[i:j])" \
  "$here/../../.github/workflows/release-guard.yml" > "$tmp/wrapper.sh"
cat > "$tmp/gh" <<'STUB'
#!/usr/bin/env bash
n=$(( $(cat "$STATE" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STATE"
case "$MODE" in
  partial) if [ "$n" -eq 1 ]; then printf '{"a":1,"b'; echo "stream error: CANCEL" >&2; exit 1; fi; printf '{"a":1,"b":2}' ;;
  404) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  422) echo "gh: No commit found (HTTP 422)" >&2; exit 1 ;;
  502) echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/gh"
check() {  # mode want_rc want_stdout want_calls
  echo 0 > "$tmp/state"
  out=$(PATH="$tmp:$PATH" STATE="$tmp/state" MODE=$1 GH_RETRY_SECONDS=0 bash -c "source '$tmp/wrapper.sh'; gh api x" 2>/dev/null); got=$?
  calls=$(cat "$tmp/state")
  if [ "$got" = "$2" ] && [ "$out" = "$3" ] && [ "$calls" = "$4" ]; then echo "ok   $1"; else echo "FAIL $1: rc=$got out=$out calls=$calls"; rc=1; fi
}
check partial 0 '{"a":1,"b":2}' 2
check 404 1 '' 1
check 422 1 '' 1
check 502 1 '' 4
rm -rf "$tmp"; exit $rc
