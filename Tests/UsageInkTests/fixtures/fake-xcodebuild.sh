#!/bin/sh
set -eu
: "${FAKE_APPLE_LOG:?}"
printf 'xcodebuild %s\n' "$*" >> "$FAKE_APPLE_LOG"
if [ "${FAKE_XCODEBUILD_FAIL:-0}" = "1" ]; then
  echo "fake xcodebuild failed" >&2
  exit 1
fi

derived=""
prev=""
for arg in "$@"; do
  case "$prev" in
    -derivedDataPath)
      derived=$arg
      ;;
  esac
  prev=$arg
done

if [ -n "${FAKE_XCODEBUILD_APP:-}" ]; then
  if [ -z "$derived" ]; then
    echo "fake xcodebuild missing -derivedDataPath" >&2
    exit 1
  fi
  dest="$derived/Build/Products/Release/UsageInk.app"
  mkdir -p "$(dirname "$dest")"
  rm -rf "$dest"
  cp -R "$FAKE_XCODEBUILD_APP" "$dest"
fi
exit 0
