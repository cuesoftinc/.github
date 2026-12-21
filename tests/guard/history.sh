#!/usr/bin/env bash
# Runs the whole guard script against a stub gh: a release whose earlier commits failed, were cancelled, or passed.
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
  repos/o/r/commits/c1/check-runs*) printf 'verify\tcompleted\t%s\n' "$C1" ;;
  repos/o/r/commits/c2/check-runs*) printf 'verify\tcompleted\tsuccess\n' ;;
  repos/o/r/commits/c3/check-runs*) printf 'verify\tcompleted\tsuccess\n' ;;
  "repos/o/r/releases?per_page=10") echo v1.0.0 ;;
  repos/o/r/compare/v1.0.0...c3)
    case "$*" in *commits*) printf 'c1\t%s\nc2\t%s\nc3\t%s\n' "$(b64 'a')" "$(b64 'Release [skip ci]')" "$(b64 'b')" ;; *) echo ahead ;; esac ;;
  repos/o/r/compare/main...c3) echo identical ;;
  repos/o/r) echo main ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/gh"
check() {  # history c1-conclusion want_rc
  PATH="$tmp:$PATH" REPO=o/r SHA=c3 CI_CHECKS=verify HISTORY=$1 C1=$2 WAIT_MINUTES=1 bash "$tmp/guard.sh" >"$tmp/out" 2>&1; got=$?
  if [ "$got" = "$3" ]; then echo "ok   history=$1 c1=$2"; else echo "FAIL history=$1 c1=$2: rc=$got"; cat "$tmp/out"; rc=1; fi
}
check failures success 0
check failures failure 1
check failures cancelled 0
check strict cancelled 1
check off failure 0
rm -rf "$tmp"; exit $rc
