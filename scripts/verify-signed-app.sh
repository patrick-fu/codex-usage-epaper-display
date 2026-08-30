#!/bin/sh
# Verify Developer ID, hardened runtime, secure timestamp, and optional
# notarization. Nested Mach-O is checked individually without recursive codesign flags.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
. "$root/scripts/apple-tools.sh"

app=""
team="${USAGEINK_DEVELOPMENT_TEAM:-}"
skip_notarization=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --app)
      app=$2
      shift 2
      ;;
    --team)
      team=$2
      shift 2
      ;;
    --skip-notarization)
      skip_notarization=1
      shift
      ;;
    *)
      if [ -z "$app" ] && [ -d "$1" ]; then
        app=$1
        shift
      else
        echo "unknown argument: $1" >&2
        exit 2
      fi
      ;;
  esac
done

if [ -z "$app" ]; then
  echo "usage: $0 --app <UsageInk.app> --team <TEAMID> [--skip-notarization]" >&2
  exit 2
fi
if [ ! -d "$app" ]; then
  echo "missing app bundle: $app" >&2
  exit 1
fi
if [ -z "$team" ]; then
  echo "refusing missing team; pass --team or USAGEINK_DEVELOPMENT_TEAM" >&2
  exit 1
fi

"$root/scripts/verify-universal-app.sh" "$app"

verify_one() {
  target=$1
  usageink_codesign --verify --strict "$target"
  info=$(usageink_codesign -d --verbose=4 "$target" 2>&1 || true)
  case "$info" in
    *"flags="*"runtime"*|*"(runtime)"*)
      ;;
    *)
      echo "missing hardened runtime: $target" >&2
      echo "$info" >&2
      exit 1
      ;;
  esac
  case "$info" in
    *"Timestamp="*)
      ;;
    *)
      echo "missing secure timestamp: $target" >&2
      echo "$info" >&2
      exit 1
      ;;
  esac
  case "$info" in
    *"TeamIdentifier=$team"*)
      ;;
    *)
      echo "team mismatch for $target (want $team)" >&2
      echo "$info" >&2
      exit 1
      ;;
  esac
}

found=0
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
  verify_one "$file"
done <<LIST
$(find "$app" -type f)
LIST

if [ "$found" -eq 0 ]; then
  echo "no bundled Mach-O code found in $app" >&2
  exit 1
fi

verify_one "$app"

if [ "$skip_notarization" -eq 1 ]; then
  echo "signed-ok files=$found notarization=skipped"
  exit 0
fi

usageink_stapler validate "$app"

status=0
assess=$(usageink_spctl --assess --type execute -vv "$app" 2>&1) || status=$?
if [ "$status" -ne 0 ]; then
  echo "spctl rejected $app" >&2
  echo "$assess" >&2
  exit 1
fi
case "$assess" in
  *accepted*)
    ;;
  *)
    echo "spctl did not accept $app" >&2
    echo "$assess" >&2
    exit 1
    ;;
esac
case "$assess" in
  *"source=Notarized Developer ID"*|*"Notarized Developer ID"*)
    ;;
  *)
    echo "spctl source is not Notarized Developer ID" >&2
    echo "$assess" >&2
    exit 1
    ;;
esac

echo "signed-ok files=$found notarized=accepted source=Notarized Developer ID"
