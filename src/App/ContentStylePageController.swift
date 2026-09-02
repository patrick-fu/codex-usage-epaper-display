import AppKit

@MainActor
final class ContentStylePageController: NSObject {
    let rootView = NSView()
    var submit: ((RuntimeCommand) -> Void)?
    var requestPreferencesSave: ((DisplayPreferences) -> DisplayPreferences?)?

    private let style = ContentStylePageController.popUp(
        identifier: "contentStyle.style",
        accessibilityLabel: "显示样式",
        items: ["Balanced", "Quota Focus", "Activity Focus"]
    )
    private let titleField = ContentStylePageController.textField(
        identifier: "contentStyle.title",
        accessibilityLabel: "显示标题，最多 24 个字符"
    )
    private let quotaOrder = ContentStylePageController.popUp(
        identifier: "contentStyle.quotaOrder",
        accessibilityLabel: "配额显示顺序",
        items: ["Quota first", "Activity first"]
    )
    private let tpsWindow = ContentStylePageController.popUp(
        identifier: "contentStyle.tpsWindow",
        accessibilityLabel: "TPS 统计窗口，分钟",
        items: ["3", "15", "60"]
    )
    private let dateFormat = ContentStylePageController.popUp(
        identifier: "contentStyle.dateFormat",
        accessibilityLabel: "日期格式",
        items: ["Relative", "Absolute"]
    )
    private let language = ContentStylePageController.popUp(
        identifier: "contentStyle.language",
        accessibilityLabel: "界面语言",
        items: ["System", "English", "简体中文"]
    )
    private let redAccent = ContentStylePageController.popUp(
        identifier: "contentStyle.redAccent",
        accessibilityLabel: "红色强调规则",
        items: ["Off", "Threshold", "Always"]
    )
    private let redThreshold = ContentStylePageController.textField(
        identifier: "contentStyle.redThreshold",
        accessibilityLabel: "红色阈值，50 到 100，步进 5"
    )
    private let redThresholdStepper = NSStepper()
    private let saveButton = NSButton()
    private let discardButton = NSButton()
    private let validationField = NSTextField(wrappingLabelWithString: "")
    private let storageField = NSTextField(wrappingLabelWithString: "")
    private let preview = NSImageView()
    private var moduleButtons: [String: NSButton] = [:]
    private var state = ContentStyleDraftState()
    private var snapshot: RuntimeSnapshot?
    private var externalPreferenceGate = true
    private var isAwaitingExternalReset = false

    override init() {
        super.init()
        build()
    }

    func apply(
        _ snapshot: RuntimeSnapshot,
        saveResolution: PreferencesSaveCoordinator.Resolution? = nil
    ) {
        if isAwaitingExternalReset {
            self.snapshot = snapshot
            render()
            return
        }
        if state.committed != nil {
            collectDraft()
        }
        self.snapshot = snapshot
        let saveSucceeded: Bool?
        switch saveResolution {
        case .acknowledged(.contentStyle): saveSucceeded = true
        case .failed(.contentStyle): saveSucceeded = false
        default: saveSucceeded = nil
        }
        state.apply(snapshot, saveSucceeded: saveSucceeded)
        applyDraftToControls()
        render()
    }

    func setExternalPreferenceGate(_ isOpen: Bool) {
        externalPreferenceGate = isOpen
        render()
    }

    func prepareForExternalReset() {
        isAwaitingExternalReset = true
        state = ContentStyleDraftState()
        if var snapshot {
            snapshot.preferences = .default
            snapshot.displayStyle = DisplayPreferences.default.displayStyle
            self.snapshot = snapshot
            state.apply(snapshot)
        }
        applyDraftToControls()
        validationField.isHidden = true
        render()
    }

    func completeExternalReset(_ snapshot: RuntimeSnapshot, succeeded: Bool) {
        isAwaitingExternalReset = false
        self.snapshot = snapshot
        state = ContentStyleDraftState()
        state.apply(snapshot)
        applyDraftToControls()
        validationField.isHidden = true
        render()
    }

    private func build() {
        rootView.identifier = NSUserInterfaceItemIdentifier("contentStyle.regular")
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("contentStyle.scroll")
        scroll.setAccessibilityIdentifier("contentStyle.scroll")
        scroll.setAccessibilityLabel("内容与样式页面内容")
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

        let eyebrow = NSTextField(labelWithString: "内容与样式")
        eyebrow.identifier = NSUserInterfaceItemIdentifier("section.contentStyle.title")
        eyebrow.font = .systemFont(ofSize: 13, weight: .semibold)
        eyebrow.textColor = .secondaryLabelColor
        let heading = NSTextField(labelWithString: "EPD 布局配置")
        heading.font = .systemFont(ofSize: 28, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: "更改先保留在 RAM 草稿；保存后才提交一批显示偏好。")
        detail.textColor = .secondaryLabelColor
        let header = NSStackView(views: [eyebrow, heading, detail])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 7

        let formSurface = makeForm()
        preview.identifier = NSUserInterfaceItemIdentifier("contentStyle.epd.preview")
        preview.setAccessibilityIdentifier("contentStyle.epd.preview")
        preview.setAccessibilityLabel("内容与样式 RAM-only 电子纸预览")
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.setContentHuggingPriority(.required, for: .horizontal)
        preview.setContentCompressionResistancePriority(.required, for: .vertical)
        NSLayoutConstraint.activate([
            preview.widthAnchor.constraint(equalToConstant: 320),
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 3.0 / 4.0),
        ])
        let previewMatte = EPDPreviewMatte(
            identifier: "contentStyle.card.preview",
            accessibilityLabel: "内容与样式电子纸预览",
            preview: preview
        )

        validationField.identifier = NSUserInterfaceItemIdentifier("contentStyle.validation")
        validationField.setAccessibilityIdentifier("contentStyle.validation")
        validationField.textColor = .systemOrange
        validationField.font = .systemFont(ofSize: 11)
        validationField.isHidden = true
        validationField.maximumNumberOfLines = 3
        storageField.identifier = NSUserInterfaceItemIdentifier("contentStyle.storage")
        storageField.setAccessibilityIdentifier("contentStyle.storage")
        storageField.textColor = .secondaryLabelColor
        storageField.font = .systemFont(ofSize: 11)
        storageField.isHidden = true
        storageField.maximumNumberOfLines = 4

        configure(saveButton, title: "保存布局", identifier: "contentStyle.save", action: #selector(save))
        configure(discardButton, title: "放弃更改", identifier: "contentStyle.discard", action: #selector(discard))
        let actions = NSStackView(views: [discardButton, saveButton])
        actions.orientation = .horizontal
        actions.spacing = 10

        let statusSurface = NativeGroupedSurface(
            identifier: "contentStyle.status",
            accessibilityLabel: "内容与样式保存状态",
            rows: [validationField, storageField, actions]
        )
        let content = NSStackView(views: [header, formSurface, previewMatte, statusSurface])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        let preferredContentWidth = content.widthAnchor.constraint(
            equalTo: document.widthAnchor,
            constant: -56
        )
        preferredContentWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 28),
            content.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -28),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            preferredContentWidth,
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
            formSurface.widthAnchor.constraint(equalTo: content.widthAnchor),
            previewMatte.widthAnchor.constraint(equalTo: content.widthAnchor),
            statusSurface.widthAnchor.constraint(equalTo: content.widthAnchor),
            validationField.widthAnchor.constraint(lessThanOrEqualToConstant: 820),
            storageField.widthAnchor.constraint(lessThanOrEqualToConstant: 820),
        ])
        for control in editableControls {
            control.isEnabled = false
        }
        saveButton.isEnabled = false
        discardButton.isEnabled = false
    }

    private func makeForm() -> NativeGroupedSurface {
        let moduleNames = ["title", "plan", "quota", "today", "weekTokens", "cache", "tps", "updated", "status"]
        let moduleRows = stride(from: 0, to: moduleNames.count, by: 3).map { start in
            (start..<min(start + 3, moduleNames.count)).map { index -> NSView in
                let key = moduleNames[index]
                let button = NSButton(checkboxWithTitle: key, target: self, action: #selector(controlChanged))
                let identifier = "contentStyle.module.\(key)"
                button.identifier = NSUserInterfaceItemIdentifier(identifier)
                button.setAccessibilityIdentifier(identifier)
                moduleButtons[key] = button
                return button
            }
        }
        let moduleGrid = NSGridView(views: moduleRows)
        moduleGrid.rowSpacing = 7
        moduleGrid.columnSpacing = 14

        redThresholdStepper.identifier = NSUserInterfaceItemIdentifier("contentStyle.redThreshold.stepper")
        redThresholdStepper.setAccessibilityIdentifier("contentStyle.redThreshold.stepper")
        redThresholdStepper.setAccessibilityLabel("红色阈值，50 到 100，步进 5")
        redThresholdStepper.minValue = 50
        redThresholdStepper.maxValue = 100
        redThresholdStepper.increment = 5
        redThresholdStepper.target = self
        redThresholdStepper.action = #selector(thresholdStepped)
        let thresholdControls = NSStackView(views: [redThreshold, redThresholdStepper])
        thresholdControls.orientation = .horizontal
        thresholdControls.spacing = 8
        for control in editableControls {
            control.target = self
            control.action = #selector(controlChanged)
        }
        redThresholdStepper.action = #selector(thresholdStepped)
        return NativeGroupedSurface(
            title: "样式与模块",
            caption: "更改先保留在 RAM 草稿；保存后才提交一批显示偏好。",
            identifier: "contentStyle.card.form",
            accessibilityLabel: "样式与模块设置",
            rows: [
                Self.formRow(label: "显示样式", content: style),
                Self.formRow(label: "标题（≤24）", content: titleField),
                Self.formRow(label: "模块", content: moduleGrid),
                Self.formRow(label: "配额顺序", content: quotaOrder),
                Self.formRow(label: "TPS 窗口", content: tpsWindow),
                Self.formRow(label: "日期格式", content: dateFormat),
                Self.formRow(label: "界面语言", content: language),
                Self.formRow(label: "红色强调", content: redAccent),
                Self.formRow(label: "红色阈值", content: thresholdControls),
            ]
        )
    }

    private var editableControls: [NSControl] {
        [
            style, titleField, quotaOrder, tpsWindow, dateFormat, language, redAccent,
            redThreshold, redThresholdStepper,
        ]
            + Array(moduleButtons.values)
    }

    private func applyDraftToControls() {
        let draft = state.draft
        style.selectItem(at: DisplayStyle.allCases.firstIndex(of: draft.displayStyle) ?? 1)
        if !isEditing(titleField) {
            titleField.stringValue = draft.title
        }
        quotaOrder.selectItem(at: draft.quotaOrder == .quotaFirst ? 0 : 1)
        tpsWindow.selectItem(withTitle: String(draft.tpsWindowMinutes))
        dateFormat.selectItem(at: draft.dateFormat == .relative ? 0 : 1)
        language.selectItem(
            at: [InterfaceLanguagePreference.system, .english, .simplifiedChinese].firstIndex(of: draft.language) ?? 0
        )
        redAccent.selectItem(at: [RedAccent.off, .threshold, .always].firstIndex(of: draft.redAccent) ?? 1)
        if !isEditing(redThreshold) {
            redThreshold.stringValue = String(draft.redThreshold)
        }
        redThresholdStepper.integerValue = draft.redThreshold
        moduleButtons["title"]?.state = draft.modules.title ? .on : .off
        moduleButtons["plan"]?.state = draft.modules.plan ? .on : .off
        moduleButtons["quota"]?.state = draft.modules.quota ? .on : .off
        moduleButtons["today"]?.state = draft.modules.today ? .on : .off
        moduleButtons["weekTokens"]?.state = draft.modules.weekTokens ? .on : .off
        moduleButtons["cache"]?.state = draft.modules.cache ? .on : .off
        moduleButtons["tps"]?.state = draft.modules.tps ? .on : .off
        moduleButtons["updated"]?.state = draft.modules.updated ? .on : .off
        moduleButtons["status"]?.state = draft.modules.status ? .on : .off
    }

    private func collectDraft() {
        var draft = state.draft
        let styleIndex = max(0, style.indexOfSelectedItem)
        if styleIndex < DisplayStyle.allCases.count {
            draft.displayStyle = DisplayStyle.allCases[styleIndex]
        }
        draft.title = titleField.stringValue
        draft.quotaOrder = quotaOrder.indexOfSelectedItem == 1 ? .activityFirst : .quotaFirst
        draft.tpsWindowMinutes = Int(tpsWindow.titleOfSelectedItem ?? "") ?? Int.min
        draft.dateFormat = dateFormat.indexOfSelectedItem == 1 ? .absolute : .relative
        let languages: [InterfaceLanguagePreference] = [.system, .english, .simplifiedChinese]
        if languages.indices.contains(language.indexOfSelectedItem) {
            draft.language = languages[language.indexOfSelectedItem]
        }
        let accents: [RedAccent] = [.off, .threshold, .always]
        if accents.indices.contains(redAccent.indexOfSelectedItem) {
            draft.redAccent = accents[redAccent.indexOfSelectedItem]
        }
        draft.redThreshold = Int(redThreshold.stringValue) ?? Int.min
        draft.modules.title = moduleButtons["title"]?.state == .on
        draft.modules.plan = moduleButtons["plan"]?.state == .on
        draft.modules.quota = moduleButtons["quota"]?.state == .on
        draft.modules.today = moduleButtons["today"]?.state == .on
        draft.modules.weekTokens = moduleButtons["weekTokens"]?.state == .on
        draft.modules.cache = moduleButtons["cache"]?.state == .on
        draft.modules.tps = moduleButtons["tps"]?.state == .on
        draft.modules.updated = moduleButtons["updated"]?.state == .on
        draft.modules.status = moduleButtons["status"]?.state == .on
        state.replaceDraft(draft)
    }

    private func render() {
        for control in editableControls {
            control.isEnabled = state.canEdit && !isAwaitingExternalReset
        }
        saveButton.isEnabled = state.canSave && externalPreferenceGate
        discardButton.isEnabled = !state.isAwaitingSaveAcknowledgement && (state.isDirty || !state.isWritable)
        if let classification = state.storageClassification,
           let text = StorageStatusCopy.bilingual(for: classification) {
            storageField.stringValue = text
            storageField.isHidden = false
        } else if !state.isWritable {
            storageField.stringValue = "Preferences are read-only.\n\n偏好设置当前只读。"
            storageField.isHidden = false
        } else {
            storageField.stringValue = ""
            storageField.isHidden = true
        }
        guard var input = snapshot?.previewInput else {
            preview.image = nil
            preview.setAccessibilityLabel("预览不可用")
            return
        }
        guard let preferences = try? state.draft.validated() else {
            preview.image = nil
            preview.setAccessibilityLabel("草稿无效")
            return
        }
        input.preferences = preferences
        preview.image = EPDPreviewRenderer.image(for: input)
        preview.setAccessibilityLabel(EPDPreviewRenderer.accessibilityLabel(for: input))
    }

    @objc private func controlChanged() {
        collectDraft()
        if let value = Int(redThreshold.stringValue), DisplayPreferences.redThresholdRange.contains(value) {
            redThresholdStepper.integerValue = value
        }
        validationField.isHidden = true
        render()
    }

    @objc private func thresholdStepped() {
        redThreshold.stringValue = String(redThresholdStepper.integerValue)
        controlChanged()
    }

    @objc private func save() {
        collectDraft()
        guard state.canSave, externalPreferenceGate else { return }
        do {
            let preferences = try state.validatedForSave()
            let accepted: DisplayPreferences
            if let requestPreferencesSave {
                guard let candidate = requestPreferencesSave(preferences) else {
                    render()
                    return
                }
                accepted = candidate
            } else {
                accepted = preferences
            }
            state.beginSave(accepted)
            validationField.isHidden = true
            if requestPreferencesSave == nil {
                submit?(.savePreferences(preferences))
            }
            render()
        } catch {
            validationField.stringValue = Self.validationCopy
            validationField.isHidden = false
            render()
        }
    }

    @objc private func discard() {
        state.discard()
        applyDraftToControls()
        validationField.isHidden = true
        render()
    }

    private func configure(_ button: NSButton, title: String, identifier: String, action: Selector) {
        button.title = title
        button.target = self
        button.action = action
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(title)
        button.bezelStyle = .rounded
    }

    private func isEditing(_ field: NSTextField) -> Bool {
        guard let window = rootView.window else { return false }
        return window.firstResponder === window.fieldEditor(false, for: field)
    }

    private static func popUp(
        identifier: String,
        accessibilityLabel: String,
        items: [String]
    ) -> NSPopUpButton {
        let button = NSPopUpButton()
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(accessibilityLabel)
        button.addItems(withTitles: items)
        return button
    }

    private static func textField(identifier: String, accessibilityLabel: String) -> NSTextField {
        let field = NSTextField()
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(accessibilityLabel)
        return field
    }

    private static func formRow(label title: String, content: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.widthAnchor.constraint(equalToConstant: 112).isActive = true
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, content])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 7, left: 0, bottom: 7, right: 0)
        return row
    }

    private static let validationCopy = """
    Validation failed: TPS window must be 3, 15, or 60; red threshold must be 50–100 in steps of 5.

    验证失败：TPS 窗口必须为 3、15 或 60；红色阈值必须在 50–100 且步进 5。
    """
}

private final class EPDPreviewMatte: NSView {
    init(identifier: String, accessibilityLabel: String, preview: NSImageView) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier(identifier)
        setAccessibilityLabel(accessibilityLabel)

        let title = NSTextField(labelWithString: "电子纸预览")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let hardware = NSTextField(labelWithString: "4.2 英寸 · 400×300 · UC8176 BWR")
        hardware.font = .systemFont(ofSize: 11)
        hardware.textColor = .secondaryLabelColor
        let notice = NSTextField(wrappingLabelWithString: "RAM-only：调整草稿时即时更新，不发送设备写入。")
        notice.font = .systemFont(ofSize: 11)
        notice.textColor = .secondaryLabelColor

        let previewHolder = NSView()
        previewHolder.translatesAutoresizingMaskIntoConstraints = false
        previewHolder.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.centerXAnchor.constraint(equalTo: previewHolder.centerXAnchor),
            preview.topAnchor.constraint(equalTo: previewHolder.topAnchor),
            preview.bottomAnchor.constraint(equalTo: previewHolder.bottomAnchor),
        ])

        let content = NSStackView(views: [title, hardware, previewHolder, notice])
        content.orientation = .vertical
        content.alignment = .width
        content.spacing = 7
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
        layer?.borderWidth = 1
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
    }
}
