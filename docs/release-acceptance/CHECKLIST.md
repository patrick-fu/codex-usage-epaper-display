# UsageInk 0.1.0 acceptance checklist

This checklist prepares Issue #25. It does not claim Release Ready.
Fill a copy for the exact annotated `0.1.0-rc.N` tag and commit. Do not commit a filled copy in the tagged commit.

Status values:

- `PREPARED`: artifacts, scripts, or synthetic automation exist; they are not substitute evidence for a required human/hardware/GitHub gate.
- `BLOCKED`: the gate still requires an operator, physical hardware, a real signed-in Codex installation, a real Mac row, Developer ID signing/Apple notarization/stapling evidence, or a published immutable GitHub Release.
- `unverified`: the cell has not been run for this RC.
- `pass` / `fail`: only a fresh run for this RC tag/commit may use these values. Do not copy older results.

Forbidden in any filled copy: account identity, local path, machine name, certificate subject, Team ID, keychain path, notarization credential, raw BLE payload, raw app-server payload/error, log body, real displayed value, real screen data, source locator, secret, operator identity, or photo.

## Automated gates (PREPARED)

These may be executed without physical EPD hardware. Fresh RC evidence is still required later.

| Gate | Owner | Status | Evidence |
| --- | --- | --- | --- |
| Synthetic CI suites (app-server, local-ingestion, rendering, ble-encoding, state-machine, privacy, package) | agent | PREPARED | `scripts/ci.sh`; fixture v1; no network, real Codex, Codex home, or BLE |
| Golden 15,000-byte planes, polarity, order, RLE/chunks | agent | PREPARED | synthetic tests only |
| Universal lipo for every bundled Mach-O | agent | PREPARED | `scripts/verify-universal-app.sh` and `scripts/package-release.sh` |
| Versioned app ZIP + SHA256SUMS | agent | PREPARED | package script exists; local/CI output is not official signed evidence |
| Developer ID signing, Apple notarization, and stapling | operator | BLOCKED | required for official GitHub Release; this tree does not claim current assets are signed |
| Bilingual README / first-run / About / release notes | agent | PREPARED | official path is signed/notarized normal first open; live asset result remains BLOCKED |
| Bounded draft evidence manifest | agent | PREPARED | `scripts/render-evidence-manifest.sh` |
| Evidence privacy scan | agent | PREPARED | `scripts/privacy-scan-evidence.sh` |
| Real Codex smoke runner | agent | PREPARED | `scripts/run-real-codex-smoke.sh`; a passing fake run is not real smoke |
| Immutable-release inspector | agent | PREPARED | `scripts/verify-release-immutable.sh`; does not publish or rewrite |
| RC tag / draft attach / post-publish verify scripts | agent | PREPARED | must not be executed as 0.1.0 evidence in this preparation |

## Issue #25 acceptance criteria

### AC1 Exact physical tuple

Required tuple: `EPD-nRF5` + `4.2-inch 400×300` + `UC8176` + `BWR`.

| Step | Status | Result |
| --- | --- | --- |
| Discover, connect, service/chars, subscribe, config, INIT, fresh `mtu=` | BLOCKED | unverified |
| Raw two-color transfer: black then red then `0x05` | BLOCKED | unverified |
| Manual pixel inspection of the synthetic chart after raw | BLOCKED | unverified |
| post-INIT `rle=1` advertisement recorded | BLOCKED | unverified |
| Advertised RLE both colors + full refresh, or RLE unsupported | BLOCKED | unverified |
| Manual pixel inspection after required RLE | BLOCKED | unverified |
| Firmware byte / board / panel / MTU / mode recorded | BLOCKED | unverified |

Non-waivable. Do not fake a physical pass. Optional unpublished synthetic-chart photo may contribute only a SHA-256.

### AC2 Physical recovery and permission script

Follow `docs/release-evidence/PHYSICAL-SCRIPT.md`.

| Step | Status | Result |
| --- | --- | --- |
| Fresh install Bluetooth deny then re-enable | BLOCKED | unverified |
| Local `sourcePermissionDenied` | BLOCKED | unverified |
| Disconnect during black plane, red plane, and `0x05` | BLOCKED | unverified |
| Still-connected timeout uses one same-session INIT + two planes + `0x05` | BLOCKED | unverified |
| Disconnect uses full reconnect → discover → subscribe → config → INIT | BLOCKED | unverified |
| Mac sleep/wake during active/pending Refresh | BLOCKED | unverified |
| External device sleep or advertisement timeout recovery | BLOCKED | unverified |
| No `0x06`, no `0x92`, no `0x99`, no Codex home mutation | BLOCKED | unverified |
| wakeup_pin write only after distinct immediate confirmation; otherwise no-write trace | BLOCKED | unverified |
| Unbind and Reset UsageInk Data with confirmation | BLOCKED | unverified |
| Measured timings vs ADR 0001 defaults | BLOCKED | unverified |

Non-waivable. Stop the script on a safety-critical failure. Do not hide failed advertised RLE by falling back to raw.

### AC3 Compatibility matrix

Fill `docs/release-compatibility/MATRIX.md`. Unrun cells stay `unverified`.

| Row | Status | Result |
| --- | --- | --- |
| arm64 on latest stable macOS at the RC date: install, launch, menu, synthetic parser | BLOCKED | unverified |
| x86_64 on latest Apple-supported Intel macOS >= 14: install, launch, menu, synthetic parser | BLOCKED | unverified |
| latest macOS 14.x (may overlap): install, launch, menu, synthetic parser | BLOCKED | unverified |
| One physical bind + best-effort Refresh (exactly once, not per architecture) | BLOCKED | unverified |
| Universal slices for every bundled executable | PREPARED | synthetic/package only |

A host `uname`/`sw_vers` observation is not a matrix pass.

### AC4 Real signed-in Codex smoke

Operator uses a real already-signed-in Codex `>= 0.147.0`.

| Field | Status | Result |
| --- | --- | --- |
| Exact Codex version | BLOCKED | unverified |
| Methods `initialize`, `initialized`, `account/read`, `account/rateLimits/read` | BLOCKED | unverified |
| Runtime probe/schema outcome | BLOCKED | unverified |
| Structurally valid Usage Snapshot | BLOCKED | unverified |
| Manifest stores only version, method names, field presence, classification, pass/fail | PREPARED | runner enforces the bound |

Synthetic `authRequired` does not replace this smoke. A `source: fake` runner result is not real smoke. A `source: discovered-opt-in` result is operator-supervised and still not RC evidence until recorded for the annotated tag. Missing or unsigned-in Codex is `BLOCKED`, never a forged pass. Record no identity, values, payload, or path.

### AC5 Tag promotion and immutable release

Official promotion assets MUST be Developer ID signed, Apple notarized, and stapled. Local/CI unsigned package output and Privacy & Security Open Anyway are not this gate.

| Step | Status | Result |
| --- | --- | --- |
| Clean annotated `0.1.0-rc.N` at this commit | BLOCKED | not created by this preparation |
| Build signed/notarized/stapled assets once from that tag | PREPARED | signed packaging exists; unsigned local/CI package is not this evidence; no RC tag in this preparation |
| Fresh gates for that RC | BLOCKED | waiting on AC1–AC6 |
| Annotated `0.1.0` at the identical SHA with identical checksummed assets | BLOCKED | do not create |
| Bounded manifest attached to draft and committed on default branch without retargeting tags | BLOCKED | template only |
| GitHub immutable release enabled/used where supported | BLOCKED | `immutable_result` is this sub-gate only; it does not complete AC5 |
| Identical SHA for RC and final tags | BLOCKED | independent of immutable metadata |
| Identical checksummed assets | BLOCKED | independent of immutable metadata |
| `gh release verify` and `gh release verify-asset` for every uploaded non-source asset | BLOCKED | post-publish only; independent of immutable metadata |
| Withdraw on any command failure; never rewrite immutable assets | PREPARED | scripts refuse published/immutable mutation |

Do not create tags, publish a GitHub Release, or close Issue #25 from this preparation.

### AC6 Developer ID signing, notarization, and stapling

Official GitHub Release assets MUST be Developer ID signed, Apple notarized, and stapled. Local/CI unsigned package output is not this evidence. Do not claim the current candidate is already signed.

| Step | Status | Result |
| --- | --- | --- |
| Developer ID Application signature on the Universal app | BLOCKED | unverified |
| Apple notarization accepted | BLOCKED | unverified |
| Notarization ticket stapled | BLOCKED | unverified |
| `codesign --verify --deep --strict` pass | BLOCKED | unverified |
| `spctl --assess --type execute` accepted/notarized | BLOCKED | unverified |
| `stapler validate` pass | BLOCKED | unverified |
| Normal first open of official assets without Open Anyway | BLOCKED | unverified |
| Evidence records status only; no certificate subject, Team ID, keychain path, or credential | PREPARED | template bound |

## Non-waivable blockers

Any required CI/privacy failure; wrong plane length/polarity/order/bit order/golden; unconfirmed wakeup write; `0x92`, `0x99`, device wipe, or Codex home mutation; failed physical inspection/recovery/timeout comparison; failed real Codex smoke; missing required compatibility row; missing bilingual official signed/notarized path; missing Developer ID signature, Apple notarization, or staple; failed `codesign`/`spctl`/`stapler` assessment; failed ordinary first open of official assets; missing universal asset/checksum; raw transfer failure; advertised-RLE transfer failure.

## Operator intervention

See the user-intervention list in `docs/release-compatibility/MATRIX.md` and `docs/release-evidence/PHYSICAL-SCRIPT.md`.
