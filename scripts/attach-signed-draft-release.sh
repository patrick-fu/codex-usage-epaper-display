#!/bin/sh
# Local official attach gate. Accepts only an existing, checksum-matched,
# Developer ID signed, Apple notarized, stapled app ZIP, then attaches it to
# a draft GitHub Release. Does not build, sign, notarize, or run from
# GitHub Actions.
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

if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  echo "refusing GitHub Actions official attach; run scripts/attach-signed-draft-release.sh locally after signed verification" >&2
  exit 1
fi

tag=$("$root/scripts/release-tag-name.sh" "$tag")
USAGEINK_TAG="$tag" USAGEINK_DIST="$dist" USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/verify-signed-release-assets.sh" --tag "$tag" --dist "$dist" --team "$team"

USAGEINK_TAG="$tag" USAGEINK_DIST="$dist" \
  "$root/scripts/attach-draft-release.sh"
