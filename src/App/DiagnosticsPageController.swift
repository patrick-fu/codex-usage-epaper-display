import AppKit

@MainActor
final class DiagnosticsPageController: NSObject {
    let rootView = NSView()
    var submitIntent: ((DisplayDiagnosticsIntent) -> Void)?

    private let headline = NSTextField(labelWithString: "显示器诊断")
    private let lede = NSTextField(wrappingLabelWithString: "")
    private let log = NSTextView()
    private let inspection = NSStackView()
    private let msbLeft = NSSegmentedControl()
    private let blackPolarity = NSSegmentedControl()
    private let redPolarity = NSSegmentedControl()
    private let primary = NSButton()
    private let cancel = NSButton()

    private var state: DisplayDiagnosticsState = .intro(.unavailable(.notReady))
    private var reviewContext: ReviewContext?

    private struct ReviewContext: Equatable {
        var runID: DisplayDiagnosticsRunID
        var mode: DisplayDiagnosticsInspectionMode
    }

    override init() {
        super.init()
        build()
        apply(.intro(.unavailable(.notReady)))
    }

    func apply(_ state: DisplayDiagnosticsState) {
        self.state = state
        let projection = DiagnosticsPageProjection(state: state)
        headline.stringValue = projection.headline
        headline.textColor = projection.headlineColor
        headline.setAccessibilityLabel(projection.headline)
        lede.stringValue = projection.lede
        lede.setAccessibilityLabel(projection.lede)
        log.string = projection.log
        log.setAccessibilityLabel("诊断日志：\(projection.log.replacingOccurrences(of: "\n", with: "；"))")

        let nextReview = projection.reviewContext.map {
            ReviewContext(runID: $0.runID, mode: $0.mode)
        }
        if nextReview != reviewContext {
            clearInspectionSelections()
        }
        reviewContext = nextReview
        inspection.isHidden = nextReview == nil

        primary.title = projection.primaryTitle
        primary.isEnabled = projection.primaryEnabled
        primary.setAccessibilityLabel(projection.primaryTitle)
        primary.setAccessibilityHelp(projection.primaryHelp)
        cancel.isHidden = !projection.showsCancel
        cancel.isEnabled = projection.showsCancel
        renderInspectionCompletion()
    }

    private func build() {
        rootView.identifier = NSUserInterfaceItemIdentifier("section.diagnostics")
        rootView.setAccessibilityIdentifier("section.diagnostics")
        rootView.setAccessibilityLabel("显示器诊断页面")

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("diagnostics.scroll")
        scroll.setAccessibilityIdentifier("diagnostics.scroll")
        scroll.setAccessibilityLabel("显示器诊断内容")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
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

        let sectionTitle = NSTextField(labelWithString: "显示器诊断")
        configureLabel(
            sectionTitle,
            identifier: "section.diagnostics.title",
            accessibilityLabel: "显示器诊断"
        )
        sectionTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        sectionTitle.textColor = .secondaryLabelColor

        configureLabel(
            headline,
            identifier: "diagnostics.headline",
            accessibilityLabel: "诊断状态"
        )
        headline.font = .systemFont(ofSize: 30, weight: .semibold)

        configureLabel(
            lede,
            identifier: "diagnostics.lede",
            accessibilityLabel: "诊断说明"
        )
        lede.font = .systemFont(ofSize: 14)
        lede.textColor = .secondaryLabelColor
        lede.maximumNumberOfLines = 0

        let heading = NSStackView(views: [sectionTitle, headline, lede])
        heading.orientation = .vertical
        heading.alignment = .leading
        heading.spacing = 8

        let scopeCard = DiagnosticsPageCard()
        scopeCard.identifier = NSUserInterfaceItemIdentifier("diagnostics.card.scope")
        scopeCard.setAccessibilityIdentifier("diagnostics.card.scope")
        scopeCard.setAccessibilityLabel("设备与测试范围")
        let scopeTitle = cardTitle("设备与测试范围")
        let device = fact(
            title: "设备",
            value: "EPD-nRF5 · 4.2 英寸 · 400×300 · UC8176 BWR",
            identifier: "diagnostics.fact.device"
        )
        let scope = fact(
            title: "范围",
            value: "RAW 原始平面 · RLE advertised · 连接恢复",
            identifier: "diagnostics.fact.scope"
        )
        embed([scopeTitle, device, scope], in: scopeCard)

        let evidenceCard = DiagnosticsPageCard()
        evidenceCard.identifier = NSUserInterfaceItemIdentifier("diagnostics.card.evidence")
        evidenceCard.setAccessibilityIdentifier("diagnostics.card.evidence")
        evidenceCard.setAccessibilityLabel("安全与证据边界")
        let evidenceTitle = cardTitle("安全与证据边界")
        let safety = fact(
            title: "写入边界",
            value: "不会更改 firmware、FDS 或 wakeup",
            identifier: "diagnostics.fact.safety"
        )
        let evidence = fact(
            title: "证据",
            value: "只记录结果，不保留内容",
            identifier: "diagnostics.fact.evidence"
        )
        embed([evidenceTitle, safety, evidence], in: evidenceCard)

        let facts = NSStackView(views: [scopeCard, evidenceCard])
        facts.orientation = .horizontal
        facts.alignment = .top
        facts.distribution = .fillEqually
        facts.spacing = 18
        scopeCard.heightAnchor.constraint(equalTo: evidenceCard.heightAnchor).isActive = true

        let logTitle = NSTextField(labelWithString: "运行日志")
        logTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        logTitle.textColor = .secondaryLabelColor
        log.identifier = NSUserInterfaceItemIdentifier("diagnostics.log")
        log.setAccessibilityIdentifier("diagnostics.log")
        log.isEditable = false
        log.isSelectable = false
        log.isRichText = false
        log.drawsBackground = true
        log.backgroundColor = NSColor(calibratedWhite: 0.075, alpha: 1)
        log.textColor = NSColor(calibratedWhite: 0.9, alpha: 1)
        log.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        log.textContainerInset = NSSize(width: 16, height: 14)
        log.wantsLayer = true
        log.layer?.cornerRadius = 10
        log.translatesAutoresizingMaskIntoConstraints = false
        log.heightAnchor.constraint(equalToConstant: 128).isActive = true
        let logStack = NSStackView(views: [logTitle, log])
        logStack.orientation = .vertical
        logStack.alignment = .leading
        logStack.spacing = 8
        log.widthAnchor.constraint(equalTo: logStack.widthAnchor).isActive = true

        configureInspection()
        configureButton(
            primary,
            title: "开始诊断",
            identifier: "diagnostics.action.primary",
            action: #selector(performPrimary)
        )
        primary.keyEquivalent = "\r"
        configureButton(
            cancel,
            title: "取消诊断",
            identifier: "diagnostics.action.cancel",
            action: #selector(cancelDiagnostics)
        )
        cancel.setAccessibilityHelp("取消当前诊断，并等待运行时发布新的诊断状态。")
        let actions = NSStackView(views: [primary, cancel])
        actions.orientation = .horizontal
        actions.spacing = 10

        let content = NSStackView(views: [heading, facts, logStack, inspection, actions])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 20
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 32),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -32),
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 26),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -26),
            heading.widthAnchor.constraint(equalTo: content.widthAnchor),
            facts.widthAnchor.constraint(equalTo: content.widthAnchor),
            logStack.widthAnchor.constraint(equalTo: content.widthAnchor),
            inspection.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
    }

    private func configureInspection() {
        inspection.identifier = NSUserInterfaceItemIdentifier("diagnostics.inspection")
        inspection.setAccessibilityIdentifier("diagnostics.inspection")
        inspection.setAccessibilityLabel("目视检查")
        inspection.orientation = .vertical
        inspection.alignment = .leading
        inspection.spacing = 10

        let title = NSTextField(labelWithString: "逐项目视确认")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let note = NSTextField(wrappingLabelWithString: "每项都必须明确选择“通过”或“失败”，完成后才能提交。")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 12)
        inspection.addArrangedSubview(title)
        inspection.addArrangedSubview(note)
        let msbRow = inspectionRow(
            title: "MSB-left",
            control: msbLeft,
            identifier: "diagnostics.inspection.msbLeft",
            accessibilityLabel: "MSB-left 目视检查"
        )
        let blackRow = inspectionRow(
            title: "黑极性 · 1=white / 0=black",
            control: blackPolarity,
            identifier: "diagnostics.inspection.blackPolarity",
            accessibilityLabel: "黑极性目视检查"
        )
        let redRow = inspectionRow(
            title: "红极性 · 0=red / 1=not-red",
            control: redPolarity,
            identifier: "diagnostics.inspection.redPolarity",
            accessibilityLabel: "红极性目视检查"
        )
        for row in [msbRow, blackRow, redRow] {
            inspection.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: inspection.widthAnchor).isActive = true
        }
    }

    private func inspectionRow(
        title: String,
        control: NSSegmentedControl,
        identifier: String,
        accessibilityLabel: String
    ) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.segmentCount = 2
        control.setLabel("通过", forSegment: 0)
        control.setLabel("失败", forSegment: 1)
        control.trackingMode = .selectOne
        control.selectedSegment = -1
        control.target = self
        control.action = #selector(inspectionChanged)
        control.identifier = NSUserInterfaceItemIdentifier(identifier)
        control.setAccessibilityIdentifier(identifier)
        control.setAccessibilityLabel(accessibilityLabel)
        control.setAccessibilityHelp("必须明确选择通过或失败；没有默认选择。")
        control.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 16
        return row
    }

    private func fact(title: String, value: String, identifier: String) -> NSView {
        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 11, weight: .semibold)
        titleField.textColor = .secondaryLabelColor
        let valueField = NSTextField(wrappingLabelWithString: value)
        configureLabel(
            valueField,
            identifier: identifier,
            accessibilityLabel: "\(title)：\(value)"
        )
        valueField.font = .systemFont(ofSize: 13, weight: .medium)
        valueField.maximumNumberOfLines = 0
        let stack = NSStackView(views: [titleField, valueField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        return stack
    }

    private func cardTitle(_ title: String) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: 15, weight: .semibold)
        return field
    }

    private func embed(_ views: [NSView], in card: NSView) {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
        ])
    }

    private func configureLabel(
        _ field: NSTextField,
        identifier: String,
        accessibilityLabel: String
    ) {
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(accessibilityLabel)
    }

    private func configureButton(
        _ button: NSButton,
        title: String,
        identifier: String,
        action: Selector
    ) {
        button.title = title
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(title)
    }

    private func clearInspectionSelections() {
        [msbLeft, blackPolarity, redPolarity].forEach { $0.selectedSegment = -1 }
    }

    private func renderInspectionCompletion() {
        guard reviewContext != nil else { return }
        primary.isEnabled = [msbLeft, blackPolarity, redPolarity]
            .allSatisfy { $0.selectedSegment >= 0 }
    }

    @objc private func inspectionChanged() {
        renderInspectionCompletion()
    }

    @objc private func performPrimary() {
        guard primary.isEnabled else { return }
        switch state {
        case .intro:
            submitIntent?(.start)
        case .rawReview(let run):
            submitInspection(runID: run.runID, mode: .raw)
        case .rleReview(.inspectionRequired(let run)):
            submitInspection(runID: run.runID, mode: .rle)
        case .rleReview(.unsupported(let run)):
            submitIntent?(.continueAfterUnsupportedRLE(runID: run.runID))
        case .pass, .fail:
            submitIntent?(.dismiss)
        case .rawRunning, .rleRunning, .recoveryRunning:
            break
        }
    }

    private func submitInspection(
        runID: DisplayDiagnosticsRunID,
        mode: DisplayDiagnosticsInspectionMode
    ) {
        guard reviewContext == ReviewContext(runID: runID, mode: mode),
              let msbLeft = inspectionValue(msbLeft),
              let blackPolarity = inspectionValue(blackPolarity),
              let redPolarity = inspectionValue(redPolarity) else {
            return
        }
        submitIntent?(.submitInspection(DisplayDiagnosticsInspection(
            runID: runID,
            mode: mode,
            msbLeft: msbLeft,
            blackPolarity: blackPolarity,
            redPolarity: redPolarity
        )))
    }

    private func inspectionValue(_ control: NSSegmentedControl) -> Bool? {
        switch control.selectedSegment {
        case 0: true
        case 1: false
        default: nil
        }
    }

    @objc private func cancelDiagnostics() {
        guard cancel.isEnabled, let runID = state.runID else { return }
        submitIntent?(.cancel(runID: runID))
    }
}

private struct DiagnosticsPageProjection {
    struct Review {
        var runID: DisplayDiagnosticsRunID
        var mode: DisplayDiagnosticsInspectionMode
    }

    var headline: String
    var lede: String
    var log: String
    var headlineColor: NSColor
    var primaryTitle: String
    var primaryEnabled: Bool
    var primaryHelp: String
    var showsCancel: Bool
    var reviewContext: Review?

    init(state: DisplayDiagnosticsState) {
        lede = "不会更改固件、FDS 或唤醒引脚；只测试画面与连接恢复。"
        headlineColor = .labelColor
        primaryEnabled = true
        showsCancel = false
        reviewContext = nil

        switch state {
        case .intro(let readiness):
            headline = "显示器诊断"
            primaryTitle = "开始诊断"
            switch readiness {
            case .ready:
                log = "等待开始。\n只记录分类结果，不保留画面或传输内容。"
                primaryHelp = "开始 RAW、RLE advertised 与连接恢复诊断。"
            case .unavailable(let reason):
                let reasonText = Self.unavailableReasonText(reason)
                log = "当前不能开始诊断。\n\(reasonText)"
                headlineColor = .systemOrange
                primaryEnabled = false
                primaryHelp = reasonText
            }

        case .rawRunning:
            headline = "原始平面测试运行中"
            log = "RAW 原始平面测试\n黑平面 → 红平面 → 0x05\n完成写入后等待 15 秒无传输错误观察窗口结束；这不代表设备或像素确认。"
            primaryTitle = "测试进行中"
            primaryEnabled = false
            primaryHelp = "RAW 原始平面测试正在运行。"
            showsCancel = true

        case .rawReview(let run):
            headline = "目视原始平面"
            log = "RAW 传输完成。\n请逐项确认测试图：MSB-left、黑极性、红极性。"
            primaryTitle = "提交目视检查"
            primaryEnabled = false
            primaryHelp = "三项目视检查都有明确选择后提交。"
            showsCancel = true
            reviewContext = Review(runID: run.runID, mode: .raw)

        case .rleRunning:
            headline = "RLE 测试运行中"
            log = "RLE 已 advertised。\n压缩黑平面 → 压缩红平面 → 0x05\n完成写入后等待 15 秒无传输错误观察窗口结束；这不代表设备或像素确认。"
            primaryTitle = "测试进行中"
            primaryEnabled = false
            primaryHelp = "RLE 测试正在运行。"
            showsCancel = true

        case .rleReview(.inspectionRequired(let run)):
            headline = "目视 RLE"
            log = "RLE 传输完成。\n请逐项确认测试图：MSB-left、黑极性、红极性。"
            primaryTitle = "提交目视检查"
            primaryEnabled = false
            primaryHelp = "三项目视检查都有明确选择后提交。"
            showsCancel = true
            reviewContext = Review(runID: run.runID, mode: .rle)

        case .rleReview(.unsupported):
            headline = "目视 RLE"
            log = "RLE 未 advertised，当前设备不支持 RLE。\n未写入 RLE 平面，无需目视确认。"
            primaryTitle = "继续连接恢复测试"
            primaryHelp = "不写入 RLE，继续连接恢复测试。"
            showsCancel = true

        case .recoveryRunning(_, phase: .recovering):
            headline = "连接恢复测试运行中"
            log = "已主动断开诊断连接。\n正在重新发现、订阅、读取配置并执行 INIT…"
            primaryTitle = "测试进行中"
            primaryEnabled = false
            primaryHelp = "连接恢复测试正在运行。"
            showsCancel = true

        case .recoveryRunning(_, phase: .postRecoveryRaw):
            headline = "连接恢复测试运行中"
            log = "连接已完整恢复。\n恢复后 RAW 黑平面 → 红平面 → 0x05\n完成写入后等待 15 秒无传输错误观察窗口结束；这不代表设备或像素确认。"
            primaryTitle = "测试进行中"
            primaryEnabled = false
            primaryHelp = "恢复后的 RAW 验证正在运行。"
            showsCancel = true

        case .pass:
            headline = "诊断通过"
            log = "Result: pass\nEvidence: result only"
            headlineColor = .systemGreen
            primaryTitle = "回到开头"
            primaryHelp = "关闭本次诊断结果并回到开头。"

        case .fail(let failure, _):
            headline = "诊断失败"
            log = "Result: fail\nFailure: \(Self.failureText(failure))\nEvidence: result only"
            headlineColor = .systemRed
            primaryTitle = "回到开头"
            primaryHelp = "关闭本次诊断结果并回到开头。"
        }
    }

    private static func failureText(_ failure: DisplayDiagnosticsFailure) -> String {
        switch failure {
        case .rleNotBeneficial:
            return "RLE 最终 wire 不比 RAW 短，因此未发送；不满足诊断要求"
        case .transport(let operation, let classification):
            return "\(operationText(operation)) · \(classification.menuText(language: .simplifiedChinese))"
        case .inspection(let mode, let failedChecks):
            let checks = failedChecks.map(checkText).joined(separator: "、")
            return "\(mode == .raw ? "RAW" : "RLE") 目视检查未通过 · \(checks)"
        }
    }

    private static func unavailableReasonText(_ reason: DisplayDiagnosticsUnavailableReason) -> String {
        switch reason {
        case .notBound: "未绑定显示器"
        case .notReady: "显示器尚未 Ready"
        case .busy: "显示器正忙"
        case .sleeping: "系统正在睡眠或唤醒"
        case .recoveringAfterCancellation: "正在完成取消后的连接恢复"
        case .ble(let classification): classification.menuText(language: .simplifiedChinese)
        }
    }

    private static func operationText(_ operation: DisplayDiagnosticsOperation) -> String {
        switch operation {
        case .raw: "RAW 传输"
        case .rle: "RLE 传输"
        case .recovery: "连接恢复"
        case .postRecoveryRaw: "恢复后 RAW 传输"
        }
    }

    private static func checkText(_ check: DisplayDiagnosticsInspectionCheck) -> String {
        switch check {
        case .msbLeft: "MSB-left"
        case .blackPolarity: "黑极性"
        case .redPolarity: "红极性"
        }
    }
}

@MainActor
private final class DiagnosticsPageCard: NSView {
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
