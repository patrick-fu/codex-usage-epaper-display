#!/bin/sh
# Verify an existing official app ZIP: matching SHA256SUMS, unpack-root
# UsageInk.app (not a symlink), CFBundleIdentifier com.patrickfu.UsageInk,
# Universal Mach-O, Developer ID signature, Apple notarization, and staple.
# Rejects zip path escape and symlinks that leave the unpack directory.
# Does not sign, notarize, package, or upload.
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

if ! names=$(zipinfo -1 "$zip_path"); then
  echo "unable to list zip entries: $zip_path" >&2
  exit 1
fi
top_app=0
while IFS= read -r name; do
  [ -n "$name" ] || continue
  case "$name" in
    *../*|../*|/*|~/*)
      echo "refusing zip path escape: $name" >&2
      exit 1
      ;;
  esac
  case "$name" in
    UsageInk.app|UsageInk.app/|UsageInk.app/*)
      top_app=1
      ;;
  esac
done <<LIST
$names
LIST
if [ "$top_app" -ne 1 ]; then
  echo "zip does not contain UsageInk.app at archive root" >&2
  exit 1
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/usageink-signed-assets.XXXXXX")
trap 'rm -rf "$work"' EXIT
ditto -x -k "$zip_path" "$work"
work_real=$(CDPATH= cd -- "$work" && pwd -P)
app="$work/UsageInk.app"
if [ -L "$app" ]; then
  echo "refusing symlinked UsageInk.app" >&2
  exit 1
fi
if [ ! -d "$app" ]; then
  echo "zip does not contain UsageInk.app at unpack root" >&2
  exit 1
fi
app_real=$(CDPATH= cd -- "$app" && pwd -P)
if [ "$app_real" != "$work_real/UsageInk.app" ]; then
  echo "UsageInk.app is not at unpack root" >&2
  exit 1
fi

while IFS= read -r link; do
  [ -n "$link" ] || continue
  if [ ! -e "$link" ]; then
    echo "refusing dangling symlink: $link" >&2
    exit 1
  fi
  target=$(realpath "$link")
  case "$target" in
    "$work_real"|"$work_real"/*)
      ;;
    *)
      echo "refusing symlink escape: $link" >&2
      exit 1
      ;;
  esac
done <<SYMS
$(find "$work" -type l)
SYMS

plist="$app/Contents/Info.plist"
if [ -L "$plist" ]; then
  echo "refusing symlinked Info.plist" >&2
  exit 1
fi
if [ ! -f "$plist" ]; then
  echo "missing Info.plist in UsageInk.app" >&2
  exit 1
fi
plist_real=$(realpath "$plist")
case "$plist_real" in
  "$app_real"/Contents/Info.plist)
    ;;
  *)
    echo "Info.plist is not inside UsageInk.app" >&2
    exit 1
    ;;
esac
ident=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null || true)
if [ "$ident" != "com.patrickfu.UsageInk" ]; then
  echo "CFBundleIdentifier is ${ident:-missing}, want com.patrickfu.UsageInk" >&2
  exit 1
fi

USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/verify-signed-app.sh" --app "$app" --team "$team"

echo "signed-release-assets-ok tag=$tag zip=$zip_name bundle=com.patrickfu.UsageInk source=Notarized Developer ID"
