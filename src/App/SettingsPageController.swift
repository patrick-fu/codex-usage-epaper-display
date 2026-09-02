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
        resetButton.contentTintColor = .systemRed

        let codexSurface = makeCodexSurface()
        let storeSurface = makeStoreSurface()
        let maintenanceSurface = makeMaintenanceSurface()

        let content = NSStackView(views: [title, detail, codexSurface, storeSurface, maintenanceSurface])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 18
        content.identifier = NSUserInterfaceItemIdentifier("settings.content")
        content.setAccessibilityIdentifier("settings.content")
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        let fillAvailableWidth = content.widthAnchor.constraint(
            equalTo: document.widthAnchor,
            constant: -56
        )
        fillAvailableWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 28),
            content.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -28),
            content.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            fillAvailableWidth,
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 26),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -28),
            codexSurface.widthAnchor.constraint(equalTo: content.widthAnchor),
            storeSurface.widthAnchor.constraint(equalTo: content.widthAnchor),
            maintenanceSurface.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
        render()
    }

    private func makeCodexSurface() -> NativeGroupedSurface {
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

        let validationRow = Self.formRow(label: "路径校验", content: validationField)
        validationRow.identifier = NSUserInterfaceItemIdentifier("settings.codex.validationRow")
        validationRow.setAccessibilityIdentifier("settings.codex.validationRow")
        validationRow.setAccessibilityLabel("Codex executable 路径校验")
        return NativeGroupedSurface(
            title: "Codex executable",
            caption: "自动使用系统可找到的 codex，或指定绝对路径。保存后会等待本机持久化确认。",
            identifier: "settings.card.codex",
            accessibilityLabel: "Codex executable",
            rows: [
                Self.formRow(label: "模式", content: modes),
                Self.formRow(label: "路径", content: pathField),
                validationRow,
                Self.formRow(label: "更改", content: saveButton),
            ]
        )
    }

    private func makeStoreSurface() -> NativeGroupedSurface {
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
        return NativeGroupedSurface(
            title: "本机状态",
            caption: "只展示当前运行时已确认的状态，不请求额外权限。",
            identifier: "settings.card.store",
            accessibilityLabel: "Store 状态",
            rows: [
                Self.formRow(label: "状态", content: statusField),
                Self.formRow(label: "Account", content: accountField),
                Self.formRow(label: "Settings", content: settingsField),
                Self.formRow(label: "Local", content: localField),
            ]
        )
    }

    private func makeMaintenanceSurface() -> NativeGroupedSurface {
        NativeGroupedSurface(
            title: "维护与重置",
            caption: "这些操作会改变本机 UsageInk 数据；执行前必须确认。",
            identifier: "settings.maintenance",
            accessibilityLabel: "维护与重置",
            rows: [
                Self.formRow(label: "本机指标", content: rebuildButton),
                Self.formRow(label: "危险操作", content: resetButton),
            ]
        )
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

    private static func formRow(label title: String, content: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.widthAnchor.constraint(equalToConstant: 92).isActive = true

        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, content])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 7, left: 0, bottom: 7, right: 0)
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
