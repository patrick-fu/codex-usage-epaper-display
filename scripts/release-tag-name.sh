#!/bin/sh
# Allowlist a UsageInk release tag name. Prints the tag on success.
# Accepts $1 or USAGEINK_TAG. Rejects newlines, options, and any name
# other than 0.1.0 or 0.1.0-rc.<positive integer without leading zeros>.
set -eu
tag="${1-}"
if [ -z "$tag" ]; then
  tag="${USAGEINK_TAG-}"
fi
if [ -z "$tag" ]; then
  echo "missing tag name" >&2
  exit 2
fi

# Reject control characters, spaces, and option-shaped values before any git/gh use.
case "$tag" in
  *[$'\n\r\t ']*|-*|'')
    echo "refusing tag name with whitespace, newline, or leading dash" >&2
    exit 1
    ;;
esac
# Any character outside [0-9A-Za-z.-] is injection surface.
case "$tag" in
  *[!0-9A-Za-z.-]*)
    echo "refusing tag name with disallowed characters" >&2
    exit 1
    ;;
esac

if [ "$tag" = "0.1.0" ]; then
  printf '%s\n' "$tag"
  exit 0
fi

prefix="0.1.0-rc."
case "$tag" in
  "$prefix"*)
    n=${tag#"$prefix"}
    case "$n" in
      ""|*[!0-9]*|0*)
        echo "refusing RC tag number: $n" >&2
        exit 1
        ;;
    esac
    if [ "$n" -lt 1 ]; then
      echo "refusing RC tag number: $n" >&2
      exit 1
    fi
    printf '%s\n' "$tag"
    exit 0
    ;;
esac

echo "tag not in allowlist: $tag" >&2
exit 1
