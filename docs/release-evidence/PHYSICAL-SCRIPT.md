# Physical-device script (Issue #25)

Operator script for the exact V1 tuple. This document is PREPARED only.
It does not claim Release Ready and MUST NOT be filled with fabricated results.

Exact tuple: `EPD-nRF5` + `4.2-inch 400x300` + `UC8176` + `BWR`.
Firmware version `>= 0x16` is an eligibility check only.

Stop and fail on a safety-critical observation. Do not hide a failed advertised
`rle=1` mode by retrying with raw. Raw transfer is always mandatory; RLE is
mandatory only when this exact tuple advertises `rle=1` after `INIT`.

Record only bounded fields: firmware byte, board, panel, negotiated MTU, mode,
post-INIT `rle=1` state, pass/fail, measured seconds, operator role (not identity),
and date. Never record account identity, path, payload, real usage values, or photos
in published evidence. A privacy-reviewed unpublished synthetic-chart photo MAY
contribute only its SHA-256.

## Preconditions

- Developer ID signed, Apple notarized, and stapled Universal build of the exact
  RC tag/commit is installed via checksum then `/Applications` then one normal
  first open. Local unsigned copies are not this evidence.
- Synthetic test chart exposes orientation, polarity, edges, text, and red/black
  regions without real account or Local Activity data.
- Bluetooth and source-permission tests start from a fresh install/first run.

## Steps

1. Discover the Bound Display. Connect. Discover required service and characteristics.
   Subscribe. Receive/configure the session. Send `INIT`. Observe a new `mtu=`
   notification. Record negotiated MTU, firmware byte, board, panel, and mode.
2. Always send raw protocol using both colors and a full refresh: black then red
   then `0x05`. If post-`INIT` configuration explicitly advertises `rle=1`, also
   send advertised RLE using both colors and a full refresh. If it does not
   advertise `rle=1`, record RLE as unsupported for this tuple.
3. Manually inspect pixels of the synthetic chart after every required transfer
   mode. Record manual pass/fail independently for MSB-left bit order, black-plane
   polarity (1=white / 0=black), and red-plane polarity (0=red / 1=not-red).
   A completed Refresh remains best effort.
4. On a fresh install/first run, deny Bluetooth permission, then re-enable it and
   verify the honest permission-denied/recovery path. Verify documented
   `sourcePermissionDenied` when macOS denies source access.
5. Force a disconnect separately while sending the black plane, red plane, and
   `0x05`. Verify Panel Trust invalidation and required recovery. Verify that only
   an eligible still-connected timeout uses one same-session `INIT` + two-full-plane
   retry, and that a disconnect requires full reconnect -> discover -> subscribe ->
   config -> `INIT`.
6. Put the Mac to sleep and wake it during an active/pending Refresh. Verify one
   catch-up/recovery path, no timer backlog, no partial resume, and the ADR 0001
   retry budget.
7. V1 MUST NOT send optional panel-sleep `0x06` or MCU system-sleep `0x92`, and
   MUST NOT claim device deep-sleep capability. After the device externally sleeps
   or its advertisement times out: discover/reconnect, configure, `INIT`, and a
   full Refresh. `wakeup_pin` MUST NOT be written unless the test includes a
   distinct, explicit human confirmation immediately before the write; absent that
   confirmation, the trace MUST prove no write.
8. Exercise Unbind and Reset UsageInk Data with confirmation. Verify no `0x92`,
   no `0x99`, no device wipe, and no mutation of the Codex home directory.
9. Record measured timings against ADR 0001 defaults. If this exact tuple does not
   satisfy a default, Release Ready fails; ADR 0001 MUST be amended before a new
   RC can use a changed value.

## ADR 0001 timing defaults

| Operation | Default |
| --- | ---: |
| app-server initialize | 5 s |
| each account/read and account/rateLimits/read | 10 s |
| app-server overloaded (-32001) | 30 s total, at most 3 retries |
| Local Activity scan | implementation-bounded |
| BLE scan | 15 s |
| BLE connect | 10 s |
| config notification after subscribe | 5 s |
| INIT to new mtu= | 5 s |
| each full image plane | 30 s |
| 0x05 observation wait | 15 s |
| BLE recovery waits | 2 s before first; then 5, 15, 45, 90 s; exactly 5 attempts, no sixth |

Record actual measured seconds and pass/fail per row. Do not copy research values
as evidence.

## Result sheet

| Field | Value |
| --- | --- |
| RC tag / commit | unverified |
| Date | unverified |
| Operator role | unverified |
| Firmware byte | unverified |
| Board | unverified |
| Panel | unverified |
| Negotiated MTU | unverified |
| Mode | unverified |
| post-INIT rle=1 | unverified |
| Raw transfer | unverified |
| Required RLE | unverified |
| Manual pixel inspection | unverified |
| Forbidden opcodes / Codex home mutation | unverified |
| MSB-left bit order | unverified |
| Black plane polarity 1=white / 0=black | unverified |
| Red plane polarity 0=red / 1=not-red | unverified |
| Timing comparison | unverified |
| Gate | BLOCKED |
| Release Ready | no |
