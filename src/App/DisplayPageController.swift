import AppKit

@MainActor
final class DisplayPageController: NSObject {
    let rootView = NSView()
    var submit: ((RuntimeCommand) -> Void)?
    var openBluetoothSettings: (() -> Void)?
    var showDiagnostics: (() -> Void)?

    private let confirmations: ConfirmationPrompting
    private let headline = NSTextField(labelWithString: "正在载入显示器状态…")
    private let status = NSTextField(wrappingLabelWithString: "正在载入显示器状态…")
    private let boundNameFact = NSTextField(labelWithString: "Bound Display: —")
    private let deviceFact = NSTextField(wrappingLabelWithString: "—")
    private let panelTrustFact = NSTextField(labelWithString: "Panel Trust —")
    private let preview = NSImageView()
    private let primary = NSButton()
    private let findAlias = NSButton()
    private let unbind = NSButton()
    private let wakeup = NSButton()
    private let diagnostics = NSButton()
    private let candidates = NSStackView()
    private var snapshot: RuntimeSnapshot?
    private var attemptedCandidateIdentifier: UUID?
    private var observedActiveAttempt = false
    private var attemptedBaselineLink: BLELinkState?
    private var attemptedBaselineClassification: BLEClassification?
    private var incompatibleCandidateIdentifiers: Set<UUID> = []
    private var candidateIdentifiers: [String: UUID] = [:]
    // Unbind and bind-candidate operations have independent acknowledgement
    // lifetimes. A bind attempt must not inherit the unbind lock semantics.
    private var unbindActionsLocked = false
    private var candidateBindActionsLocked = false

    private var actionsLocked: Bool {
        unbindActionsLocked || candidateBindActionsLocked
    }

    init(confirmations: ConfirmationPrompting) {
        self.confirmations = confirmations
        super.init()
        build()
    }

    func apply(_ snapshot: RuntimeSnapshot) {
        if unbindActionsLocked, snapshot.binding == .unbound {
            unbindActionsLocked = false
        }
        // A candidate click is serialized until an explicit success or a
        // meaningful terminal acknowledgement for this attempt.
        if candidateBindActionsLocked {
            if snapshot.binding == .bound {
                // A bound snapshot is an explicit success acknowledgement.
                candidateBindActionsLocked = false
                attemptedCandidateIdentifier = nil
                observedActiveAttempt = false
                attemptedBaselineLink = nil
                attemptedBaselineClassification = nil
            } else if snapshot.binding == .unbound,
                      !DisplayPageProjection.isConnecting(snapshot.bleLink),
                      observedActiveAttempt {
                // Only an observed active link followed by a terminal
                // unbound state completes this bind attempt. A stale terminal
                // snapshot must not unlock a pending candidate click.
                candidateBindActionsLocked = false
            } else if snapshot.binding == .unbound,
                      !DisplayPageProjection.isConnecting(snapshot.bleLink),
                      isImmediateFailureAcknowledgement(snapshot) {
                candidateBindActionsLocked = false
                attemptedCandidateIdentifier = nil
                observedActiveAttempt = false
                attemptedBaselineLink = nil
                attemptedBaselineClassification = nil
            }
        }
        self.snapshot = snapshot
        let projection = DisplayPageProjection(snapshot: snapshot)
        headline.stringValue = projection.headline
        status.stringValue = projection.status
        status.textColor = projection.isAttention ? .systemOrange : .secondaryLabelColor
        boundNameFact.stringValue = projection.boundNameFact
        deviceFact.stringValue = projection.deviceFact
        panelTrustFact.stringValue = projection.panelTrustFact

        primary.title = projection.primaryTitle
        primary.isHidden = !projection.showsPrimary
        primary.isEnabled = projection.primaryEnabled
        primary.tag = projection.primaryRoute.rawValue
        primary.setAccessibilityLabel(projection.primaryTitle)
        findAlias.isEnabled = projection.primaryRoute == .findAndBind && projection.primaryEnabled
        unbind.isHidden = !projection.showsUnbind
        unbind.isEnabled = projection.showsUnbind
        wakeup.isHidden = !projection.showsWakeup
        wakeup.isEnabled = projection.showsWakeup
        diagnostics.isHidden = !projection.showsDiagnostics
        diagnostics.isEnabled = projection.showsDiagnostics

        if let input = snapshot.previewInput {
            preview.image = EPDPreviewRenderer.image(for: input)
            preview.setAccessibilityLabel(EPDPreviewRenderer.accessibilityLabel(for: input))
        } else {
            preview.image = nil
            preview.setAccessibilityLabel("预览不可用")
        }
        updateCandidates(snapshot)
        if actionsLocked {
            lockActionsUntilNextSnapshot()
        }
    }

    private func build() {
        rootView.identifier = NSUserInterfaceItemIdentifier("display.regular")
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("display.scroll")
        scroll.setAccessibilityIdentifier("display.scroll")
        scroll.setAccessibilityLabel("显示器页面内容")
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
        let title = NSTextField(labelWithString: "显示器")
        title.identifier = NSUserInterfaceItemIdentifier("section.display.title")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .secondaryLabelColor

        headline.identifier = NSUserInterfaceItemIdentifier("display.headline")
        headline.setAccessibilityIdentifier("display.headline")
        headline.font = .systemFont(ofSize: 28, weight: .semibold)

        status.identifier = NSUserInterfaceItemIdentifier("display.scan.status")
        status.setAccessibilityIdentifier("display.scan.status")
        status.setAccessibilityLabel("显示器状态")

        let factsCard = DisplayPageCard()
        factsCard.identifier = NSUserInterfaceItemIdentifier("display.card.facts")
        let factsTitle = NSTextField(labelWithString: "Bound Display")
        factsTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        boundNameFact.identifier = NSUserInterfaceItemIdentifier("display.fact.boundName")
        boundNameFact.setAccessibilityIdentifier("display.fact.boundName")
        deviceFact.identifier = NSUserInterfaceItemIdentifier("display.fact.device")
        deviceFact.setAccessibilityIdentifier("display.fact.device")
        panelTrustFact.identifier = NSUserInterfaceItemIdentifier("display.fact.panelTrust")
        panelTrustFact.setAccessibilityIdentifier("display.fact.panelTrust")
        panelTrustFact.textColor = .secondaryLabelColor
        let facts = NSStackView(views: [factsTitle, boundNameFact, deviceFact, panelTrustFact])
        facts.orientation = .vertical
        facts.alignment = .leading
        facts.spacing = 10
        facts.translatesAutoresizingMaskIntoConstraints = false
        factsCard.addSubview(facts)
        NSLayoutConstraint.activate([
            facts.leadingAnchor.constraint(equalTo: factsCard.leadingAnchor, constant: 18),
            facts.trailingAnchor.constraint(lessThanOrEqualTo: factsCard.trailingAnchor, constant: -18),
            facts.topAnchor.constraint(equalTo: factsCard.topAnchor, constant: 16),
            facts.bottomAnchor.constraint(equalTo: factsCard.bottomAnchor, constant: -16),
        ])

        let previewCard = DisplayPageCard()
        previewCard.identifier = NSUserInterfaceItemIdentifier("display.card.preview")
        let previewTitle = NSTextField(labelWithString: "EPD RAM-only preview")
        previewTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        let previewHardware = NSTextField(labelWithString: "4.2 英寸 · 400×300 · UC8176 BWR")
        previewHardware.textColor = .secondaryLabelColor
        previewHardware.font = .systemFont(ofSize: 11)
        preview.identifier = NSUserInterfaceItemIdentifier("display.epd.preview")
        preview.setAccessibilityIdentifier("display.epd.preview")
        preview.setAccessibilityLabel("预览不可用")
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.translatesAutoresizingMaskIntoConstraints = false
        let notice = NSTextField(wrappingLabelWithString: "预览仅代表 RAM 中的组合结果，不等于像素确认。")
        notice.identifier = NSUserInterfaceItemIdentifier("display.notice.ramOnly")
        notice.setAccessibilityIdentifier("display.notice.ramOnly")
        notice.textColor = .secondaryLabelColor
        notice.font = .systemFont(ofSize: 11)
        let previewStack = NSStackView(views: [previewTitle, previewHardware, preview, notice])
        previewStack.orientation = .vertical
        previewStack.alignment = .leading
        previewStack.spacing = 7
        previewStack.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(previewStack)
        NSLayoutConstraint.activate([
            previewStack.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 16),
            previewStack.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -16),
            previewStack.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 14),
            previewStack.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -14),
            preview.widthAnchor.constraint(equalToConstant: 320),
            preview.heightAnchor.constraint(equalToConstant: 240),
        ])

        configure(primary, title: "", identifier: "display.action.primary", action: #selector(performPrimary))
        primary.title = "正在载入…"
        primary.isEnabled = false
        configure(findAlias, title: "Find and Bind", identifier: "display.action.findAndBind", action: #selector(findAndBind))
        findAlias.isHidden = true
        findAlias.isEnabled = false
        configure(unbind, title: "Unbind…", identifier: "display.action.unbind", action: #selector(unbindDisplay))
        configure(wakeup, title: "配置唤醒引脚…", identifier: "display.action.wakeup", action: #selector(configureWakeupPin))
        configure(diagnostics, title: "显示器诊断", identifier: "display.action.diagnostics", action: #selector(openDiagnostics))
        unbind.isHidden = true
        wakeup.isHidden = true
        diagnostics.isHidden = true
        let actions = NSStackView(views: [primary, unbind, wakeup, diagnostics, findAlias])
        actions.orientation = .horizontal
        actions.spacing = 10

        candidates.identifier = NSUserInterfaceItemIdentifier("display.candidates")
        candidates.setAccessibilityIdentifier("display.candidates")
        candidates.setAccessibilityLabel("可绑定显示器")
        candidates.orientation = .vertical
        candidates.alignment = .leading
        candidates.spacing = 8

        let top = NSStackView(views: [title, headline, status])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 8
        let columns = NSStackView(views: [factsCard, previewCard])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.distribution = .fill
        columns.spacing = 18
        factsCard.widthAnchor.constraint(greaterThanOrEqualToConstant: 330).isActive = true

        let content = NSStackView(views: [top, columns, candidates, actions])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 18
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 32),
            content.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -32),
            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 26),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
            columns.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),
        ])
    }

    private func updateCandidates(_ snapshot: RuntimeSnapshot) {
        if DisplayPageProjection.isConnecting(snapshot.bleLink) {
            observedActiveAttempt = true
        }
        if observedActiveAttempt, snapshot.bleLink == .unbound {
            if snapshot.lastBLEClassification == .firmwareIncompatible,
               let attemptedCandidateIdentifier {
                incompatibleCandidateIdentifiers.insert(attemptedCandidateIdentifier)
            }
            observedActiveAttempt = false
            attemptedCandidateIdentifier = nil
            attemptedBaselineLink = nil
            attemptedBaselineClassification = nil
        }
        for child in candidates.arrangedSubviews {
            candidates.removeArrangedSubview(child)
            child.removeFromSuperview()
        }
        candidateIdentifiers.removeAll()
        let connecting = DisplayPageProjection.isConnecting(snapshot.bleLink)
        var duplicateCounts: [String: Int] = [:]
        for candidate in snapshot.bindCandidates {
            let name = ProductState.sanitizedDisplayName(candidate.advertisedName) ?? "未命名显示器"
            let titleName = Self.truncatedCandidateName(name)
            let button = NSButton(
                title: "\(titleName) · RSSI \(candidate.rssi) · \(candidate.shortIdentifier)",
                target: self,
                action: #selector(bindCandidate(_:))
            )
            let base = candidate.shortIdentifier.lowercased()
            let count = duplicateCounts[base, default: 0]
            duplicateCounts[base] = count + 1
            let suffix = count == 0 ? base : "\(base)-\(count + 1)"
            let identifier = "display.candidate.\(suffix)"
            candidateIdentifiers[identifier] = candidate.identifier
            button.identifier = NSUserInterfaceItemIdentifier(identifier)
            button.setAccessibilityIdentifier(identifier)
            button.setAccessibilityLabel("绑定 \(name)，RSSI \(candidate.rssi)，标识 \(candidate.shortIdentifier)")
            button.bezelStyle = .rounded
            if let cell = button.cell as? NSButtonCell {
                cell.lineBreakMode = .byTruncatingTail
                cell.usesSingleLineMode = true
            }
            button.toolTip = "\(name) · RSSI \(candidate.rssi) · \(candidate.shortIdentifier)"
            button.widthAnchor.constraint(equalToConstant: 480).isActive = true
            button.isEnabled = snapshot.binding == .unbound
                && !connecting
                && !incompatibleCandidateIdentifiers.contains(candidate.identifier)
            candidates.addArrangedSubview(button)
        }
        candidates.isHidden = snapshot.binding == .bound || snapshot.bindCandidates.isEmpty
    }

    private static func truncatedCandidateName(_ name: String) -> String {
        let maximumCharacters = 32
        guard name.count > maximumCharacters else { return name }
        return "\(name.prefix(maximumCharacters - 1))…"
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

    @objc private func performPrimary() {
        guard !actionsLocked,
              let route = DisplayPrimaryRoute(rawValue: primary.tag) else { return }
        switch route {
        case .none:
            return
        case .findAndBind:
            findAndBind()
        case .refresh:
            submit?(.refreshNow)
        case .bluetoothSettings:
            openBluetoothSettings?()
        case .diagnostics:
            showDiagnostics?()
        }
    }

    @objc private func findAndBind() {
        guard !actionsLocked else { return }
        submit?(.findAndBindDisplay)
    }

    @objc private func bindCandidate(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let identifier = candidateIdentifiers[raw],
              sender.isEnabled,
              !actionsLocked else { return }
        attemptedCandidateIdentifier = identifier
        observedActiveAttempt = false
        attemptedBaselineLink = snapshot?.bleLink
        attemptedBaselineClassification = snapshot?.lastBLEClassification
        candidateBindActionsLocked = true
        lockActionsUntilNextSnapshot()
        submit?(.bindDisplay(identifier))
    }

    @objc private func unbindDisplay() {
        guard !actionsLocked,
              confirmations.confirmUnbindDisplay() else { return }
        unbindActionsLocked = true
        lockActionsUntilNextSnapshot()
        submit?(.unbindDisplay)
    }

    @objc private func configureWakeupPin() {
        guard !actionsLocked,
              let configuration = snapshot?.wakeupConfiguration,
              let pin = confirmations.requestWakeupPinValue(current: configuration.pin),
              WakeupPin.isAllowed(pin),
              confirmations.confirmWakeupPinChange(from: configuration.pin, to: pin) else {
            return
        }
        submit?(
            .configureWakeupPin(
                WakeupPinWriteRequest(
                    pin: pin,
                    sessionGeneration: configuration.sessionGeneration,
                    configDigest: configuration.configDigest
                )
            )
        )
    }

    @objc private func openDiagnostics() {
        guard !actionsLocked else { return }
        showDiagnostics?()
    }

    private func lockActionsUntilNextSnapshot() {
        [primary, findAlias, unbind, wakeup, diagnostics].forEach { $0.isEnabled = false }
        for case let candidate as NSButton in candidates.arrangedSubviews {
            candidate.isEnabled = false
        }
    }

    private func isImmediateFailureAcknowledgement(_ snapshot: RuntimeSnapshot) -> Bool {
        if snapshot.bleLink == .unavailable,
           attemptedBaselineLink != .unavailable {
            return true
        }
        guard let classification = snapshot.lastBLEClassification,
              classification != .firmwareIncompatible,
              classification != attemptedBaselineClassification else {
            return false
        }
        switch classification {
        case .bluetoothUnavailable, .bluetoothUnauthorized, .connectFailed, .boundDisplayNotFound:
            return true
        case .serviceMissing, .characteristicMissing, .subscribeFailed, .configTimeout,
             .initTimeout, .mtuInvalid, .planeTimeout, .refreshTimeout, .disconnected,
             .callbackAmbiguous, .retryExhausted, .unknown, .firmwareIncompatible:
            return false
        }
    }
}

private enum DisplayPrimaryRoute: Int {
    case none
    case findAndBind
    case refresh
    case bluetoothSettings
    case diagnostics
}

private struct DisplayPageProjection {
    let headline: String
    let status: String
    let boundNameFact: String
    let deviceFact: String
    let panelTrustFact: String
    let primaryTitle: String
    let primaryRoute: DisplayPrimaryRoute
    let primaryEnabled: Bool
    let showsPrimary: Bool
    let showsUnbind: Bool
    let showsWakeup: Bool
    let showsDiagnostics: Bool
    let isAttention: Bool

    init(snapshot: RuntimeSnapshot) {
        let bluetoothFailure = snapshot.bleLink == .unavailable
        let connecting = Self.isConnecting(snapshot.bleLink)
        let refreshing = snapshot.binding == .bound
            && snapshot.bleLink == .ready
            && snapshot.isRefreshActive
        let isBound = snapshot.binding == .bound

        if refreshing {
            headline = "正在刷新"
        } else if snapshot.bleLink == .unavailable {
            headline = snapshot.lastBLEClassification?.menuText(language: .simplifiedChinese)
                ?? "Display unavailable"
        } else if snapshot.binding == .unbound {
            if snapshot.lastBLEClassification == .firmwareIncompatible {
                headline = "显示器固件不兼容"
            } else {
                headline = snapshot.bleLink == .scanning ? "正在扫描" : "无绑定"
            }
        } else {
            switch snapshot.bleLink {
            case .ready: headline = "已绑定 · Ready"
            case .disconnected: headline = "正在重连"
            case .unavailable: headline = "Display unavailable"
            case .unreachable:
                headline = snapshot.lastBLEClassification?.menuText(language: .simplifiedChinese)
                    ?? "Display unavailable"
            case .scanning, .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
                headline = "正在连接"
            case .unbound: headline = "无绑定"
            }
        }
        status = snapshot.lastBLEClassification?.menuText(language: .simplifiedChinese)
            ?? Self.status(snapshot)
        boundNameFact = isBound ? "Bound Display: \(snapshot.boundDisplayName ?? "—")" : "Bound Display: —"
        deviceFact = "EPD-nRF5 · 4.2 英寸 · 400×300 · UC8176 BWR"
        panelTrustFact = snapshot.panelTrust == .assumed ? "Panel Trust assumed" : "Panel Trust invalid"

        if bluetoothFailure {
            primaryTitle = "打开系统蓝牙设置"
            primaryRoute = .bluetoothSettings
            primaryEnabled = true
            showsPrimary = true
        } else if snapshot.binding == .unbound {
            primaryTitle = "Find and Bind"
            primaryRoute = .findAndBind
            primaryEnabled = !connecting
            showsPrimary = true
        } else if snapshot.bleLink == .ready {
            primaryTitle = refreshing ? "正在刷新" : "Refresh Now"
            primaryRoute = .refresh
            primaryEnabled = !refreshing
            showsPrimary = true
        } else if snapshot.bleLink == .unreachable {
            primaryTitle = "显示器诊断"
            primaryRoute = .diagnostics
            primaryEnabled = true
            showsPrimary = false
        } else {
            primaryTitle = "正在连接…"
            primaryRoute = .none
            primaryEnabled = false
            showsPrimary = connecting
        }
        showsUnbind = isBound && !refreshing && !connecting
        showsWakeup = isBound
            && snapshot.bleLink == .ready
            && !refreshing
            && !bluetoothFailure
            && snapshot.hasReadyWakeupConfiguration
            && snapshot.wakeupConfiguration != nil
        showsDiagnostics = isBound
        isAttention = snapshot.lastBLEClassification != nil
            || snapshot.bleLink == .unavailable
            || snapshot.bleLink == .unreachable
    }

    static func isConnecting(_ state: BLELinkState) -> Bool {
        switch state {
        case .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
            return true
        case .unavailable, .unbound, .scanning, .ready, .disconnected, .unreachable:
            return false
        }
    }

    private static func status(_ snapshot: RuntimeSnapshot) -> String {
        if snapshot.binding == .bound,
           snapshot.bleLink == .ready,
           snapshot.isRefreshActive {
            return "正在写入完整电子纸帧…"
        }
        switch snapshot.bleLink {
        case .ready:
            return snapshot.panelTrust == .assumed
                ? "Bound Display 已就绪。"
                : "Bound Display 已连接，等待成功 Refresh。"
        case .scanning:
            return snapshot.bindCandidates.isEmpty ? "正在扫描显示器…" : "请选择要绑定的显示器。"
        case .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
            return snapshot.bleLink.menuText(language: .simplifiedChinese) ?? "正在连接显示器…"
        case .disconnected:
            return "正在重新连接 Bound Display…"
        case .unavailable, .unreachable:
            return "显示器不可用"
        case .unbound:
            return snapshot.bindCandidates.isEmpty ? "尚未绑定显示器。" : "请选择要绑定的显示器。"
        }
    }
}

private final class DisplayPageCard: NSView {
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
        layer?.borderWidth = 1
        layer?.cornerRadius = 10
    }
}
