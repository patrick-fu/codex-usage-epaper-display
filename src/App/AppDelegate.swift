import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate?

    private(set) var runtime: UsageInkRuntime!
    private(set) var statusItemController: StatusItemController!
    private(set) var settingsPanelController: SettingsPanelController!
    private(set) var mainWindowController: MainWindowController!
    private(set) var latestSnapshot: RuntimeSnapshot?
    var confirmations: ConfirmationPrompting = AlertConfirmationPrompt()

    static func main() {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            installDelegate(on: NSApplication.shared)
        }
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }

    @discardableResult
    static func installDelegate(on app: NSApplication = .shared) -> AppDelegate {
        if let existing = app.delegate as? AppDelegate {
            return existing
        }
        if let shared {
            app.delegate = shared
            return shared
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        return delegate
    }

    override init() {
        super.init()
        if AppDelegate.shared == nil {
            AppDelegate.shared = self
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if mainWindowController != nil {
            return
        }
        PersistenceLocation.installTestHostIsolationIfNeeded()
        ActivityLocation.installTestHostIsolationIfNeeded()
        _ = NSApp.setActivationPolicy(.regular)
        installMainMenu()

        let controller = MainWindowController(snapshot: nil)
        mainWindowController = controller
        controller.preferenceGatesDidChange = { [weak self] in
            self?.updatePreferenceMenuGates()
        }
        controller.openBluetoothSettings = {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else {
                return
            }
            NSWorkspace.shared.open(url)
        }

        let sink = MainSnapshotSink { snapshot in
            controller.apply(snapshot)
            self.statusItemController?.apply(snapshot)
            self.settingsPanelController?.apply(snapshot)
            self.latestSnapshot = snapshot
            self.updateDisplayMenu(snapshot)
        }
        let runtimeInstance = UsageInkRuntime(makeLink: Self.makeDisplayLink) { snapshot in
            sink.publish(snapshot)
        }
        self.runtime = runtimeInstance
        controller.submit = { (command: RuntimeCommand) in
            runtimeInstance.submit(command)
        }
        controller.submitPreferenceMutation = { command, receipt in
            runtimeInstance.submit(command, preferenceMutationID: receipt)
        }
        runtimeInstance.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(hostWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(hostDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        controller.showWindow(nil as Any?)
    }

    @objc private func hostWillSleep() {
        runtime.submit(.hostWillSleep)
    }

    @objc private func hostDidWake() {
        runtime.submit(.hostDidWake)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindowController?.showWindow(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func installLegacyTestShell() {
        let settings = SettingsPanelController()
        settingsPanelController = settings
        let controller = StatusItemController(
            settings: settings,
            confirmations: AlertConfirmationPrompt(),
            installsSystemStatusItem: false
        )
        statusItemController = controller
        if let runtime {
            if let snapshot = latestSnapshot {
                controller.apply(snapshot)
            } else {
                controller.apply(Self.unknownSnapshot)
            }
            controller.submit = { command in
                runtime.submit(command)
            }
            settings.submit = { command in
                runtime.submit(command)
            }
        }
    }

    func connectLegacyTestShellToRuntime() {
        guard let runtime, let controller = statusItemController, let settings = settingsPanelController else {
            return
        }
        controller.submit = { command in
            runtime.submit(command)
        }
        settings.submit = { command in
            runtime.submit(command)
        }
    }

    func deactivateLegacyTestShell() {
        statusItemController = nil
        settingsPanelController = nil
    }

    static var unknownSnapshot: RuntimeSnapshot {
        RuntimeSnapshot(
            statusSummary: StatusSummaryFormatter(language: .resolveSystem()).summary(
                account: AccountObservation.unknown,
                local: LocalActivityObservation.unknown,
                displayUnavailable: false
            ),
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false
        )
    }

    func updateDisplayMenu(_ snapshot: RuntimeSnapshot) {
        guard let displayMenu = NSApp.mainMenu?.item(withTitle: "Display")?.submenu else {
            return
        }
        displayMenu.items.filter { $0.action != nil }.forEach { $0.target = self }
        let styleItem = displayMenu.item(withTitle: "Display Style")
        styleItem?.submenu?.items.forEach { $0.target = self }
        displayMenu.item(withTitle: "Find and Bind Display…")?.isHidden = snapshot.binding != .unbound
        displayMenu.item(withTitle: "Find and Bind Display…")?.isEnabled =
            snapshot.binding == .unbound && mainWindowController.canRequestFindAndBind
        displayMenu.item(withTitle: "Unbind Display…")?.isHidden = snapshot.binding != .bound
        displayMenu.item(withTitle: "Find and Bind Display…")?.keyEquivalent = snapshot.binding == .unbound ? "b" : ""
        displayMenu.item(withTitle: "Unbind Display…")?.keyEquivalent = snapshot.binding == .bound ? "b" : ""
        displayMenu.item(withTitle: "Refresh Now")?.isEnabled = snapshot.binding == .bound
        for style in DisplayStyle.allCases {
            displayMenu
                .item(withTitle: "Display Style")?
                .submenu?
                .item(withTitle: style.menuTitle)?
                .state = style == snapshot.displayStyle ? .on : .off
        }
        displayMenu.item(withTitle: "Configure Wakeup Pin…")?.isHidden = !snapshot.hasReadyWakeupConfiguration
        displayMenu.item(withTitle: "Configure Wakeup Pin…")?.isEnabled = snapshot.hasReadyWakeupConfiguration
        updatePreferenceMenuGates()
    }

    private func updatePreferenceMenuGates() {
        guard let displayMenu = NSApp.mainMenu?.item(withTitle: "Display")?.submenu else { return }
        let canStyle = mainWindowController?.canRequestDisplayStyle ?? false
        let styleItem = displayMenu.item(withTitle: "Display Style")
        styleItem?.isEnabled = canStyle
        styleItem?.submenu?.items.forEach { $0.isEnabled = canStyle }
        displayMenu.item(withTitle: "Find and Bind Display…")?.isEnabled =
            latestSnapshot?.binding == .unbound
                && (mainWindowController?.canRequestFindAndBind ?? false)
        displayMenu.item(withTitle: "Rebuild Local Metrics…")?.isEnabled =
            mainWindowController?.canRequestRebuild ?? false
        NSApp.mainMenu?
            .item(withTitle: "UsageInk")?
            .submenu?
            .item(withTitle: "Reset UsageInk Data…")?
            .isEnabled =
            mainWindowController?.canRequestReset ?? false
    }

    @objc private func refreshNow() {
        runtime.submit(.refreshNow)
    }

    @objc private func findAndBindDisplay() {
        guard mainWindowController.canRequestFindAndBind else { return }
        mainWindowController.showWindow(nil)
        mainWindowController.findAndBindDisplay()
    }

    @objc private func unbindDisplay() {
        if AlertConfirmationPrompt().confirmUnbindDisplay() {
            runtime.submit(.unbindDisplay)
        }
    }

    @objc private func selectBalanced() {
        requestDisplayStyle(.balanced)
    }

    @objc private func selectQuotaFocus() {
        requestDisplayStyle(.quotaFocus)
    }

    @objc private func selectActivityFocus() {
        requestDisplayStyle(.activityFocus)
    }

    private func requestDisplayStyle(_ style: DisplayStyle) {
        _ = mainWindowController.requestDisplayStyle(style)
    }

    @objc private func configureWakeupPin() {
        guard let configuration = mainWindowController?.snapshotConfiguration,
              let pin = AlertConfirmationPrompt().requestWakeupPinValue(current: configuration.pin),
              WakeupPin.isAllowed(pin),
              AlertConfirmationPrompt().confirmWakeupPinChange(from: configuration.pin, to: pin) else {
            return
        }
        runtime.submit(
            .configureWakeupPin(
                WakeupPinWriteRequest(
                    pin: pin,
                    sessionGeneration: configuration.sessionGeneration,
                    configDigest: configuration.configDigest
                )
            )
        )
    }

    @objc private func rebuildLocalMetrics() {
        guard mainWindowController.canRequestRebuild else { return }
        if confirmations.confirmRebuildLocalMetrics() {
            _ = mainWindowController.requestRebuild()
        }
    }

    @objc private func resetUsageInkData() {
        guard mainWindowController.canRequestReset else { return }
        if confirmations.confirmResetUsageInkData() {
            _ = mainWindowController.requestReset()
        }
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "UsageInk"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        alert.informativeText = AboutCopy.bilingual(version: version)
        alert.runModal()
    }

    @objc private func showSettings() {
        mainWindowController.showSettings()
    }

    @objc private func showOverview() {
        mainWindowController.showOverview()
    }

    @objc private func showDisplayDiagnostics() {
        mainWindowController.showDisplayDiagnostics()
    }

    @objc private func showMainWindow() {
        mainWindowController.showWindow(nil)
    }

    @objc private func showHelp() {
        let alert = NSAlert()
        alert.messageText = "UsageInk Help"
        alert.informativeText = "UsageInk 的帮助内容将在后续版本补充。"
        alert.runModal()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let topLevelTitles = ["UsageInk", "File", "Edit", "View", "Display", "Window", "Help"]
        let menus: [String: NSMenu] = Dictionary(uniqueKeysWithValues: topLevelTitles.map { title in
            let menu = NSMenu(title: title)
            return (title, menu)
        })

        let appMenu = menus["UsageInk"]!
        appMenu.autoenablesItems = false
        appMenu.addItem(withTitle: "About UsageInk", action: #selector(showAbout), keyEquivalent: "")
        appMenu.items[0].target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        appMenu.items.last?.target = self
        appMenu.addItem(withTitle: "Reset UsageInk Data…", action: #selector(resetUsageInkData), keyEquivalent: "")
        appMenu.items.last?.target = self
        appMenu.items.last?.isEnabled = false
        appMenu.addItem(.separator())
        let hide = appMenu.addItem(withTitle: "Hide UsageInk", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hide.target = NSApp
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        hideOthers.target = NSApp
        let showAll = appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        showAll.target = NSApp
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: "Quit UsageInk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp

        let fileMenu = menus["File"]!
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editMenu = menus["Edit"]!
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")

        let viewMenu = menus["View"]!
        let overview = viewMenu.addItem(withTitle: "Overview", action: #selector(showOverview), keyEquivalent: "1")
        overview.target = self
        let diagnostics = viewMenu.addItem(
            withTitle: "Display Diagnostics…",
            action: #selector(showDisplayDiagnostics),
            keyEquivalent: "d"
        )
        diagnostics.target = self

        let displayMenu = menus["Display"]!
        displayMenu.autoenablesItems = false
        displayMenu.addItem(withTitle: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "r")
        displayMenu.addItem(
            withTitle: "Find and Bind Display…",
            action: #selector(findAndBindDisplay),
            keyEquivalent: "b"
        )
        displayMenu.addItem(
            withTitle: "Unbind Display…",
            action: #selector(unbindDisplay),
            keyEquivalent: ""
        )
        for index in 0...2 {
            displayMenu.items[index].target = self
        }
        let styleMenu = NSMenu(title: "Display Style")
        styleMenu.autoenablesItems = false
        styleMenu.addItem(withTitle: "Balanced", action: #selector(selectBalanced), keyEquivalent: "")
        styleMenu.addItem(withTitle: "Quota Focus", action: #selector(selectQuotaFocus), keyEquivalent: "")
        styleMenu.addItem(withTitle: "Activity Focus", action: #selector(selectActivityFocus), keyEquivalent: "")
        styleMenu.items.forEach { $0.target = self }
        let styleItem = NSMenuItem(title: "Display Style", action: nil, keyEquivalent: "")
        styleItem.submenu = styleMenu
        styleItem.isEnabled = false
        styleMenu.items.forEach { $0.isEnabled = false }
        displayMenu.addItem(styleItem)
        displayMenu.addItem(
            withTitle: "Configure Wakeup Pin…",
            action: #selector(configureWakeupPin),
            keyEquivalent: ""
        )
        displayMenu.addItem(
            withTitle: "Rebuild Local Metrics…",
            action: #selector(rebuildLocalMetrics),
            keyEquivalent: ""
        )
        displayMenu.items.filter { $0.action != nil }.forEach { $0.target = self }
        displayMenu.items[1].keyEquivalent = "b"

        let windowMenu = menus["Window"]!
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        let showWindow = windowMenu.addItem(withTitle: "UsageInk", action: #selector(showMainWindow), keyEquivalent: "")
        showWindow.target = self

        let help = menus["Help"]!.addItem(withTitle: "UsageInk Help", action: #selector(showHelp), keyEquivalent: "?")
        help.target = self

        for title in topLevelTitles {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menus[title]
            mainMenu.addItem(item)
        }
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
        displayMenu.item(withTitle: "Refresh Now")?.isEnabled = false
        displayMenu.item(withTitle: "Find and Bind Display…")?.isEnabled = false
        displayMenu.item(withTitle: "Unbind Display…")?.isHidden = true
        displayMenu.item(withTitle: "Configure Wakeup Pin…")?.isHidden = true
        displayMenu.item(withTitle: "Rebuild Local Metrics…")?.isEnabled = false
    }
}

extension AppDelegate {
    nonisolated fileprivate static func makeDisplayLink(queue: DispatchQueue) -> DisplayLinkControlling {
        if LaunchRuntimeIsolation.usesInertExternalSources {
            return NullDisplayLink()
        }
        return ReadySessionCoordinator(
            radio: NRF5Radio(queue: queue),
            clock: DispatchDisplayClock(queue: queue)
        )
    }
}

final class MainSnapshotSink: @unchecked Sendable {
    private let apply: @MainActor @Sendable (RuntimeSnapshot) -> Void
    private let lock = NSLock()
    private var pending: [RuntimeSnapshot] = []
    private var isDrainScheduled = false

    init(apply: @escaping @MainActor @Sendable (RuntimeSnapshot) -> Void) {
        self.apply = apply
    }

    func publish(_ snapshot: RuntimeSnapshot) {
        lock.lock()
        pending.append(snapshot)
        let shouldSchedule = !isDrainScheduled
        if shouldSchedule {
            isDrainScheduled = true
        }
        lock.unlock()
        guard shouldSchedule else { return }
        DispatchQueue.main.async { [self] in
            drain()
        }
    }

    @MainActor
    private func drain() {
        while true {
            lock.lock()
            guard !pending.isEmpty else {
                isDrainScheduled = false
                lock.unlock()
                return
            }
            let snapshot = pending.removeFirst()
            lock.unlock()
            apply(snapshot)
        }
    }
}
