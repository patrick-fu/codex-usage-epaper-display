#!/bin/sh
set -eu
: "${FAKE_APPLE_LOG:?}"
printf 'stapler %s\n' "$*" >> "$FAKE_APPLE_LOG"

action="${1:-}"
case "$action" in
  staple)
    if [ "${FAKE_STAPLER_STAPLE:-ok}" != "ok" ]; then
      echo "The staple action failed!" >&2
      exit 1
    fi
    echo "The staple action worked!"
    exit 0
    ;;
  validate)
    if [ "${FAKE_STAPLER_VALIDATE:-ok}" != "ok" ]; then
      echo "The validate action failed!" >&2
      exit 1
    fi
    echo "The validate action worked!"
    exit 0
    ;;
  *)
    echo "unexpected stapler $*" >&2
    exit 2
    ;;
esac
