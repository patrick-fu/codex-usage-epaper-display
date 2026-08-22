#!/bin/sh
# Build an unsigned Universal UsageInk.app ZIP and SHA256SUMS.
# This does not claim Release Ready.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
# shellcheck disable=SC1091
. "$root/scripts/xcode-env.sh"

version="${USAGEINK_VERSION:-}"
out_dir="${USAGEINK_DIST:-"$root/dist"}"
derived="${USAGEINK_PACKAGE_DERIVED:-${TMPDIR:-/tmp}/usageink-package-derived}"
fake_app="${USAGEINK_FAKE_APP:-}"
allow_dirty="${USAGEINK_ALLOW_DIRTY:-0}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      version=$2
      shift 2
      ;;
    --output)
      out_dir=$2
      shift 2
      ;;
    --allow-dirty)
      allow_dirty=1
      shift
      ;;
    --fake-app)
      fake_app=$2
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$version" ]; then
  version=$(git describe --tags --exact-match 2>/dev/null || true)
fi
if [ -z "$version" ]; then
  version="0.1.0-rc.ci"
fi

dirty=false
if [ -n "$(git status --porcelain 2>/dev/null || true)" ]; then
  dirty=true
fi

if [ -z "$fake_app" ] && [ "$dirty" = true ] && [ "$allow_dirty" != 1 ]; then
  echo "refusing to package a dirty worktree; set USAGEINK_ALLOW_DIRTY=1 only for non-release dry runs" >&2
  exit 1
fi

mkdir -p "$out_dir"
app=""
if [ -n "$fake_app" ]; then
  app=$fake_app
else
  rm -rf "$derived"
  mkdir -p "$derived"
  # Path-independent recipe: relative project path, no local user path in the invocation text.
  # shellcheck disable=SC2086
  xcodebuild \
    -project UsageInk.xcodeproj \
    -scheme UsageInk \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$derived" \
    $USAGEINK_XCODE_FLAGS \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    EXCLUDED_ARCHS= \
    $USAGEINK_SIGNING_FLAGS \
    build
  app="$derived/Build/Products/Release/UsageInk.app"
fi

if [ ! -d "$app" ]; then
  echo "missing app bundle: $app" >&2
  exit 1
fi

"$root/scripts/verify-universal-app.sh" "$app"

zip_name="UsageInk-${version}.app.zip"
zip_path="$out_dir/$zip_name"
rm -f "$zip_path"
ditto -c -k --keepParent "$app" "$zip_path"

sums_path="$out_dir/SHA256SUMS"
(
  CDPATH= cd -- "$out_dir"
  shasum -a 256 "$zip_name" | awk '{print $1 "  " $2}' > SHA256SUMS
)

echo "packed $zip_path"
echo "checksums $sums_path"
echo "dirty=$dirty"
echo "release-ready=false"
