#!/bin/sh
# Create a local annotated 0.1.0-rc.N tag from a clean commit.
# Does not push, does not create 0.1.0, and does not claim Release Ready.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"

n="${1:-}"
push=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --push)
      push=1
      shift
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
    *)
      n=$1
      shift
      ;;
  esac
done

if [ -z "$n" ]; then
  echo "usage: $0 <N> [--push]" >&2
  echo "creates annotated tag 0.1.0-rc.N from a clean HEAD" >&2
  exit 2
fi
case "$n" in
  *[!0-9]*)
    echo "N must be a positive integer, got: $n" >&2
    exit 2
    ;;
esac
if [ "$n" -lt 1 ]; then
  echo "N must be >= 1" >&2
  exit 2
fi

if [ -n "$(git status --porcelain)" ]; then
  echo "refusing to tag a dirty worktree" >&2
  exit 1
fi

tag="0.1.0-rc.$n"
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  echo "tag already exists: $tag" >&2
  exit 1
fi

message=$(printf '%s\n' \
  "UsageInk ${tag}" \
  "" \
  "Unsigned Universal release candidate." \
  "This tag does not claim Release Ready." \
  "Physical-device, real Codex smoke, and compatibility rows remain unverified.")

git tag -a "$tag" -m "$message"
echo "created annotated tag $tag at $(git rev-parse HEAD)"
if [ "$push" -eq 1 ]; then
  git push origin "refs/tags/$tag"
else
  echo "not pushed; pass --push to publish the tag"
fi
