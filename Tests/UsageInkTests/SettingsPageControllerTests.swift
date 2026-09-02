import AppKit
import XCTest
@testable import UsageInk

@MainActor
final class SettingsPageControllerTests: XCTestCase {
    func testHealthyPageHasRequiredStructureAccessibilityAndStoreSemantics() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        var snapshot = self.snapshot(path: nil)
        snapshot.account = AccountObservation(
            availability: .fresh,
            failure: nil,
            planType: "pro",
            windows: [UsageWindowObservation(
                slot: .primary,
                usedPercent: 42,
                windowDurationMins: 300,
                resetsAt: Int(DisplayFrameFixtures.composedAt.timeIntervalSince1970) + 3_600
            )]
        )
        snapshot.previewInput = DisplayFrameFixtures.input()
        snapshot.localActivity = LocalActivityObservation(
            availability: .fresh,
            failure: "sourcePartialTail",
            todayTokens: 10,
            weekTokens: 20,
            cacheHitRate: nil,
            tps: nil,
            coverageComplete: false
        )
        controller.apply(snapshot)

        for identifier in [
            "settings.regular", "settings.scroll", "section.settings.title", "settings.status",
            "settings.card.codex", "settings.codex.mode.auto", "settings.codex.mode.custom",
            "settings.customCodexPath", "settings.card.store", "settings.store.account",
            "settings.store.settings", "settings.store.localActivity", "settings.action.save",
            "settings.action.rebuild", "settings.action.reset",
        ] {
            let view = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
            XCTAssertEqual(view.accessibilityIdentifier(), identifier)
            XCTAssertFalse(view.accessibilityLabel()?.isEmpty ?? true, identifier)
        }
        XCTAssertEqual(text("section.settings.title", in: controller), "运行时与本地状态")
        XCTAssertTrue(text("settings.store.account", in: controller).contains("pro"))
        XCTAssertEqual(text("settings.store.account", in: controller), "pro · 58% 剩余 · Reset 1 小时后重置")
        XCTAssertEqual(text("settings.store.settings", in: controller), "可写")
        XCTAssertEqual(text("settings.store.localActivity", in: controller), "可读取")
        for identifier in ["settings.store.account", "settings.store.settings", "settings.store.localActivity"] {
            let value = try XCTUnwrap(find(identifier, in: controller.rootView) as? NSTextField)
            XCTAssertEqual(value.alignment, .right)
            XCTAssertEqual(value.contentHuggingPriority(for: .horizontal), .defaultLow)
        }
        XCTAssertFalse(controller.rootView.accessibilityLabel()?.contains("Full Disk Access") ?? false)
        for identifier in ["settings.action.save", "settings.action.rebuild", "settings.action.reset"] {
            let button = try XCTUnwrap(find(identifier, in: controller.rootView) as? NSButton)
            XCTAssertFalse(button.accessibilityHelp()?.isEmpty ?? true, identifier)
        }
    }

    func testGroupedBodiesRetainExistingControls() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        controller.apply(snapshot(path: nil))

        for identifier in [
            "settings.card.codex.body", "settings.card.store.body", "settings.maintenance.body",
        ] {
            XCTAssertNotNil(find(identifier, in: controller.rootView), identifier)
        }
        for identifier in [
            "settings.customCodexPath", "settings.action.save",
            "settings.action.rebuild", "settings.action.reset",
        ] {
            XCTAssertNotNil(find(identifier, in: controller.rootView), identifier)
        }
    }

    func testContentColumnCapsAt720AndCentersAt1440() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        let (_, document) = try layout(controller, width: 1_440)
        let content = try XCTUnwrap(find("settings.content", in: controller.rootView))

        XCTAssertLessThanOrEqual(content.frame.width, 720)
        XCTAssertEqual(content.frame.midX, document.bounds.midX, accuracy: 1)
        XCTAssertGreaterThanOrEqual(content.frame.minX, document.bounds.minX + 28)
        XCTAssertLessThanOrEqual(content.frame.maxX, document.bounds.maxX - 28)
    }

    func testContentAndGroupedBodiesFit1080Viewport() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        let (_, document) = try layout(controller, width: 1_080)
        let content = try XCTUnwrap(find("settings.content", in: controller.rootView))

        XCTAssertLessThanOrEqual(content.frame.width, 720)
        for identifier in [
            "settings.card.codex.body", "settings.card.store.body", "settings.maintenance.body",
        ] {
            let body = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
            let rect = body.convert(body.bounds, to: document)
            XCTAssertGreaterThanOrEqual(rect.minX, document.bounds.minX + 28, identifier)
            XCTAssertLessThanOrEqual(rect.maxX, document.bounds.maxX - 28, identifier)
        }
    }

    func testBlankCustomPathNormalizesToAutomaticAndAbsolutePathIsTrimmed() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        var requested: [String?] = []
        controller.requestPathSave = { path in requested.append(path); return true }
        controller.apply(snapshot(path: "/old/codex"))
        try XCTUnwrap(find("settings.codex.mode.custom", in: controller.rootView) as? NSButton).performClick(nil)
        let field = try XCTUnwrap(find("settings.customCodexPath", in: controller.rootView) as? NSTextField)
        let save = try XCTUnwrap(find("settings.action.save", in: controller.rootView) as? NSButton)

        field.stringValue = "  \n"
        NSApp.sendAction(try XCTUnwrap(field.action), to: field.target, from: field)
        save.performClick(nil)
        XCTAssertEqual(requested.count, 1)
        XCTAssertNil(requested[0])

        var acknowledged = snapshot(path: nil)
        controller.apply(acknowledged, saveResolution: .acknowledged(.settings))
        try XCTUnwrap(find("settings.codex.mode.custom", in: controller.rootView) as? NSButton).performClick(nil)
        field.stringValue = "  /opt/homebrew/bin/codex  "
        NSApp.sendAction(try XCTUnwrap(field.action), to: field.target, from: field)
        save.performClick(nil)
        XCTAssertEqual(requested[1], "/opt/homebrew/bin/codex")
        acknowledged.preferences.customCodexPath = "/opt/homebrew/bin/codex"
        controller.apply(acknowledged, saveResolution: .acknowledged(.settings))
    }

    func testInvalidRelativeNULAndOversizePathsNeverSubmit() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        var count = 0
        controller.requestPathSave = { _ in count += 1; return true }
        controller.apply(snapshot(path: nil))
        try XCTUnwrap(find("settings.codex.mode.custom", in: controller.rootView) as? NSButton).performClick(nil)
        let field = try XCTUnwrap(find("settings.customCodexPath", in: controller.rootView) as? NSTextField)
        let save = try XCTUnwrap(find("settings.action.save", in: controller.rootView) as? NSButton)

        for invalid in ["relative/codex", "/bad\0path", "/" + String(repeating: "a", count: 4097)] {
            field.stringValue = invalid
            NSApp.sendAction(try XCTUnwrap(field.action), to: field.target, from: field)
            save.performClick(nil)
            XCTAssertEqual(count, 0, invalid)
            XCTAssertFalse(text("settings.validation", in: controller).isEmpty)
        }
    }

    func testFieldEditorTypingUpdatesSaveWithoutCommittingTextAction() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        controller.apply(snapshot(path: nil))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 760),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        window.contentView = controller.rootView
        try XCTUnwrap(find("settings.codex.mode.custom", in: controller.rootView) as? NSButton)
            .performClick(nil)
        let field = try XCTUnwrap(find("settings.customCodexPath", in: controller.rootView) as? NSTextField)
        let save = try XCTUnwrap(find("settings.action.save", in: controller.rootView) as? NSButton)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.selectAll(nil)
        editor.insertText("/live/codex")

        XCTAssertEqual(field.stringValue, "/live/codex")
        XCTAssertTrue(save.isEnabled)
    }

    func testOldSnapshotDoesNotAcknowledgePendingAndFailureRetainsRetryableDraft() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        var requested: [String?] = []
        controller.requestPathSave = { path in requested.append(path); return true }
        let initial = snapshot(path: nil)
        controller.apply(initial)
        try XCTUnwrap(find("settings.codex.mode.custom", in: controller.rootView) as? NSButton).performClick(nil)
        let field = try XCTUnwrap(find("settings.customCodexPath", in: controller.rootView) as? NSTextField)
        let save = try XCTUnwrap(find("settings.action.save", in: controller.rootView) as? NSButton)
        field.stringValue = "/custom/codex"
        NSApp.sendAction(try XCTUnwrap(field.action), to: field.target, from: field)
        save.performClick(nil)
        XCTAssertFalse(save.isEnabled)

        controller.apply(initial)
        XCTAssertFalse(save.isEnabled)

        var failed = initial
        failed.storageClassification = .stateWriteFailed
        controller.apply(failed, saveResolution: .failed(.settings))
        XCTAssertEqual(field.stringValue, "/custom/codex")
        XCTAssertTrue(save.isEnabled)
        save.performClick(nil)
        XCTAssertEqual(requested, ["/custom/codex", "/custom/codex"])

        controller.apply(
            snapshot(path: "/custom/codex"),
            saveResolution: .acknowledged(.settings)
        )
        XCTAssertFalse(save.isEnabled)
    }

    func testReadOnlyDisablesEditingButLeavesConfirmedDestructiveActionsAvailable() throws {
        let prompt = SettingsPagePrompt()
        prompt.rebuild = true
        prompt.reset = true
        let controller = SettingsPageController(confirmations: prompt)
        var rebuilt = 0
        var reset = 0
        controller.requestRebuild = { rebuilt += 1 }
        controller.requestReset = { reset += 1; return true }
        var readOnly = snapshot(path: nil)
        readOnly.isPersistenceWritable = false
        readOnly.storageClassification = .stateVersionUnsupported
        controller.apply(readOnly)

        XCTAssertFalse(try XCTUnwrap(find("settings.customCodexPath", in: controller.rootView) as? NSTextField).isEnabled)
        XCTAssertFalse(try XCTUnwrap(find("settings.action.save", in: controller.rootView) as? NSButton).isEnabled)
        try XCTUnwrap(find("settings.action.rebuild", in: controller.rootView) as? NSButton).performClick(nil)
        try XCTUnwrap(find("settings.action.reset", in: controller.rootView) as? NSButton).performClick(nil)
        XCTAssertEqual(rebuilt, 1)
        XCTAssertEqual(reset, 1)
        XCTAssertTrue(text("settings.status", in: controller).contains("更新的不受支持"))
    }

    func testCardsFitNarrowViewportAndResolveDynamicColorsInDarkAppearance() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        controller.apply(snapshot(path: nil))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 760),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        window.contentView = controller.rootView
        window.layoutIfNeeded()
        let scroll = try XCTUnwrap(find("settings.scroll", in: controller.rootView) as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let codex = try XCTUnwrap(find("settings.card.codex", in: controller.rootView))
        let store = try XCTUnwrap(find("settings.card.store", in: controller.rootView))
        let codexBody = try XCTUnwrap(find("settings.card.codex.body", in: controller.rootView))
        document.layoutSubtreeIfNeeded()
        XCTAssertEqual(codex.frame.width, store.frame.width, accuracy: 1)
        let codexRect = codex.convert(codex.bounds, to: document)
        let storeRect = store.convert(store.bounds, to: document)
        XCTAssertGreaterThanOrEqual(min(codexRect.minX, storeRect.minX), document.bounds.minX)
        XCTAssertLessThanOrEqual(max(codexRect.maxX, storeRect.maxX), document.bounds.maxX)
        XCTAssertGreaterThanOrEqual(min(codexRect.minY, storeRect.minY), document.bounds.minY)
        XCTAssertLessThanOrEqual(max(codexRect.maxY, storeRect.maxY), document.bounds.maxY)
        XCTAssertFalse(scroll.hasHorizontalScroller)

        window.appearance = NSAppearance(named: .aqua)
        codex.viewDidChangeEffectiveAppearance()
        let aqua = try XCTUnwrap(codexBody.layer?.backgroundColor)
        window.appearance = NSAppearance(named: .darkAqua)
        codex.viewDidChangeEffectiveAppearance()
        let dark = try XCTUnwrap(codexBody.layer?.backgroundColor)
        XCTAssertNotEqual(aqua, dark)
    }

    func testStorageClassificationUsesRequiredToneAndDatabaseFailureOnlyDegradesLocalRow() throws {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        var snapshot = self.snapshot(path: nil)
        snapshot.isPersistenceWritable = false
        snapshot.storageClassification = .stateVersionUnsupported
        controller.apply(snapshot)
        let banner = try XCTUnwrap(find("settings.status", in: controller.rootView) as? NSTextField)
        XCTAssertEqual(banner.textColor, .systemOrange)
        XCTAssertEqual(text("settings.store.settings", in: controller), "只读")

        snapshot.isPersistenceWritable = true
        snapshot.storageClassification = .databaseIntegrityFailed
        controller.apply(snapshot)
        XCTAssertEqual(banner.textColor, .systemRed)
        XCTAssertEqual(text("settings.store.settings", in: controller), "可写")
        XCTAssertEqual(text("settings.store.localActivity", in: controller), "不可用")
    }

    func testAccountRowDistinguishesFreshStaleAndUnavailableFacts() {
        let controller = SettingsPageController(confirmations: SettingsPagePrompt())
        var snapshot = self.snapshot(path: nil)
        let reset = Int(DisplayFrameFixtures.composedAt.timeIntervalSince1970) + 3_600
        snapshot.previewInput = DisplayFrameFixtures.input()
        snapshot.account = AccountObservation(
            availability: .fresh,
            failure: nil,
            planType: "Plus",
            windows: [UsageWindowObservation(slot: .primary, usedPercent: 42, windowDurationMins: 300, resetsAt: reset)]
        )
        controller.apply(snapshot)
        XCTAssertEqual(text("settings.store.account", in: controller), "Plus · 58% 剩余 · Reset 1 小时后重置")

        snapshot.account.availability = .stale
        controller.apply(snapshot)
        XCTAssertEqual(text("settings.store.account", in: controller), "已过期 · Plus · 58% 剩余 · Reset 1 小时后重置")

        snapshot.account.availability = .fresh
        snapshot.account.failure = "protocolIncompatible"
        controller.apply(snapshot)
        XCTAssertEqual(text("settings.store.account", in: controller), "不可用")
        snapshot.account.failure = nil
        snapshot.account.availability = .unavailable
        controller.apply(snapshot)
        XCTAssertEqual(text("settings.store.account", in: controller), "不可用")
    }

    func testExternalResetGateRunsBeforeDestructivePromptEvenWhenSelectorIsInvokedDirectly() throws {
        let prompt = SettingsPagePrompt()
        prompt.rebuild = true
        prompt.reset = true
        let controller = SettingsPageController(confirmations: prompt)
        controller.apply(snapshot(path: nil))
        controller.setExternalRebuildGate(false)
        controller.setExternalResetGate(false)
        let rebuild = try XCTUnwrap(find("settings.action.rebuild", in: controller.rootView) as? NSButton)
        let reset = try XCTUnwrap(find("settings.action.reset", in: controller.rootView) as? NSButton)
        XCTAssertFalse(rebuild.isEnabled)
        XCTAssertFalse(reset.isEnabled)

        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(rebuild.action), to: rebuild.target, from: rebuild))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(reset.action), to: reset.target, from: reset))
        XCTAssertEqual(prompt.rebuildRequests, 0)
        XCTAssertEqual(prompt.resetRequests, 0)
    }

    private func text(_ identifier: String, in controller: SettingsPageController) -> String {
        (find(identifier, in: controller.rootView) as? NSTextField)?.stringValue ?? ""
    }

    private func find(_ identifier: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == identifier { return view }
        for child in view.subviews {
            if let found = find(identifier, in: child) { return found }
        }
        if let document = (view as? NSScrollView)?.documentView {
            return find(identifier, in: document)
        }
        return nil
    }

    private func layout(
        _ controller: SettingsPageController,
        width: CGFloat
    ) throws -> (NSWindow, NSView) {
        controller.apply(snapshot(path: nil))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 820),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = controller.rootView
        window.layoutIfNeeded()
        let scroll = try XCTUnwrap(find("settings.scroll", in: controller.rootView) as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        document.layoutSubtreeIfNeeded()
        return (window, document)
    }

    private func snapshot(path: String?) -> RuntimeSnapshot {
        var preferences = DisplayPreferences.default
        preferences.customCodexPath = path
        return RuntimeSnapshot(
            statusSummary: "—",
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false,
            preferences: preferences
        )
    }
}

@MainActor
private final class SettingsPagePrompt: ConfirmationPrompting {
    var rebuild = false
    var reset = false
    private(set) var rebuildRequests = 0
    private(set) var resetRequests = 0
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
