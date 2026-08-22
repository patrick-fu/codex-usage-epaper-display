import Foundation

enum ReleaseDisclosures {
    static let englishPrivacy = """
    UsageInk keeps only two local stores for the current macOS user: versioned product state (state.json) and locally pseudonymous Codex activity facts (activity.sqlite). It reads only ${CODEX_HOME:-~/.codex}/sessions and ${CODEX_HOME:-~/.codex}/archived_sessions, and only token_count events. It does not read authentication material and does not send telemetry or upload data. The Bound Display is physically visible public output. Unbind, Rebuild Local Metrics, and Reset UsageInk Data require confirmation and do not change ~/.codex or device firmware. Backup exclusion is a request, not a Time Machine or backup guarantee. The local Codex app-server may contact OpenAI.
    """

    static let chinesePrivacy = """
    UsageInk 仅为当前 macOS 用户保留两个本地存储：版本化产品状态（state.json）以及本机假名化的 Codex 活动事实（activity.sqlite）。它只读取 ${CODEX_HOME:-~/.codex}/sessions 与 ${CODEX_HOME:-~/.codex}/archived_sessions，且只接受 token_count 事件。它不读取认证材料，也不发送遥测或上传数据。绑定显示器是物理可见的公开输出。解除绑定、重建本机指标和重置 UsageInk 数据都需要确认，并且不会修改 ~/.codex 或设备固件。备份排除只是应用请求，不是对时间机器或其他备份产品的保证。本机 Codex app-server 可能自行联系 OpenAI。
    """

    static let englishInstall = """
    Install only from a GitHub Release. Verify UsageInk-<version>.app.zip against SHA256SUMS, unzip it, and move UsageInk.app to /Applications. Try one normal first open. If macOS blocks it, use System Settings → Privacy & Security → Open Anyway, then confirm, following Apple's official instructions at https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac. The app is unsigned and not notarized; running unverified software has risk, and organizational MDM or security policy can block installation. Do not remove the quarantine attribute, do not weaken Gatekeeper, and do not grant Full Disk Access. Uninstall by moving UsageInk.app from /Applications to Trash; that does not necessarily remove Application Support data. Reset UsageInk Data is the confirmed in-app action that clears both UsageInk stores and preferences without changing ~/.codex or device FDS and without sending 0x99.
    """

    static let chineseInstall = """
    请只从 GitHub Release 安装。对照 SHA256SUMS 校验 UsageInk-<version>.app.zip，解压后将 UsageInk.app 移到 /Applications。先进行一次普通首次打开。如果 macOS 拦截，请到系统设置 → 隐私与安全性 → 仍要打开，然后确认，并遵循 Apple 官方说明 https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac。该应用未签名且未公证；运行未验证软件存在风险，组织的 MDM 或安全策略也可能阻止安装。不要移除隔离属性，不要削弱 Gatekeeper，也不要授予完全磁盘访问权限。卸载只需把 /Applications 中的 UsageInk.app 移到废纸篓；这不一定会删除 Application Support 数据。重置 UsageInk 数据是应用内需确认的操作，它会清除两个 UsageInk 存储和偏好设置，不会修改 ~/.codex 或设备 FDS，也不会发送 0x99。
    """

    static let englishLimitations = """
    A Refresh is best effort. The EPD protocol has no application-level ACK, sequence number, CRC, or pixel confirmation; physical inspection is separate. Local Activity is derived only from Codex activity observed on this Mac. TPS is selected-window output tokens per elapsed second. Cache hit rate is the local-Today token-weighted sum(cachedInput) / sum(input) when coverage is complete. The Codex app-server protocol, its schema, and quota buckets are experimental; unsupported or missing buckets degrade honestly. Battery operation has no longevity promise; external power is recommended. V1 has no automatic update, support bundle, telemetry, export, or upload. Only the exact EPD-nRF5 4.2-inch 400×300 UC8176 BWR tuple recorded for a release is verified; all other hardware is unsupported. This build does not claim Release Ready.
    """

    static let chineseLimitations = """
    一次刷新只是尽力而为。EPD 协议没有应用层 ACK、序号、CRC 或像素确认；目视检查是单独证据。本机活动仅来自这台 Mac 上观察到的 Codex 活动。TPS 是所选窗口内输出 token 除以经过秒数。缓存命中率是本机今日在覆盖完整时按 token 加权的 sum(cachedInput) / sum(input)。Codex app-server 协议、其模式和配额桶都是实验性的；不支持或缺失的桶会诚实降级。电池续航不作承诺，建议外接电源。V1 没有自动更新、支持包、遥测、导出或上传。只有发布记录中的确切 EPD-nRF5 4.2 英寸 400×300 UC8176 BWR 组合经过验证；其他硬件均不受支持。此构建不宣称 Release Ready。
    """

    static var bilingualText: String {
        [
            englishPrivacy,
            chinesePrivacy,
            englishInstall,
            chineseInstall,
            englishLimitations,
            chineseLimitations,
        ].joined(separator: "\n\n")
    }
}
