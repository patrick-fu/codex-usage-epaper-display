import AppKit
import Darwin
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
