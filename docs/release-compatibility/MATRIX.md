# UsageInk compatibility matrix

Fill this from a real Mac for the exact annotated `0.1.0-rc.N` tag and commit.
This template does not claim Release Ready.

Every unrun cell is `unverified` and MUST NOT be claimed as passed.
Rows MAY overlap when one Mac/OS combination satisfies more than one requirement.
BLE bind plus one best-effort Refresh is required only once, on the physical-device row.

Record product version, build number, architecture, and whether Intel support existed.
Do not record machine name, local path, account identity, payload, or operator identity.

Status values: `unverified` | `pass` | `fail`. Host observation is not a pass.

## Required rows

| Row | Architecture | macOS | Install | Launch | Menu | Synthetic parser | Physical bind/Refresh | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A latest-stable arm64 | arm64 | latest stable at RC date | unverified | unverified | unverified | unverified | not required if another row records it | BLOCKED |
| B latest Apple-supported Intel >= 14 | x86_64 | latest Apple-supported Intel macOS >= 14 | unverified | unverified | unverified | unverified | not required if another row records it | BLOCKED |
| C latest macOS 14.x | arm64 or x86_64 | latest 14.x | unverified | unverified | unverified | unverified | not required if another row records it | BLOCKED |
| Physical (exactly one) | recorded architecture | recorded OS | see matching row | see matching row | see matching row | see matching row | unverified | BLOCKED |

## Universal asset

| Check | Status |
| --- | --- |
| Every bundled Mach-O contains arm64 and x86_64 | PREPARED by `scripts/verify-universal-app.sh`; real RC asset still required |
| Intel support exists in the shipped binary | PREPARED synthetically; Intel Mac smoke remains BLOCKED |

## Codex smoke (separate from OS rows)

| Check | Status | Allowed evidence |
| --- | --- | --- |
| Real already-signed-in Codex >= 0.147.0 | BLOCKED | version, method names, field presence, probe/schema, pass/fail |
| Synthetic authRequired | PREPARED | does not replace the real smoke |

## Filling rules

1. Install from the Release ZIP after SHA256SUMS verification, using the official Developer ID signed, notarized, stapled normal first-open path. Verify with codesign, spctl, and stapler. Local unsigned copies are not this evidence.
2. Launch the app and open the menu on that row.
3. Run the synthetic local parser path (no real account values).
4. Perform bind/Refresh only on the single physical row.
5. Leave every unrun cell `unverified`.
