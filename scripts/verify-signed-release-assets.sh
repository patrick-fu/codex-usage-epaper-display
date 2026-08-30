#!/bin/sh
# Verify an existing official app ZIP: matching SHA256SUMS, Universal Mach-O,
# Developer ID signature, Apple notarization, and staple. Does not sign,
# notarize, package, or upload.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
tag="${USAGEINK_TAG:-}"
dist="${USAGEINK_DIST:-"$root/dist"}"
team="${USAGEINK_DEVELOPMENT_TEAM:-}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --tag|--version)
      tag=$2
      shift 2
      ;;
    --dist|--output)
      dist=$2
      shift 2
      ;;
    --team)
      team=$2
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

tag=$("$root/scripts/release-tag-name.sh" "$tag")
if [ -z "$team" ]; then
  echo "refusing missing team; pass --team or USAGEINK_DEVELOPMENT_TEAM" >&2
  exit 1
fi
if [ ! -d "$dist" ]; then
  echo "missing dist directory: $dist" >&2
  exit 1
fi

zip_name="UsageInk-${tag}.app.zip"
zip_path="$dist/$zip_name"
sums_path="$dist/SHA256SUMS"
if [ ! -f "$zip_path" ]; then
  echo "missing signed app zip: $zip_path" >&2
  exit 1
fi
if [ ! -f "$sums_path" ]; then
  echo "missing SHA256SUMS: $sums_path" >&2
  exit 1
fi
if grep -q '/' "$sums_path"; then
  echo "SHA256SUMS must use basenames only" >&2
  exit 1
fi

listed=$(awk -v want="$zip_name" '$2 == want { print $1; found=1 } END { exit found ? 0 : 1 }' "$sums_path") || {
  echo "SHA256SUMS does not list $zip_name" >&2
  exit 1
}
actual=$(shasum -a 256 "$zip_path" | awk '{print $1}')
if [ "$listed" != "$actual" ]; then
  echo "SHA256SUMS mismatch for $zip_name" >&2
  exit 1
fi
(
  CDPATH= cd -- "$dist"
  shasum -a 256 -c SHA256SUMS
)

work=$(mktemp -d "${TMPDIR:-/tmp}/usageink-signed-assets.XXXXXX")
trap 'rm -rf "$work"' EXIT
ditto -x -k "$zip_path" "$work"
app="$work/UsageInk.app"
if [ ! -d "$app" ]; then
  echo "zip does not contain UsageInk.app: $zip_path" >&2
  exit 1
fi

USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/verify-signed-app.sh" --app "$app" --team "$team"

echo "signed-release-assets-ok tag=$tag zip=$zip_name source=Notarized Developer ID"
