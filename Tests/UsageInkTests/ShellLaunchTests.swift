import AppKit
import CoreGraphics
import XCTest
@testable import UsageInk

@MainActor
final class ShellLaunchTests: XCTestCase {
    func testLaunchUsesAccessoryPolicyWithoutAMainWindow() throws {
        let delegate = try AppLaunchSupport.bootstrapShell()
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
        let controller = try XCTUnwrap(delegate.statusItemController)
        let menu = try XCTUnwrap(controller.menu)
        waitForMenu(menu)
        let titledWindows = NSApp.windows.filter { window in
            window.isVisible && window.styleMask.contains(.titled)
        }
        XCTAssertLessThanOrEqual(titledWindows.count, 1)
        for window in titledWindows {
            XCTAssertTrue(window is NSPanel)
            XCTAssertEqual(window.identifier, SettingsPanelController.windowIdentifier)
        }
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
    }

    func testStandaloneLaunchCreatesActivityStoreAndPresentsFirstRunShell() throws {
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

        let process = Process()
        process.executableURL = executable
        process.environment = standaloneLaunchEnvironment(
            stateRoot: stateRoot,
            codexHome: codexHome,
            home: home
        )
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }

        let database = stateRoot.appendingPathComponent(ActivityStore.databaseFileName)
        let launched = expectation(description: "standalone UsageInk creates activity.sqlite and a first-run shell")
        func poll() {
            if !process.isRunning {
                launched.fulfill()
                return
            }
            let hasDatabase = fm.fileExists(atPath: database.path)
            if hasDatabase && presentsFirstRunShell(windowsOwned(by: process.processIdentifier)) {
                launched.fulfill()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
        }
        poll()
        wait(for: [launched], timeout: 10)

        XCTAssertTrue(process.isRunning, "standalone UsageInk exited before presenting a shell")
        XCTAssertTrue(
            fm.fileExists(atPath: database.path),
            "real non-TEST_HOST launch must create activity.sqlite via AppDelegate"
        )
        XCTAssertTrue(
            presentsFirstRunShell(windowsOwned(by: process.processIdentifier)),
            "real launch must install a status item or first-run Settings panel"
        )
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
        environment["USAGEINK_STATE_ROOT"] = stateRoot.path
        environment["USAGEINK_CODEX_HOME"] = codexHome.path
        environment["HOME"] = home.path
        environment["TMPDIR"] = tmp.path
        return environment
    }

    private func presentsFirstRunShell(_ windows: [[String: Any]]) -> Bool {
        windows.contains { window in
            intValue(window[kCGWindowLayer as String]) == 25
        } || windows.contains { window in
            intValue(window[kCGWindowLayer as String]) == 0
                && ((window[kCGWindowName as String] as? String) == "Settings"
                    || (window[kCGWindowName as String] as? String)?.isEmpty != false)
        }
    }

    private func windowsOwned(by pid: Int32) -> [[String: Any]] {
        guard let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return info.filter { window in
            intValue(window[kCGWindowOwnerPID as String]) == Int(pid)
        }
    }

    private func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int {
            return value
        }
        if let value = raw as? NSNumber {
            return value.intValue
        }
        return nil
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
