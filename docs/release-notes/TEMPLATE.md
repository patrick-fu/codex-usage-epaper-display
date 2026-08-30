# UsageInk release notes (draft)

This draft does not claim Release Ready.

## English

Developer ID signed, Apple notarized, and stapled Universal GitHub assets: `UsageInk-<version>.app.zip` and `SHA256SUMS`. Local non-release builds are not official distribution. UsageInk keeps only two local stores: versioned product state (`state.json`) and locally pseudonymous Codex activity facts (`activity.sqlite`).

Install only from this GitHub Release. Verify the ZIP against `SHA256SUMS`, unzip it, move `UsageInk.app` to `/Applications`, and try one normal first open. Verify the signature and notarization with `codesign --verify --deep --strict`, `spctl --assess --type execute`, and `stapler validate`; they must report Developer ID and accepted notarized status. Follow https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution. Do not remove the quarantine attribute, do not weaken Gatekeeper, and do not grant Full Disk Access. Uninstall by moving the app to Trash. Reset UsageInk Data clears the two local stores and preferences without changing `~/.codex` or device FDS and without sending `0x99`.

The Bound Display is physically visible public output. A Refresh is best effort and has no application-level ACK, sequence number, CRC, or pixel confirmation. Local Activity is this-Mac Codex activity only. TPS is selected-window output tokens per elapsed second. Cache hit rate is local-Today `sum(cachedInput) / sum(input)` when coverage is complete. The app-server protocol is experimental. Battery longevity is not promised. Only the exact EPD-nRF5 4.2-inch 400×300 UC8176 BWR tuple recorded for a release is verified; unverified hardware is unsupported. There is no automatic update, support bundle, telemetry, export, or upload.

## 中文

Developer ID 签名、Apple 公证并装订（staple）的 Universal GitHub 资源：`UsageInk-<version>.app.zip` 与 `SHA256SUMS`。本地非发布构建不是官方分发。UsageInk 仅为当前用户保留两个本地存储：版本化产品状态（`state.json`）以及本机假名化的 Codex 活动事实（`activity.sqlite`）。

请只从本 GitHub Release 安装。对照 `SHA256SUMS` 校验 ZIP，解压后将 `UsageInk.app` 移到 `/Applications`，先普通首次打开。用 `codesign --verify --deep --strict`、`spctl --assess --type execute` 和 `stapler validate` 验证签名与公证，结果须显示 Developer ID 且为已接受的公证状态。请遵循 https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution。不要移除隔离属性，不要削弱 Gatekeeper，也不要授予完全磁盘访问权限。卸载请将应用移到废纸篓。重置 UsageInk 数据会清除两个本地存储和偏好设置，不会修改 `~/.codex` 或设备 FDS，也不会发送 `0x99`。

绑定显示器是物理可见的公开输出。刷新只是尽力而为，没有应用层 ACK、序号、CRC 或像素确认。本机活动仅来自这台 Mac 的 Codex 活动。TPS 是所选窗口输出 token 除以经过秒数。缓存命中率是本机今日在覆盖完整时的 `sum(cachedInput) / sum(input)`。app-server 协议是实验性的。电池续航不作承诺。只有发布记录中的确切 EPD-nRF5 4.2 英寸 400×300 UC8176 BWR 组合经过验证；未验证硬件不受支持。没有自动更新、支持包、遥测、导出或上传。此草稿不宣称 Release Ready。
