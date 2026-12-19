#!/usr/bin/env bash
# Every workflow under pass/ must lint clean; every one under fail/ must be flagged.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); lint="$here/../../scripts/release_guard_lint.py"; rc=0; tmp=$(mktemp -d)
for f in "$here"/pass/*.yml "$here"/fail/*.yml; do
  rm -f "$tmp"/*.yml; cp "$f" "$tmp/"
  python3 "$lint" "$tmp" >/dev/null; got=$?
  case "$f" in */pass/*) want=0 ;; *) want=1 ;; esac
  if [ "$got" = "$want" ]; then echo "ok   ${f#$here/}"; else echo "FAIL ${f#$here/} (exit $got, want $want)"; rc=1; fi
done
exit $rc
