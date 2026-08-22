#!/bin/sh
# Validate USAGEINK_TAG as an annotated 0.1.0 / 0.1.0-rc.N tag that peels to
# the same commit we will build. Never interpolates untrusted YAML into git.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "${USAGEINK_GIT_ROOT:-$root}"

tag=$("$root/scripts/release-tag-name.sh")
ref="refs/tags/$tag"

if [ "${USAGEINK_FETCH_TAGS:-0}" = 1 ]; then
  git fetch --tags --force origin
fi

if ! git rev-parse -q --verify "$ref" >/dev/null; then
  echo "missing tag ref $ref" >&2
  exit 1
fi

object_type=$(git cat-file -t "$ref")
if [ "$object_type" != "tag" ]; then
  echo "refusing lightweight or non-annotated tag $tag (cat-file type=$object_type)" >&2
  exit 1
fi

ref_type=$(git for-each-ref --format='%(objecttype)' "$ref")
if [ "$ref_type" != "tag" ]; then
  echo "refusing tag $tag (for-each-ref type=$ref_type)" >&2
  exit 1
fi

peeled=$(git for-each-ref --format='%(*objectname)' "$ref")
if [ -z "$peeled" ]; then
  peeled=$(git rev-parse "$tag^{commit}")
fi
case "$peeled" in
  *[!0-9a-fA-F]*|'')
    echo "unable to peel annotated tag $tag" >&2
    exit 1
    ;;
esac
if [ "${#peeled}" -ne 40 ] && [ "${#peeled}" -ne 64 ]; then
  echo "unable to peel annotated tag $tag" >&2
  exit 1
fi

if [ "${USAGEINK_CHECKOUT_TAG:-1}" = 1 ]; then
  git checkout --detach "$peeled"
fi

head=$(git rev-parse HEAD)
if [ "$head" != "$peeled" ]; then
  echo "tag $tag peels to $peeled but HEAD is $head" >&2
  exit 1
fi

allowed="${USAGEINK_ALLOWED_COMMIT:-}"
if [ -z "$allowed" ]; then
  echo "missing allowed commit" >&2
  exit 1
fi
if [ "$peeled" != "$allowed" ]; then
  echo "tag $tag peels to $peeled, not allowed commit $allowed" >&2
  exit 1
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'tag=%s\n' "$tag" >> "$GITHUB_OUTPUT"
  printf 'commit=%s\n' "$peeled" >> "$GITHUB_OUTPUT"
fi
printf '%s\n' "$tag"
