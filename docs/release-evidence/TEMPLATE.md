# UsageInk evidence template

Fill this from `scripts/render-evidence-manifest.sh` for the exact RC tag/commit.
Do not commit a filled manifest in the tagged commit.
This template does not claim Release Ready.

Bounded fields only:

## Source/build

- Annotated RC tag
- Final annotated tag
- Identical commit SHA
- dirty=false
- Path-independent build recipe (`scripts/package-release.sh --version <tag>`)
- Deployment target
- Toolchain, Xcode, Swift, and build-macOS versions

## Assets

- Exact asset names, byte sizes, SHA-256 values, and lipo slices

## Signing assessment

- codesign and spctl status
- No Developer ID signing
- No notarization

## Automation

- CI run URLs
- result
- fixture version
- test counts by suite

## Physical and compatibility

- Date
- Operator role (not identity)
- Architecture/OS rows
- Real Codex valid pass/fail plus Codex version and runtime probe/schema outcome
- Exact hardware tuple/firmware byte/board/panel/MTU/mode and post-INIT rle=1 state
- Measured timeout comparison to ADR 0001
- Manual synthetic-chart inspection pass/fail
- Optional SHA-256 of a privacy-reviewed unpublished synthetic-chart photo

## Installation/release

- Gatekeeper-path results
- Pre-publish checksum verification result
- Bilingual-doc result
- Known limitations
- Stable release-workflow run URL/job (`verify-published`)

## Privacy

- Privacy scan pass/fail only

Forbidden: account identity, local path, machine name, raw BLE payload, raw app-server payload/error, log body, real displayed value, real screen data, source locator, secret, operator identity, or photo.
