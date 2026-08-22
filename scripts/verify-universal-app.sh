#!/bin/sh
# Fail unless every bundled Mach-O in the app contains arm64 and x86_64.
set -eu
if [ "$#" -ne 1 ]; then
  echo "usage: $0 <UsageInk.app>" >&2
  exit 2
fi
app=$1
if [ ! -d "$app" ]; then
  echo "missing app bundle: $app" >&2
  exit 1
fi

found=0
fail=0
# Follow the bundle tree only; skip code signature directories.
while IFS= read -r file; do
  [ -f "$file" ] || continue
  case "$file" in
    */_CodeSignature/*|*/CodeResources) continue ;;
  esac
  desc=$(file -b "$file" 2>/dev/null || true)
  case "$desc" in
    Mach-O*)
      ;;
    *)
      continue
      ;;
  esac
  found=$((found + 1))
  archs=$(lipo -archs "$file" 2>/dev/null || true)
  case " $archs " in
    *" arm64 "*)
      ;;
    *)
      echo "missing arm64: $file ($archs)" >&2
      fail=1
      ;;
  esac
  case " $archs " in
    *" x86_64 "*)
      ;;
    *)
      echo "missing x86_64: $file ($archs)" >&2
      fail=1
      ;;
  esac
done <<LIST
$(find "$app" -type f)
LIST

if [ "$found" -eq 0 ]; then
  echo "no bundled Mach-O code found in $app" >&2
  exit 1
fi
if [ "$fail" -ne 0 ]; then
  exit 1
fi
echo "universal-ok files=$found"
