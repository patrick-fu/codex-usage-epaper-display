#!/bin/sh
# Privacy scan for bounded release evidence. Reports only pass/fail.
# Does not claim Release Ready.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
if [ "$#" -eq 0 ]; then
  set -- \
    "$root/docs/release-evidence" \
    "$root/docs/release-acceptance" \
    "$root/docs/release-compatibility"
fi

pattern='(/Users/|/var/folders/|/private/tmp/|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|Authorization:|Bearer |codexHome|Set-Cookie:)'
hits=0
for target in "$@"; do
  if [ ! -e "$target" ]; then
    echo "missing evidence path: $target" >&2
    exit 1
  fi
  if grep -R -n -E "$pattern" "$target" >/dev/null 2>&1; then
    hits=1
    grep -R -n -E "$pattern" "$target" >&2 || true
  fi
done

if [ "$hits" -ne 0 ]; then
  echo "privacy-scan: fail"
  echo "Release Ready: no"
  exit 1
fi
echo "privacy-scan: pass"
echo "Release Ready: no"
