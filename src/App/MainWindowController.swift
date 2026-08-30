import AppKit

@MainActor
enum MainWindowSection: String, CaseIterable {
    case overview
    case display
    case contentStyle
    case sources
    case settings
    case diagnostics
    case about

    var title: String {
        switch self {
        case .overview: return "概览"
        case .display: return "显示器"
        case .contentStyle: return "内容与样式"
        case .sources: return "数据来源"
        case .settings: return "设置"
        case .diagnostics: return "显示器诊断"
        case .about: return "关于"
        }
    }

    var sidebarIdentifier: String {
        "sidebar.\(rawValue)"
    }
}

@MainActor
enum OverviewStatus: Equatable {
    case healthy(String)
    case working(String)
    case attention(String)
    case failure(String)

    var text: String {
        switch self {
        case .healthy(let text), .working(let text),
             .attention(let text), .failure(let text):
            return text
        }
    }

    var colorName: String {
        switch self {
        case .healthy: return "green"
        case .working: return "blue"
        case .attention: return "amber"
        case .failure: return "red"
        }
    }
}

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    static let windowIdentifier = NSUserInterfaceItemIdentifier("usageink.main")

    private enum PrimaryRoute {
        case disabled
        case findAndBind
        case refresh
        case display
        case diagnostics
        case sources
        case settings
        case bluetoothSettings
    }

    private(set) var selectedSection: MainWindowSection = .overview
    private let sidebarStack = NSStackView()
    private let contentContainer = NSView()
    private var sectionViews: [MainWindowSection: NSView] = [:]
    private var snapshot: RuntimeSnapshot?
    private var didPresentLaunchSettings = false
    private var primaryRoute: PrimaryRoute = .disabled
    var submit: ((RuntimeCommand) -> Void)?
    var openBluetoothSettings: (() -> Void)?

    init(snapshot: RuntimeSnapshot? = nil) {
        self.snapshot = snapshot
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1168, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "UsageInk"
        window.identifier = Self.windowIdentifier
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.titlebarAppearsTransparent = false
        window.backgroundColor = .windowBackgroundColor
        window.minSize = NSSize(width: 1080, height: 820)
        super.init(window: window)
        window.delegate = self

        buildSidebar()
        let sections = MainWindowSection.allCases.reduce(into: [:]) { partial, section in
            partial[section] = makeSection(section)
        }
        sectionViews = sections
        buildLayout(sections: sections)
        selectSection(.overview)
        if let snapshot {
            apply(snapshot)
        } else {
            applyLoading()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    var hostedWindow: NSWindow? {
        window
    }

    var snapshotConfiguration: ReadyWakeupConfiguration? {
        snapshot?.wakeupConfiguration
    }

    func view(withIdentifier identifier: String) -> NSView? {
        if let found = Self.search(identifier: identifier, from: sidebarStack) {
            return found
        }
        guard let section = sectionViews[selectedSection] else { return nil }
        return Self.search(identifier: identifier, from: section)
    }

    private static func search(identifier: String, from view: NSView) -> NSView? {
        if view.identifier?.rawValue == identifier {
            return view
        }
        for child in view.subviews {
            if let found = search(identifier: identifier, from: child) {
                return found
            }
        }
        if let document = (view as? NSScrollView)?.documentView,
           let found = search(identifier: identifier, from: document) {
            return found
        }
        return nil
    }

    private func sectionView(_ section: MainWindowSection, identifier: String) -> NSView? {
        guard let root = sectionViews[section] else { return nil }
        return Self.search(identifier: identifier, from: root)
    }

    func selectSection(_ section: MainWindowSection) {
        selectedSection = section
        for (candidate, view) in sectionViews {
            view.isHidden = candidate != section
        }
        for case let button as NSButton in sidebarStack.arrangedSubviews {
            let isSelected = button.identifier?.rawValue == section.sidebarIdentifier
            button.contentTintColor = isSelected ? .controlAccentColor : .labelColor
            button.layer?.backgroundColor = isSelected
                ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.12).cgColor
                : NSColor.clear.cgColor
        }
        if let button = Self.search(identifier: section.sidebarIdentifier, from: sidebarStack) as? NSButton {
            window?.makeFirstResponder(button)
        }
        if let sectionView = sectionViews[section] {
            NSAccessibility.post(element: sectionView, notification: .layoutChanged)
        }
    }

    func apply(_ snapshot: RuntimeSnapshot) {
        self.snapshot = snapshot
        updateOverview(snapshot)
        updateDisplay(snapshot)
        updateSettings(snapshot)
        if snapshot.shouldPresentSettingsOnLaunch && !didPresentLaunchSettings {
            didPresentLaunchSettings = true
            selectSection(.settings)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        true
    }

    override func showWindow(_ sender: Any?) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
    }

    private func buildSidebar() {
        sidebarStack.orientation = .vertical
        sidebarStack.alignment = .leading
        sidebarStack.spacing = 2
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false
        sidebarStack.identifier = NSUserInterfaceItemIdentifier("main.sidebar")
        sidebarStack.setAccessibilityIdentifier("main.sidebar")
        sidebarStack.setAccessibilityLabel("UsageInk 导航")

        for section in MainWindowSection.allCases {
            let button = NSButton(title: section.title, target: self, action: #selector(sidebarSelected(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(section.sidebarIdentifier)
            button.setAccessibilityIdentifier(section.sidebarIdentifier)
            button.setAccessibilityLabel(section.title)
            button.bezelStyle = .regularSquare
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.imagePosition = .imageLeading
            button.image = NSImage(systemSymbolName: Self.symbol(for: section), accessibilityDescription: nil)
            button.image?.isTemplate = true
            button.imageScaling = .scaleProportionallyDown
            button.contentTintColor = .labelColor
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 208).isActive = true
            sidebarStack.addArrangedSubview(button)
        }
    }

    private func buildLayout(sections: [MainWindowSection: NSView]) {
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.wantsLayer = true

        let sidebar = NSVisualEffectView()
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        sidebar.state = .active
        sidebar.identifier = NSUserInterfaceItemIdentifier("main.sidebar.surface")
        sidebar.addSubview(sidebarStack)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        for view in sections.values.sorted(by: { $0.identifier?.rawValue ?? "" < $1.identifier?.rawValue ?? "" }) {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            ])
        }

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(sidebar)
        content.addSubview(divider)
        content.addSubview(contentContainer)
        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 228),
            sidebarStack.topAnchor.constraint(equalTo: sidebar.safeAreaLayoutGuide.topAnchor, constant: 42),
            sidebarStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
            sidebarStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: content.topAnchor),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: content.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 1050),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 780),
        ])
        window?.contentView = content
    }

    private func makeSection(_ section: MainWindowSection) -> NSView {
        switch section {
        case .overview:
            return makeOverview()
        case .settings:
            return makeSettings()
        case .about:
            return makePlaceholder(section, message: "UsageInk 将显示器用量整理为低功耗电子纸视图。")
        case .display:
            return makeDisplay()
        case .contentStyle:
            return makePlaceholder(section, message: "内容与样式将在后续切片接入。")
        case .sources:
            return makePlaceholder(section, message: "数据来源将在后续切片接入。")
        case .diagnostics:
            return makePlaceholder(section, message: "显示器诊断将在后续切片接入。")
        }
    }

    private func makePlaceholder(_ section: MainWindowSection, message: String) -> NSView {
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("section.\(section.rawValue)")
        let title = NSTextField(labelWithString: section.title)
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.identifier = NSUserInterfaceItemIdentifier("section.\(section.rawValue).title")
        title.translatesAutoresizingMaskIntoConstraints = false
        let detail = NSTextField(wrappingLabelWithString: message)
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 13)
        detail.identifier = NSUserInterfaceItemIdentifier("section.message.\(section.rawValue)")
        detail.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)
        view.addSubview(detail)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 18),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
        ])
        return view
    }

    private func makeSettings() -> NSView {
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("section.settings")
        let title = NSTextField(labelWithString: MainWindowSection.settings.title)
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.identifier = NSUserInterfaceItemIdentifier("section.settings.title")
        title.translatesAutoresizingMaskIntoConstraints = false
        let detail = NSTextField(wrappingLabelWithString: "第 1 步：先了解数据边界，再查找显示器。")
        detail.identifier = NSUserInterfaceItemIdentifier("settings.firstRun.summary")
        detail.textColor = .secondaryLabelColor
        detail.translatesAutoresizingMaskIntoConstraints = false

        let summaries = NSStackView()
        summaries.identifier = NSUserInterfaceItemIdentifier("settings.firstRun.blocks")
        summaries.setAccessibilityIdentifier("settings.firstRun.blocks")
        summaries.setAccessibilityLabel("UsageInk 数据处理摘要")
        summaries.orientation = .vertical
        summaries.alignment = .leading
        summaries.spacing = 10
        summaries.translatesAutoresizingMaskIntoConstraints = false
        for (identifier, copy) in [
            ("settings.firstRun.localRead", "本机读取\n仅从本机 Codex 会话读取 token_count 活动。"),
            ("settings.firstRun.localStorage", "本机存储且不上传\nUsageInk 数据仅存储在本机，不发送遥测或上传。"),
            ("settings.firstRun.publicOutput", "Bound Display 为公开输出\n绑定显示器上的内容会被附近的人直接看到。"),
        ] {
            let block = NSTextField(wrappingLabelWithString: copy)
            block.identifier = NSUserInterfaceItemIdentifier(identifier)
            block.setAccessibilityIdentifier(identifier)
            block.setAccessibilityLabel(copy)
            block.font = .systemFont(ofSize: 13, weight: .medium)
            summaries.addArrangedSubview(block)
        }

        let disclosure = NSTextView()
        disclosure.identifier = NSUserInterfaceItemIdentifier("settings.firstRunDisclosure")
        disclosure.setAccessibilityIdentifier("settings.firstRunDisclosure")
        disclosure.setAccessibilityLabel("首次运行披露")
        disclosure.string = FirstRunDisclosure.bilingualText
        disclosure.isEditable = false
        disclosure.isSelectable = true
        disclosure.drawsBackground = false
        disclosure.font = .systemFont(ofSize: 13)
        disclosure.textContainerInset = NSSize(width: 12, height: 12)
        disclosure.isVerticallyResizable = true
        disclosure.isHorizontallyResizable = false
        disclosure.autoresizingMask = [.width]
        disclosure.textContainer?.widthTracksTextView = true
        disclosure.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("settings.firstRunDisclosure.scroll")
        scroll.setAccessibilityIdentifier("settings.firstRunDisclosure.scroll")
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = disclosure
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let continueButton = NSButton(
            title: "继续：查找 EPD-nRF5",
            target: self,
            action: #selector(continueFirstRun)
        )
        continueButton.identifier = NSUserInterfaceItemIdentifier("settings.firstRun.continue")
        continueButton.setAccessibilityIdentifier("settings.firstRun.continue")
        continueButton.setAccessibilityLabel("继续：查找 EPD-nRF5")
        continueButton.bezelStyle = .rounded
        continueButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)
        view.addSubview(detail)
        view.addSubview(summaries)
        view.addSubview(scroll)
        view.addSubview(continueButton)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 18),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            summaries.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 16),
            summaries.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            summaries.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
            scroll.topAnchor.constraint(equalTo: summaries.bottomAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            continueButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 16),
            continueButton.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            continueButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -28),
        ])
        return view
    }

    private func makeDisplay() -> NSView {
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("section.display")
        let title = NSTextField(labelWithString: MainWindowSection.display.title)
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.identifier = NSUserInterfaceItemIdentifier("section.display.title")
        title.translatesAutoresizingMaskIntoConstraints = false
        let status = NSTextField(wrappingLabelWithString: "加载中")
        status.identifier = NSUserInterfaceItemIdentifier("display.scan.status")
        status.setAccessibilityIdentifier("display.scan.status")
        status.setAccessibilityLabel("显示器扫描状态")
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false
        let find = NSButton(title: "Find and Bind Display…", target: self, action: #selector(findAndBindDisplay))
        find.identifier = NSUserInterfaceItemIdentifier("display.action.findAndBind")
        find.setAccessibilityIdentifier("display.action.findAndBind")
        find.setAccessibilityLabel("查找并绑定显示器")
        find.bezelStyle = .rounded
        find.translatesAutoresizingMaskIntoConstraints = false
        let candidates = NSStackView()
        candidates.identifier = NSUserInterfaceItemIdentifier("display.candidates")
        candidates.setAccessibilityIdentifier("display.candidates")
        candidates.setAccessibilityLabel("可绑定显示器")
        candidates.orientation = .vertical
        candidates.alignment = .leading
        candidates.spacing = 10
        candidates.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)
        view.addSubview(status)
        view.addSubview(find)
        view.addSubview(candidates)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            status.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 18),
            status.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
            find.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 18),
            find.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            candidates.topAnchor.constraint(equalTo: find.bottomAnchor, constant: 24),
            candidates.leadingAnchor.constraint(equalTo: title.leadingAnchor),
        ])
        return view
    }

    private func makeOverview() -> NSView {
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("section.overview")
        let title = NSTextField(labelWithString: "概览")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.identifier = NSUserInterfaceItemIdentifier("section.overview.title")
        title.translatesAutoresizingMaskIntoConstraints = false

        let account = makeStatusCard(
            identifier: "overview.card.account",
            title: "Codex Account",
            symbol: "person.crop.circle.fill"
        )
        let local = makeStatusCard(
            identifier: "overview.card.activity",
            title: "本机活动",
            symbol: "doc.text.fill"
        )
        let display = makeStatusCard(
            identifier: "overview.card.display",
            title: "Bound Display",
            symbol: "display"
        )
        let cards = NSStackView(views: [account, local, display])
        cards.orientation = .horizontal
        cards.distribution = .fillEqually
        cards.spacing = 16
        cards.translatesAutoresizingMaskIntoConstraints = false

        let epd = makeEPDPreview()
        let refresh = NSButton(title: "加载中", target: self, action: #selector(performPrimaryAction))
        refresh.bezelStyle = .rounded
        refresh.identifier = NSUserInterfaceItemIdentifier("overview.action.primary")
        refresh.setAccessibilityIdentifier("overview.action.primary")
        refresh.setAccessibilityLabel("UsageInk 主操作")
        let diagnostics = NSButton(title: "显示器诊断", target: self, action: #selector(showDiagnostics))
        diagnostics.bezelStyle = .rounded
        diagnostics.identifier = NSUserInterfaceItemIdentifier("overview.action.diagnostics")
        diagnostics.setAccessibilityIdentifier("overview.action.diagnostics")
        diagnostics.setAccessibilityLabel("显示器诊断")
        let sources = NSButton(title: "打开数据来源", target: self, action: #selector(showSources))
        sources.bezelStyle = .rounded
        sources.identifier = NSUserInterfaceItemIdentifier("overview.action.sources")
        sources.setAccessibilityIdentifier("overview.action.sources")
        sources.setAccessibilityLabel("打开数据来源")
        let actions = NSStackView(views: [refresh, diagnostics, sources])
        actions.orientation = .horizontal
        actions.spacing = 12
        actions.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(title)
        view.addSubview(cards)
        view.addSubview(epd)
        view.addSubview(actions)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            cards.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 24),
            cards.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            cards.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            cards.heightAnchor.constraint(equalToConstant: 104),
            epd.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            epd.topAnchor.constraint(equalTo: cards.bottomAnchor, constant: 28),
            epd.widthAnchor.constraint(equalToConstant: 600),
            epd.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -96),
            epd.heightAnchor.constraint(equalTo: epd.widthAnchor, multiplier: 3.0 / 4.0),
            actions.topAnchor.constraint(equalTo: epd.bottomAnchor, constant: 22),
            actions.centerXAnchor.constraint(equalTo: epd.centerXAnchor),
            actions.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
        return view
    }

    private func makeStatusCard(identifier: String, title: String, symbol: String) -> NSView {
        let card = AdaptiveCardView()
        card.identifier = NSUserInterfaceItemIdentifier(identifier)
        card.setAccessibilityIdentifier(identifier)
        card.setAccessibilityLabel(title)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.setAccessibilityElement(false)
        icon.contentTintColor = .systemGreen
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.identifier = NSUserInterfaceItemIdentifier("\(identifier).icon")
        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 14, weight: .semibold)
        titleField.translatesAutoresizingMaskIntoConstraints = false
        let status = NSTextField(labelWithString: "—")
        status.textColor = .systemGreen
        status.font = .systemFont(ofSize: 13, weight: .medium)
        status.identifier = NSUserInterfaceItemIdentifier("\(identifier).status")
        status.setAccessibilityIdentifier("\(identifier).status")
        status.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(icon)
        card.addSubview(titleField)
        card.addSubview(status)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            icon.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),
            titleField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 14),
            titleField.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            status.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            status.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 5),
            status.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -16),
        ])
        return card
    }

    private func makeEPDPreview() -> NSView {
        let paper = EPDMatteView()
        paper.identifier = NSUserInterfaceItemIdentifier("overview.epd")
        paper.setAccessibilityIdentifier("overview.epd")
        paper.setAccessibilityLabel("400 × 300 电子纸预览")
        paper.translatesAutoresizingMaskIntoConstraints = false

        let image = NSImageView()
        image.identifier = NSUserInterfaceItemIdentifier("overview.epd.preview")
        image.setAccessibilityIdentifier("overview.epd.preview")
        image.setAccessibilityLabel("电子纸帧预览")
        image.imageScaling = .scaleProportionallyUpOrDown
        image.translatesAutoresizingMaskIntoConstraints = false
        let loading = NSTextField(labelWithString: "预览加载中…")
        loading.identifier = NSUserInterfaceItemIdentifier("overview.epd.loading")
        loading.setAccessibilityIdentifier("overview.epd.loading")
        loading.textColor = NSColor(calibratedWhite: 0.2, alpha: 1)
        loading.translatesAutoresizingMaskIntoConstraints = false
        paper.addSubview(image)
        paper.addSubview(loading)
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: paper.leadingAnchor, constant: 8),
            image.trailingAnchor.constraint(equalTo: paper.trailingAnchor, constant: -8),
            image.topAnchor.constraint(equalTo: paper.topAnchor, constant: 8),
            image.bottomAnchor.constraint(equalTo: paper.bottomAnchor, constant: -8),
            loading.centerXAnchor.constraint(equalTo: paper.centerXAnchor),
            loading.centerYAnchor.constraint(equalTo: paper.centerYAnchor),
        ])
        return paper
    }

    private func applyLoading() {
        let status = OverviewStatus.working("加载中")
        setStatus(status, cardIdentifier: "overview.card.account")
        setStatus(status, cardIdentifier: "overview.card.activity")
        setStatus(status, cardIdentifier: "overview.card.display")
        setPreview(image: nil, loadingText: "预览加载中…")
        (sectionView(.overview, identifier: "overview.action.primary") as? NSButton)?.isEnabled = false
        primaryRoute = .disabled
        if let display = sectionViews[.display] {
            (Self.search(identifier: "display.scan.status", from: display) as? NSTextField)?.stringValue = "正在载入显示器状态…"
            (Self.search(identifier: "display.action.findAndBind", from: display) as? NSButton)?.isEnabled = false
        }
        if let settings = sectionViews[.settings] {
            Self.search(identifier: "settings.firstRun.blocks", from: settings)?.isHidden = true
            Self.search(identifier: "settings.firstRunDisclosure.scroll", from: settings)?.isHidden = true
            Self.search(identifier: "settings.firstRun.continue", from: settings)?.isHidden = true
        }
    }

    private func updateSettings(_ snapshot: RuntimeSnapshot) {
        guard let settings = sectionViews[.settings] else { return }
        let showsDisclosure = snapshot.showsFirstRunDisclosure
        (Self.search(identifier: "section.settings.title", from: settings) as? NSTextField)?.stringValue =
            showsDisclosure ? "UsageInk 如何处理数据" : MainWindowSection.settings.title
        (Self.search(identifier: "settings.firstRun.summary", from: settings) as? NSTextField)?.stringValue =
            showsDisclosure ? "第 1 步：先了解数据边界，再查找显示器。" : "其余设置将在后续切片接入。"
        Self.search(identifier: "settings.firstRun.blocks", from: settings)?.isHidden = !showsDisclosure
        Self.search(identifier: "settings.firstRunDisclosure.scroll", from: settings)?.isHidden = !showsDisclosure
        let continueButton = Self.search(identifier: "settings.firstRun.continue", from: settings) as? NSButton
        continueButton?.isHidden = !showsDisclosure
        continueButton?.isEnabled = showsDisclosure && snapshot.binding == .unbound
    }

    private func updateDisplay(_ snapshot: RuntimeSnapshot) {
        guard let display = sectionViews[.display],
              let status = Self.search(identifier: "display.scan.status", from: display) as? NSTextField,
              let find = Self.search(identifier: "display.action.findAndBind", from: display) as? NSButton,
              let candidates = Self.search(identifier: "display.candidates", from: display) as? NSStackView else {
            return
        }
        find.isEnabled = snapshot.binding == .unbound
        if let classification = snapshot.lastBLEClassification {
            status.stringValue = classification.menuText(language: .simplifiedChinese)
        } else if snapshot.binding == .unbound {
            status.stringValue = snapshot.bindCandidates.isEmpty
                ? (snapshot.bleLink == .scanning ? "正在扫描显示器…" : "尚未绑定显示器。")
                : "请选择要绑定的显示器。"
        } else if snapshot.bleLink == .ready {
            status.stringValue = "Bound Display 已就绪。"
        } else if snapshot.bleLink == .disconnected {
            status.stringValue = "正在重新连接 Bound Display…"
        } else {
            status.stringValue = snapshot.bleLink.menuText(language: .simplifiedChinese) ?? "显示器状态未知。"
        }
        for arranged in candidates.arrangedSubviews {
            candidates.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        for candidate in snapshot.bindCandidates {
            let name = ProductState.sanitizedDisplayName(candidate.advertisedName) ?? "Display"
            let button = NSButton(
                title: "\(name) · \(candidate.shortIdentifier) · RSSI \(candidate.rssi)",
                target: self,
                action: #selector(bindCandidate(_:))
            )
            let identifier = "display.candidate.\(candidate.identifier.uuidString.lowercased())"
            button.identifier = NSUserInterfaceItemIdentifier(identifier)
            button.setAccessibilityIdentifier(identifier)
            button.setAccessibilityLabel("绑定 \(name)，信号 \(candidate.rssi)")
            button.bezelStyle = .rounded
            candidates.addArrangedSubview(button)
        }
    }

    private func updateOverview(_ snapshot: RuntimeSnapshot) {
        let accountStatus = Self.accountStatus(snapshot.account)
        let localStatus = Self.localStatus(snapshot.localActivity)
        let displayStatus = Self.displayStatus(snapshot)
        setStatus(accountStatus, cardIdentifier: "overview.card.account")
        setStatus(localStatus, cardIdentifier: "overview.card.activity")
        setStatus(displayStatus, cardIdentifier: "overview.card.display")

        if snapshot.binding == .bound, snapshot.bleLink == .ready, snapshot.isRefreshActive {
            updatePrimary(title: "正在刷新", enabled: false, route: .disabled)
        } else if Self.needsBluetoothSettings(snapshot) {
            updatePrimary(title: "打开蓝牙设置", enabled: true, route: .bluetoothSettings)
        } else if snapshot.storageClassification != nil || !snapshot.isPersistenceWritable {
            updatePrimary(title: "查看存储设置", enabled: true, route: .settings)
        } else if snapshot.binding == .unbound {
            updatePrimary(title: "Find and Bind Display", enabled: true, route: .findAndBind)
        } else if Self.hasSourceFailure(snapshot) {
            updatePrimary(title: "查看数据来源", enabled: true, route: .sources)
        } else {
            switch snapshot.bleLink {
            case .ready:
                updatePrimary(title: "Refresh Now", enabled: true, route: .refresh)
            case .unavailable, .unreachable:
                updatePrimary(title: "Display Diagnostics", enabled: true, route: .diagnostics)
            case .disconnected:
                updatePrimary(title: "继续重连", enabled: true, route: .refresh)
            case .scanning, .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
                updatePrimary(title: "查看连接状态", enabled: true, route: .display)
            case .unbound:
                updatePrimary(title: "Find and Bind Display", enabled: true, route: .findAndBind)
            }
        }

        guard let input = snapshot.previewInput else {
            setPreviewAccessibilityLabel("电子纸帧预览，暂无可用数据")
            setPreview(image: nil, loadingText: "预览加载中…")
            return
        }
        setPreviewAccessibilityLabel(Self.previewAccessibilityLabel(input))
        do {
            let frame = try DisplayFrameComposer.compose(input)
            setPreview(image: Self.previewImage(frame: frame), loadingText: nil)
        } catch {
            setPreview(image: nil, loadingText: "预览不可用")
        }
    }

    private func setStatus(_ status: OverviewStatus, cardIdentifier: String) {
        guard let statusField = sectionView(.overview, identifier: "\(cardIdentifier).status") as? NSTextField,
              let icon = sectionView(.overview, identifier: "\(cardIdentifier).icon") as? NSImageView else {
            return
        }
        statusField.stringValue = status.text
        statusField.textColor = Self.color(status)
        icon.contentTintColor = Self.color(status)
    }

    private func setPreview(image: NSImage?, loadingText: String?) {
        (sectionView(.overview, identifier: "overview.epd.preview") as? NSImageView)?.image = image
        let loading = sectionView(.overview, identifier: "overview.epd.loading") as? NSTextField
        loading?.stringValue = loadingText ?? ""
        loading?.isHidden = loadingText == nil
    }

    private func setPreviewAccessibilityLabel(_ label: String) {
        (sectionView(.overview, identifier: "overview.epd.preview") as? NSImageView)?
            .setAccessibilityLabel(label)
    }

    private func updatePrimary(title: String, enabled: Bool, route: PrimaryRoute) {
        guard let button = sectionView(.overview, identifier: "overview.action.primary") as? NSButton else { return }
        button.title = title
        button.isEnabled = enabled
        button.setAccessibilityLabel(title)
        primaryRoute = route
    }

    private static func accountStatus(_ account: AccountObservation) -> OverviewStatus {
        if let failure = account.failure {
            let text = DisplayCopy.degradedMessage(
                availability: account.availability,
                failure: failure,
                source: .account,
                language: .simplifiedChinese
            ) ?? "账户数据不可用"
            return .failure(text)
        }
        if account.availability == .authRequired {
            return .failure("需要登录")
        }
        switch account.availability {
        case .fresh:
            return .healthy("可用")
        case .stale:
            return .attention("已过期")
        case .unavailable:
            return .failure("不可用")
        case .unknown, .authRequired:
            return .working("未知")
        }
    }

    private static func localStatus(_ local: LocalActivityObservation) -> OverviewStatus {
        if let failure = local.failure {
            let text = DisplayCopy.degradedMessage(
                availability: local.availability,
                failure: failure,
                source: .local,
                language: .simplifiedChinese
            ) ?? "本机来源不可读"
            if failure == "sourcePartialTail" || failure == "sourceMalformed" || failure == "sourceRollbackRebuild" {
                return .attention(text)
            }
            return .failure(text)
        }
        switch local.availability {
        case .fresh:
            return .healthy(local.todayTokens == nil ? "未知" : "可读")
        case .stale:
            return .attention("已过期")
        case .authRequired:
            return .failure("需要登录")
        case .unavailable:
            return .failure("不可用")
        case .unknown:
            return .working("未知")
        }
    }

    private static func displayStatus(_ snapshot: RuntimeSnapshot) -> OverviewStatus {
        if let classification = snapshot.lastBLEClassification {
            return .failure(classification.menuText(language: .simplifiedChinese))
        }
        if snapshot.binding == .unbound {
            return .attention("未绑定")
        }
        switch snapshot.bleLink {
        case .ready:
            if snapshot.isRefreshActive {
                return .working("正在刷新")
            }
            return snapshot.panelTrust == .assumed ? .healthy("Ready") : .attention("待刷新")
        case .scanning, .connecting, .discovering, .subscribing,
             .awaitingConfig, .initializing:
            return .working("连接中")
        case .disconnected:
            return .working("重连中")
        case .unavailable, .unreachable:
            return .failure("不可用")
        case .unbound:
            return .attention("未绑定")
        }
    }

    private static func hasSourceFailure(_ snapshot: RuntimeSnapshot) -> Bool {
        snapshot.account.failure != nil
            || snapshot.localActivity.failure != nil
            || snapshot.account.availability == .authRequired
            || snapshot.account.availability == .unavailable
            || snapshot.localActivity.availability == .authRequired
            || snapshot.localActivity.availability == .unavailable
    }

    private static func needsBluetoothSettings(_ snapshot: RuntimeSnapshot) -> Bool {
        snapshot.bleLink == .unavailable
            || snapshot.lastBLEClassification == .bluetoothUnauthorized
            || snapshot.lastBLEClassification == .bluetoothUnavailable
    }

    private static func previewAccessibilityLabel(_ input: DisplayFrameInput) -> String {
        let title = DisplayChromeBuilder.displayedTitle(
            modules: input.preferences.modules,
            title: input.preferences.title
        )
        let plan: String?
        let fields: [DisplayField]
        let footerUpdated: String?
        let footerStatus: String?
        let unavailableMark: String?
        switch input.preferences.displayStyle {
        case .quotaFocus:
            let model = QuotaFocusModelBuilder.build(input)
            plan = model.plan
            fields = [model.hero].compactMap { $0 } + model.ticker
            footerUpdated = model.footerUpdated
            footerStatus = model.footerStatus
            unavailableMark = model.unavailableMark
        case .balanced:
            let model = BalancedModelBuilder.build(input)
            plan = model.plan
            fields = model.entries
            footerUpdated = model.footerUpdated
            footerStatus = model.footerStatus
            unavailableMark = model.unavailableMark
        case .activityFocus:
            let model = ActivityFocusModelBuilder.build(input)
            plan = model.plan
            fields = [model.primary].compactMap { $0 } + model.secondary + model.quotas
            footerUpdated = model.footerUpdated
            footerStatus = model.footerStatus
            unavailableMark = model.unavailableMark
        }

        var parts = [title]
        if let plan {
            parts.append(plan)
        }
        parts.append(contentsOf: fields.map(fieldAccessibilityText))
        if fields.isEmpty, let unavailableMark {
            parts.append(unavailableMark)
        }
        if let footerUpdated {
            parts.append(footerUpdated)
        }
        if let footerStatus {
            parts.append(footerStatus)
        }
        return parts.joined(separator: "，")
    }

    private static func fieldAccessibilityText(_ field: DisplayField) -> String {
        var parts = [field.label, field.displayedValue]
        if let secondaryText = field.secondaryText {
            parts.append(secondaryText)
        }
        if let badge = field.badge {
            parts.append(badge)
        }
        return parts.joined(separator: " ")
    }

    private static func color(_ status: OverviewStatus) -> NSColor {
        switch status {
        case .healthy: return .systemGreen
        case .working: return .systemBlue
        case .attention: return .systemOrange
        case .failure: return .systemRed
        }
    }

    private static func previewImage(frame: DisplayFrame) -> NSImage? {
        guard frame.blackPlane.count == PlaneEncoder.planeByteCount,
              frame.redPlane.count == PlaneEncoder.planeByteCount else {
            return nil
        }
        let black = [UInt8](frame.blackPlane)
        let red = [UInt8](frame.redPlane)
        var rgba = [UInt8](repeating: 255, count: PlaneEncoder.width * PlaneEncoder.height * 4)
        for y in 0..<PlaneEncoder.height {
            for x in 0..<PlaneEncoder.width {
                let byteIndex = y * PlaneEncoder.bytesPerRow + x / 8
                let mask: UInt8 = 1 << (7 - (x % 8))
                let offset = (y * PlaneEncoder.width + x) * 4
                let color: (UInt8, UInt8, UInt8)
                if red[byteIndex] & mask == 0 {
                    color = (196, 33, 38)
                } else if black[byteIndex] & mask == 0 {
                    color = (25, 24, 22)
                } else {
                    color = (247, 244, 235)
                }
                rgba[offset] = color.0
                rgba[offset + 1] = color.1
                rgba[offset + 2] = color.2
                rgba[offset + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cgImage = CGImage(
                width: PlaneEncoder.width,
                height: PlaneEncoder.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: PlaneEncoder.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: PlaneEncoder.width, height: PlaneEncoder.height))
    }

    private static func symbol(for section: MainWindowSection) -> String {
        switch section {
        case .overview: return "house"
        case .display: return "display"
        case .contentStyle: return "paintbrush"
        case .sources: return "cylinder"
        case .settings: return "gearshape"
        case .diagnostics: return "waveform.path.ecg"
        case .about: return "info.circle"
        }
    }

    @objc private func sidebarSelected(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let section = MainWindowSection(rawValue: raw.replacingOccurrences(of: "sidebar.", with: "")) else {
            return
        }
        selectSection(section)
    }

    @objc private func performPrimaryAction() {
        switch primaryRoute {
        case .disabled:
            return
        case .findAndBind:
            findAndBindDisplay()
        case .refresh:
            submit?(.refreshNow)
        case .display:
            selectSection(.display)
        case .diagnostics:
            selectSection(.diagnostics)
        case .sources:
            selectSection(.sources)
        case .settings:
            selectSection(.settings)
        case .bluetoothSettings:
            if let openBluetoothSettings {
                openBluetoothSettings()
            } else {
                selectSection(.display)
            }
        }
    }

    @objc private func continueFirstRun() {
        showWindow(nil)
        findAndBindDisplay()
    }

    @objc func findAndBindDisplay() {
        selectSection(.display)
        submit?(.findAndBindDisplay)
    }

    @objc private func bindCandidate(_ sender: NSButton) {
        let prefix = "display.candidate."
        guard let raw = sender.identifier?.rawValue,
              raw.hasPrefix(prefix),
              let identifier = UUID(uuidString: String(raw.dropFirst(prefix.count))) else {
            return
        }
        submit?(.bindDisplay(identifier))
    }

    @objc private func showDiagnostics() {
        selectSection(.diagnostics)
    }

    @objc private func showSources() {
        selectSection(.sources)
    }
}

private final class EPDMatteView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 247 / 255, green: 244 / 255, blue: 235 / 255, alpha: 1).setFill()
        bounds.fill()
        NSColor(calibratedWhite: 0.16, alpha: 1).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 8), xRadius: 10, yRadius: 10)
        border.lineWidth = 14
        border.stroke()
    }
}

private final class AdaptiveCardView: NSView {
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
        layer?.cornerRadius = 8
    }
}
