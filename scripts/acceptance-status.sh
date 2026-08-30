#!/bin/sh
# Print PREPARED/BLOCKED status for Issue #25 gates. Never claims Release Ready.
# Never runs a real Codex binary, never creates tags, never publishes.
set -eu
root="${USAGEINK_STATUS_ROOT:-}"
if [ -z "$root" ]; then
  root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
fi
cd "$root" 2>/dev/null || true

arch=$(uname -m)
macos=$(sw_vers -productVersion 2>/dev/null || echo unverified)

required="
docs/release-acceptance/CHECKLIST.md
docs/release-compatibility/MATRIX.md
docs/release-evidence/PHYSICAL-SCRIPT.md
docs/release-evidence/TEMPLATE.md
scripts/run-real-codex-smoke.sh
scripts/codex-smoke.py
scripts/privacy-scan-evidence.sh
scripts/privacy-scan-evidence.py
scripts/verify-release-immutable.sh
scripts/render-evidence-manifest.sh
scripts/package-release.sh
scripts/verify-universal-app.sh
"
prepared=yes
for path in $required; do
  if [ ! -f "$root/$path" ]; then
    prepared=no
    echo "missing: $path" >&2
  fi
done

if [ "$prepared" != "yes" ]; then
  cat <<EOF
# UsageInk Issue #25 acceptance status
preparation_status: BLOCKED
Release Ready: no
host_arch: $arch
host_macos: $macos
host_row_claim: unverified
artifacts_present: no
EOF
  exit 1
fi

cat <<EOF
# UsageInk Issue #25 acceptance status
preparation_status: PREPARED
Release Ready: no
automation_synthetic_ci: PREPARED
universal_package_scripts: PREPARED
bilingual_docs: PREPARED
evidence_templates: PREPARED
privacy_scan_script: PREPARED
real_codex_smoke_runner: PREPARED
immutable_inspector: PREPARED
physical_tuple: BLOCKED
physical_recovery_script: BLOCKED
compat_arm64_latest_stable: BLOCKED
compat_intel_x86_64: BLOCKED
compat_macos_14: BLOCKED
physical_bind_refresh: BLOCKED
real_signed_in_codex_smoke: BLOCKED
signed_notarized_stapled: BLOCKED
ordinary_first_open: BLOCKED
annotated_rc_tag: BLOCKED
final_0.1.0_tag: BLOCKED
github_immutable_release: BLOCKED
host_arch: $arch
host_macos: $macos
host_row_claim: unverified
artifacts_present: $prepared
EOF
