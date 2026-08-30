# UsageInk evidence template

Fill this from `scripts/render-evidence-manifest.sh` for the exact RC tag/commit.
Official GitHub Release evidence MUST use a verified signed/notarized/stapled candidate and `scripts/package-signed-release.sh`.
Unsigned `scripts/package-release.sh` renderings are unofficial synthetic evidence and MUST NOT be attached as GitHub Release evidence.
Do not commit a filled manifest in the tagged commit.
This template does not claim Release Ready.

Bounded fields only. Mark human/hardware/GitHub gates `PREPARED` or `BLOCKED` until a fresh RC run records `pass` or `fail`.
Developer ID signing, Apple notarization, and stapling MAY be recorded `pass` only from a verified `signed-ok files=<n> notarized=accepted source=Notarized Developer ID` input. Do not copy older results or forge those statuses.

## Source/build

- Annotated RC tag
- Final annotated tag
- Identical commit SHA
- dirty=false
- Path-independent official build recipe (`scripts/package-signed-release.sh --version <tag>`)
- Unsigned local/CI `scripts/package-release.sh` is not official GitHub Release evidence
- Deployment target
- Toolchain, Xcode, Swift, and build-macOS versions

## Assets

- Exact asset names, byte sizes, SHA-256 values, and lipo slices

## Signing assessment

- codesign --verify --deep --strict status
- spctl --assess --type execute status
- stapler validate status
- Developer ID signing: required pass from verified signed-ok notarized input
- Apple notarization: required pass
- Stapling: required pass
- Record status only; no certificate subject, Team ID, keychain path, Apple ID, or notarization credential

## Automation

- CI run URLs
- result
- fixture version
- test counts by suite
- privacy-scan pass/fail

## Physical and compatibility

- Date
- Operator role (not identity)
- Architecture/OS rows from `docs/release-compatibility/MATRIX.md`
  - arm64 latest-stable: unverified
  - x86_64 Intel >=14: unverified
  - latest macOS 14.x: unverified
  - one physical bind/Refresh: unverified
- Real Codex smoke (version, methods, field presence, probe/schema, pass/fail only)
- Exact hardware tuple/firmware byte/board/panel/MTU/mode and post-INIT rle=1 state
- Measured timeout comparison to ADR 0001
- Manual synthetic-chart inspection pass/fail
- Optional SHA-256 of a privacy-reviewed unpublished synthetic-chart photo

## Installation/release

- Normal first-open results for signed/notarized official assets
- Pre-publish checksum verification result
- Bilingual-doc result
- Known limitations
- Stable release-workflow run URL/job (`verify-published`)
- Immutable release metadata (`scripts/verify-release-immutable.sh`): unverified

## Privacy

- Privacy scan pass/fail only

## Gate status

- Automated suites/scripts: PREPARED
- Developer ID signing, Apple notarization, and stapling: BLOCKED until verified signed-ok notarized input
- Physical tuple and recovery script: BLOCKED
- Real Mac compatibility rows: BLOCKED
- Real signed-in Codex smoke: BLOCKED
- Final 0.1.0 tag and immutable GitHub Release: BLOCKED
- Release Ready: no

Forbidden: account identity, local path, machine name, certificate subject, Team ID, keychain path, notarization credential, raw BLE payload, raw app-server payload/error, log body, real displayed value, real screen data, source locator, secret, operator identity, or photo.
