import AppKit

@MainActor
final class SourcesPageController: NSObject {
    let rootView = NSView()
    var submit: ((RuntimeCommand) -> Void)?

    private let confirmations: ConfirmationPrompting
    private let accountStatus = NSTextField(labelWithString: DisplayCopy.emDash)
    private let localStatus = NSTextField(labelWithString: DisplayCopy.emDash)
    private let refreshButton = NSButton()
    private let rebuildButton = NSButton()
    private let refreshNote = NSTextField(wrappingLabelWithString: "")
    private let rebuildNote = NSTextField(wrappingLabelWithString: "")
    private var accountRows: [String: NSTextField] = [:]
    private var localRows: [String: NSTextField] = [:]
    private var projection = SourcesPageProjection.loading

    init(confirmations: ConfirmationPrompting) {
        self.confirmations = confirmations
        super.init()
        build()
        render(projection.account, status: accountStatus, rows: accountRows)
        render(projection.local, status: localStatus, rows: localRows)
        render(projection.refreshAction, button: refreshButton, note: refreshNote)
        render(projection.rebuildAction, button: rebuildButton, note: rebuildNote)
    }

    func apply(_ snapshot: RuntimeSnapshot) {
        let projection = SourcesPageProjection(snapshot: snapshot)
        self.projection = projection
        render(projection.account, status: accountStatus, rows: accountRows)
        render(projection.local, status: localStatus, rows: localRows)
        render(projection.refreshAction, button: refreshButton, note: refreshNote)
        render(projection.rebuildAction, button: rebuildButton, note: rebuildNote)
    }

    private func render(
        _ action: SourcesPageProjection.Action,
        button: NSButton,
        note: NSTextField
    ) {
        button.title = action.title
        button.setAccessibilityLabel(action.title)
        button.setAccessibilityHelp(action.accessibilityHelp)
        note.stringValue = action.note
    }

    private func render(
        _ card: SourcesPageProjection.Card,
        status: NSTextField,
        rows: [String: NSTextField]
    ) {
        status.stringValue = card.status
        status.textColor = card.tone.color
        status.setAccessibilityLabel(card.statusAccessibilityLabel)
        for row in card.rows {
            guard let field = rows[row.id] else { continue }
            field.stringValue = row.value
            field.setAccessibilityLabel("\(row.label)：\(row.value)")
        }
    }

    private func build() {
        rootView.identifier = NSUserInterfaceItemIdentifier("section.sources")
        rootView.setAccessibilityIdentifier("section.sources")
        rootView.setAccessibilityLabel("账户与本机活动")

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("sources.scroll")
        scroll.setAccessibilityIdentifier("sources.scroll")
        scroll.setAccessibilityLabel("数据来源页面内容")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: rootView.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])

        let eyebrow = NSTextField(labelWithString: "数据来源")
        eyebrow.font = .systemFont(ofSize: 13, weight: .semibold)
        eyebrow.textColor = .secondaryLabelColor
        let title = NSTextField(labelWithString: "账户与本机活动")
        title.identifier = NSUserInterfaceItemIdentifier("section.sources.title")
        title.setAccessibilityIdentifier("section.sources.title")
        title.setAccessibilityLabel("账户与本机活动")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        let detail = NSTextField(
            wrappingLabelWithString: "两张卡独立；任一异常不覆盖另一来源的可读状态；缺失值显示 —，不会当作 0。"
        )
        detail.identifier = NSUserInterfaceItemIdentifier("sources.detail")
        detail.setAccessibilityIdentifier("sources.detail")
        detail.setAccessibilityLabel(detail.stringValue)
        detail.textColor = .secondaryLabelColor
        detail.maximumNumberOfLines = 3
        let header = NSStackView(views: [eyebrow, title, detail])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 7

        let account = makeCard(
            identifier: "sources.card.account",
            title: "Codex Account",
            status: accountStatus,
            statusIdentifier: "sources.card.account.status",
            rowDefinitions: [
                ("account", "Account"), ("plan", "Plan"),
                ("quota", "Quota"), ("reset", "Reset"),
            ],
            actionTitle: "重新检查数据来源",
            actionIdentifier: "sources.action.refreshSources",
            action: #selector(refreshSources),
            button: refreshButton,
            actionNote: refreshNote,
            rows: &accountRows
        )
        let local = makeCard(
            identifier: "sources.card.activity",
            title: "本机 Codex 活动",
            status: localStatus,
            statusIdentifier: "sources.card.activity.status",
            rowDefinitions: [
                ("today", "Local Today"), ("week", "Local This Week"),
                ("cache", "Cache hit rate"), ("tps", "TPS"),
            ],
            actionTitle: "重建本机指标",
            actionIdentifier: "sources.action.rebuildLocal",
            action: #selector(rebuildLocal),
            button: rebuildButton,
            actionNote: rebuildNote,
            rows: &localRows
        )
        let cards = NSStackView(views: [account, local])
        cards.orientation = .horizontal
        cards.distribution = .fillEqually
        cards.alignment = .top
        cards.spacing = 16

        let content = NSStackView(views: [header, cards])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 20
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 32),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -32),
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
            header.widthAnchor.constraint(equalTo: content.widthAnchor),
            detail.widthAnchor.constraint(lessThanOrEqualTo: header.widthAnchor),
            cards.widthAnchor.constraint(equalTo: content.widthAnchor),
            account.widthAnchor.constraint(equalTo: local.widthAnchor),
        ])
    }

    private func makeCard(
        identifier: String,
        title: String,
        status: NSTextField,
        statusIdentifier: String,
        rowDefinitions: [(String, String)],
        actionTitle: String,
        actionIdentifier: String,
        action: Selector,
        button: NSButton,
        actionNote: NSTextField,
        rows: inout [String: NSTextField]
    ) -> NSView {
        let card = SourcesPageCard()
        card.identifier = NSUserInterfaceItemIdentifier(identifier)
        card.setAccessibilityIdentifier(identifier)
        card.setAccessibilityLabel(title)

        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        status.identifier = NSUserInterfaceItemIdentifier(statusIdentifier)
        status.setAccessibilityIdentifier(statusIdentifier)
        status.font = .systemFont(ofSize: 13, weight: .medium)

        let rowViews: [NSView] = rowDefinitions.map { key, label in
            let value = NSTextField(labelWithString: DisplayCopy.emDash)
            let valueIdentifier = "\(identifier).\(key)"
            value.identifier = NSUserInterfaceItemIdentifier(valueIdentifier)
            value.setAccessibilityIdentifier(valueIdentifier)
            value.setAccessibilityLabel("\(label)：\(DisplayCopy.emDash)")
            value.alignment = .right
            value.lineBreakMode = .byTruncatingTail
            value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            rows[key] = value
            let labelField = NSTextField(labelWithString: label)
            labelField.textColor = .secondaryLabelColor
            labelField.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = NSStackView(views: [labelField, value])
            row.orientation = .horizontal
            row.distribution = .fill
            row.spacing = 12
            return row
        }
        let separator = NSBox()
        separator.boxType = .separator
        button.title = actionTitle
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.identifier = NSUserInterfaceItemIdentifier(actionIdentifier)
        button.setAccessibilityIdentifier(actionIdentifier)
        button.setAccessibilityLabel(actionTitle)
        if actionIdentifier == "sources.action.refreshSources" {
            button.setAccessibilityHelp(
                "同时重新读取 Codex 账户与本机活动；不会登录或修改 Codex 账户。"
            )
        } else {
            button.setAccessibilityHelp("确认后重建本机活动指标。")
        }
        actionNote.stringValue = actionIdentifier == "sources.action.refreshSources"
            ? "同时重新读取 Codex 账户与本机活动，不会登录或修改 Codex 账户。"
            : "会先请求确认，再从允许的本机来源重建指标。"
        actionNote.textColor = .secondaryLabelColor
        actionNote.font = .systemFont(ofSize: 11)
        actionNote.maximumNumberOfLines = 3
        let stack = NSStackView(views: [heading, status] + rowViews + [separator, button, actionNote])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actionNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        for row in rowViews {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return card
    }

    @objc private func refreshSources() {
        submit?(projection.refreshAction.command)
    }

    @objc private func rebuildLocal() {
        guard !projection.rebuildAction.requiresConfirmation
                || confirmations.confirmRebuildLocalMetrics()
        else { return }
        submit?(projection.rebuildAction.command)
    }
}

@MainActor
fileprivate struct SourcesPageProjection {
    enum Tone {
        case healthy
        case attention
        case failure
        case neutral

        var color: NSColor {
            switch self {
            case .healthy: return .systemGreen
            case .attention: return .systemOrange
            case .failure: return .systemRed
            case .neutral: return .secondaryLabelColor
            }
        }
    }

    struct Row {
        let id: String
        let label: String
        let value: String
    }

    struct Card {
        let status: String
        let statusAccessibilityLabel: String
        let tone: Tone
        let rows: [Row]
    }

    struct Action {
        let title: String
        let command: RuntimeCommand
        let requiresConfirmation: Bool
        let accessibilityHelp: String
        let note: String
    }

    let account: Card
    let local: Card
    let refreshAction: Action
    let rebuildAction: Action

    static let loading = SourcesPageProjection(
        account: Card(
            status: DisplayCopy.emDash,
            statusAccessibilityLabel: "Codex Account 状态：—",
            tone: .neutral,
            rows: [
                Row(id: "account", label: "Account", value: DisplayCopy.emDash),
                Row(id: "plan", label: "Plan", value: DisplayCopy.emDash),
                Row(id: "quota", label: "Quota", value: DisplayCopy.emDash),
                Row(id: "reset", label: "Reset", value: DisplayCopy.emDash),
            ]
        ),
        local: Card(
            status: DisplayCopy.emDash,
            statusAccessibilityLabel: "本机 Codex 活动状态：—",
            tone: .neutral,
            rows: [
                Row(id: "today", label: "Local Today", value: DisplayCopy.emDash),
                Row(id: "week", label: "Local This Week", value: DisplayCopy.emDash),
                Row(id: "cache", label: "Cache hit rate", value: DisplayCopy.emDash),
                Row(id: "tps", label: "TPS", value: DisplayCopy.emDash),
            ]
        ),
        refreshAction: SourcesPageProjection.refresh,
        rebuildAction: SourcesPageProjection.rebuild
    )

    private static let refresh = Action(
        title: "重新检查数据来源",
        command: .refreshSources,
        requiresConfirmation: false,
        accessibilityHelp: "同时重新读取 Codex 账户与本机活动；不会登录或修改 Codex 账户。",
        note: "同时重新读取 Codex 账户与本机活动，不会登录或修改 Codex 账户。"
    )

    private static let rebuild = Action(
        title: "重建本机指标",
        command: .rebuildLocalMetrics,
        requiresConfirmation: true,
        accessibilityHelp: "确认后重建本机活动指标。",
        note: "会先请求确认，再从允许的本机来源重建指标。"
    )

    private init(
        account: Card,
        local: Card,
        refreshAction: Action,
        rebuildAction: Action
    ) {
        self.account = account
        self.local = local
        self.refreshAction = refreshAction
        self.rebuildAction = rebuildAction
    }

    init(snapshot: RuntimeSnapshot) {
        let language = ResolvedInterfaceLanguage.simplifiedChinese
        let primary = snapshot.account.windows.first { $0.slot == .primary }
        let remaining = primary
            .flatMap { DisplayCopy.remainingQuotaPercent(fromUsedPercent: $0.usedPercent)?.remaining }
            .map { DisplayCopy.remainingQuotaText($0, language: language) }
            ?? DisplayCopy.emDash
        let timeZone = snapshot.previewInput?.timeZone ?? .current
        var calendar = snapshot.previewInput?.calendar ?? Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let reset = DisplayCopy.resetText(
            resetsAt: primary?.resetsAt,
            composedAt: snapshot.previewInput?.composedAt ?? Date(),
            dateFormat: snapshot.preferences.dateFormat,
            calendar: calendar,
            timeZone: timeZone,
            language: language
        ) ?? DisplayCopy.emDash
        let accountPresentation = Self.accountStatus(snapshot.account)
        account = Card(
            status: accountPresentation.text,
            statusAccessibilityLabel: "Codex Account 状态：\(accountPresentation.text)",
            tone: accountPresentation.tone,
            rows: [
                Row(id: "account", label: "Account", value: Self.accountFact(snapshot.account)),
                Row(id: "plan", label: "Plan", value: Self.present(snapshot.account.planType)),
                Row(id: "quota", label: "Quota", value: remaining),
                Row(id: "reset", label: "Reset", value: reset),
            ]
        )
        let localPresentation = Self.localStatus(snapshot.localActivity)
        local = Card(
            status: localPresentation.text,
            statusAccessibilityLabel: "本机 Codex 活动状态：\(localPresentation.text)",
            tone: localPresentation.tone,
            rows: [
                Row(id: "today", label: "Local Today", value: snapshot.localActivity.todayTokens.map(MetricFormatting.formatTokens) ?? DisplayCopy.emDash),
                Row(id: "week", label: "Local This Week", value: snapshot.localActivity.weekTokens.map(MetricFormatting.formatTokens) ?? DisplayCopy.emDash),
                Row(id: "cache", label: "Cache hit rate", value: snapshot.localActivity.coverageComplete ? snapshot.localActivity.cacheHitRate.flatMap(DisplayCopy.formatCacheRate) ?? DisplayCopy.emDash : DisplayCopy.emDash),
                Row(id: "tps", label: "TPS", value: snapshot.localActivity.tps.flatMap(DisplayCopy.formatTPS) ?? DisplayCopy.emDash),
            ]
        )
        refreshAction = Self.refresh
        rebuildAction = Self.rebuild
    }

    private static func accountStatus(_ account: AccountObservation) -> (text: String, tone: Tone) {
        if let failure = account.failure {
            return (
                DisplayCopy.degradedMessage(
                    availability: account.availability,
                    failure: failure,
                    source: .account,
                    language: .simplifiedChinese
                ) ?? "账户数据不可用",
                .failure
            )
        }
        let text = DisplayCopy.degradedMessage(
            availability: account.availability,
            failure: nil,
            source: .account,
            language: .simplifiedChinese
        )
        switch account.availability {
        case .fresh:
            return ("可用", .healthy)
        case .stale:
            return (text ?? "账户数据已过期", .attention)
        case .authRequired, .unavailable:
            return (text ?? "账户数据不可用", .failure)
        case .unknown:
            return (text ?? "账户状态未知", .neutral)
        }
    }

    private static func localStatus(_ local: LocalActivityObservation) -> (text: String, tone: Tone) {
        if let failure = local.failure {
            let displayedFailure = failure == "sourceRollbackRebuild" ? "sourcePartialTail" : failure
            let mapped = DisplayCopy.degradedMessage(
                availability: local.availability,
                failure: displayedFailure,
                source: .local,
                language: .simplifiedChinese
            )
            let text = failure == "sourceScanTimeout" ? "本机扫描超时" : mapped ?? "本机来源不可用"
            let attention = failure == "sourcePartialTail"
                || failure == "sourceMalformed"
                || failure == "sourceRollbackRebuild"
            return (text, attention ? .attention : .failure)
        }
        let text = DisplayCopy.degradedMessage(
            availability: local.availability,
            failure: nil,
            source: .local,
            language: .simplifiedChinese
        )
        switch local.availability {
        case .fresh:
            return (local.todayTokens == nil ? "本机活动未知" : "可读", local.todayTokens == nil ? .neutral : .healthy)
        case .stale:
            return (text ?? "本机数据已过期", .attention)
        case .authRequired, .unavailable:
            return (text ?? "本机来源不可用", .failure)
        case .unknown:
            return (text ?? "本机活动未知", .neutral)
        }
    }

    private static func accountFact(_ account: AccountObservation) -> String {
        if account.failure == "authRequired" || account.availability == .authRequired {
            return "需要登录"
        }
        if account.failure != nil || account.availability == .unavailable {
            return "不可用"
        }
        switch account.availability {
        case .fresh: return "可用"
        case .stale, .unknown: return DisplayCopy.emDash
        case .authRequired: return "需要登录"
        case .unavailable: return "不可用"
        }
    }

    private static func present(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return DisplayCopy.emDash }
        return value
    }
}

@MainActor
private final class SourcesPageCard: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
    }
}
