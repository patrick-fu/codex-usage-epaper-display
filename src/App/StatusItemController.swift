import AppKit

@MainActor
final class StatusItemController: NSObject {
    private(set) var installsSystemStatusItem: Bool
    private let statusItem: NSStatusItem?
    private let fallbackMenu = NSMenu()
    private let settings: SettingsPanelController
    private let confirmations: ConfirmationPrompting
    private let bindPanel: BindScanPanelController
    var submit: (@Sendable (RuntimeCommand) -> Void)? {
        didSet {
            bindPanel.submit = submit
        }
    }
    private var snapshot: RuntimeSnapshot?
    private var didAutoPresentFirstRun = false

    init(
        settings: SettingsPanelController,
        confirmations: ConfirmationPrompting,
        bindPanel: BindScanPanelController = BindScanPanelController(),
        installsSystemStatusItem: Bool = true
    ) {
        self.installsSystemStatusItem = installsSystemStatusItem
        self.statusItem = installsSystemStatusItem
            ? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            : nil
        self.settings = settings
        self.confirmations = confirmations
        self.bindPanel = bindPanel
        super.init()
        statusItem?.button?.image = NSImage(systemSymbolName: "display", accessibilityDescription: "UsageInk")
        statusItem?.button?.image?.isTemplate = true
        statusItem?.menu = fallbackMenu
    }

    var menu: NSMenu? {
        statusItem?.menu ?? fallbackMenu
    }

    var isSettingsVisible: Bool {
        settings.isVisible
    }

    var bindScanPanel: BindScanPanelController {
        bindPanel
    }

    func apply(_ snapshot: RuntimeSnapshot) {
        self.snapshot = snapshot
        settings.apply(snapshot)
        bindPanel.apply(snapshot)
        if snapshot.binding == .bound {
            settings.dismissBindScan(bindPanel)
        }
        rebuildMenu()
        if snapshot.shouldPresentSettingsOnLaunch && !didAutoPresentFirstRun {
            didAutoPresentFirstRun = true
            settings.show()
        }
    }

    func openSettings() {
        settings.show()
    }

    private func rebuildMenu() {
        guard let snapshot, let menu = self.menu else {
            return
        }
        menu.removeAllItems()
        for spec in MenuBuilder.items(from: snapshot) {
            menu.addItem(makeItem(from: spec))
        }
    }

    private func makeItem(from spec: MenuItemSpec) -> NSMenuItem {
        let item = NSMenuItem(title: spec.title, action: nil, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(spec.identity.rawValue)
        item.isEnabled = spec.isEnabled
        item.state = spec.isChecked ? .on : .off
        item.target = spec.isEnabled ? self : nil
        item.action = action(for: spec.identity)

        if !spec.children.isEmpty {
            let submenu = NSMenu(title: spec.title)
            for child in spec.children {
                submenu.addItem(makeItem(from: child))
            }
            item.submenu = submenu
            item.action = nil
        }
        return item
    }

    private func action(for identity: MenuIdentity) -> Selector? {
        switch identity {
        case .statusSummary, .displayStyle:
            return nil
        case .refreshNow:
            return #selector(refreshNow)
        case .findAndBindDisplay:
            return #selector(findAndBindDisplay)
        case .unbindDisplay:
            return #selector(unbindDisplay)
        case .displayStyleBalanced:
            return #selector(selectBalanced)
        case .displayStyleQuotaFocus:
            return #selector(selectQuotaFocus)
        case .displayStyleActivityFocus:
            return #selector(selectActivityFocus)
        case .settings:
            return #selector(showSettings)
        case .configureWakeupPin:
            return #selector(configureWakeupPin)
        case .rebuildLocalMetrics:
            return #selector(rebuildLocalMetrics)
        case .resetUsageInkData:
            return #selector(resetUsageInkData)
        case .about:
            return #selector(showAbout)
        case .quit:
            return #selector(quit)
        }
    }

    @objc private func refreshNow() {
        submit?(.refreshNow)
    }

    @objc private func findAndBindDisplay() {
        settings.presentBindScan(bindPanel)
        submit?(.findAndBindDisplay)
    }

    @objc private func unbindDisplay() {
        if confirmations.confirmUnbindDisplay() {
            submit?(.unbindDisplay)
        }
    }

    @objc private func selectBalanced() {
        submit?(.setDisplayStyle(.balanced))
    }

    @objc private func selectQuotaFocus() {
        submit?(.setDisplayStyle(.quotaFocus))
    }

    @objc private func selectActivityFocus() {
        submit?(.setDisplayStyle(.activityFocus))
    }

    @objc private func showSettings() {
        settings.show()
    }

    @objc private func configureWakeupPin() {
        guard let configuration = snapshot?.wakeupConfiguration else {
            return
        }
        guard let pin = confirmations.requestWakeupPinValue(current: configuration.pin),
              WakeupPin.isAllowed(pin) else {
            return
        }
        guard confirmations.confirmWakeupPinChange(from: configuration.pin, to: pin) else {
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

    @objc private func rebuildLocalMetrics() {
        if confirmations.confirmRebuildLocalMetrics() {
            submit?(.rebuildLocalMetrics)
        }
    }

    @objc private func resetUsageInkData() {
        if confirmations.confirmResetUsageInkData() {
            submit?(.resetUsageInkData)
        }
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "UsageInk"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        alert.informativeText = AboutCopy.bilingual(version: version)
        alert.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
