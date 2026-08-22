#!/bin/sh
# Inspect GitHub Release immutable/draft/state metadata.
# Does not create tags, upload assets, publish, or rewrite releases.
# Does not claim Release Ready.
set -eu
if [ "$#" -lt 1 ]; then
  echo "usage: $0 <tag>" >&2
  exit 2
fi
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
tag=$("$root/scripts/release-tag-name.sh" "$1")

if ! gh release view "$tag" >/dev/null 2>&1; then
  cat <<EOF
tag: $tag
exists: no
isDraft: unverified
isImmutable: unverified
state: missing
immutable_result: blocked
ac5_same_sha: BLOCKED
ac5_identical_checksums: BLOCKED
ac5_gh_verify: BLOCKED
AC5: BLOCKED
Release Ready: no
EOF
  exit 3
fi

is_draft=$(gh release view "$tag" --json isDraft --jq .isDraft)
is_immutable=$(gh release view "$tag" --json isImmutable --jq .isImmutable)
state=$(gh release view "$tag" --json state --jq .state)
result=blocked
case "$is_immutable" in
  true)
    if [ "$is_draft" != "true" ]; then
      case "$state" in
        PUBLISHED|published|RELEASED|released)
          result=pass
          ;;
      esac
    fi
    ;;
esac

cat <<EOF
tag: $tag
exists: yes
isDraft: $is_draft
isImmutable: $is_immutable
state: $state
immutable_result: $result
ac5_same_sha: BLOCKED
ac5_identical_checksums: BLOCKED
ac5_gh_verify: BLOCKED
AC5: BLOCKED
Release Ready: no
EOF

if [ "$result" != "pass" ]; then
  exit 3
fi
