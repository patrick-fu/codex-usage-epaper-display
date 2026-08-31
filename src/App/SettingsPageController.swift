import AppKit

@MainActor
final class SettingsPageController: NSObject, NSTextFieldDelegate {
    let rootView = NSView()
    var requestPathSave: ((String?) -> Bool)?
    var requestRebuild: (() -> Void)?
    var requestReset: (() -> Bool)?

    private let confirmations: ConfirmationPrompting
    private let autoMode = NSButton()
    private let customMode = NSButton()
    private let pathField = NSTextField()
    private let statusField = NSTextField(wrappingLabelWithString: "")
    private let accountField = NSTextField(labelWithString: "—")
    private let settingsField = NSTextField(labelWithString: "—")
    private let localField = NSTextField(labelWithString: "—")
    private let validationField = NSTextField(wrappingLabelWithString: "")
    private let saveButton = NSButton()
    private let rebuildButton = NSButton()
    private let resetButton = NSButton()

    private var hasCommitted = false
    private var committedPath: String?
    private var rawDraft = ""
    private var usesCustomMode = false
    private var pendingPath: PendingPath?
    private var pendingFailed = false
    private var isAwaitingExternalReset = false
    private var isWritable = false
    private var externalPreferenceGate = true
    private var externalRebuildGate = true
    private var externalResetGate = true
    private var snapshot: RuntimeSnapshot?

    private struct PendingPath {
        var value: String?
    }

    init(confirmations: ConfirmationPrompting = AlertConfirmationPrompt()) {
        self.confirmations = confirmations
        super.init()
        build()
    }

    func apply(
        _ snapshot: RuntimeSnapshot,
        saveResolution: PreferencesSaveCoordinator.Resolution? = nil
    ) {
        self.snapshot = snapshot
        isWritable = snapshot.isPersistenceWritable
        let observedPath = snapshot.preferences.customCodexPath
        if isAwaitingExternalReset {
            render()
            return
        } else if !hasCommitted {
            hasCommitted = true
            committedPath = observedPath
            rawDraft = observedPath ?? ""
            usesCustomMode = observedPath != nil
        } else if let pendingPath {
            if saveResolution == .failed(.settings) {
                pendingFailed = true
            } else if saveResolution == .acknowledged(.settings) {
                assert(observedPath == pendingPath.value)
                committedPath = observedPath
                rawDraft = observedPath ?? ""
                usesCustomMode = observedPath != nil
                self.pendingPath = nil
                pendingFailed = false
            }
        } else if isDirty {
            committedPath = observedPath
        } else {
            committedPath = observedPath
            rawDraft = observedPath ?? ""
            usesCustomMode = observedPath != nil
        }
        render()
    }

    func setExternalPreferenceGate(_ isOpen: Bool) {
        externalPreferenceGate = isOpen
        render()
    }

    func setExternalResetGate(_ isOpen: Bool) {
        externalResetGate = isOpen
        render()
    }

    func setExternalRebuildGate(_ isOpen: Bool) {
        externalRebuildGate = isOpen
        render()
    }

    func prepareForExternalReset() {
        isAwaitingExternalReset = true
        rawDraft = ""
        usesCustomMode = false
        pendingPath = nil
        pendingFailed = false
        validationField.stringValue = ""
        validationField.isHidden = true
        render()
    }

    func completeExternalReset(_ snapshot: RuntimeSnapshot, succeeded: Bool) {
        isAwaitingExternalReset = false
        self.snapshot = snapshot
        isWritable = snapshot.isPersistenceWritable
        hasCommitted = true
        committedPath = snapshot.preferences.customCodexPath
        rawDraft = committedPath ?? ""
        usesCustomMode = committedPath != nil
        pendingPath = nil
        pendingFailed = false
        validationField.isHidden = true
        render()
    }

    private var normalizedDraft: String? {
        var candidate = DisplayPreferences.default
        candidate.customCodexPath = usesCustomMode ? rawDraft : nil
        return try? candidate.validated().customCodexPath
    }

    private var draftIsValid: Bool {
        var candidate = DisplayPreferences.default
        candidate.customCodexPath = usesCustomMode ? rawDraft : nil
        return (try? candidate.validated()) != nil
    }

    private var isDirty: Bool {
        guard hasCommitted else { return false }
        if draftIsValid {
            return normalizedDraft != committedPath
        }
        return true
    }

    private var isAwaitingAcknowledgement: Bool {
        pendingPath != nil && !pendingFailed
    }

    private func build() {
        rootView.identifier = NSUserInterfaceItemIdentifier("settings.regular")
        rootView.setAccessibilityIdentifier("settings.regular")
        rootView.setAccessibilityLabel("运行时与本地状态设置")

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("settings.scroll")
        scroll.setAccessibilityIdentifier("settings.scroll")
        scroll.setAccessibilityLabel("设置页面内容")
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

        let title = Self.label(
            "运行时与本地状态",
            identifier: "section.settings.title",
            accessibilityLabel: "运行时与本地状态"
        )
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        let detail = NSTextField(
            wrappingLabelWithString: "管理 Codex executable 与本机 UsageInk 状态。不引导 Full Disk Access。"
        )
        detail.textColor = .secondaryLabelColor

        statusField.identifier = NSUserInterfaceItemIdentifier("settings.status")
        statusField.setAccessibilityIdentifier("settings.status")
        statusField.setAccessibilityLabel("本机存储状态")
        statusField.font = .systemFont(ofSize: 12, weight: .medium)
        statusField.maximumNumberOfLines = 8

        let codexCard = makeCodexCard()
        let storeCard = makeStoreCard()
        let cards = NSStackView(views: [codexCard, storeCard])
        cards.orientation = .horizontal
        cards.alignment = .top
        cards.distribution = .fillEqually
        cards.spacing = 16

        validationField.identifier = NSUserInterfaceItemIdentifier("settings.validation")
        validationField.setAccessibilityIdentifier("settings.validation")
        validationField.setAccessibilityLabel("Codex executable 路径校验")
        validationField.textColor = .systemRed
        validationField.font = .systemFont(ofSize: 11)
        validationField.isHidden = true

        configure(
            saveButton,
            title: "Save",
            identifier: "settings.action.save",
            help: "保存 Codex executable 设置；收到完全一致的持久化快照 ACK 后才完成。",
            action: #selector(savePath)
        )
        configure(
            rebuildButton,
            title: "重建本机指标",
            identifier: "settings.action.rebuild",
            help: "确认后重建本机活动指标；不会修改 Codex 会话源文件。",
            action: #selector(rebuild)
        )
        configure(
            resetButton,
            title: "重置数据",
            identifier: "settings.action.reset",
            help: "确认后清除 UsageInk 本机数据与偏好；不会修改 ~/.codex 或设备固件。",
            action: #selector(reset)
        )
        let actions = NSStackView(views: [saveButton, rebuildButton, resetButton])
        actions.orientation = .horizontal
        actions.spacing = 10

        let content = NSStackView(views: [title, detail, statusField, cards, validationField, actions])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 32),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -32),
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 26),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -28),
            cards.widthAnchor.constraint(equalTo: content.widthAnchor),
            codexCard.widthAnchor.constraint(equalTo: storeCard.widthAnchor),
            codexCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 248),
            storeCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 248),
        ])
        render()
    }

    private func makeCodexCard() -> NSView {
        let card = SettingsPageCard()
        card.identifier = NSUserInterfaceItemIdentifier("settings.card.codex")
        card.setAccessibilityIdentifier("settings.card.codex")
        card.setAccessibilityLabel("Codex executable")
        let title = NSTextField(labelWithString: "Codex executable")
        title.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        let note = NSTextField(
            wrappingLabelWithString: "自动使用系统可找到的 codex，或指定一个绝对路径。不会展示未经运行时确认的 resolved path 或版本。"
        )
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 11)

        configureMode(autoMode, title: "Auto", identifier: "settings.codex.mode.auto")
        configureMode(customMode, title: "Custom", identifier: "settings.codex.mode.custom")
        let modes = NSStackView(views: [autoMode, customMode])
        modes.orientation = .horizontal
        modes.spacing = 14

        pathField.identifier = NSUserInterfaceItemIdentifier("settings.customCodexPath")
        pathField.setAccessibilityIdentifier("settings.customCodexPath")
        pathField.setAccessibilityLabel("自定义 Codex executable 绝对路径")
        pathField.placeholderString = "/absolute/path/to/codex"
        pathField.target = self
        pathField.action = #selector(pathChanged)
        pathField.delegate = self

        let stack = NSStackView(views: [title, note, modes, pathField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -18),
            pathField.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return card
    }

    private func makeStoreCard() -> NSView {
        let card = SettingsPageCard()
        card.identifier = NSUserInterfaceItemIdentifier("settings.card.store")
        card.setAccessibilityIdentifier("settings.card.store")
        card.setAccessibilityLabel("Store 状态")
        let title = NSTextField(labelWithString: "Store 状态")
        title.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        for (field, identifier, label) in [
            (accountField, "settings.store.account", "Account 状态"),
            (settingsField, "settings.store.settings", "Settings 状态"),
            (localField, "settings.store.localActivity", "Local activity 状态"),
        ] {
            field.identifier = NSUserInterfaceItemIdentifier(identifier)
            field.setAccessibilityIdentifier(identifier)
            field.setAccessibilityLabel(label)
            field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            field.alignment = .right
            field.lineBreakMode = .byTruncatingTail
        }
        let accountRow = Self.row(title: "Account", value: accountField)
        let settingsRow = Self.row(title: "Settings", value: settingsField)
        let localRow = Self.row(title: "Local", value: localField)
        let stack = NSStackView(views: [title, accountRow, settingsRow, localRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -18),
            accountRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            settingsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            localRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return card
    }

    private func configureMode(_ button: NSButton, title: String, identifier: String) {
        button.title = title
        button.setButtonType(.radio)
        button.target = self
        button.action = #selector(modeChanged(_:))
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel("Codex executable 模式：\(title)")
    }

    private func configure(
        _ button: NSButton,
        title: String,
        identifier: String,
        help: String,
        action: Selector
    ) {
        button.title = title
        button.target = self
        button.action = action
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(title)
        button.setAccessibilityHelp(help)
        button.bezelStyle = .rounded
    }

    private func render() {
        autoMode.state = usesCustomMode ? .off : .on
        customMode.state = usesCustomMode ? .on : .off
        if !isEditingPath {
            pathField.stringValue = rawDraft
        }
        let canEdit = hasCommitted && isWritable && !isAwaitingAcknowledgement
            && !isAwaitingExternalReset
        autoMode.isEnabled = canEdit
        customMode.isEnabled = canEdit
        pathField.isEnabled = canEdit && usesCustomMode
        saveButton.isEnabled = canEdit && externalPreferenceGate && isDirty
        rebuildButton.isEnabled = hasCommitted && externalRebuildGate
        resetButton.isEnabled = hasCommitted && externalResetGate
        renderStatus()
    }

    private func renderStatus() {
        guard let snapshot else {
            statusField.stringValue = "—"
            statusField.textColor = .secondaryLabelColor
            accountField.stringValue = "—"
            settingsField.stringValue = "—"
            localField.stringValue = "—"
            return
        }
        if let classification = snapshot.storageClassification,
           let copy = StorageStatusCopy.bilingual(for: classification) {
            statusField.stringValue = copy
            switch classification {
            case .stateVersionUnsupported:
                statusField.textColor = .systemOrange
            case .stateCorrupt, .stateWriteFailed, .databaseOpenFailed,
                 .databaseIntegrityFailed, .databaseTransactionFailed:
                statusField.textColor = .systemRed
            case .migrationFailed, .unknown:
                statusField.textColor = .secondaryLabelColor
            }
        } else {
            statusField.stringValue = "本机状态可用。"
            statusField.textColor = .secondaryLabelColor
        }
        accountField.stringValue = Self.accountSummary(snapshot)
        if snapshot.storageClassification == .stateWriteFailed {
            settingsField.stringValue = "write failed"
        } else {
            settingsField.stringValue = snapshot.isPersistenceWritable ? "可写" : "只读"
        }
        switch snapshot.storageClassification {
        case .databaseOpenFailed, .databaseIntegrityFailed, .databaseTransactionFailed:
            localField.stringValue = "不可用"
        default:
            localField.stringValue = "可读取"
        }
    }

    private static func accountSummary(_ snapshot: RuntimeSnapshot) -> String {
        let account = snapshot.account
        if account.failure != nil { return "不可用" }
        switch account.availability {
        case .unavailable, .authRequired:
            return "不可用"
        case .unknown:
            return "—"
        case .fresh, .stale:
            break
        }
        let plan = account.planType ?? "—"
        guard let primary = account.windows.first(where: { $0.slot == .primary }),
              let quota = DisplayCopy.remainingQuotaPercent(fromUsedPercent: primary.usedPercent) else {
            return account.availability == .stale ? "已过期 · \(plan) · — · Reset —" : "\(plan) · — · Reset —"
        }
        let remaining = DisplayCopy.remainingQuotaText(quota.remaining, language: .simplifiedChinese)
        let reset = snapshot.previewInput.flatMap { input in
            DisplayCopy.resetText(
                resetsAt: primary.resetsAt,
                composedAt: input.composedAt,
                dateFormat: snapshot.preferences.dateFormat,
                calendar: input.calendar,
                timeZone: input.timeZone,
                language: .simplifiedChinese
            )
        } ?? "—"
        let value = "\(plan) · \(remaining) · Reset \(reset)"
        return account.availability == .stale ? "已过期 · \(value)" : value
    }

    private static func row(title: String, value: NSTextField) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [label, value])
        row.orientation = .horizontal
        row.spacing = 12
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        value.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }

    private static func label(
        _ text: String,
        identifier: String,
        accessibilityLabel: String
    ) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(accessibilityLabel)
        return field
    }

    private var isEditingPath: Bool {
        guard let window = rootView.window else { return false }
        return window.firstResponder === window.fieldEditor(false, for: pathField)
    }

    @objc private func modeChanged(_ sender: NSButton) {
        guard sender.isEnabled else { return }
        rawDraft = pathField.stringValue
        usesCustomMode = sender === customMode
        validationField.isHidden = true
        render()
    }

    @objc private func pathChanged() {
        rawDraft = pathField.stringValue
        validationField.isHidden = true
        render()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSTextField === pathField else { return }
        rawDraft = pathField.stringValue
        validationField.isHidden = true
        render()
    }

    @objc private func savePath() {
        rawDraft = pathField.stringValue
        guard saveButton.isEnabled else { return }
        var candidate = DisplayPreferences.default
        candidate.customCodexPath = usesCustomMode ? rawDraft : nil
        do {
            let path = try candidate.validated().customCodexPath
            guard requestPathSave?(path) == true else {
                render()
                return
            }
            pendingPath = PendingPath(value: path)
            pendingFailed = false
            validationField.isHidden = true
        } catch {
            validationField.stringValue = "请输入不超过 4096 UTF-8 bytes 的绝对路径；留空将恢复 Auto。"
            validationField.isHidden = false
        }
        render()
    }

    @objc private func rebuild() {
        guard externalRebuildGate else { return }
        guard confirmations.confirmRebuildLocalMetrics() else { return }
        requestRebuild?()
    }

    @objc private func reset() {
        guard externalResetGate else { return }
        guard confirmations.confirmResetUsageInkData() else { return }
        _ = requestReset?()
    }
}

private final class SettingsPageCard: NSView {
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
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.72).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
        layer?.borderWidth = 1
        layer?.cornerRadius = 12
    }
}
