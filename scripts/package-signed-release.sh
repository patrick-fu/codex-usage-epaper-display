#!/bin/sh
# Build a local Developer ID, notarized, stapled Universal UsageInk.app ZIP
# and SHA256SUMS. Identity, team, and notary profile/API key must be passed
# explicitly. Synthetic CI may only use fake-app/fake tools. Failures do not
# replace existing dist assets. This does not claim Release Ready.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
# shellcheck disable=SC1091
. "$root/scripts/xcode-env.sh"
# shellcheck disable=SC1091
. "$root/scripts/apple-tools.sh"

version="${USAGEINK_VERSION:-}"
out_dir="${USAGEINK_DIST:-"$root/dist"}"
derived="${USAGEINK_PACKAGE_DERIVED:-${TMPDIR:-/tmp}/usageink-signed-derived}"
fake_app="${USAGEINK_FAKE_APP:-}"
allow_dirty="${USAGEINK_ALLOW_DIRTY:-0}"
identity="${USAGEINK_CODE_SIGN_IDENTITY:-}"
team="${USAGEINK_DEVELOPMENT_TEAM:-}"
profile="${USAGEINK_PROVISIONING_PROFILE_SPECIFIER:-}"
notary_profile="${USAGEINK_NOTARY_PROFILE:-${USAGEINK_NOTARY_KEYCHAIN_PROFILE:-}}"
notary_key="${USAGEINK_NOTARY_API_KEY_PATH:-}"
notary_key_id="${USAGEINK_NOTARY_API_KEY_ID:-}"
notary_issuer="${USAGEINK_NOTARY_ISSUER:-}"
notary_keychain="${USAGEINK_NOTARY_KEYCHAIN:-}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      version=$2
      shift 2
      ;;
    --output)
      out_dir=$2
      shift 2
      ;;
    --allow-dirty)
      allow_dirty=1
      shift
      ;;
    --fake-app)
      fake_app=$2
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
    --profile)
      profile=$2
      shift 2
      ;;
    --notary-profile)
      notary_profile=$2
      shift 2
      ;;
    --notary-key)
      notary_key=$2
      shift 2
      ;;
    --notary-key-id)
      notary_key_id=$2
      shift 2
      ;;
    --notary-issuer)
      notary_issuer=$2
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$version" ]; then
  version=$(git describe --tags --exact-match 2>/dev/null || true)
fi
if [ -z "$version" ]; then
  version="0.1.0-rc.ci"
fi

if [ "${CI:-}" = "true" ]; then
  if [ -z "${USAGEINK_CODESIGN:-}" ] || [ -z "${USAGEINK_NOTARYTOOL:-}" ] || [ -z "${USAGEINK_STAPLER:-}" ] || [ -z "${USAGEINK_SPCTL:-}" ]; then
    echo "CI signed packaging requires fake Apple tools via USAGEINK_CODESIGN, USAGEINK_NOTARYTOOL, USAGEINK_STAPLER, and USAGEINK_SPCTL" >&2
    exit 1
  fi
  if [ -z "$fake_app" ] && [ -z "${USAGEINK_XCODEBUILD:-}" ]; then
    echo "CI signed packaging requires --fake-app or USAGEINK_XCODEBUILD override" >&2
    exit 1
  fi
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
if [ -z "$notary_profile" ] && { [ -z "$notary_key" ] || [ -z "$notary_key_id" ] || [ -z "$notary_issuer" ]; }; then
  echo "refusing implicit notary credentials; pass --notary-profile or API key/id/issuer" >&2
  exit 1
fi

dirty=false
if [ -n "$(git status --porcelain 2>/dev/null || true)" ]; then
  dirty=true
fi
if [ -z "$fake_app" ] && [ "$dirty" = true ] && [ "$allow_dirty" != 1 ]; then
  echo "refusing to package a dirty worktree; set USAGEINK_ALLOW_DIRTY=1 only for non-release dry runs" >&2
  exit 1
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/usageink-signed.XXXXXX")
trap 'rm -rf "$work"' EXIT

if [ -n "$fake_app" ]; then
  if [ ! -d "$fake_app" ]; then
    echo "missing app bundle: $fake_app" >&2
    exit 1
  fi
  mkdir -p "$work/app"
  cp -R "$fake_app" "$work/app/UsageInk.app"
else
  rm -rf "$derived"
  mkdir -p "$derived"
  profile_flags="PROVISIONING_PROFILE_SPECIFIER= PROVISIONING_PROFILE="
  if [ -n "$profile" ]; then
    profile_flags="PROVISIONING_PROFILE_SPECIFIER=${profile}"
  fi
  # shellcheck disable=SC2086
  usageink_xcodebuild \
    -project UsageInk.xcodeproj \
    -scheme UsageInk \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$derived" \
    $USAGEINK_XCODE_FLAGS \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    EXCLUDED_ARCHS= \
    CODE_SIGN_STYLE=Manual \
    "CODE_SIGN_IDENTITY=${identity}" \
    "DEVELOPMENT_TEAM=${team}" \
    CODE_SIGNING_REQUIRED=YES \
    CODE_SIGNING_ALLOWED=YES \
    ENABLE_HARDENED_RUNTIME=YES \
    ENABLE_TESTABILITY=NO \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    COMPILER_INDEX_STORE_ENABLE=NO \
    OTHER_CODE_SIGN_FLAGS="--timestamp --options runtime" \
    $profile_flags \
    build
  built="$derived/Build/Products/Release/UsageInk.app"
  if [ ! -d "$built" ]; then
    echo "missing app bundle: $built" >&2
    exit 1
  fi
  mkdir -p "$work/app"
  cp -R "$built" "$work/app/UsageInk.app"
fi

app="$work/app/UsageInk.app"
"$root/scripts/verify-universal-app.sh" "$app"
USAGEINK_CODE_SIGN_IDENTITY="$identity" USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/sign-developer-id.sh" --app "$app" --identity "$identity" --team "$team"
USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/verify-signed-app.sh" --app "$app" --team "$team" --skip-notarization

zip_name="UsageInk-${version}.app.zip"
mkdir -p "$work/submit"
submit_zip="$work/submit/$zip_name"
ditto -c -k --keepParent "$app" "$submit_zip"

notary_log="$work/notary.json"
notary_rc=0
if [ -n "$notary_profile" ]; then
  if [ -n "$notary_keychain" ]; then
    usageink_notarytool submit "$submit_zip" \
      --wait \
      --timeout 600 \
      --output-format json \
      --keychain-profile "$notary_profile" \
      --keychain "$notary_keychain" > "$notary_log" || notary_rc=$?
  else
    usageink_notarytool submit "$submit_zip" \
      --wait \
      --timeout 600 \
      --output-format json \
      --keychain-profile "$notary_profile" > "$notary_log" || notary_rc=$?
  fi
else
  usageink_notarytool submit "$submit_zip" \
    --wait \
    --timeout 600 \
    --output-format json \
    --key "$notary_key" \
    --key-id "$notary_key_id" \
    --issuer "$notary_issuer" > "$notary_log" || notary_rc=$?
fi

notary_status=$(sed -n 's/.*"status"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$notary_log" | tail -n 1)
if [ -z "$notary_status" ]; then
  notary_status=$(awk '/status:/{print $2; exit}' "$notary_log")
fi
if [ "$notary_status" != "Accepted" ]; then
  echo "notary status is ${notary_status:-unknown}, want Accepted" >&2
  cat "$notary_log" >&2
  exit 1
fi
if [ "$notary_rc" -ne 0 ]; then
  echo "notarytool submit failed with status Accepted but exit $notary_rc" >&2
  exit 1
fi

usageink_stapler staple "$app"
USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/verify-signed-app.sh" --app "$app" --team "$team"

mkdir -p "$work/final"
final_zip="$work/final/$zip_name"
ditto -c -k --keepParent "$app" "$final_zip"
(
  CDPATH= cd -- "$work/final"
  shasum -a 256 "$zip_name" | awk '{print $1 "  " $2}' > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)

unpacked="$work/unpacked"
mkdir -p "$unpacked"
ditto -x -k "$final_zip" "$unpacked"
USAGEINK_DEVELOPMENT_TEAM="$team" \
  "$root/scripts/verify-signed-app.sh" --app "$unpacked/UsageInk.app" --team "$team"

install_asset() {
  src=$1
  dest=$2
  prep="$dest.preparing"
  rm -f "$prep"
  mv "$src" "$prep"
  mv "$prep" "$dest"
}

mkdir -p "$out_dir"
install_asset "$final_zip" "$out_dir/$zip_name"
install_asset "$work/final/SHA256SUMS" "$out_dir/SHA256SUMS"

echo "packed $out_dir/$zip_name"
echo "checksums $out_dir/SHA256SUMS"
echo "dirty=$dirty"
echo "notarized=Accepted"
echo "release-ready=false"
