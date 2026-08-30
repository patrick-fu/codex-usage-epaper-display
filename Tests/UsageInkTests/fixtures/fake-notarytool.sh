#!/bin/sh
set -eu
: "${FAKE_APPLE_LOG:?}"
printf 'notarytool %s\n' "$*" >> "$FAKE_APPLE_LOG"

if [ "${1:-}" != "submit" ]; then
  echo "unexpected notarytool $*" >&2
  exit 2
fi

status="${FAKE_NOTARY_STATUS:-Accepted}"
printf '{"id":"fake-submission","status":"%s","message":"fake notary"}\n' "$status"
if [ "$status" != "Accepted" ]; then
  exit 1
fi
exit 0
