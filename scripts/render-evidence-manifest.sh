#!/bin/sh
# Render a bounded draft evidence manifest. Never claims Release Ready.
# Forbidden fields: account identity, local path, machine name, certificate
# subject, Team ID, keychain path, notarization credential, raw payload,
# log body, real displayed value, real screen data, source locator, secret,
# operator identity, or photo.
# Default unsigned package-release.sh output is unofficial synthetic evidence
# and MUST NOT be attached as GitHub Release evidence. Official signing pass
# requires USAGEINK_SIGNED_VERIFY with exactly one bounded signed-ok line.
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

signed_verify="${USAGEINK_SIGNED_VERIFY:-}"
official=0
evidence_class="unofficial synthetic; not GitHub Release evidence"
recipe="scripts/package-release.sh --version ${version}"
codesign_line="codesign --verify --deep --strict: fail / BLOCKED"
spctl_line="spctl --assess --type execute: fail / BLOCKED"
stapler_line="stapler validate: fail / BLOCKED"
signing_line="Developer ID signing: fail / BLOCKED"
notarization_line="Apple notarization: fail / BLOCKED"
stapling_line="Stapling: fail / BLOCKED"
signing_gate="Developer ID signing, Apple notarization, and stapling: fail / BLOCKED"

if [ -n "$signed_verify" ]; then
  if [ ! -f "$signed_verify" ]; then
    echo "missing signed verify file" >&2
    exit 1
  fi
  verify_line=$(awk '
    {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "")
      if (length($0) == 0) next
      count++
      line=$0
    }
    END {
      if (count != 1) exit 1
      print line
    }
  ' "$signed_verify") || {
    echo "signed verify file is not a bounded notarized signed-ok result" >&2
    exit 1
  }
  case "$verify_line" in
    "signed-ok files="[1-9]*" notarized=accepted source=Notarized Developer ID")
      files_field=${verify_line#signed-ok files=}
      files_field=${files_field%% *}
      case "$files_field" in
        *[!0-9]*|'')
          echo "signed verify file is not a bounded notarized signed-ok result" >&2
          exit 1
          ;;
      esac
      official=1
      ;;
    *)
      echo "signed verify file is not a bounded notarized signed-ok result" >&2
      exit 1
      ;;
  esac
fi

if [ "$official" -eq 1 ]; then
  evidence_class="official signed/notarized/stapled candidate; remaining gates still BLOCKED"
  recipe="scripts/package-signed-release.sh --version ${version}"
  codesign_line="codesign --verify --deep --strict: pass"
  spctl_line="spctl --assess --type execute: accepted/notarized"
  stapler_line="stapler validate: pass"
  signing_line="Developer ID signing: pass"
  notarization_line="Apple notarization: pass"
  stapling_line="Stapling: pass"
  signing_gate="Developer ID signing, Apple notarization, and stapling: pass"
fi

cat > "$out" <<MANIFEST
# UsageInk ${version} draft evidence

Status: draft. This manifest does not claim Release Ready.
Evidence class: ${evidence_class}

## Source/build

- Annotated RC tag: \`${version}\` (prepared; create only from a clean commit)
- Final annotated tag: not created
- Commit SHA: \`${sha}\`
- dirty=${dirty}
- Build recipe: \`${recipe}\`
- Deployment target: macOS 14.0
- Toolchain: ${xcode}
- Swift: ${swift}
- Build macOS: ${macos}

## Assets

- \`${zip_name}\` bytes=${size} sha256=${checksum}
- \`SHA256SUMS\`
- lipo slices: arm64 and x86_64 required for every bundled Mach-O

## Signing assessment

- ${codesign_line}
- ${spctl_line}
- ${stapler_line}
- ${signing_line}
- ${notarization_line}
- ${stapling_line}
- Record status only; no certificate subject, Team ID, keychain path, Apple ID, or notarization credential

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

- Ordinary first open of official signed/notarized assets: unverified / BLOCKED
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
- ${signing_gate}
- Physical tuple and recovery script: BLOCKED
- Real Mac compatibility rows: BLOCKED
- Real signed-in Codex smoke: BLOCKED
- Final 0.1.0 tag and immutable GitHub Release: BLOCKED
- Release Ready: no

MANIFEST

echo "wrote evidence manifest"
