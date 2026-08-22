#!/bin/sh
# Opt-in real Codex smoke. Records only version, method names, field presence,
# and sanitized classification. Never prints payload, path, email, token, or
# displayed values. Does not claim Release Ready.
#
# Usage:
#   scripts/run-real-codex-smoke.sh --fake-codex <path> [--output FILE]
#   scripts/run-real-codex-smoke.sh --allow-real-codex [--output FILE]
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
helper="$root/scripts/codex-smoke.py"
allow=0
fake=""
out=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --allow-real-codex)
      allow=1
      shift
      ;;
    --fake-codex)
      if [ "$#" -lt 2 ]; then
        echo "usage: $0 --fake-codex <path> [--output FILE]" >&2
        exit 2
      fi
      fake=$2
      shift 2
      ;;
    --output)
      if [ "$#" -lt 2 ]; then
        echo "usage: $0 [--output FILE]" >&2
        exit 2
      fi
      out=$2
      shift 2
      ;;
    -*)
      echo "usage: $0 (--fake-codex PATH | --allow-real-codex) [--output FILE]" >&2
      exit 2
      ;;
    *)
      echo "usage: $0 (--fake-codex PATH | --allow-real-codex) [--output FILE]" >&2
      exit 2
      ;;
  esac
done

if [ ! -f "$helper" ]; then
  echo "missing $helper" >&2
  exit 1
fi

discover_real() {
  oldifs=$IFS
  IFS=:
  set -- ${PATH:-}
  IFS=$oldifs
  for directory in "$@"; do
    [ -n "$directory" ] || continue
    candidate="$directory/codex"
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  if [ "${USAGEINK_CODEX_SKIP_STANDARD_PATHS:-0}" != "1" ]; then
    for candidate in /opt/homebrew/bin/codex /usr/local/bin/codex "${HOME}/.local/bin/codex"; do
      if [ -x "$candidate" ]; then
        printf '%s
' "$candidate"
        return 0
      fi
    done
  fi
  return 1
}

exe=""
if [ -n "$fake" ]; then
  if [ ! -x "$fake" ]; then
    echo "classification: binaryMissing" >&2
    echo "result: blocked" >&2
    echo "Release Ready: no" >&2
    exit 3
  fi
  exe=$fake
elif [ "$allow" -eq 1 ]; then
  if ! exe=$(discover_real); then
    cat <<'BLOCKED'
# UsageInk real Codex smoke
Status: PREPARED
Release Ready: no
result: blocked
classification: binaryMissing
source: discovered-opt-in
codex_version: unverified
probe: unverified
schema: unverified
methods:
- initialize: absent
- initialized: absent
- account/read: absent
- account/rateLimits/read: absent
fields:
- initialize.result: absent
- account.account: absent
- account.requiresOpenaiAuth: absent
- rateLimits.rateLimitsByLimitId: absent
- rateLimits.rateLimitsByLimitId.codex: absent
- rateLimits.rateLimits: absent
- windows.primary: absent
- windows.secondary: absent
BLOCKED
    exit 3
  fi
else
  echo "refusing to touch a real Codex binary without --allow-real-codex or --fake-codex" >&2
  exit 2
fi

if [ -n "$fake" ]; then
  export USAGEINK_SMOKE_SOURCE=fake
else
  export USAGEINK_SMOKE_SOURCE=discovered-opt-in
fi

tmp=$(mktemp)
status=0
python3 "$helper" "$exe" > "$tmp" || status=$?

# Drop any accidental absolute paths or home directory text before publishing.
if grep -E '/Users/|/var/folders/|/private/tmp/|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|Authorization:|Bearer |codexHome' "$tmp" >/dev/null 2>&1; then
  echo "refusing to emit unbounded Codex smoke output" >&2
  rm -f "$tmp"
  exit 1
fi

if [ -n "$out" ]; then
  mkdir -p "$(dirname "$out")"
  cat "$tmp" > "$out"
  cat "$tmp"
else
  cat "$tmp"
fi
rm -f "$tmp"
exit "$status"
