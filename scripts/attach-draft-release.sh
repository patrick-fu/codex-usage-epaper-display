#!/bin/sh
# Attach candidate assets only to a draft GitHub Release.
# Published or immutable releases are a hard fail: no upload, no clobber,
# no asset mutation. Create is always --draft.
# This primitive always verifies the app ZIP with
# scripts/verify-signed-release-assets.sh before any gh upload or create.
# It does not build, sign, or notarize, and it refuses GitHub Actions.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"

if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  echo "refusing GitHub Actions attach; run scripts/attach-signed-draft-release.sh locally after signed verification" >&2
  exit 1
fi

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
USAGEINK_TAG="$tag" USAGEINK_DIST="$dist" USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/verify-signed-release-assets.sh" --tag "$tag" --dist "$dist" --team "$team"

zip_path="$dist/UsageInk-${tag}.app.zip"
sums_path="$dist/SHA256SUMS"
evidence_path="$dist/release-evidence-${tag}.md"
notes="${USAGEINK_RELEASE_NOTES:-"$root/docs/release-notes/TEMPLATE.md"}"

for path in "$zip_path" "$sums_path" "$evidence_path" "$notes"; do
  if [ ! -f "$path" ]; then
    echo "missing release asset: $path" >&2
    exit 1
  fi
done

release_exists=0
if gh release view "$tag" >/dev/null 2>&1; then
  release_exists=1
fi

if [ "$release_exists" -eq 1 ]; then
  is_draft=$(gh release view "$tag" --json isDraft --jq .isDraft)
  is_immutable=$(gh release view "$tag" --json isImmutable --jq .isImmutable)
  state=$(gh release view "$tag" --json state --jq .state)
  if [ "$is_immutable" = "true" ]; then
    echo "refusing to modify immutable release $tag" >&2
    exit 1
  fi
  case "$state" in
    PUBLISHED|published|RELEASED|released)
      echo "refusing to modify published release $tag (state=$state)" >&2
      exit 1
      ;;
  esac
  if [ "$is_draft" != "true" ]; then
    echo "refusing to modify non-draft release $tag (isDraft=$is_draft state=$state)" >&2
    exit 1
  fi
  gh release upload "$tag" \
    "$zip_path" \
    "$sums_path" \
    "$evidence_path" \
    --clobber
  echo "updated draft release $tag"
  exit 0
fi

if [ "$tag" = "0.1.0" ]; then
  gh release create "$tag" \
    --draft \
    --title "UsageInk ${tag}" \
    --notes-file "$notes" \
    "$zip_path" \
    "$sums_path" \
    "$evidence_path"
else
  gh release create "$tag" \
    --draft \
    --prerelease \
    --title "UsageInk ${tag}" \
    --notes-file "$notes" \
    "$zip_path" \
    "$sums_path" \
    "$evidence_path"
fi
echo "created draft release $tag"
