#!/bin/sh
# Post-publish verification for uploaded non-source GitHub Release assets.
# Never run gh release verify-asset against GitHub-generated source ZIP/tarball.
# A failure requires withdrawal; this script does not rewrite assets.
set -eu
if [ "$#" -lt 2 ]; then
  echo "usage: $0 <tag> <asset-dir>" >&2
  exit 2
fi
tag=$1
asset_dir=$2
if [ ! -d "$asset_dir" ]; then
  echo "missing asset dir: $asset_dir" >&2
  exit 1
fi

gh release verify "$tag"

found=0
for file in "$asset_dir"/*; do
  [ -f "$file" ] || continue
  base=$(basename "$file")
  case "$base" in
    *.app.zip|SHA256SUMS|*.md)
      found=$((found + 1))
      gh release verify-asset "$tag" "$file"
      ;;
    *.tar.gz|*.zip)
      echo "skipping GitHub-generated source archive candidate: $base" >&2
      ;;
    *)
      echo "skipping unrecognized file: $base" >&2
      ;;
  esac
done

if [ "$found" -eq 0 ]; then
  echo "no uploaded non-source assets verified" >&2
  exit 1
fi
echo "verified $found non-source assets for $tag"
