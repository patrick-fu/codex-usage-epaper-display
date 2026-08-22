#!/bin/sh
# Render a bounded draft evidence manifest. Never claims Release Ready.
# Forbidden fields: account identity, local path, machine name, raw payload,
# log body, real displayed value, real screen data, source locator, secret,
# operator identity, or photo.
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$root"
# shellcheck disable=SC1091
. "$root/scripts/xcode-env.sh"

version="${USAGEINK_VERSION:-0.1.0-rc.ci}"
sha=$(git rev-parse HEAD)
dirty=false
if [ -n "$(git status --porcelain 2>/dev/null || true)" ]; then
  dirty=true
fi
out="${1:-}"
if [ -z "$out" ]; then
  out="${USAGEINK_DIST:-"$root/dist"}/release-evidence-${version}.md"
fi
mkdir -p "$(dirname "$out")"

zip_name="UsageInk-${version}.app.zip"
zip_path="${USAGEINK_DIST:-"$root/dist"}/$zip_name"
size="unverified"
checksum="unverified"
if [ -f "$zip_path" ]; then
  size=$(wc -c < "$zip_path" | tr -d ' ')
  checksum=$(shasum -a 256 "$zip_path" | awk '{print $1}')
fi

ci_summary="${USAGEINK_DIST:-"$root/dist"}/ci-summary.txt"
automation="unverified"
if [ -f "$ci_summary" ]; then
  automation=$(awk 'BEGIN{ORS="; "} {print}' "$ci_summary" | sed 's/; $//')
fi

xcode=$(xcodebuild -version 2>/dev/null | awk '{printf "%s ", $0}' | sed 's/ *$//')
swift=$(swift --version 2>/dev/null | awk 'NR==1{print}')
macos=$(sw_vers -productVersion 2>/dev/null || echo unverified)

cat > "$out" <<MANIFEST
# UsageInk ${version} draft evidence

Status: draft. This manifest does not claim Release Ready.

## Source/build

- Annotated RC tag: \`${version}\` (prepared; create only from a clean commit)
- Final annotated tag: not created
- Commit SHA: \`${sha}\`
- dirty=${dirty}
- Build recipe: \`scripts/package-release.sh --version ${version}\`
- Deployment target: macOS 14.0
- Toolchain: ${xcode}
- Swift: ${swift}
- Build macOS: ${macos}

## Assets

- \`${zip_name}\` bytes=${size} sha256=${checksum}
- \`SHA256SUMS\`
- lipo slices: arm64 and x86_64 required for every bundled Mach-O

## Signing assessment

- codesign: ad-hoc unsigned identity \`-\`
- spctl: not notarized
- Developer ID signing: no
- Notarization: no

## Automation

- Fixture version: ${USAGEINK_FIXTURE_VERSION:-v1}
- Result: ${automation}
- CI run URL: unverified
- Suites: app-server, local-ingestion, rendering, ble-encoding, state-machine, privacy, package

## Physical and compatibility

- Date: unverified
- Operator role: unverified
- Architecture/OS rows:
  - arm64 latest-stable: unverified
  - x86_64 Intel >=14: unverified
  - latest macOS 14.x: unverified
  - one physical bind/Refresh: unverified
- Real Codex smoke: BLOCKED
- Real Codex version: unverified
- Real Codex methods: unverified
- Real Codex field presence: unverified
- Runtime probe/schema: unverified
- Hardware tuple/firmware/board/panel/MTU/mode: unverified
- post-INIT rle=1 advertisement: unverified
- Manual synthetic-chart inspection: unverified
- Synthetic-chart photo SHA-256: not attached
- Physical tuple gate: BLOCKED
- Compatibility rows: BLOCKED

## Installation/release

- Gatekeeper path: documented; physical result unverified / BLOCKED
- Pre-publish checksum verification: ${checksum}
- Bilingual docs: present in README, first-run, and About
- Known limitations: disclosed
- Stable post-publish workflow: \`.github/workflows/release.yml\` job \`verify-published\`
- Immutable release metadata: unverified / BLOCKED
- Final 0.1.0 tag: not created
- Release Ready: no

## Privacy

- Privacy scan: pass/fail recorded by \`scripts/privacy-scan-evidence.sh\`

## Gate status

- Automated suites/scripts: PREPARED
- Physical tuple and recovery script: BLOCKED
- Real Mac compatibility rows: BLOCKED
- Real signed-in Codex smoke: BLOCKED
- Final 0.1.0 tag and immutable GitHub Release: BLOCKED
- Release Ready: no

MANIFEST

echo "wrote $out"
