import AppKit
import Darwin
import XCTest
@testable import UsageInk

@MainActor
final class ShellLaunchTests: XCTestCase {
    func testLaunchUsesRegularDockPolicyWithOneMainWindow() throws {
        let delegate = try AppLaunchSupport.bootstrapShell(includeLegacyStatusMenu: false)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)
        let mainWindows = NSApp.windows.filter { window in
            window.identifier?.rawValue == "usageink.main"
                && window.isVisible
                && window.styleMask.contains(.titled)
        }
        XCTAssertEqual(mainWindows.count, 1)
        XCTAssertEqual(mainWindows.first?.title, "UsageInk")
        XCTAssertFalse(mainWindows.first is NSPanel)
        XCTAssertNil(delegate.statusItemController)
        XCTAssertEqual(
            NSApp.windows.filter { $0.isVisible && $0 is NSPanel }.count,
            0
        )
    }

    func testCloseKeepsAppAliveAndDockReopenReusesSameWindow() throws {
        let delegate = try AppLaunchSupport.bootstrapShell(includeLegacyStatusMenu: false)
        let window = try XCTUnwrap(delegate.mainWindowController.hostedWindow)
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(delegate.mainWindowController.hostedWindow === window)
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp))
    }

    func testDisplayMenuBindingAfterCloseRestoresTheSameMainWindow() throws {
        let delegate = try AppLaunchSupport.bootstrapShell(includeLegacyStatusMenu: false)
        let window = try XCTUnwrap(delegate.mainWindowController.hostedWindow)
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)

        let display = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Display")?.submenu)
        let find = try XCTUnwrap(display.item(withTitle: "Find and Bind Display…"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(find.action), to: find.target, from: find))

        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(delegate.mainWindowController.hostedWindow === window)
        XCTAssertEqual(delegate.mainWindowController.selectedSection, .display)
    }

    func testReopenRequestsPresentationInsteadOfQuitting() throws {
        let delegate = try AppLaunchSupport.bootstrapShell(includeLegacyStatusMenu: false)
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
    }

    func testMainMenuMatchesHighFidelitySkeletonAndDisplayMutualExclusion() throws {
        let delegate = try AppLaunchSupport.bootstrapShell(includeLegacyStatusMenu: false)
        let populated = expectation(description: "main menu populated")
        func poll() {
            if NSApp.mainMenu?.items.count == 7, delegate.latestSnapshot != nil {
                populated.fulfill()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll)
            }
        }
        poll()
        wait(for: [populated], timeout: 2)

        XCTAssertEqual(NSApp.mainMenu?.items.map(\.title), [
            "UsageInk", "File", "Edit", "View", "Display", "Window", "Help",
        ])
        let app = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "UsageInk")?.submenu)
        let about = try XCTUnwrap(app.item(withTitle: "About UsageInk"))
        XCTAssertEqual(about.action, NSSelectorFromString("showAbout"))
        XCTAssertTrue(about.target === delegate)
        let settings = try XCTUnwrap(app.item(withTitle: "Settings…"))
        XCTAssertEqual(settings.action, NSSelectorFromString("showSettings"))
        XCTAssertTrue(settings.target === delegate)
        XCTAssertEqual(settings.keyEquivalent, ",")
        XCTAssertEqual(settings.keyEquivalentModifierMask, [.command])
        let hide = try XCTUnwrap(app.item(withTitle: "Hide UsageInk"))
        XCTAssertEqual(hide.action, #selector(NSApplication.hide(_:)))
        XCTAssertTrue(hide.target === NSApp)
        XCTAssertEqual(hide.keyEquivalent, "h")
        XCTAssertEqual(hide.keyEquivalentModifierMask, [.command])
        let hideOthers = try XCTUnwrap(app.item(withTitle: "Hide Others"))
        XCTAssertEqual(hideOthers.action, #selector(NSApplication.hideOtherApplications(_:)))
        XCTAssertTrue(hideOthers.target === NSApp)
        XCTAssertEqual(hideOthers.keyEquivalentModifierMask, [.command, .option])

        let view = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
        let overview = try XCTUnwrap(view.item(withTitle: "Overview"))
        XCTAssertEqual(overview.action, NSSelectorFromString("showOverview"))
        XCTAssertTrue(overview.target === delegate)
        XCTAssertEqual(overview.keyEquivalent, "1")
        let viewDiagnostics = try XCTUnwrap(view.item(withTitle: "Display Diagnostics…"))
        XCTAssertEqual(viewDiagnostics.action, NSSelectorFromString("showDisplayDiagnostics"))
        XCTAssertTrue(viewDiagnostics.target === delegate)
        XCTAssertEqual(viewDiagnostics.keyEquivalent, "d")

        let window = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Window")?.submenu)
        XCTAssertTrue(NSApp.windowsMenu === window)
        let usageInk = try XCTUnwrap(window.item(withTitle: "UsageInk"))
        XCTAssertEqual(usageInk.action, NSSelectorFromString("showMainWindow"))
        XCTAssertTrue(usageInk.target === delegate)
        XCTAssertEqual(window.items.filter { $0.title == "UsageInk" }.count, 1)

        let display = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Display")?.submenu)
        XCTAssertEqual(display.items.map(\.title), [
            "Refresh Now",
            "Find and Bind Display…",
            "Unbind Display…",
            "Display Style",
            "Configure Wakeup Pin…",
            "Rebuild Local Metrics…",
        ])
        XCTAssertFalse(display.items[0].isEnabled)
        XCTAssertFalse(display.items[1].isHidden)
        XCTAssertTrue(display.items[1].isEnabled)
        XCTAssertEqual(display.items[1].keyEquivalent, "b")
        XCTAssertEqual(display.items[1].action, NSSelectorFromString("findAndBindDisplay"))
        XCTAssertTrue(display.items[2].isHidden)
        XCTAssertEqual(display.items[2].keyEquivalent, "")
        XCTAssertEqual(display.items[2].action, NSSelectorFromString("unbindDisplay"))
        XCTAssertTrue(display.items[4].isHidden)
        XCTAssertEqual(display.item(withTitle: "Display Style")?.submenu?.items.map(\.title), [
            "Balanced", "Quota Focus", "Activity Focus",
        ])
        XCTAssertEqual(
            display.item(withTitle: "Display Style")?.submenu?.items.map(\.state),
            [.off, .on, .off]
        )
        for title in [
            "Refresh Now", "Find and Bind Display…", "Unbind Display…",
            "Configure Wakeup Pin…", "Rebuild Local Metrics…", "Reset UsageInk Data…",
        ] {
            let item = title == "Reset UsageInk Data…"
                ? try XCTUnwrap(app.item(withTitle: title))
                : try XCTUnwrap(display.item(withTitle: title))
            XCTAssertNotNil(item.action, title)
            XCTAssertTrue(item.target === delegate, "\(title) target \(String(describing: item.target))")
        }
        for title in ["Balanced", "Quota Focus", "Activity Focus"] {
            let item = try XCTUnwrap(display.item(withTitle: "Display Style")?.submenu?.item(withTitle: title))
            XCTAssertNotNil(item.action, title)
            XCTAssertTrue(item.target === delegate, "\(item.title) target \(String(describing: item.target))")
        }

        var bound = Self.unboundLaunchSnapshot
        bound.binding = .bound
        bound.hasReadyWakeupConfiguration = true
        bound.displayStyle = .balanced
        delegate.updateDisplayMenu(bound)
        XCTAssertTrue(display.item(withTitle: "Refresh Now")!.isEnabled)
        XCTAssertTrue(display.item(withTitle: "Find and Bind Display…")!.isHidden)
        XCTAssertFalse(display.item(withTitle: "Unbind Display…")!.isHidden)
        XCTAssertEqual(display.item(withTitle: "Find and Bind Display…")!.keyEquivalent, "")
        XCTAssertEqual(display.item(withTitle: "Unbind Display…")!.keyEquivalent, "b")
        XCTAssertFalse(display.item(withTitle: "Configure Wakeup Pin…")!.isHidden)
        XCTAssertTrue(display.item(withTitle: "Configure Wakeup Pin…")!.isEnabled)
        XCTAssertEqual(
            display.item(withTitle: "Display Style")?.submenu?.items.map(\.state),
            [.on, .off, .off]
        )
    }

    func testAboutMenuReusesMainWindowWithoutPresentingASecondWindowOrAlert() throws {
        let delegate = try AppLaunchSupport.bootstrapShell(includeLegacyStatusMenu: false)
        let controller = delegate.mainWindowController!
        var snapshot = Self.unboundLaunchSnapshot
        finishOnboardingIfNeeded(controller, snapshot: &snapshot)
        XCTAssertFalse(controller.isOnboardingActive)
        let window = try XCTUnwrap(controller.hostedWindow)
        window.performClose(nil)
        let visiblePanelsBefore = NSApp.windows.filter { $0.isVisible && $0 is NSPanel }.count
        let app = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "UsageInk")?.submenu)
        let about = try XCTUnwrap(app.item(withTitle: "About UsageInk"))

        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(about.action), to: about.target, from: about))

        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(controller.hostedWindow === window)
        XCTAssertEqual(controller.selectedSection, .about)
        XCTAssertNotNil(controller.view(withIdentifier: "about.card.product"))
        XCTAssertEqual(
            NSApp.windows.filter { $0.isVisible && $0 is NSPanel }.count,
            visiblePanelsBefore
        )
    }

    func testSnapshotSinkAppliesEverySnapshotInFIFOOrderWithoutMainThreadDeadlock() async {
        let applied = expectation(description: "all snapshots applied")
        applied.expectedFulfillmentCount = 3
        var summaries: [String] = []
        let sink = MainSnapshotSink { snapshot in
            summaries.append(snapshot.statusSummary)
            applied.fulfill()
        }
        let snapshots = ["A", "B", "C"].map { summary in
            RuntimeSnapshot(
                statusSummary: summary,
                binding: .unbound,
                displayStyle: .quotaFocus,
                hasReadyWakeupConfiguration: false
            )
        }

        sink.publish(snapshots[0])
        DispatchQueue.global().async {
            sink.publish(snapshots[1])
            sink.publish(snapshots[2])
        }
        await fulfillment(of: [applied], timeout: 2)
        XCTAssertEqual(summaries, ["A", "B", "C"])
    }

    func testProductionDisplayStyleAndResetMenuItemsUseGlobalPreferenceGate() throws {
        let delegate = try AppLaunchSupport.bootstrapShell(includeLegacyStatusMenu: false)
        let controller = delegate.mainWindowController!
        let box = ShellCommandBox()
        controller.submit = { box.commands.append($0) }
        let productionPreferenceSubmit = controller.submitPreferenceMutation
        defer {
            controller.submit = { [runtime = delegate.runtime!] command in runtime.submit(command) }
            controller.submitPreferenceMutation = productionPreferenceSubmit
            delegate.confirmations = AlertConfirmationPrompt()
        }
        var snapshot = Self.unboundLaunchSnapshot
        finishOnboardingIfNeeded(controller, snapshot: &snapshot)
        XCTAssertFalse(controller.isOnboardingActive)
        box.commands.removeAll()
        controller.submitPreferenceMutation = { command, id in
            box.commands.append(command)
            box.preferenceMutationID = id
            switch command {
            case .savePreferences: box.preferenceOperation = .savePreferences
            case .setDisplayStyle: box.preferenceOperation = .setDisplayStyle
            case .resetUsageInkData: box.preferenceOperation = .reset
            default: XCTFail("unexpected tagged command: \(command)")
            }
        }

        let display = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Display")?.submenu)
        let styleMenu = try XCTUnwrap(display.item(withTitle: "Display Style")?.submenu)
        XCTAssertFalse(display.autoenablesItems)
        XCTAssertFalse(styleMenu.autoenablesItems)
        delegate.updateDisplayMenu(snapshot)
        let balanced = try XCTUnwrap(styleMenu.item(withTitle: "Balanced"))
        let find = try XCTUnwrap(display.item(withTitle: "Find and Bind Display…"))
        let rebuild = try XCTUnwrap(display.item(withTitle: "Rebuild Local Metrics…"))
        let app = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "UsageInk")?.submenu)
        let reset = try XCTUnwrap(app.item(withTitle: "Reset UsageInk Data…"))
        let prompt = ShellMenuPrompt()
        prompt.reset = true
        delegate.confirmations = prompt
        XCTAssertTrue(balanced.isEnabled)
        styleMenu.performActionForItem(at: try XCTUnwrap(styleMenu.items.firstIndex(of: balanced)))
        XCTAssertEqual(box.commands, [.setDisplayStyle(.balanced)])
        XCTAssertFalse(balanced.isEnabled)
        XCTAssertTrue(
            NSApp.sendAction(try XCTUnwrap(reset.action), to: reset.target, from: reset),
            "selector exists even though the item is disabled"
        )
        XCTAssertEqual(prompt.resetRequests, 0, "pending guard must run before destructive confirmation")

        controller.apply(snapshot)
        XCTAssertFalse(balanced.isEnabled, "old snapshot must keep the production menu gate closed")

        var failedStyle = snapshot
        failedStyle.storageClassification = .stateWriteFailed
        controller.apply(failedStyle)
        XCTAssertFalse(balanced.isEnabled, "an unrelated shared failure cannot release the tagged command")
        XCTAssertFalse(reset.isEnabled)
        controller.apply(box.tagged(failedStyle, outcome: .failed))
        XCTAssertTrue(balanced.isEnabled)
        XCTAssertTrue(reset.isEnabled, "matching failure releases every preference owner")
        styleMenu.performActionForItem(at: try XCTUnwrap(styleMenu.items.firstIndex(of: balanced)))
        XCTAssertEqual(box.commands, [.setDisplayStyle(.balanced), .setDisplayStyle(.balanced)])
        XCTAssertFalse(balanced.isEnabled)

        snapshot.preferences.displayStyle = .balanced
        snapshot.displayStyle = .balanced
        controller.apply(box.tagged(snapshot))
        XCTAssertTrue(balanced.isEnabled)

        XCTAssertTrue(reset.isEnabled)
        app.performActionForItem(at: try XCTUnwrap(app.items.firstIndex(of: reset)))
        XCTAssertEqual(box.commands.last, .resetUsageInkData)
        XCTAssertEqual(prompt.resetRequests, 1)
        XCTAssertFalse(reset.isEnabled)
        XCTAssertFalse(balanced.isEnabled)
        XCTAssertFalse(find.isEnabled)
        XCTAssertFalse(rebuild.isEnabled)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(find.action), to: find.target, from: find))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(rebuild.action), to: rebuild.target, from: rebuild))
        XCTAssertEqual(prompt.rebuildRequests, 0)
        XCTAssertEqual(box.commands.last, .resetUsageInkData)

        controller.apply(snapshot)
        XCTAssertFalse(reset.isEnabled)
        var failedReset = snapshot
        failedReset.storageClassification = .stateWriteFailed
        controller.apply(failedReset)
        XCTAssertFalse(reset.isEnabled, "unrelated failure cannot resolve reset")
        controller.apply(box.tagged(failedReset, outcome: .failed))
        XCTAssertTrue(reset.isEnabled, "matching reset failure restores the prior phase")
        XCTAssertTrue(balanced.isEnabled, "matching failure releases other preference owners")
        controller.apply(box.tagged(failedReset, outcome: .failed))
        XCTAssertTrue(reset.isEnabled, "a repeated receipt cannot consume reset completion twice")
        app.performActionForItem(at: try XCTUnwrap(app.items.firstIndex(of: reset)))
        XCTAssertEqual(box.commands.suffix(2), [.resetUsageInkData, .resetUsageInkData])
        XCTAssertEqual(prompt.resetRequests, 2)
        XCTAssertFalse(reset.isEnabled)

        snapshot.preferences = .default
        snapshot.displayStyle = .quotaFocus
        snapshot.showsFirstRunDisclosure = true
        snapshot.shouldPresentSettingsOnLaunch = true
        controller.apply(box.tagged(snapshot))
        XCTAssertFalse(reset.isEnabled)
        XCTAssertFalse(balanced.isEnabled)
    }

    func testStatusItemExposesSpecifiedUnboundMenuSkeleton() throws {
        let delegate = try AppLaunchSupport.bootstrapShell()
        let controller = try XCTUnwrap(delegate.statusItemController)
        let menu = try XCTUnwrap(controller.menu)
        waitForMenu(menu)

        let summary = StatusSummaryFormatter(language: .resolveSystem()).summary(
            account: SourceAvailability.unknown,
            local: .unknown,
            displayUnavailable: false
        )
        XCTAssertEqual(menu.items.map(\.title), [
            summary,
            "Refresh Now",
            "Find and Bind Display…",
            "Display Style",
            "Settings…",
            "Rebuild Local Metrics…",
            "Reset UsageInk Data…",
            "About UsageInk",
            "Quit UsageInk",
        ])
        XCTAssertFalse(menu.items[0].isEnabled)
        XCTAssertEqual(
            menu.item(withTitle: "Display Style")?.submenu?.items.map(\.title),
            ["Balanced", "Quota Focus", "Activity Focus"]
        )
        XCTAssertEqual(menu.item(withTitle: "Display Style")?.submenu?.items[1].state, .on)
        XCTAssertNil(menu.item(withTitle: "Configure Wakeup Pin…"))
        for item in menu.items.dropFirst() where !item.isSeparatorItem {
            if let submenu = item.submenu {
                for child in submenu.items where !child.isSeparatorItem {
                    XCTAssertNotNil(child.action, child.title)
                    XCTAssertNotNil(child.target, child.title)
                }
            } else {
                XCTAssertNotNil(item.action, item.title)
                XCTAssertNotNil(item.target, item.title)
            }
        }
    }

    func testStandaloneLaunchCreatesActivityStoreWithoutTestHost() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "usageink-standalone-\(UUID().uuidString)",
            isDirectory: true
        )
        let stateRoot = root.appendingPathComponent("state", isDirectory: true)
        let codexHome = root.appendingPathComponent("codex", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        try fm.createDirectory(at: stateRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: codexHome, withIntermediateDirectories: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let executable = try XCTUnwrap(Bundle.main.executableURL)
        XCTAssertEqual(executable.lastPathComponent, "UsageInk")

        let productionRoot = PersistenceLocation.productionRoot()
        let productionExisted = fm.fileExists(atPath: productionRoot.path)
        let productionDatabase = productionRoot.appendingPathComponent(ActivityStore.databaseFileName)
        let productionDatabaseModified = productionModificationDate(productionDatabase)

        let environment = standaloneLaunchEnvironment(
            stateRoot: stateRoot,
            codexHome: codexHome,
            home: home
        )
        XCTAssertNil(environment["XCTestConfigurationFilePath"])
        XCTAssertEqual(environment[LaunchRuntimeIsolation.syntheticEnvironmentKey], LaunchRuntimeIsolation.syntheticEnvironmentValue)
        XCTAssertEqual(environment["USAGEINK_CODEX_HOME"], codexHome.path)
        XCTAssertEqual(environment["CODEX_HOME"], codexHome.path)

        let process = Process()
        process.executableURL = executable
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { terminateProcessTree(process) }

        let database = stateRoot.appendingPathComponent(ActivityStore.databaseFileName)
        let launched = expectation(description: "standalone UsageInk creates activity.sqlite")
        func poll() {
            if !process.isRunning || fm.fileExists(atPath: database.path) {
                launched.fulfill()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
        }
        poll()
        wait(for: [launched], timeout: 10)

        XCTAssertTrue(process.isRunning, "standalone UsageInk exited before creating activity.sqlite")
        XCTAssertTrue(
            fm.fileExists(atPath: database.path),
            "real non-TEST_HOST launch must create activity.sqlite via AppDelegate.main"
        )
        let children = childProcessIDs(of: process.processIdentifier)
        XCTAssertEqual(children, [], "synthetic standalone launch must not spawn Codex or radio helper processes")
        if productionExisted {
            XCTAssertEqual(productionModificationDate(productionDatabase), productionDatabaseModified)
        } else {
            XCTAssertFalse(fm.fileExists(atPath: productionRoot.path))
        }
    }

    private func standaloneLaunchEnvironment(
        stateRoot: URL,
        codexHome: URL,
        home: URL
    ) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in Array(environment.keys) {
            if key.hasPrefix("XCTest") || key.hasPrefix("XCTEST") || key.hasPrefix("XCInject") || key.hasPrefix("DYLD_") {
                environment.removeValue(forKey: key)
            }
        }
        let tmp = home.appendingPathComponent("tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["HOME"] = home.path
        environment["TMPDIR"] = tmp.path
        environment["USAGEINK_STATE_ROOT"] = stateRoot.path
        environment["USAGEINK_CODEX_HOME"] = codexHome.path
        environment["CODEX_HOME"] = codexHome.path
        environment[LaunchRuntimeIsolation.syntheticEnvironmentKey] = LaunchRuntimeIsolation.syntheticEnvironmentValue
        return environment
    }

    private func terminateProcessTree(_ process: Process) {
        let root = process.processIdentifier
        for child in childProcessIDs(of: root).reversed() {
            kill(child, SIGTERM)
        }
        if process.isRunning {
            kill(root, SIGTERM)
            waitUntilNotRunning(process, limit: 1.0)
        }
        for child in childProcessIDs(of: root).reversed() {
            kill(child, SIGKILL)
        }
        if process.isRunning {
            kill(root, SIGKILL)
            waitUntilNotRunning(process, limit: 1.0)
        }
    }

    private func waitUntilNotRunning(_ process: Process, limit: TimeInterval) {
        let deadline = Date().addingTimeInterval(limit)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private func childProcessIDs(of parent: Int32) -> [Int32] {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(
            "usageink-pgrep-\(parent)-\(UUID().uuidString).txt"
        )
        FileManager.default.createFile(atPath: output.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: output) }
        guard let writer = FileHandle(forWritingAtPath: output.path) else {
            return []
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-P", String(parent)]
        proc.standardOutput = writer
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            try? writer.close()
            return []
        }
        let deadline = Date().addingTimeInterval(1.0)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if proc.isRunning {
            proc.terminate()
            Thread.sleep(forTimeInterval: 0.05)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        try? writer.close()
        let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).compactMap { Int32($0) }
    }

    private func productionModificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func finishOnboardingIfNeeded(
        _ controller: MainWindowController,
        snapshot: inout RuntimeSnapshot
    ) {
        for _ in 0..<6 where controller.isOnboardingActive {
            controller.showSettings()
            (controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)?.performClick(nil)
            if let retry = controller.view(withIdentifier: "onboarding.result.retryBind") as? NSButton,
               !retry.isHidden {
                retry.performClick(nil)
                snapshot.binding = .unbound
                snapshot.bleLink = .unbound
                controller.apply(snapshot)
            }
            snapshot.showsFirstRunDisclosure = false
            snapshot.shouldPresentSettingsOnLaunch = false
            snapshot.binding = .bound
            snapshot.bleLink = .ready
            snapshot.boundDisplayName = "Menu Test"
            snapshot.previewInput = DisplayFrameFixtures.input()
            controller.apply(snapshot)
            let stylePairs: [(DisplayStyle, String)] = [
                (.balanced, "onboarding.style.balanced"),
                (.quotaFocus, "onboarding.style.quotaFocus"),
                (.activityFocus, "onboarding.style.activityFocus"),
            ]
            if let selected = stylePairs.first(where: { pair in
                (controller.view(withIdentifier: pair.1) as? NSButton)?.state == .on
            }) {
                snapshot.preferences.displayStyle = selected.0
                snapshot.displayStyle = selected.0
            }
            (controller.view(withIdentifier: "onboarding.style.continue") as? NSButton)?.performClick(nil)
            snapshot.isRefreshActive = true
            controller.apply(snapshot)
            snapshot.isRefreshActive = false
            snapshot.panelTrust = .assumed
            controller.apply(snapshot)
            (controller.view(withIdentifier: "onboarding.result.openOverview") as? NSButton)?.performClick(nil)
        }
        snapshot.binding = .unbound
        snapshot.bleLink = .unbound
        snapshot.panelTrust = .invalid
        snapshot.boundDisplayName = nil
        snapshot.previewInput = nil
        controller.apply(snapshot)
    }

    private static var unboundLaunchSnapshot: RuntimeSnapshot {
        RuntimeSnapshot(
            statusSummary: "— · Local activity unknown",
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false
        )
    }

    private func waitForMenu(_ menu: NSMenu) {
        let populated = expectation(description: "status menu populated")
        func poll() {
            if menu.items.count >= 9 {
                populated.fulfill()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
            }
        }
        poll()
        wait(for: [populated], timeout: 3.0)
    }
}

@MainActor
private final class ShellCommandBox {
    var commands: [RuntimeCommand] = []
    var preferenceMutationID: UUID?
    var preferenceOperation: PreferenceMutationOperation?

    func tagged(
        _ snapshot: RuntimeSnapshot,
        outcome: PreferenceMutationOutcome = .committed
    ) -> RuntimeSnapshot {
        var result = snapshot
        if let id = preferenceMutationID, let operation = preferenceOperation {
            result.preferenceMutationReceipt = PreferenceMutationReceipt(
                id: id,
                operation: operation,
                outcome: outcome
            )
        }
        return result
    }
}

@MainActor
private final class ShellMenuPrompt: ConfirmationPrompting {
    var reset = false
    var rebuild = true
    private(set) var resetRequests = 0
    private(set) var rebuildRequests = 0
    func confirmUnbindDisplay() -> Bool { false }
    func confirmRebuildLocalMetrics() -> Bool {
        rebuildRequests += 1
        return rebuild
    }
    func confirmResetUsageInkData() -> Bool {
        resetRequests += 1
        return reset
    }
    func requestWakeupPinValue(current: UInt8) -> UInt8? { nil }
    func confirmWakeupPinChange(from old: UInt8, to new: UInt8) -> Bool { false }
}
