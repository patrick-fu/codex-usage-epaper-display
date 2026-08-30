#!/bin/sh
# Privacy scan for bounded release evidence. Reports only pass/fail plus
# classification and relative identifiers. Never prints secret content,
# absolute paths, certificate subject, Team ID, keychain path, or
# notarization credential values. Does not claim Release Ready.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
helper="$root/scripts/privacy-scan-evidence.py"
if [ ! -f "$helper" ]; then
  echo "privacy-scan: fail" >&2
  echo "blocked: missing count=1 files=privacy-scan-evidence.py" >&2
  echo "Release Ready: no" >&2
  exit 1
fi
if [ "$#" -eq 0 ]; then
  set -- \
    "$root/docs/release-evidence" \
    "$root/docs/release-acceptance" \
    "$root/docs/release-compatibility"
fi
exec python3 "$helper" -- "$@"
