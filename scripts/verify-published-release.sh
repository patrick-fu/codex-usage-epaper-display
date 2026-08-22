#!/bin/sh
# Post-publish verification for uploaded non-source GitHub Release assets.
# Local SHA256SUMS must pass before any gh verify-asset call.
# Source ZIP/tarball assets are rejected, never verified.
# A failure requires withdrawal; this script does not rewrite assets.
set -eu
if [ "$#" -lt 2 ]; then
  echo "usage: $0 <tag> <asset-dir>" >&2
  exit 2
fi
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
tag=$("$root/scripts/release-tag-name.sh" "$1")
asset_dir=$2
if [ ! -d "$asset_dir" ]; then
  echo "missing asset dir: $asset_dir" >&2
  exit 1
fi

found=0
for file in "$asset_dir"/*; do
  [ -e "$file" ] || continue
  [ -f "$file" ] || continue
  base=$(basename "$file")
  case "$base" in
    *.tar.gz|*.tar.bz2|*.tar.xz|*.tgz)
      echo "refusing GitHub-generated source archive: $base" >&2
      exit 1
      ;;
    *.zip)
      case "$base" in
        UsageInk-*.app.zip)
          found=$((found + 1))
          ;;
        *)
          echo "refusing non-app zip (possible source archive): $base" >&2
          exit 1
          ;;
      esac
      ;;
    SHA256SUMS|release-evidence-*.md)
      found=$((found + 1))
      ;;
    *)
      echo "skipping unrecognized file: $base" >&2
      ;;
  esac
done

if [ ! -f "$asset_dir/SHA256SUMS" ]; then
  echo "missing SHA256SUMS" >&2
  exit 1
fi

# Local checksums first; never call gh verify-asset on a mismatch.
(
  CDPATH= cd -- "$asset_dir"
  shasum -a 256 -c SHA256SUMS
)

gh release verify "$tag"

verified=0
for file in "$asset_dir"/*; do
  [ -f "$file" ] || continue
  base=$(basename "$file")
  case "$base" in
    UsageInk-*.app.zip|SHA256SUMS|release-evidence-*.md)
      gh release verify-asset "$tag" "$file"
      verified=$((verified + 1))
      ;;
  esac
done

if [ "$verified" -eq 0 ]; then
  echo "no uploaded non-source assets verified" >&2
  exit 1
fi
echo "verified $verified non-source assets for $tag"
