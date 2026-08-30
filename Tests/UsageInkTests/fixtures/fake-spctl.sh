#!/bin/sh
set -eu
: "${FAKE_APPLE_LOG:?}"
printf 'spctl %s\n' "$*" >> "$FAKE_APPLE_LOG"

target=""
for arg in "$@"; do
  target=$arg
done

if [ "${FAKE_SPCTL_ACCEPTED:-1}" = "1" ]; then
  echo "$target: accepted" >&2
  echo "source=${FAKE_SPCTL_SOURCE:-Notarized Developer ID}" >&2
  exit 0
fi
echo "$target: rejected" >&2
echo "source=${FAKE_SPCTL_SOURCE:-Unnotarized Developer ID}" >&2
exit 3
