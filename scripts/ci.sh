#!/bin/sh
# Run the required synthetic CI suites. Does not use a real Codex account,
# network source, BLE peripheral, or ~/.codex home. Does not claim Release Ready.
set -eu
set -o pipefail
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
# shellcheck disable=SC1091
. "$root/scripts/xcode-env.sh"

derived="${USAGEINK_DERIVED:-${TMPDIR:-/tmp}/usageink-ci-derived}"
out_dir="${USAGEINK_DIST:-"$root/dist"}"
skip_package="${USAGEINK_SKIP_PACKAGE:-0}"
arch=$(uname -m)
destination="platform=macOS,arch=${arch}"

mkdir -p "$out_dir"
rm -rf "$derived"
mkdir -p "$derived"

# shellcheck disable=SC2086
xcodebuild \
  -project UsageInk.xcodeproj \
  -scheme UsageInk \
  -destination "$destination" \
  -derivedDataPath "$derived" \
  $USAGEINK_XCODE_FLAGS \
  $USAGEINK_SIGNING_FLAGS \
  build-for-testing

summary="$out_dir/ci-summary.txt"
: > "$summary"
echo "fixtureVersion=$USAGEINK_FIXTURE_VERSION" >> "$summary"
echo "releaseReady=false" >> "$summary"
echo "synthetic=true" >> "$summary"

required_suites="app-server local-ingestion rendering ble-encoding state-machine privacy package"
for suite in $required_suites; do
  classes=$(awk -F '	' -v suite="$suite" '
    $0 ~ /^#/ { next }
    NF < 2 { next }
    $1 == suite { print $2 }
  ' "$root/scripts/ci-suites.txt")
  if [ -z "$classes" ]; then
    echo "suite $suite has no test classes" >&2
    exit 1
  fi
  only_args=""
  for class in $classes; do
    only_args="$only_args -only-testing:UsageInkTests/$class"
  done
  result="$derived/${suite}.xcresult"
  log="$derived/${suite}.log"
  rm -rf "$result"
  echo "SUITE $suite"
  # shellcheck disable=SC2086
  xcodebuild \
    -project UsageInk.xcodeproj \
    -scheme UsageInk \
    -destination "$destination" \
    -derivedDataPath "$derived" \
    -resultBundlePath "$result" \
    $USAGEINK_XCODE_FLAGS \
    $USAGEINK_SIGNING_FLAGS \
    test-without-building \
    $only_args 2>&1 | tee "$log"
  executed=$(awk '/Executed [0-9]+ test/{line=$0} END{print line}' "$log")
  echo "suite=$suite $executed" >> "$summary"
done

echo "CI synthetic suites passed; Release Ready is not claimed"

"$root/scripts/privacy-scan-evidence.sh"

gate=$("$root/scripts/ci-package-gate.sh")
echo "$gate" >> "$summary"
case "$gate" in
  package=ok-ready)
    USAGEINK_DIST="$out_dir" "$root/scripts/package-release.sh"
    echo "package=ok" >> "$summary"
    ;;
  package=skipped-local)
    ;;
  *)
    echo "package gate rejected: $gate" >&2
    exit 1
    ;;
esac
