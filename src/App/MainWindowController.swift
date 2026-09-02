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
private enum OnboardingPhase: Equatable {
    case inactive
    case privacy
    case bind
    case returningToBind
    case style
    case awaitingStyleSave
    case awaitingRefresh
    case resetting
    case success
    case failure
}

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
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

    private struct OnboardingStyleSaveFailure {
        let classification: StorageClassification?
        let bilingualCopy: String
    }

    private(set) var selectedSection: MainWindowSection = .overview
    private let sidebarStack = NSStackView()
    private let contentContainer = NSView()
    private let splitViewController = NSSplitViewController()
    private let sidebarViewController = NSViewController()
    private let contentPaneController = NSViewController()
    private let emptyStateField = MainWindowChrome.makeEmptyState()
    private lazy var searchToolbarItem: NSSearchToolbarItem = {
        let item = NSSearchToolbarItem(itemIdentifier: MainWindowChrome.searchItemIdentifier)
        item.label = "搜索"
        item.paletteLabel = "搜索"
        let field = item.searchField
        field.identifier = NSUserInterfaceItemIdentifier("main.search")
        field.setAccessibilityIdentifier("main.search")
        field.setAccessibilityLabel("搜索")
        field.placeholderString = "搜索"
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.target = self
        field.action = #selector(searchFieldDidChange(_:))
        return item
    }()
    private lazy var refreshToolbarItem: NSToolbarItem = {
        let item = NSToolbarItem(itemIdentifier: MainWindowChrome.refreshItemIdentifier)
        item.label = "Refresh"
        item.paletteLabel = "Refresh Now"
        item.toolTip = "Refresh Now"
        item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh Now")
        item.isBordered = true
        item.target = self
        item.action = #selector(toolbarRefresh(_:))
        return item
    }()
    private var sectionViews: [MainWindowSection: NSView] = [:]
    private var snapshot: RuntimeSnapshot?
    private var didPresentLaunchSettings = false
    private var primaryRoute: PrimaryRoute = .disabled
    private var onboardingPhase: OnboardingPhase = .inactive
    private var selectedCandidateIdentifier: UUID?
    private var candidateButtonIdentifiers: [String: UUID] = [:]
    private var displayedCandidateIdentifiers: Set<UUID> = []
    private var incompatibleCandidateIdentifiers: Set<UUID> = []
    private var wasFirmwareIncompatible = false
    private var styleDraft: DisplayStyle = .quotaFocus
    private var onboardingStyleSaveFailure: OnboardingStyleSaveFailure?
    private var observedSelectedStyleRefresh = false
    private var resetReturnPhase: OnboardingPhase?
    private var resetReturnSection: MainWindowSection?
    private let displayPage: DisplayPageController
    private let diagnosticsPage = DiagnosticsPageController()
    private let aboutPage = AboutPageController()
    private let contentStylePage = ContentStylePageController()
    private let sourcesPage: SourcesPageController
    private let preferencesCoordinator = PreferencesSaveCoordinator()
    private let settingsPage: SettingsPageController
    var submit: ((RuntimeCommand) -> Void)?
    var submitPreferenceMutation: ((RuntimeCommand, UUID) -> Void)? {
        didSet { preferencesCoordinator.submitWithReceipt = submitPreferenceMutation }
    }
    var openBluetoothSettings: (() -> Void)?
    var preferenceGatesDidChange: (() -> Void)?

    init(
        snapshot: RuntimeSnapshot? = nil,
        confirmations: ConfirmationPrompting = AlertConfirmationPrompt()
    ) {
        self.snapshot = snapshot
        self.displayPage = DisplayPageController(confirmations: confirmations)
        self.sourcesPage = SourcesPageController(confirmations: confirmations)
        self.settingsPage = SettingsPageController(confirmations: confirmations)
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
        window.contentMinSize = NSSize(width: 1080, height: 820)
        super.init(window: window)
        window.delegate = self
        displayPage.submit = { [weak self] command in self?.submit?(command) }
        displayPage.openBluetoothSettings = { [weak self] in self?.openBluetoothSettings?() }
        displayPage.showDiagnostics = { [weak self] in self?.selectSection(.diagnostics) }
        diagnosticsPage.submitIntent = { [weak self] intent in
            self?.submit?(.displayDiagnostics(intent))
        }
        contentStylePage.submit = { [weak self] command in self?.submit?(command) }
        contentStylePage.requestPreferencesSave = { [weak self] preferences in
            self?.requestContentStyleSave(preferences)
        }
        sourcesPage.submit = { [weak self] command in self?.submit?(command) }
        settingsPage.requestPathSave = { [weak self] path in
            self?.requestSettingsPathSave(path) ?? false
        }
        settingsPage.requestRebuild = { [weak self] in
            _ = self?.requestRebuild()
        }
        settingsPage.requestReset = { [weak self] in
            self?.requestReset() ?? false
        }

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

    var isOnboardingActive: Bool {
        onboardingPhase != .inactive
    }

    var canMutatePreferences: Bool {
        preferencesCoordinator.canMutatePreferences && onboardingPhase == .inactive
    }

    var canRequestSettings: Bool {
        preferencesCoordinator.canRequestSettings && onboardingPhase == .inactive
    }

    var canRequestContentStyle: Bool {
        preferencesCoordinator.canRequestContentStyle && onboardingPhase == .inactive
    }

    var canRequestDisplayStyle: Bool {
        preferencesCoordinator.canRequestDisplayStyle && onboardingPhase == .inactive
    }

    var canRequestReset: Bool {
        switch onboardingPhase {
        case .privacy, .awaitingStyleSave, .awaitingRefresh, .resetting:
            return false
        case .inactive, .bind, .returningToBind, .style, .success, .failure:
            return preferencesCoordinator.canRequestReset
        }
    }

    var canRequestRebuild: Bool {
        snapshot != nil && preferencesCoordinator.pendingKind != .reset
            && onboardingPhase != .resetting
    }

    var canRequestFindAndBind: Bool {
        preferencesCoordinator.pendingKind != .reset && onboardingPhase != .resetting
    }

    func view(withIdentifier identifier: String) -> NSView? {
        if identifier == "main.search" {
            return searchToolbarItem.searchField
        }
        if let found = Self.search(identifier: identifier, from: sidebarViewController.view) {
            return found
        }
        if identifier == "main.search.empty" {
            return emptyStateField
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
        if onboardingPhase != .inactive,
           section != sectionForCurrentOnboardingPhase() {
            return
        }
        selectedSection = section
        updateVisibleSections()
        updateSidebarAppearance(highlighting: onboardingPhase == .success ? .overview : section)
        if let sectionView = sectionViews[section] {
            NSAccessibility.post(element: sectionView, notification: .layoutChanged)
        }
    }

    private func updateSidebarAppearance(highlighting section: MainWindowSection) {
        let isInteractive = onboardingPhase == .inactive
        for case let button as NSButton in sidebarStack.arrangedSubviews {
            let isSelected = button.identifier?.rawValue == section.sidebarIdentifier
            button.state = isSelected ? .on : .off
            button.isBordered = isSelected
            button.setAccessibilitySelected(isSelected)
            button.isEnabled = isInteractive
        }
    }

    func apply(_ snapshot: RuntimeSnapshot) {
        self.snapshot = snapshot
        diagnosticsPage.apply(snapshot.displayDiagnostics)
        let resolution = preferencesCoordinator.apply(snapshot)
        var completedExternalReset = false
        if resolution == .acknowledged(.reset) {
            completedExternalReset = true
            settingsPage.completeExternalReset(snapshot, succeeded: true)
            contentStylePage.completeExternalReset(snapshot, succeeded: true)
            onboardingPhase = .privacy
            styleDraft = .quotaFocus
            onboardingStyleSaveFailure = nil
            observedSelectedStyleRefresh = false
            selectedCandidateIdentifier = nil
            resetReturnPhase = nil
            resetReturnSection = nil
            selectSection(.settings)
        } else if resolution == .failed(.reset) {
            completedExternalReset = true
            settingsPage.completeExternalReset(snapshot, succeeded: false)
            contentStylePage.completeExternalReset(snapshot, succeeded: false)
            onboardingPhase = resetReturnPhase ?? .inactive
            let section = resetReturnSection ?? sectionForCurrentOnboardingPhase()
            resetReturnPhase = nil
            resetReturnSection = nil
            selectSection(section)
        } else if onboardingPhase == .resetting {
            // Freeze onboarding and navigation until the reset resolves.
        } else {
            advanceOnboarding(with: snapshot)
        }
        refreshPreferenceGates()
        if !completedExternalReset {
            settingsPage.apply(snapshot, saveResolution: resolution)
            contentStylePage.apply(snapshot, saveResolution: resolution)
        }
        updateOverview(snapshot)
        updateDisplay(snapshot)
        updateSettings(snapshot)
        updateContentStyle(snapshot)
        sourcesPage.apply(snapshot)
        if onboardingPhase == .inactive,
           snapshot.shouldPresentSettingsOnLaunch && !didPresentLaunchSettings {
            didPresentLaunchSettings = true
            selectSection(.settings)
        }
    }

    func showSettings() {
        showWindow(nil)
        selectSection(onboardingPhase == .inactive ? .settings : sectionForCurrentOnboardingPhase())
    }

    func showOverview() {
        showWindow(nil)
        guard onboardingPhase == .inactive else {
            selectSection(sectionForCurrentOnboardingPhase())
            return
        }
        selectSection(.overview)
    }

    func showDisplayDiagnostics() {
        showWindow(nil)
        guard onboardingPhase == .inactive else {
            selectSection(sectionForCurrentOnboardingPhase())
            return
        }
        selectSection(.diagnostics)
    }

    func showAbout() {
        showWindow(nil)
        guard onboardingPhase == .inactive else {
            selectSection(sectionForCurrentOnboardingPhase())
            return
        }
        selectSection(.about)
    }

    @discardableResult
    func requestDisplayStyle(_ style: DisplayStyle) -> Bool {
        guard canRequestDisplayStyle else { return false }
        let accepted = preferencesCoordinator.requestDisplayStyle(style)
        refreshPreferenceGates()
        return accepted
    }

    @discardableResult
    func requestReset() -> Bool {
        guard canRequestReset, preferencesCoordinator.requestReset() else { return false }
        resetReturnPhase = onboardingPhase
        resetReturnSection = selectedSection
        onboardingPhase = .resetting
        settingsPage.prepareForExternalReset()
        contentStylePage.prepareForExternalReset()
        refreshPreferenceGates()
        selectSection(.settings)
        if let snapshot { updateSettings(snapshot) }
        return true
    }

    @discardableResult
    func requestRebuild() -> Bool {
        guard canRequestRebuild else { return false }
        submit?(.rebuildLocalMetrics)
        return true
    }

    private func requestSettingsPathSave(_ path: String?) -> Bool {
        guard canRequestSettings else { return false }
        let accepted = preferencesCoordinator.requestSettingsPath(path)
        refreshPreferenceGates()
        return accepted
    }

    private func requestContentStyleSave(_ preferences: DisplayPreferences) -> DisplayPreferences? {
        guard canRequestContentStyle else { return nil }
        let accepted = preferencesCoordinator.requestContentStyle(preferences)
        refreshPreferenceGates()
        return accepted
    }

    private func refreshPreferenceGates() {
        settingsPage.setExternalPreferenceGate(canRequestSettings)
        settingsPage.setExternalRebuildGate(canRequestRebuild)
        settingsPage.setExternalResetGate(canRequestReset)
        contentStylePage.setExternalPreferenceGate(canRequestContentStyle)
        preferenceGatesDidChange?()
    }

    private func sectionForCurrentOnboardingPhase() -> MainWindowSection {
        switch onboardingPhase {
        case .inactive: return selectedSection
        case .privacy, .resetting: return .settings
        case .bind, .returningToBind: return .display
        case .style, .awaitingStyleSave, .awaitingRefresh, .success, .failure: return .contentStyle
        }
    }

    private func advanceOnboarding(with snapshot: RuntimeSnapshot) {
        if onboardingPhase == .inactive, snapshot.showsFirstRunDisclosure {
            onboardingPhase = .privacy
            onboardingStyleSaveFailure = nil
            selectSection(.settings)
        }
        switch onboardingPhase {
        case .returningToBind where snapshot.binding == .unbound:
            onboardingPhase = .bind
            selectedCandidateIdentifier = nil
            selectSection(.display)
            submit?(.findAndBindDisplay)
        case .bind where snapshot.binding == .bound && snapshot.bleLink == .ready:
            onboardingPhase = .style
            styleDraft = .quotaFocus
            onboardingStyleSaveFailure = nil
            selectedCandidateIdentifier = nil
            selectSection(.contentStyle)
        case .style where Self.hasLostOnboardingBinding(snapshot):
            onboardingStyleSaveFailure = nil
            onboardingPhase = .failure
            selectSection(.contentStyle)
        case .awaitingStyleSave:
            guard !Self.hasLostOnboardingBinding(snapshot) else {
                onboardingStyleSaveFailure = nil
                onboardingPhase = .failure
                selectSection(.contentStyle)
                return
            }
            if let failure = Self.onboardingStyleSaveFailure(for: snapshot) {
                onboardingStyleSaveFailure = failure
                onboardingPhase = .style
                selectSection(.contentStyle)
                return
            }
            guard snapshot.preferences.displayStyle == styleDraft else { return }
            onboardingStyleSaveFailure = nil
            onboardingPhase = .awaitingRefresh
            observedSelectedStyleRefresh = snapshot.isRefreshActive
                && (snapshot.inFlightDisplayStyle == nil || snapshot.inFlightDisplayStyle == styleDraft)
            selectSection(.contentStyle)
            submit?(.refreshNow)
        case .awaitingRefresh:
            guard !Self.hasLostOnboardingBinding(snapshot) else {
                onboardingPhase = .failure
                selectSection(.contentStyle)
                return
            }
            guard snapshot.displayStyle == styleDraft else { return }
            if snapshot.isRefreshActive,
               snapshot.inFlightDisplayStyle == nil || snapshot.inFlightDisplayStyle == styleDraft {
                observedSelectedStyleRefresh = true
            } else if observedSelectedStyleRefresh, !snapshot.isRefreshActive {
                if snapshot.binding == .bound,
                   snapshot.bleLink == .ready,
                   snapshot.panelTrust == .assumed {
                    onboardingPhase = .success
                } else {
                    onboardingPhase = .failure
                }
                selectSection(.contentStyle)
            }
        case .success where !Self.isOnboardingReady(snapshot) || snapshot.panelTrust != .assumed:
            onboardingPhase = .failure
            selectSection(.contentStyle)
        default:
            break
        }
    }

    private static func hasLostOnboardingBinding(_ snapshot: RuntimeSnapshot) -> Bool {
        guard snapshot.binding == .bound else { return true }
        switch snapshot.bleLink {
        case .disconnected, .unavailable, .unreachable:
            return true
        case .unbound, .scanning, .connecting, .discovering, .subscribing, .awaitingConfig, .initializing, .ready:
            return false
        }
    }

    private static func isOnboardingReady(_ snapshot: RuntimeSnapshot) -> Bool {
        snapshot.binding == .bound && snapshot.bleLink == .ready
    }

    private static func onboardingStyleSaveFailure(
        for snapshot: RuntimeSnapshot
    ) -> OnboardingStyleSaveFailure? {
        if snapshot.storageClassification == .stateWriteFailed {
            return OnboardingStyleSaveFailure(
                classification: .stateWriteFailed,
                bilingualCopy: StorageStatusCopy.bilingual(for: .stateWriteFailed) ?? ""
            )
        }
        guard !snapshot.isPersistenceWritable else { return nil }
        if snapshot.storageClassification == .stateVersionUnsupported {
            return OnboardingStyleSaveFailure(
                classification: .stateVersionUnsupported,
                bilingualCopy: StorageStatusCopy.bilingual(for: .stateVersionUnsupported) ?? ""
            )
        }
        return OnboardingStyleSaveFailure(
            classification: snapshot.storageClassification,
            bilingualCopy: """
            UsageInk settings are read-only and cannot be saved right now.

            UsageInk 设置当前为只读，暂时无法保存。
            """
        )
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
        sidebarStack.alignment = .width
        sidebarStack.spacing = 2
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false
        sidebarStack.identifier = NSUserInterfaceItemIdentifier("main.sidebar")
        sidebarStack.setAccessibilityIdentifier("main.sidebar")
        sidebarStack.setAccessibilityLabel("UsageInk 导航")
        sidebarStack.detachesHiddenViews = false

        for section in MainWindowSection.allCases {
            let button = NSButton(title: section.title, target: self, action: #selector(sidebarSelected(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(section.sidebarIdentifier)
            button.setAccessibilityIdentifier(section.sidebarIdentifier)
            button.setAccessibilityLabel(section.title)
            button.bezelStyle = .recessed
            button.isBordered = false
            button.setButtonType(.pushOnPushOff)
            button.imagePosition = .imageLeading
            button.alignment = .left
            button.font = .systemFont(ofSize: 13)
            button.image = NSImage(systemSymbolName: Self.symbol(for: section), accessibilityDescription: nil)
            button.image?.isTemplate = true
            button.imageScaling = .scaleProportionallyDown
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setContentHuggingPriority(.defaultLow, for: .horizontal)
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            sidebarStack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor).isActive = true
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
    }

    private func buildLayout(sections: [MainWindowSection: NSView]) {
        let sidebarSurface = MainWindowChrome.makeSidebarSurface()
        sidebarSurface.addSubview(sidebarStack)
        NSLayoutConstraint.activate([
            sidebarStack.topAnchor.constraint(equalTo: sidebarSurface.safeAreaLayoutGuide.topAnchor, constant: 8),
            sidebarStack.leadingAnchor.constraint(equalTo: sidebarSurface.leadingAnchor, constant: 10),
            sidebarStack.trailingAnchor.constraint(equalTo: sidebarSurface.trailingAnchor, constant: -10),
            sidebarStack.bottomAnchor.constraint(lessThanOrEqualTo: sidebarSurface.bottomAnchor, constant: -8),
        ])
        sidebarViewController.view = sidebarSurface

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true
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
        contentContainer.addSubview(emptyStateField)
        NSLayoutConstraint.activate([
            emptyStateField.centerXAnchor.constraint(equalTo: contentContainer.centerXAnchor),
            emptyStateField.topAnchor.constraint(
                equalTo: contentContainer.safeAreaLayoutGuide.topAnchor,
                constant: 48
            ),
        ])
        contentPaneController.view = contentContainer

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarViewController)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = MainWindowChrome.sidebarMinimumThickness
        sidebarItem.maximumThickness = MainWindowChrome.sidebarMaximumThickness
        let contentItem = NSSplitViewItem(viewController: contentPaneController)
        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(contentItem)

        guard let window else { return }
        window.contentViewController = splitViewController
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic

        let toolbar = NSToolbar(identifier: MainWindowChrome.toolbarIdentifier)
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar

        let contentMin = NSSize(width: 1080, height: 820)
        window.contentMinSize = contentMin
        window.minSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: contentMin)).size
        window.contentMinSize = contentMin
        window.setContentSize(NSSize(width: 1168, height: 820))
    }

    private func makeSection(_ section: MainWindowSection) -> NSView {
        switch section {
        case .overview:
            return makeOverview()
        case .settings:
            return makeSettings()
        case .about:
            return aboutPage.rootView
        case .display:
            return makeDisplay()
        case .contentStyle:
            return makeContentStyle()
        case .sources:
            return sourcesPage.rootView
        case .diagnostics:
            return diagnosticsPage.rootView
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

    private func makeContentStyle() -> NSView {
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("section.contentStyle")
        let regular = contentStylePage.rootView
        let onboarding = makeOnboardingStyle()
        onboarding.identifier = NSUserInterfaceItemIdentifier("contentStyle.onboarding")
        let result = makeOnboardingResult()
        result.identifier = NSUserInterfaceItemIdentifier("contentStyle.result")
        regular.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(regular)
        NSLayoutConstraint.activate([
            regular.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            regular.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            regular.topAnchor.constraint(equalTo: view.topAnchor),
            regular.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        view.addSubview(onboarding)
        view.addSubview(result)
        MainWindowChrome.pinReadingColumn(onboarding, in: view)
        MainWindowChrome.pinReadingColumn(result, in: view)
        return view
    }

    private func makeOnboardingStyle() -> NSView {
        let view = NSView()
        let step = NSTextField(labelWithString: "步骤 3/4")
        step.identifier = NSUserInterfaceItemIdentifier("onboarding.style.step")
        step.font = .systemFont(ofSize: 13, weight: .semibold)
        step.textColor = .secondaryLabelColor
        step.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: "选择内容样式")
        title.identifier = NSUserInterfaceItemIdentifier("onboarding.style.title")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        let detail = NSTextField(wrappingLabelWithString: "选择只会更新此设置流程中的预览；完成后才写入显示器偏好。")
        detail.textColor = .secondaryLabelColor
        detail.translatesAutoresizingMaskIntoConstraints = false
        var styleRows: [NSView] = []
        for (style, title, description) in [
            (DisplayStyle.balanced, "Balanced", "均衡呈现限额与活动。"),
            (.quotaFocus, "Quota Focus", "突出当前限额与剩余额度。"),
            (.activityFocus, "Activity Focus", "突出今日和本周本机活动。"),
        ] {
            let button = NSButton(title: "\(title)\n\(description)", target: self, action: #selector(selectOnboardingStyle(_:)))
            button.identifier = NSUserInterfaceItemIdentifier("onboarding.style.\(style.rawValue)")
            button.setAccessibilityIdentifier("onboarding.style.\(style.rawValue)")
            button.setAccessibilityLabel("\(title)，\(description)")
            button.bezelStyle = .rounded
            button.alignment = .left
            button.lineBreakMode = .byWordWrapping
            button.setButtonType(.pushOnPushOff)
            button.translatesAutoresizingMaskIntoConstraints = false
            styleRows.append(button)
        }
        let cards = NativeGroupedSurface(
            title: "显示样式",
            identifier: "onboarding.style.cards",
            accessibilityLabel: "选择内容样式",
            rows: styleRows
        )
        let previewLabel = NSTextField(labelWithString: "电子纸预览")
        previewLabel.font = .systemFont(ofSize: 13, weight: .medium)
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        let preview = NSImageView()
        preview.identifier = NSUserInterfaceItemIdentifier("onboarding.style.preview")
        preview.setAccessibilityIdentifier("onboarding.style.preview")
        preview.setAccessibilityLabel("所选样式的电子纸预览")
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.translatesAutoresizingMaskIntoConstraints = false
        let working = NSTextField(labelWithString: "")
        working.identifier = NSUserInterfaceItemIdentifier("onboarding.style.working")
        working.textColor = .secondaryLabelColor
        working.translatesAutoresizingMaskIntoConstraints = false
        let error = NSTextField(wrappingLabelWithString: "")
        error.identifier = NSUserInterfaceItemIdentifier("onboarding.style.error")
        error.setAccessibilityIdentifier("onboarding.style.error")
        error.textColor = .systemOrange
        error.maximumNumberOfLines = 0
        error.isHidden = true
        error.translatesAutoresizingMaskIntoConstraints = false
        let back = NSButton(title: "返回绑定", target: self, action: #selector(returnToOnboardingBind))
        back.identifier = NSUserInterfaceItemIdentifier("onboarding.style.back")
        back.bezelStyle = .rounded
        back.translatesAutoresizingMaskIntoConstraints = false
        let continueButton = NSButton(
            title: "继续：完成绑定",
            target: self,
            action: #selector(completeOnboardingStyle)
        )
        continueButton.identifier = NSUserInterfaceItemIdentifier("onboarding.style.continue")
        continueButton.setAccessibilityIdentifier("onboarding.style.continue")
        continueButton.bezelStyle = .rounded
        continueButton.translatesAutoresizingMaskIntoConstraints = false
        let actions = NSStackView(views: [back, continueButton])
        actions.orientation = .horizontal
        actions.spacing = 12
        actions.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(step)
        view.addSubview(title)
        view.addSubview(detail)
        view.addSubview(cards)
        view.addSubview(previewLabel)
        view.addSubview(preview)
        view.addSubview(working)
        view.addSubview(error)
        view.addSubview(actions)
        NSLayoutConstraint.activate([
            step.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            step.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            title.topAnchor.constraint(equalTo: step.bottomAnchor, constant: 8),
            title.leadingAnchor.constraint(equalTo: step.leadingAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
            error.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 12),
            error.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            error.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            cards.topAnchor.constraint(equalTo: error.bottomAnchor, constant: 14),
            cards.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            cards.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewLabel.topAnchor.constraint(equalTo: cards.bottomAnchor, constant: 20),
            previewLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            preview.topAnchor.constraint(equalTo: previewLabel.bottomAnchor, constant: 8),
            preview.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            preview.widthAnchor.constraint(equalToConstant: 320),
            preview.heightAnchor.constraint(equalToConstant: 240),
            working.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 18),
            working.centerYAnchor.constraint(equalTo: preview.centerYAnchor),
            actions.topAnchor.constraint(greaterThanOrEqualTo: preview.bottomAnchor, constant: 18),
            actions.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            actions.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -28),
        ])
        return view
    }

    private func makeOnboardingResult() -> NSView {
        let view = NSView()
        let success = NSView()
        success.identifier = NSUserInterfaceItemIdentifier("onboarding.result.success")
        let check = NSImageView()
        check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        check.contentTintColor = .systemGreen
        check.translatesAutoresizingMaskIntoConstraints = false
        let step = NSTextField(labelWithString: "步骤 4/4")
        step.identifier = NSUserInterfaceItemIdentifier("onboarding.result.step")
        step.font = .systemFont(ofSize: 13, weight: .semibold)
        step.textColor = .secondaryLabelColor
        step.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: "UsageInk 已准备好")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        let display = NSTextField(labelWithString: "Bound Display")
        display.identifier = NSUserInterfaceItemIdentifier("onboarding.result.boundDisplay")
        display.translatesAutoresizingMaskIntoConstraints = false
        let trust = NSTextField(labelWithString: "Panel Trust assumed")
        trust.identifier = NSUserInterfaceItemIdentifier("onboarding.result.panelTrust")
        trust.textColor = .systemGreen
        trust.translatesAutoresizingMaskIntoConstraints = false
        let summary = NativeGroupedSurface(
            identifier: "onboarding.result.summary",
            accessibilityLabel: "绑定结果",
            rows: [display, trust]
        )
        let preview = NSImageView()
        preview.identifier = NSUserInterfaceItemIdentifier("onboarding.result.preview")
        preview.setAccessibilityIdentifier("onboarding.result.preview")
        preview.setAccessibilityLabel("Display connected preview")
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.translatesAutoresizingMaskIntoConstraints = false
        let open = NSButton(title: "打开概览", target: self, action: #selector(openOnboardingOverview))
        open.identifier = NSUserInterfaceItemIdentifier("onboarding.result.openOverview")
        open.setAccessibilityIdentifier("onboarding.result.openOverview")
        open.bezelStyle = .rounded
        open.translatesAutoresizingMaskIntoConstraints = false
        success.addSubview(check)
        success.addSubview(step)
        success.addSubview(title)
        success.addSubview(summary)
        success.addSubview(preview)
        success.addSubview(open)
        NSLayoutConstraint.activate([
            check.topAnchor.constraint(equalTo: success.safeAreaLayoutGuide.topAnchor, constant: 30),
            check.leadingAnchor.constraint(equalTo: success.leadingAnchor),
            check.widthAnchor.constraint(equalToConstant: 28),
            check.heightAnchor.constraint(equalToConstant: 28),
            step.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 12),
            step.centerYAnchor.constraint(equalTo: check.centerYAnchor),
            title.topAnchor.constraint(equalTo: check.bottomAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: check.leadingAnchor),
            summary.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 16),
            summary.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            summary.trailingAnchor.constraint(equalTo: success.trailingAnchor),
            preview.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 18),
            preview.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            preview.widthAnchor.constraint(equalToConstant: 320),
            preview.heightAnchor.constraint(equalToConstant: 240),
            open.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 18),
            open.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            open.bottomAnchor.constraint(lessThanOrEqualTo: success.safeAreaLayoutGuide.bottomAnchor, constant: -28),
        ])
        let failure = NSView()
        failure.identifier = NSUserInterfaceItemIdentifier("onboarding.result.failure")
        let failureStep = NSTextField(labelWithString: "步骤 4/4")
        failureStep.font = .systemFont(ofSize: 13, weight: .semibold)
        failureStep.textColor = .secondaryLabelColor
        failureStep.translatesAutoresizingMaskIntoConstraints = false
        let failureTitle = NSTextField(labelWithString: "尚未建立可用显示器")
        failureTitle.font = .systemFont(ofSize: 28, weight: .semibold)
        failureTitle.translatesAutoresizingMaskIntoConstraints = false
        let failureDetail = NSTextField(wrappingLabelWithString: "首次电子纸帧未成功完成。请重新选择设备后再试。")
        failureDetail.textColor = .secondaryLabelColor
        failureDetail.translatesAutoresizingMaskIntoConstraints = false
        let failureDisplay = NSTextField(labelWithString: "Bound Display: 未建立")
        failureDisplay.identifier = NSUserInterfaceItemIdentifier("onboarding.result.failure.boundDisplay")
        failureDisplay.setAccessibilityIdentifier("onboarding.result.failure.boundDisplay")
        failureDisplay.setAccessibilityLabel("Bound Display 未建立")
        failureDisplay.translatesAutoresizingMaskIntoConstraints = false
        let failureTrust = NSTextField(labelWithString: "Panel Trust invalid")
        failureTrust.identifier = NSUserInterfaceItemIdentifier("onboarding.result.failure.panelTrust")
        failureTrust.setAccessibilityIdentifier("onboarding.result.failure.panelTrust")
        failureTrust.setAccessibilityLabel("Panel Trust invalid")
        failureTrust.textColor = .systemRed
        failureTrust.translatesAutoresizingMaskIntoConstraints = false
        let failureEPDResult = NSTextField(labelWithString: "Display not bound")
        failureEPDResult.identifier = NSUserInterfaceItemIdentifier("onboarding.result.failure.epdResult")
        failureEPDResult.setAccessibilityIdentifier("onboarding.result.failure.epdResult")
        failureEPDResult.setAccessibilityLabel("Display not bound")
        failureEPDResult.textColor = .secondaryLabelColor
        failureEPDResult.translatesAutoresizingMaskIntoConstraints = false
        let retry = NSButton(title: "重新选择设备", target: self, action: #selector(retryOnboardingBind))
        retry.identifier = NSUserInterfaceItemIdentifier("onboarding.result.retryBind")
        retry.setAccessibilityIdentifier("onboarding.result.retryBind")
        retry.bezelStyle = .rounded
        retry.translatesAutoresizingMaskIntoConstraints = false
        let failureSummary = NativeGroupedSurface(
            identifier: "onboarding.result.failure.summary",
            accessibilityLabel: "绑定失败详情",
            rows: [failureDisplay, failureTrust, failureEPDResult]
        )
        failure.addSubview(failureStep)
        failure.addSubview(failureTitle)
        failure.addSubview(failureDetail)
        failure.addSubview(failureSummary)
        failure.addSubview(retry)
        NSLayoutConstraint.activate([
            failureStep.topAnchor.constraint(equalTo: failure.safeAreaLayoutGuide.topAnchor, constant: 30),
            failureStep.leadingAnchor.constraint(equalTo: failure.leadingAnchor),
            failureTitle.topAnchor.constraint(equalTo: failureStep.bottomAnchor, constant: 8),
            failureTitle.leadingAnchor.constraint(equalTo: failureStep.leadingAnchor),
            failureDetail.topAnchor.constraint(equalTo: failureTitle.bottomAnchor, constant: 16),
            failureDetail.leadingAnchor.constraint(equalTo: failureTitle.leadingAnchor),
            failureDetail.trailingAnchor.constraint(lessThanOrEqualTo: failure.trailingAnchor),
            failureSummary.topAnchor.constraint(equalTo: failureDetail.bottomAnchor, constant: 18),
            failureSummary.leadingAnchor.constraint(equalTo: failureTitle.leadingAnchor),
            failureSummary.trailingAnchor.constraint(equalTo: failure.trailingAnchor),
            retry.topAnchor.constraint(equalTo: failureSummary.bottomAnchor, constant: 20),
            retry.leadingAnchor.constraint(equalTo: failureTitle.leadingAnchor),
        ])
        for child in [success, failure] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                child.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                child.topAnchor.constraint(equalTo: view.topAnchor),
                child.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
        return view
    }

    private func makeSettings() -> NSView {
        let container = NSView()
        container.identifier = NSUserInterfaceItemIdentifier("section.settings")
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("settings.firstRun")
        view.setAccessibilityIdentifier("settings.firstRun")
        view.setAccessibilityLabel("UsageInk 首次运行数据披露")
        let title = NSTextField(labelWithString: MainWindowSection.settings.title)
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.identifier = NSUserInterfaceItemIdentifier("settings.firstRun.title")
        title.setAccessibilityIdentifier("settings.firstRun.title")
        title.setAccessibilityLabel("设置")
        title.translatesAutoresizingMaskIntoConstraints = false
        let detail = NSTextField(wrappingLabelWithString: "第 1 步：先了解数据边界，再查找显示器。")
        detail.identifier = NSUserInterfaceItemIdentifier("settings.firstRun.summary")
        detail.setAccessibilityIdentifier("settings.firstRun.summary")
        detail.setAccessibilityLabel("首次运行第 1 步说明")
        detail.textColor = .secondaryLabelColor
        detail.translatesAutoresizingMaskIntoConstraints = false

        let summaries = NativeGroupedSurface(
            title: "数据处理摘要",
            identifier: "settings.firstRun.blocks",
            accessibilityLabel: "UsageInk 数据处理摘要",
            rows: [
                ("settings.firstRun.localRead", "本机读取\n仅从本机 Codex 会话读取 token_count 活动。"),
                ("settings.firstRun.localStorage", "本机存储且不上传\nUsageInk 数据仅存储在本机，不发送遥测或上传。"),
                ("settings.firstRun.publicOutput", "Bound Display 为公开输出\n绑定显示器上的内容会被附近的人直接看到。"),
            ].map { identifier, copy in
                Self.wrappingCopy(identifier: identifier, text: copy)
            }
        )

        let disclosure = NSTextView()
        disclosure.identifier = NSUserInterfaceItemIdentifier("settings.firstRunDisclosure")
        disclosure.setAccessibilityIdentifier("settings.firstRunDisclosure")
        disclosure.setAccessibilityLabel("首次运行披露")
        disclosure.string = FirstRunDisclosure.bilingualText
        disclosure.isEditable = false
        disclosure.isSelectable = true
        disclosure.drawsBackground = false
        disclosure.font = .systemFont(ofSize: 13)
        disclosure.textContainerInset = NSSize(width: 0, height: 4)
        disclosure.isVerticallyResizable = true
        disclosure.isHorizontallyResizable = false
        disclosure.autoresizingMask = [.width]
        disclosure.textContainer?.widthTracksTextView = true
        disclosure.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        let scroll = NSScrollView()
        scroll.identifier = NSUserInterfaceItemIdentifier("settings.firstRunDisclosure.scroll")
        scroll.setAccessibilityIdentifier("settings.firstRunDisclosure.scroll")
        scroll.setAccessibilityLabel("首次运行披露")
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.documentView = disclosure
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 220).isActive = true
        let disclosureSurface = NativeGroupedSurface(
            title: "完整披露",
            identifier: "settings.firstRun.disclosure",
            accessibilityLabel: "首次运行披露",
            rows: [scroll]
        )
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
        view.addSubview(disclosureSurface)
        view.addSubview(continueButton)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 18),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
            summaries.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 16),
            summaries.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            summaries.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            disclosureSurface.topAnchor.constraint(equalTo: summaries.bottomAnchor, constant: 16),
            disclosureSurface.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            disclosureSurface.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            continueButton.topAnchor.constraint(equalTo: disclosureSurface.bottomAnchor, constant: 16),
            continueButton.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            continueButton.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -28),
        ])
        view.translatesAutoresizingMaskIntoConstraints = false
        settingsPage.rootView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        container.addSubview(settingsPage.rootView)
        MainWindowChrome.pinReadingColumn(view, in: container)
        NSLayoutConstraint.activate([
            settingsPage.rootView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            settingsPage.rootView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            settingsPage.rootView.topAnchor.constraint(equalTo: container.topAnchor),
            settingsPage.rootView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view.isHidden = true
        return container
    }

    private func makeDisplay() -> NSView {
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("section.display")
        let regular = displayPage.rootView
        let onboarding = makeOnboardingBind()
        onboarding.identifier = NSUserInterfaceItemIdentifier("display.onboarding")
        regular.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(regular)
        view.addSubview(onboarding)
        NSLayoutConstraint.activate([
            regular.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            regular.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            regular.topAnchor.constraint(equalTo: view.topAnchor),
            regular.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        MainWindowChrome.pinReadingColumn(onboarding, in: view)
        return view
    }

    private func makeOnboardingBind() -> NSView {
        let view = NSView()
        let step = NSTextField(labelWithString: "步骤 2/4")
        step.identifier = NSUserInterfaceItemIdentifier("onboarding.bind.step")
        step.font = .systemFont(ofSize: 13, weight: .semibold)
        step.textColor = .secondaryLabelColor
        step.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: "绑定你的 EPD-nRF5")
        title.identifier = NSUserInterfaceItemIdentifier("onboarding.bind.title")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        let detail = NSTextField(wrappingLabelWithString: "选择附近广播的显示器，再确认绑定。兼容性会在连接后验证。")
        detail.identifier = NSUserInterfaceItemIdentifier("onboarding.bind.detail")
        detail.textColor = .secondaryLabelColor
        detail.translatesAutoresizingMaskIntoConstraints = false
        let status = NSTextField(wrappingLabelWithString: "正在扫描显示器…")
        status.identifier = NSUserInterfaceItemIdentifier("onboarding.bind.status")
        status.setAccessibilityIdentifier("onboarding.bind.status")
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false
        let candidates = NSStackView()
        candidates.identifier = NSUserInterfaceItemIdentifier("onboarding.bind.candidates")
        candidates.setAccessibilityIdentifier("onboarding.bind.candidates")
        candidates.setAccessibilityLabel("可绑定显示器")
        candidates.orientation = .vertical
        candidates.alignment = .leading
        candidates.spacing = 8
        let devices = NativeGroupedSurface(
            title: "附近的显示器",
            identifier: "onboarding.bind.devices",
            accessibilityLabel: "附近的显示器",
            rows: [candidates]
        )
        let rescan = NSButton(title: "重新扫描", target: self, action: #selector(rescanOnboardingDisplays))
        rescan.identifier = NSUserInterfaceItemIdentifier("onboarding.bind.rescan")
        rescan.setAccessibilityIdentifier("onboarding.bind.rescan")
        rescan.bezelStyle = .rounded
        rescan.translatesAutoresizingMaskIntoConstraints = false
        let confirm = NSButton(title: "绑定此显示器", target: self, action: #selector(confirmOnboardingBind))
        confirm.identifier = NSUserInterfaceItemIdentifier("onboarding.bind.confirm")
        confirm.setAccessibilityIdentifier("onboarding.bind.confirm")
        confirm.bezelStyle = .rounded
        confirm.translatesAutoresizingMaskIntoConstraints = false
        let actions = NSStackView(views: [rescan, confirm])
        actions.orientation = .horizontal
        actions.spacing = 12
        actions.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(step)
        view.addSubview(title)
        view.addSubview(detail)
        view.addSubview(status)
        view.addSubview(devices)
        view.addSubview(actions)
        NSLayoutConstraint.activate([
            step.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 30),
            step.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            title.topAnchor.constraint(equalTo: step.bottomAnchor, constant: 8),
            title.leadingAnchor.constraint(equalTo: step.leadingAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
            status.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 18),
            status.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
            devices.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 18),
            devices.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            devices.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            actions.topAnchor.constraint(greaterThanOrEqualTo: devices.bottomAnchor, constant: 22),
            actions.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            actions.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -28),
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

        let health = NativeGroupedSurface(
            title: "状态",
            identifier: "overview.health",
            accessibilityLabel: "账户、本机活动与 Bound Display 状态",
            rows: [
                makeHealthRow(
                    identifier: "overview.card.account",
                    title: "Codex Account",
                    symbol: "person.crop.circle.fill"
                ),
                makeHealthRow(
                    identifier: "overview.card.activity",
                    title: "本机活动",
                    symbol: "doc.text.fill"
                ),
                makeHealthRow(
                    identifier: "overview.card.display",
                    title: "Bound Display",
                    symbol: "display"
                ),
            ]
        )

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

        let column = NSView()
        view.addSubview(column)
        MainWindowChrome.pinReadingColumn(column, in: view)
        column.addSubview(title)
        column.addSubview(health)
        column.addSubview(epd)
        column.addSubview(actions)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: column.safeAreaLayoutGuide.topAnchor, constant: 30),
            title.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            health.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 20),
            health.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            health.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            epd.centerXAnchor.constraint(equalTo: column.centerXAnchor),
            epd.topAnchor.constraint(equalTo: health.bottomAnchor, constant: 24),
            epd.widthAnchor.constraint(equalToConstant: 600),
            epd.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor),
            epd.heightAnchor.constraint(equalTo: epd.widthAnchor, multiplier: 3.0 / 4.0),
            actions.topAnchor.constraint(equalTo: epd.bottomAnchor, constant: 22),
            actions.centerXAnchor.constraint(equalTo: epd.centerXAnchor),
            actions.bottomAnchor.constraint(lessThanOrEqualTo: column.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
        return view
    }

    private func makeHealthRow(identifier: String, title: String, symbol: String) -> NSView {
        let row = NSStackView()
        row.identifier = NSUserInterfaceItemIdentifier(identifier)
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.group)
        row.setAccessibilityIdentifier(identifier)
        row.setAccessibilityLabel(title)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.setAccessibilityElement(false)
        icon.contentTintColor = .systemGreen
        icon.identifier = NSUserInterfaceItemIdentifier("\(identifier).icon")
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 13)
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let status = NSTextField(labelWithString: "—")
        status.textColor = .systemGreen
        status.font = .systemFont(ofSize: 13, weight: .medium)
        status.alignment = .right
        status.identifier = NSUserInterfaceItemIdentifier("\(identifier).status")
        status.setAccessibilityIdentifier("\(identifier).status")
        status.setContentHuggingPriority(.required, for: .horizontal)

        row.addArrangedSubview(icon)
        row.addArrangedSubview(titleField)
        row.addArrangedSubview(status)
        return row
    }

    private static func wrappingCopy(identifier: String, text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(text)
        field.font = .systemFont(ofSize: 13, weight: .medium)
        field.maximumNumberOfLines = 0
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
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
            Self.search(identifier: "display.regular", from: display)?.isHidden = false
            Self.search(identifier: "display.onboarding", from: display)?.isHidden = true
            (Self.search(identifier: "display.scan.status", from: display) as? NSTextField)?.stringValue = "正在载入显示器状态…"
            (Self.search(identifier: "display.action.findAndBind", from: display) as? NSButton)?.isEnabled = false
        }
        if let contentStyle = sectionViews[.contentStyle] {
            Self.search(identifier: "contentStyle.regular", from: contentStyle)?.isHidden = false
            Self.search(identifier: "contentStyle.onboarding", from: contentStyle)?.isHidden = true
            Self.search(identifier: "contentStyle.result", from: contentStyle)?.isHidden = true
        }
        if let settings = sectionViews[.settings] {
            Self.search(identifier: "settings.regular", from: settings)?.isHidden = false
            Self.search(identifier: "settings.firstRun", from: settings)?.isHidden = true
            Self.search(identifier: "settings.firstRun.blocks", from: settings)?.isHidden = true
            Self.search(identifier: "settings.firstRun.disclosure", from: settings)?.isHidden = true
            Self.search(identifier: "settings.firstRunDisclosure.scroll", from: settings)?.isHidden = true
            Self.search(identifier: "settings.firstRun.continue", from: settings)?.isHidden = true
        }
    }

    private func updateSettings(_ snapshot: RuntimeSnapshot) {
        guard let settings = sectionViews[.settings] else { return }
        let showsDisclosure = snapshot.showsFirstRunDisclosure && onboardingPhase == .privacy
        let showsResetProgress = onboardingPhase == .resetting
        let firstRun = Self.search(identifier: "settings.firstRun", from: settings)
        let regular = Self.search(identifier: "settings.regular", from: settings)
        firstRun?.isHidden = !showsDisclosure && !showsResetProgress
        regular?.isHidden = showsDisclosure || showsResetProgress
        if let firstRun {
            let title = Self.search(identifier: "settings.firstRun.title", from: firstRun) as? NSTextField
            title?.stringValue = showsResetProgress ? "正在重置 UsageInk 数据" : "UsageInk 如何处理数据"
            title?.setAccessibilityLabel(title?.stringValue ?? "设置")
        }
        (Self.search(identifier: "settings.firstRun.summary", from: settings) as? NSTextField)?.stringValue =
            showsResetProgress ? "正在清除本机 UsageInk 数据与偏好，请稍候。" : "第 1 步：先了解数据边界，再查找显示器。"
        Self.search(identifier: "settings.firstRun.blocks", from: settings)?.isHidden = !showsDisclosure || showsResetProgress
        Self.search(identifier: "settings.firstRun.disclosure", from: settings)?.isHidden = !showsDisclosure || showsResetProgress
        Self.search(identifier: "settings.firstRunDisclosure.scroll", from: settings)?.isHidden = !showsDisclosure || showsResetProgress
        let continueButton = Self.search(identifier: "settings.firstRun.continue", from: settings) as? NSButton
        continueButton?.isHidden = !showsDisclosure || showsResetProgress
        continueButton?.isEnabled = showsDisclosure && snapshot.binding == .unbound
    }

    private func updateContentStyle(_ snapshot: RuntimeSnapshot) {
        guard let contentStyle = sectionViews[.contentStyle] else { return }
        let showsStyle = onboardingPhase == .style
            || onboardingPhase == .awaitingStyleSave
            || onboardingPhase == .awaitingRefresh
        let showsResult = onboardingPhase == .success || onboardingPhase == .failure
        Self.search(identifier: "contentStyle.regular", from: contentStyle)?.isHidden = showsStyle || showsResult
        Self.search(identifier: "contentStyle.onboarding", from: contentStyle)?.isHidden = !showsStyle
        Self.search(identifier: "contentStyle.result", from: contentStyle)?.isHidden = !showsResult
        if !showsStyle && !showsResult {
            return
        }
        if let onboarding = Self.search(identifier: "contentStyle.onboarding", from: contentStyle) {
            updateOnboardingStyle(snapshot, view: onboarding)
        }
        if let result = Self.search(identifier: "contentStyle.result", from: contentStyle) {
            updateOnboardingResult(snapshot, view: result)
        }
    }

    private func updateOnboardingStyle(_ snapshot: RuntimeSnapshot, view: NSView) {
        let waiting = onboardingPhase == .awaitingStyleSave || onboardingPhase == .awaitingRefresh
        let cards = DisplayStyle.allCases.compactMap { style in
            Self.search(identifier: "onboarding.style.\(style.rawValue)", from: view) as? NSButton
        }
        for button in cards {
            guard let raw = button.identifier?.rawValue,
                  let style = DisplayStyle(rawValue: raw.replacingOccurrences(of: "onboarding.style.", with: "")) else {
                continue
            }
            button.state = style == styleDraft ? .on : .off
            button.isEnabled = !waiting
        }
        (Self.search(identifier: "onboarding.style.back", from: view) as? NSButton)?.isEnabled = !waiting
        let continueButton = Self.search(identifier: "onboarding.style.continue", from: view) as? NSButton
        continueButton?.title = onboardingStyleSaveFailure == nil
            ? "继续：完成绑定"
            : "重试保存并完成绑定"
        continueButton?.isEnabled = onboardingPhase == .style
            && Self.isOnboardingReady(snapshot)
            && snapshot.isPersistenceWritable
            && preferencesCoordinator.canRequestDisplayStyle
        let working = Self.search(identifier: "onboarding.style.working", from: view) as? NSTextField
        switch onboardingPhase {
        case .awaitingStyleSave:
            working?.stringValue = "正在保存所选样式…"
        case .awaitingRefresh:
            working?.stringValue = "正在写入首个完整电子纸帧…"
        default:
            working?.stringValue = ""
        }
        let error = Self.search(identifier: "onboarding.style.error", from: view) as? NSTextField
        error?.stringValue = onboardingStyleSaveFailure?.bilingualCopy ?? ""
        error?.isHidden = onboardingPhase != .style || onboardingStyleSaveFailure == nil
        guard let preview = Self.search(identifier: "onboarding.style.preview", from: view) as? NSImageView else {
            return
        }
        guard var input = snapshot.previewInput else {
            preview.image = nil
            return
        }
        input.preferences.displayStyle = styleDraft
        preview.image = EPDPreviewRenderer.image(for: input)
        preview.setAccessibilityLabel(EPDPreviewRenderer.accessibilityLabel(for: input))
    }

    private func updateOnboardingResult(_ snapshot: RuntimeSnapshot, view: NSView) {
        let success = Self.search(identifier: "onboarding.result.success", from: view)
        let failure = Self.search(identifier: "onboarding.result.failure", from: view)
        success?.isHidden = onboardingPhase != .success
        failure?.isHidden = onboardingPhase != .failure
        if onboardingPhase == .failure, let failure {
            let displayName = Self.failureDisplayName(snapshot)
            let display = Self.search(
                identifier: "onboarding.result.failure.boundDisplay",
                from: failure
            ) as? NSTextField
            display?.stringValue = "Bound Display: \(displayName)"
            display?.setAccessibilityLabel(display?.stringValue ?? "Bound Display")
            (Self.search(identifier: "onboarding.result.failure.panelTrust", from: failure) as? NSTextField)?.stringValue =
                "Panel Trust invalid"
            let result = Self.failureEPDResult(snapshot)
            let epdResult = Self.search(
                identifier: "onboarding.result.failure.epdResult",
                from: failure
            ) as? NSTextField
            epdResult?.stringValue = result
            epdResult?.setAccessibilityLabel(result)
            return
        }
        guard onboardingPhase == .success, let success else { return }
        let name = snapshot.boundDisplayName ?? "Bound Display"
        (Self.search(identifier: "onboarding.result.boundDisplay", from: success) as? NSTextField)?.stringValue =
            "Bound Display: \(name)"
        (Self.search(identifier: "onboarding.result.panelTrust", from: success) as? NSTextField)?.stringValue =
            "Panel Trust assumed"
        guard let preview = Self.search(identifier: "onboarding.result.preview", from: success) as? NSImageView,
              let input = snapshot.previewInput else {
            return
        }
        preview.image = EPDPreviewRenderer.image(for: input)
        preview.setAccessibilityLabel("Display connected preview")
    }

    private static func failureDisplayName(_ snapshot: RuntimeSnapshot) -> String {
        if snapshot.binding == .bound {
            return snapshot.boundDisplayName ?? "Bound Display"
        }
        return "未建立"
    }

    private static func failureEPDResult(_ snapshot: RuntimeSnapshot) -> String {
        guard snapshot.binding == .bound else { return "Display not bound" }
        switch snapshot.bleLink {
        case .disconnected, .unavailable, .unreachable:
            return "Display unavailable"
        case .unbound, .scanning, .connecting, .discovering, .subscribing, .awaitingConfig, .initializing, .ready:
            return "Initial frame not completed"
        }
    }

    private func updateDisplay(_ snapshot: RuntimeSnapshot) {
        guard let display = sectionViews[.display] else {
            return
        }
        let isOnboarding = onboardingPhase == .bind || onboardingPhase == .returningToBind
        Self.search(identifier: "display.regular", from: display)?.isHidden = isOnboarding
        Self.search(identifier: "display.onboarding", from: display)?.isHidden = !isOnboarding
        if isOnboarding {
            updateOnboardingBind(snapshot, display: display)
            return
        }
        displayPage.apply(snapshot)
    }

    private func updateOnboardingBind(_ snapshot: RuntimeSnapshot, display: NSView) {
        guard let onboarding = Self.search(identifier: "display.onboarding", from: display),
              let status = Self.search(identifier: "onboarding.bind.status", from: onboarding) as? NSTextField,
              let candidates = Self.search(identifier: "onboarding.bind.candidates", from: onboarding) as? NSStackView,
              let rescan = Self.search(identifier: "onboarding.bind.rescan", from: onboarding) as? NSButton,
              let confirm = Self.search(identifier: "onboarding.bind.confirm", from: onboarding) as? NSButton else {
            return
        }
        let connecting = Self.isConnecting(snapshot.bleLink)
        let isReturning = onboardingPhase == .returningToBind
        let isFirmwareIncompatible = snapshot.lastBLEClassification == .firmwareIncompatible
        status.stringValue = isReturning ? "正在解除当前显示器…" : Self.onboardingBindStatus(snapshot)
        status.textColor = snapshot.lastBLEClassification == nil ? .secondaryLabelColor : .systemRed
        let currentIdentifiers = Set(snapshot.bindCandidates.map(\.identifier))
        if isFirmwareIncompatible,
           !wasFirmwareIncompatible,
           let selectedCandidateIdentifier {
            incompatibleCandidateIdentifiers.insert(selectedCandidateIdentifier)
            self.selectedCandidateIdentifier = nil
        }
        wasFirmwareIncompatible = isFirmwareIncompatible
        if displayedCandidateIdentifiers != currentIdentifiers || isReturning {
            self.selectedCandidateIdentifier = nil
        }
        displayedCandidateIdentifiers = currentIdentifiers
        for arranged in candidates.arrangedSubviews {
            candidates.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        candidateButtonIdentifiers.removeAll()
        var duplicateCounts: [String: Int] = [:]
        for candidate in snapshot.bindCandidates {
            let base = candidate.shortIdentifier.lowercased()
            let count = duplicateCounts[base, default: 0]
            duplicateCounts[base] = count + 1
            let suffix = count == 0 ? base : "\(base)-\(count + 1)"
            let identifier = "onboarding.bind.candidate.\(suffix)"
            candidateButtonIdentifiers[identifier] = candidate.identifier
            let name = ProductState.sanitizedDisplayName(candidate.advertisedName) ?? "未命名显示器"
            let button = NSButton(
                title: "\(name) · RSSI \(candidate.rssi) · \(candidate.shortIdentifier)",
                target: self,
                action: #selector(selectOnboardingCandidate(_:))
            )
            button.identifier = NSUserInterfaceItemIdentifier(identifier)
            button.setAccessibilityIdentifier(identifier)
            button.setAccessibilityLabel("选择 \(name)，信号 \(candidate.rssi)，标识 \(candidate.shortIdentifier)")
            button.bezelStyle = .rounded
            button.state = candidate.identifier == selectedCandidateIdentifier ? .on : .off
            button.isEnabled = !connecting
                && !isReturning
                && !incompatibleCandidateIdentifiers.contains(candidate.identifier)
            candidates.addArrangedSubview(button)
        }
        rescan.isEnabled = !connecting && !isReturning
        confirm.isEnabled = !connecting
            && !isReturning
            && selectedCandidateIdentifier.map { !incompatibleCandidateIdentifiers.contains($0) } == true
    }

    private static func isConnecting(_ state: BLELinkState) -> Bool {
        switch state {
        case .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
            return true
        case .unavailable, .unbound, .scanning, .ready, .disconnected, .unreachable:
            return false
        }
    }

    private static func onboardingBindStatus(_ snapshot: RuntimeSnapshot) -> String {
        if let classification = snapshot.lastBLEClassification {
            return classification.menuText(language: .simplifiedChinese)
        }
        switch snapshot.bleLink {
        case .scanning:
            return snapshot.bindCandidates.isEmpty ? "正在扫描显示器…" : "请选择要绑定的显示器。"
        case .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
            return snapshot.bleLink.menuText(language: .simplifiedChinese) ?? "正在连接显示器…"
        case .unavailable:
            return "蓝牙不可用"
        case .unreachable:
            return "显示器不可用"
        case .unbound:
            return snapshot.bindCandidates.isEmpty ? "未找到可绑定显示器。" : "请选择要绑定的显示器。"
        case .ready, .disconnected:
            return "正在确认已绑定显示器…"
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
        setPreviewAccessibilityLabel(EPDPreviewRenderer.accessibilityLabel(for: input))
        if let image = EPDPreviewRenderer.image(for: input) {
            setPreview(image: image, loadingText: nil)
        } else {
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

    private static func color(_ status: OverviewStatus) -> NSColor {
        switch status {
        case .healthy: return .systemGreen
        case .working: return .systemBlue
        case .attention: return .systemOrange
        case .failure: return .systemRed
        }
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
        guard onboardingPhase == .inactive else { return }
        guard let raw = sender.identifier?.rawValue,
              let section = MainWindowSection(rawValue: raw.replacingOccurrences(of: "sidebar.", with: "")) else {
            return
        }
        selectSection(section)
        window?.makeFirstResponder(sender)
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
        guard onboardingPhase == .privacy else { return }
        findAndBindDisplay()
    }

    @objc func findAndBindDisplay() {
        guard canRequestFindAndBind else { return }
        if onboardingPhase == .privacy {
            onboardingPhase = .bind
            selectedCandidateIdentifier = nil
        }
        selectSection(.display)
        if let snapshot {
            updateDisplay(snapshot)
        }
        submit?(.findAndBindDisplay)
    }

    @objc private func selectOnboardingCandidate(_ sender: NSButton) {
        guard onboardingPhase == .bind,
              let snapshot,
              !Self.isConnecting(snapshot.bleLink),
              let raw = sender.identifier?.rawValue,
              let identifier = candidateButtonIdentifiers[raw],
              !incompatibleCandidateIdentifiers.contains(identifier),
              snapshot.bindCandidates.contains(where: { $0.identifier == identifier }) else {
            return
        }
        selectedCandidateIdentifier = identifier
        updateDisplay(snapshot)
    }

    @objc private func rescanOnboardingDisplays() {
        guard onboardingPhase == .bind,
              let snapshot,
              !Self.isConnecting(snapshot.bleLink) else {
            return
        }
        selectedCandidateIdentifier = nil
        incompatibleCandidateIdentifiers.removeAll()
        updateDisplay(snapshot)
        submit?(.findAndBindDisplay)
    }

    @objc private func confirmOnboardingBind() {
        guard onboardingPhase == .bind,
              let snapshot,
              !Self.isConnecting(snapshot.bleLink),
              let selectedCandidateIdentifier,
              !incompatibleCandidateIdentifiers.contains(selectedCandidateIdentifier) else {
            return
        }
        guard snapshot.bindCandidates.contains(where: { $0.identifier == selectedCandidateIdentifier }) else {
            return
        }
        submit?(.bindDisplay(selectedCandidateIdentifier))
    }

    @objc private func selectOnboardingStyle(_ sender: NSButton) {
        guard onboardingPhase == .style,
              let raw = sender.identifier?.rawValue,
              let style = DisplayStyle(rawValue: raw.replacingOccurrences(of: "onboarding.style.", with: "")) else {
            return
        }
        if style != styleDraft {
            onboardingStyleSaveFailure = nil
            styleDraft = style
        }
        if let snapshot {
            updateContentStyle(snapshot)
        }
    }

    @objc private func returnToOnboardingBind() {
        guard onboardingPhase == .style else { return }
        onboardingStyleSaveFailure = nil
        onboardingPhase = .returningToBind
        selectedCandidateIdentifier = nil
        selectSection(.display)
        if let snapshot {
            updateDisplay(snapshot)
        }
        submit?(.unbindDisplay)
    }

    @objc private func completeOnboardingStyle() {
        guard onboardingPhase == .style,
              let snapshot,
              Self.isOnboardingReady(snapshot),
              snapshot.isPersistenceWritable else {
            return
        }
        onboardingStyleSaveFailure = nil
        onboardingPhase = .awaitingStyleSave
        observedSelectedStyleRefresh = false
        submit?(.setDisplayStyle(styleDraft))
        updateContentStyle(snapshot)
    }

    @objc private func openOnboardingOverview() {
        guard onboardingPhase == .success else { return }
        onboardingPhase = .inactive
        onboardingStyleSaveFailure = nil
        observedSelectedStyleRefresh = false
        refreshPreferenceGates()
        selectSection(.overview)
        if let snapshot {
            updateContentStyle(snapshot)
        }
    }

    @objc private func retryOnboardingBind() {
        guard onboardingPhase == .failure else { return }
        onboardingPhase = .bind
        onboardingStyleSaveFailure = nil
        selectedCandidateIdentifier = nil
        observedSelectedStyleRefresh = false
        selectSection(.display)
        if let snapshot {
            updateDisplay(snapshot)
            if snapshot.binding == .bound {
                submit?(.unbindDisplay)
            }
        }
        submit?(.findAndBindDisplay)
    }

    @objc private func showDiagnostics() {
        selectSection(.diagnostics)
    }

    @objc private func showSources() {
        selectSection(.sources)
    }

    private func updateVisibleSections() {
        let hidePages = !emptyStateField.isHidden
        for (candidate, view) in sectionViews {
            view.isHidden = hidePages || candidate != selectedSection
        }
    }

    private func applySidebarSearch(_ query: String) {
        var hits = 0
        for case let button as NSButton in sidebarStack.arrangedSubviews {
            guard let raw = button.identifier?.rawValue,
                  let section = MainWindowSection(
                    rawValue: raw.replacingOccurrences(of: "sidebar.", with: "")
                  ) else {
                continue
            }
            let matches = MainWindowChrome.section(section, matches: query)
            button.isHidden = !matches
            if matches {
                hits += 1
            }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        emptyStateField.isHidden = trimmed.isEmpty || hits > 0
        updateVisibleSections()
    }

    @objc private func searchFieldDidChange(_ sender: NSSearchField) {
        applySidebarSearch(sender.stringValue)
    }

    @objc private func toolbarRefresh(_ sender: Any?) {
        submit?(.refreshNow)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, MainWindowChrome.searchItemIdentifier, MainWindowChrome.refreshItemIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch itemIdentifier {
        case MainWindowChrome.searchItemIdentifier:
            return searchToolbarItem
        case MainWindowChrome.refreshItemIdentifier:
            return refreshToolbarItem
        default:
            return nil
        }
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
