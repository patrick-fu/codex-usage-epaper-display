#!/bin/sh
# Decide whether CI may produce release assets. Dirty trees and CI package
# skips fail the job; they must not go green.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "${USAGEINK_GATE_ROOT:-$root}"

skip="${USAGEINK_SKIP_PACKAGE:-0}"
ci="${CI:-}"

if [ "$skip" = 1 ] && [ "$ci" = "true" ]; then
  echo "package=skip-forbidden-in-ci"
  echo "USAGEINK_SKIP_PACKAGE is not allowed in CI" >&2
  exit 1
fi
if [ "$skip" = 1 ]; then
  echo "package=skipped-local"
  exit 0
fi

if [ -n "$(git status --porcelain 2>/dev/null || true)" ]; then
  echo "package=dirty-fail"
  echo "refusing package on dirty worktree" >&2
  exit 1
fi

echo "package=ok-ready"
exit 0
