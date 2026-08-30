# UsageInk

UsageInk presents Codex subscription usage on one Bound Display. It is an experimental, MIT-licensed macOS 14+ Universal menu-bar companion. Official GitHub Release assets are Developer ID signed, Apple notarized, and stapled. This tree prepares that gated Universal release; it does not claim the current candidate is signed, notarized, or Release Ready.

## English

### Privacy

UsageInk keeps only two local stores for the current macOS user: versioned product state (state.json) and locally pseudonymous Codex activity facts (activity.sqlite). It reads only ${CODEX_HOME:-~/.codex}/sessions and ${CODEX_HOME:-~/.codex}/archived_sessions, and only token_count events. It does not read authentication material and does not send telemetry or upload data. The Bound Display is physically visible public output. Unbind, Rebuild Local Metrics, and Reset UsageInk Data require confirmation and do not change ~/.codex or device firmware. Backup exclusion is a request, not a Time Machine or backup guarantee. The local Codex app-server may contact OpenAI.

### Installation

Download only from the GitHub Release. Verify `UsageInk-<version>.app.zip` against `SHA256SUMS`, unzip it, and move `UsageInk.app` to `/Applications`. Official GitHub Release assets are Developer ID signed, Apple notarized, and stapled. Make one normal first open attempt. Verify the signature and notarization with `codesign --verify --deep --strict`, `spctl --assess --type execute`, and `stapler validate`; they must report Developer ID and accepted notarized status. Follow Apple's [notarizing macOS software](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) documentation. See also [Safely open apps on your Mac](https://support.apple.com/en-us/102445).

Local non-release builds, including ad-hoc CI and developer copies, are not official distribution and may be unsigned. Organizational MDM or security policy can still block installation. Do not remove the quarantine attribute, do not weaken Gatekeeper, and do not grant Full Disk Access. UsageInk requests Bluetooth when required. A denied local source may present `sourcePermissionDenied`. Neither is a Full Disk Access promise.

### Removal

Uninstall by moving `UsageInk.app` from `/Applications` to Trash. Removing the app does not necessarily remove Application Support data. **Reset UsageInk Data** is the confirmed in-app action that clears both UsageInk stores and preferences. It never alters `~/.codex` or device FDS and does not issue `0x99`.

### Public display and best-effort Refresh

The Bound Display is physically visible public output. A **Refresh** is best effort: the EPD protocol has no application-level ACK, sequence number, CRC, or pixel confirmation, and physical inspection is separate evidence.

### Local metrics

Local Activity is derived only from Codex activity observed on this Mac. TPS is selected-window output tokens per elapsed second. Cache hit rate is the local-Today token-weighted `sum(cachedInput) / sum(input)` when coverage is complete.

### Unsupported hardware

Only the exact `EPD-nRF5` + 4.2-inch 400×300 `UC8176` `BWR` tuple recorded for a release is verified. Other panels, boards, firmware, modes, and unrecorded combinations are unsupported.

### Known limitations

- The Codex app-server protocol, its schema, and quota buckets are experimental; unsupported or missing buckets degrade honestly.
- Battery operation has no longevity promise; external power is recommended.
- Official GitHub Release assets are Developer ID signed, Apple notarized, and stapled; local non-release builds are not official distribution. Backup exclusion is not a Time Machine or backup guarantee.
- V1 has no automatic update, support bundle, telemetry, export, or upload.
- Physical-device, real Codex smoke, compatibility rows, and signed/notarized asset evidence are later Release Ready gates. This candidate does not claim to be signed, notarized, or Release Ready.

### Release-later acceptance

Issue #25 physical, compatibility, Developer ID signing/notarization/stapling, real Codex, tag, and immutable GitHub Release gates remain BLOCKED. Prepared operator artifacts:

- `docs/release-acceptance/CHECKLIST.md`
- `docs/release-compatibility/MATRIX.md`
- `docs/release-evidence/PHYSICAL-SCRIPT.md`
- `scripts/run-real-codex-smoke.sh`
- `scripts/privacy-scan-evidence.sh`
- `scripts/verify-release-immutable.sh`

Do not treat this tree as Release Ready.

## 中文

### 隐私

UsageInk 仅为当前 macOS 用户保留两个本地存储：版本化产品状态（state.json）以及本机假名化的 Codex 活动事实（activity.sqlite）。它只读取 ${CODEX_HOME:-~/.codex}/sessions 与 ${CODEX_HOME:-~/.codex}/archived_sessions，且只接受 token_count 事件。它不读取认证材料，也不发送遥测或上传数据。绑定显示器是物理可见的公开输出。解除绑定、重建本机指标和重置 UsageInk 数据都需要确认，并且不会修改 ~/.codex 或设备固件。备份排除只是应用请求，不是对时间机器或其他备份产品的保证。本机 Codex app-server 可能自行联系 OpenAI。

### 安装

请只从 GitHub Release 下载。对照 `SHA256SUMS` 校验 `UsageInk-<version>.app.zip`，解压后将 `UsageInk.app` 移到 `/Applications`。官方 GitHub Release 资源使用 Developer ID 签名，并经过 Apple 公证和装订（staple）。请进行一次普通首次打开。用 `codesign --verify --deep --strict`、`spctl --assess --type execute` 和 `stapler validate` 验证签名与公证，结果须显示 Developer ID 且为已接受的公证状态。请遵循 Apple [公证 macOS 软件](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) 说明。另见 [在 Mac 上安全打开应用](https://support.apple.com/en-us/102445)。

本地非发布构建（包括 ad-hoc CI 和开发者副本）不是官方分发，可能未签名。组织的 MDM 或安全策略仍可能阻止安装。不要移除隔离属性，不要削弱 Gatekeeper，也不要授予完全磁盘访问权限。UsageInk 只在需要时请求蓝牙。本机来源被拒绝时可能显示 `sourcePermissionDenied`。这两者都不是完全磁盘访问承诺。

### 卸载

卸载只需把 `/Applications` 中的 `UsageInk.app` 移到废纸篓。删除应用不一定会删除 Application Support 数据。**重置 UsageInk 数据** 是应用内需确认的操作，它会清除两个 UsageInk 存储和偏好设置，不会修改 `~/.codex` 或设备 FDS，也不会发送 `0x99`。

### 公开显示与尽力刷新

绑定显示器是物理可见的公开输出。一次**刷新**只是尽力而为：EPD 协议没有应用层 ACK、序号、CRC 或像素确认，目视检查是单独证据。

### 本机指标

本机活动仅来自这台 Mac 上观察到的 Codex 活动。TPS 是所选窗口内输出 token 除以经过秒数。缓存命中率是本机今日在覆盖完整时按 token 加权的 `sum(cachedInput) / sum(input)`。

### 不受支持的硬件

只有发布记录中的确切 `EPD-nRF5` + 4.2 英寸 400×300 `UC8176` `BWR` 组合经过验证。其他面板、主板、固件、模式和未记录组合均不受支持。

### 已知限制

- Codex app-server 协议、其模式和配额桶都是实验性的；不支持或缺失的桶会诚实降级。
- 电池续航不作承诺，建议外接电源。
- 官方 GitHub Release 资源使用 Developer ID 签名，并经过 Apple 公证和装订（staple）；本地非发布构建不是官方分发。备份排除不是对时间机器或其他备份产品的保证。
- V1 没有自动更新、支持包、遥测、导出或上传。
- 物理设备、真实 Codex 冒烟、兼容性行以及签名/公证资源证据属于后续 Release Ready 门禁。当前候选不宣称已签名、已公证或 Release Ready。

### 后续发布验收

Issue #25 的物理设备、兼容性、Developer ID 签名/公证/装订、真实 Codex、tag 与 GitHub immutable Release 门禁仍为 BLOCKED。已准备的操作材料：

- `docs/release-acceptance/CHECKLIST.md`
- `docs/release-compatibility/MATRIX.md`
- `docs/release-evidence/PHYSICAL-SCRIPT.md`
- `scripts/run-real-codex-smoke.sh`
- `scripts/privacy-scan-evidence.sh`
- `scripts/verify-release-immutable.sh`

不要把当前树当作 Release Ready。
