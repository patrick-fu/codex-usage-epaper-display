import AppKit
import XCTest
@testable import UsageInk

@MainActor
enum AppLaunchSupport {
    @discardableResult
    static func bootstrapShell(includeLegacyStatusMenu: Bool = true) throws -> AppDelegate {
        if PersistenceLocation.overrideRoot == nil {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("usageink-shell-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            PersistenceLocation.overrideRoot = url
        }
        if let existing = AppDelegate.shared {
            if existing.mainWindowController == nil {
                existing.applicationDidFinishLaunching(
                    Notification(name: NSApplication.didFinishLaunchingNotification)
                )
            }
            if includeLegacyStatusMenu, existing.statusItemController == nil {
                existing.installLegacyTestShell()
                existing.connectLegacyTestShellToRuntime()
            } else if !includeLegacyStatusMenu {
                existing.deactivateLegacyTestShell()
            }
            _ = try XCTUnwrap(existing.mainWindowController)
            return existing
        }

        let delegate = AppDelegate.installDelegate(on: NSApp)
        _ = NSApp.setActivationPolicy(.regular)
        delegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification)
        )
        if includeLegacyStatusMenu {
            delegate.installLegacyTestShell()
            delegate.connectLegacyTestShellToRuntime()
        } else {
            delegate.deactivateLegacyTestShell()
        }
        _ = try XCTUnwrap(delegate.mainWindowController)
        return delegate
    }
}
