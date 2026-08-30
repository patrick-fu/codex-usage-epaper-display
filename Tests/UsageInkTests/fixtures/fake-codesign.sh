#!/bin/sh
set -eu
: "${FAKE_APPLE_LOG:?}"
printf 'codesign %s\n' "$*" >> "$FAKE_APPLE_LOG"

for arg in "$@"; do
  if [ "$arg" = "--deep" ]; then
    echo "fake codesign received forbidden --deep" >&2
    exit 2
  fi
done

mode=sign
target=""
prev=""
for arg in "$@"; do
  case "$arg" in
    --verify)
      mode=verify
      ;;
    -d|--display)
      mode=display
      ;;
    --sign)
      mode=sign
      ;;
  esac
  target=$arg
  prev=$arg
done
: "$prev"

if [ "$mode" = "verify" ]; then
  if [ "${FAKE_CODESIGN_VERIFY:-ok}" != "ok" ]; then
    echo "failed to verify $target" >&2
    exit 1
  fi
  exit 0
fi

if [ "$mode" = "display" ]; then
  echo "Executable=$target" >&2
  if [ "${FAKE_CODESIGN_RUNTIME:-1}" = "1" ]; then
    echo "CodeDirectory v=20500 size=123 flags=0x10000(runtime) hashes=1" >&2
  else
    echo "CodeDirectory v=20200 size=123 flags=0x0(none) hashes=1" >&2
  fi
  if [ "${FAKE_CODESIGN_TIMESTAMP:-1}" = "1" ]; then
    echo "Timestamp=30 Aug 2026 at 00:00:00" >&2
  else
    echo "Signed Time=30 Aug 2026 at 00:00:00" >&2
  fi
  echo "TeamIdentifier=${FAKE_CODESIGN_TEAM:-ABCD123456}" >&2
  echo "Authority=Developer ID Application: Fake (${FAKE_CODESIGN_TEAM:-ABCD123456})" >&2
  exit 0
fi

if [ "${FAKE_CODESIGN_SIGN:-ok}" != "ok" ]; then
  echo "failed to sign $target" >&2
  exit 1
fi
exit 0
