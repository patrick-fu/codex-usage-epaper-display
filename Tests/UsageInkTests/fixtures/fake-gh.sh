#!/bin/sh
set -eu
: "${FAKE_GH_LOG:?}"
: "${FAKE_GH_MODE:?}"
printf '%s\n' "$*" >> "$FAKE_GH_LOG"

if [ "$1" = "release" ] && [ "$2" = "view" ]; then
  if [ "$FAKE_GH_MODE" = "missing" ]; then
    echo "release not found" >&2
    exit 1
  fi
  jq=""
  prev=""
  for arg in "$@"; do
    case "$prev" in
      --jq) jq=$arg ;;
    esac
    prev=$arg
  done
  if [ -z "$jq" ]; then
    echo "UsageInk fake release"
    exit 0
  fi
  case "$jq" in
    .isDraft)
      if [ "$FAKE_GH_MODE" = "draft" ] || [ "$FAKE_GH_MODE" = "immutable" ]; then
        echo true
      else
        echo false
      fi
      ;;
    .isImmutable)
      if [ "$FAKE_GH_MODE" = "immutable" ] || [ "$FAKE_GH_MODE" = "published-immutable" ]; then
        echo true
      else
        echo false
      fi
      ;;
    .state)
      if [ "$FAKE_GH_MODE" = "published" ] || [ "$FAKE_GH_MODE" = "published-immutable" ]; then
        echo PUBLISHED
      else
        echo DRAFT
      fi
      ;;
    *)
      echo "unexpected jq $jq" >&2
      exit 2
      ;;
  esac
  exit 0
fi

if [ "$1" = "release" ] && [ "$2" = "create" ]; then
  if [ "${FAKE_GH_CREATE_FAIL:-0}" = 1 ]; then
    echo "create failed" >&2
    exit 1
  fi
  exit 0
fi

if [ "$1" = "release" ] && [ "$2" = "upload" ]; then
  exit 0
fi

if [ "$1" = "release" ] && [ "$2" = "verify" ]; then
  exit 0
fi

if [ "$1" = "release" ] && [ "$2" = "verify-asset" ]; then
  exit 0
fi

echo "unexpected gh $*" >&2
exit 2
