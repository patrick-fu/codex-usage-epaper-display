#!/bin/sh
# Sign UsageInk.app with an explicit Developer ID Application identity.
# Nested Mach-O and bundles are signed innermost-first without recursive codesign flags.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
. "$root/scripts/apple-tools.sh"

app=""
identity="${USAGEINK_CODE_SIGN_IDENTITY:-}"
team="${USAGEINK_DEVELOPMENT_TEAM:-}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --app)
      app=$2
      shift 2
      ;;
    --identity)
      identity=$2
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

if [ -z "$app" ]; then
  echo "usage: $0 --app <UsageInk.app> --identity <Developer ID Application identity> --team <TEAMID>" >&2
  exit 2
fi
if [ ! -d "$app" ]; then
  echo "missing app bundle: $app" >&2
  exit 1
fi
if [ -z "$identity" ] || [ "$identity" = "-" ]; then
  echo "refusing implicit or ad-hoc signing identity; pass --identity or USAGEINK_CODE_SIGN_IDENTITY" >&2
  exit 1
fi
case "$identity" in
  "Developer ID Application:"*)
    ;;
  *)
    echo "identity must be a Developer ID Application identity" >&2
    exit 1
    ;;
esac
if [ -z "$team" ]; then
  echo "refusing missing team; pass --team or USAGEINK_DEVELOPMENT_TEAM" >&2
  exit 1
fi
case "$team" in
  [A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9])
    ;;
  *)
    echo "DEVELOPMENT_TEAM must be a 10-character Apple team id" >&2
    exit 1
    ;;
esac

sign_one() {
  target=$1
  usageink_codesign \
    --force \
    --options runtime \
    --timestamp \
    --sign "$identity" \
    "$target"
}

targets=$(mktemp)
trap 'rm -f "$targets"' EXIT
: > "$targets"

{
  find "$app" \( \
    -name '*.framework' -o \
    -name '*.xpc' -o \
    -name '*.appex' -o \
    -name '*.bundle' -o \
    -name '*.app' \
  \)
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    case "$file" in
      */_CodeSignature/*|*/CodeResources) continue ;;
    esac
    desc=$(file -b "$file" 2>/dev/null || true)
    case "$desc" in
      Mach-O*)
        printf '%s\n' "$file"
        ;;
    esac
  done <<LIST
$(find "$app" -type f)
LIST
} | awk 'NF && !seen[$0]++' > "$targets"

if [ ! -s "$targets" ]; then
  echo "no signable code found in $app" >&2
  exit 1
fi

ordered=$(mktemp)
trap 'rm -f "$targets" "$ordered"' EXIT
while IFS= read -r path; do
  printf '%d\t%s\n' "${#path}" "$path"
done < "$targets" | sort -nr -k1,1 | cut -f2- > "$ordered"

while IFS= read -r path; do
  [ -n "$path" ] || continue
  sign_one "$path"
done < "$ordered"

echo "signed $app identity=Developer ID Application team=$team"
