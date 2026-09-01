import AppKit
import XCTest
@testable import UsageInk

@MainActor
final class SourcesPageControllerTests: XCTestCase {
    func testMainWindowColdStartSourcesStatusesExposeHonestLoadingAccessibilityLabels() throws {
        let controller = MainWindowController(snapshot: nil)
        controller.selectSection(.sources)

        XCTAssertEqual(
            try XCTUnwrap(controller.view(withIdentifier: "sources.card.account.status"))
                .accessibilityLabel(),
            "Codex Account 状态：—"
        )
        XCTAssertEqual(
            try XCTUnwrap(controller.view(withIdentifier: "sources.card.activity.status"))
                .accessibilityLabel(),
            "本机 Codex 活动状态：—"
        )
    }

    func testHealthySourcesRenderExactRowsTonesAndAccessibilityContract() throws {
        var snapshot = Self.snapshot
        snapshot.preferences.dateFormat = .absolute
        snapshot.account = DisplayFrameFixtures.typicalAccount()
        snapshot.localActivity = DisplayFrameFixtures.typicalLocal()
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: snapshot.preferences)
        let controller = SourcesPageController(confirmations: SourcesPrompt())

        controller.apply(snapshot)

        XCTAssertEqual(controller.rootView.identifier?.rawValue, "section.sources")
        XCTAssertEqual(text("section.sources.title", in: controller), "账户与本机活动")
        XCTAssertEqual(text("sources.card.account.status", in: controller), "可用")
        XCTAssertEqual(text("sources.card.activity.status", in: controller), "可读")
        XCTAssertEqual(field("sources.card.account.status", in: controller).textColor, .systemGreen)
        XCTAssertEqual(field("sources.card.activity.status", in: controller).textColor, .systemGreen)
        XCTAssertEqual(text("sources.card.account.account", in: controller), "可用")
        XCTAssertEqual(text("sources.card.account.plan", in: controller), "Plus")
        XCTAssertEqual(text("sources.card.account.quota", in: controller), "58% 剩余")
        XCTAssertEqual(text("sources.card.account.reset", in: controller), "重置 2024/1/1 09:00")
        XCTAssertEqual(text("sources.card.activity.today", in: controller), "1.5K")
        XCTAssertEqual(text("sources.card.activity.week", in: controller), "12K")
        XCTAssertEqual(text("sources.card.activity.cache", in: controller), "26%")
        XCTAssertEqual(text("sources.card.activity.tps", in: controller), "1.3")

        for identifier in [
            "sources.card.account", "sources.card.activity",
            "sources.card.account.status", "sources.card.activity.status",
            "sources.card.account.account", "sources.card.account.plan",
            "sources.card.account.quota", "sources.card.account.reset",
            "sources.card.activity.today", "sources.card.activity.week",
            "sources.card.activity.cache", "sources.card.activity.tps",
            "sources.action.refreshSources", "sources.action.rebuildLocal",
        ] {
            let view = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
            XCTAssertEqual(view.accessibilityIdentifier(), identifier)
            XCTAssertFalse((view.accessibilityLabel() ?? "").isEmpty, identifier)
        }
        let detail = try XCTUnwrap(find("sources.detail", in: controller.rootView) as? NSTextField)
        XCTAssertEqual(
            detail.stringValue,
            "两张卡独立；任一异常不覆盖另一来源的可读状态；缺失值显示 —，不会当作 0。"
        )
    }

    func testAccountFailureMatrixOverridesFreshnessAndRetainsKnownHistoricalRows() {
        let cases: [(PersistedAvailability, String?, String, NSColor)] = [
            (.fresh, "authRequired", "请在 Codex 登录", .systemRed),
            (.fresh, "binaryMissing", "未找到 Codex", .systemRed),
            (.fresh, "versionTooOld", "请升级 Codex", .systemRed),
            (.fresh, "protocolIncompatible", "Codex 协议不兼容", .systemRed),
            (.fresh, "rateLimitUnavailable", "限额暂不可用", .systemRed),
            (.authRequired, nil, "请在 Codex 登录", .systemRed),
            (.stale, nil, "账户数据已过期", .systemOrange),
            (.unknown, nil, "账户状态未知", .secondaryLabelColor),
            (.unavailable, nil, "账户数据不可用", .systemRed),
        ]
        for (availability, failure, expected, color) in cases {
            var snapshot = Self.snapshot
            snapshot.account = DisplayFrameFixtures.typicalAccount()
            snapshot.account.availability = availability
            snapshot.account.failure = failure
            snapshot.localActivity = DisplayFrameFixtures.typicalLocal()
            let controller = SourcesPageController(confirmations: SourcesPrompt())

            controller.apply(snapshot)

            XCTAssertEqual(text("sources.card.account.status", in: controller), expected, failure ?? availability.rawValue)
            XCTAssertEqual(field("sources.card.account.status", in: controller).textColor, color)
            XCTAssertEqual(text("sources.card.account.plan", in: controller), "Plus")
            XCTAssertEqual(text("sources.card.account.quota", in: controller), "58% 剩余")
            XCTAssertEqual(text("sources.card.activity.status", in: controller), "可读")
            XCTAssertEqual(field("sources.card.activity.status", in: controller).textColor, .systemGreen)
        }
    }

    func testLocalFailureMatrixOverridesFreshnessAndRetainsKnownHistoricalRows() {
        let cases: [(PersistedAvailability, String?, String, NSColor)] = [
            (.fresh, "sourceUnreadable", "本机来源不可读", .systemRed),
            (.fresh, "sourcePermissionDenied", "本机来源不可读", .systemRed),
            (.fresh, "sourceUnavailable", "本机来源不可用", .systemRed),
            (.fresh, "sourcePartialTail", "本机数据不完整", .systemOrange),
            (.fresh, "sourceMalformed", "本机数据不完整", .systemOrange),
            (.fresh, "sourceRollbackRebuild", "本机数据不完整", .systemOrange),
            (.fresh, "sourceScanTimeout", "本机扫描超时", .systemRed),
            (.stale, nil, "本机数据已过期", .systemOrange),
            (.unknown, nil, "本机活动未知", .secondaryLabelColor),
            (.unavailable, nil, "本机来源不可用", .systemRed),
        ]
        for (availability, failure, expected, color) in cases {
            var snapshot = Self.snapshot
            snapshot.account = DisplayFrameFixtures.typicalAccount()
            snapshot.localActivity = DisplayFrameFixtures.typicalLocal()
            snapshot.localActivity.availability = availability
            snapshot.localActivity.failure = failure
            let controller = SourcesPageController(confirmations: SourcesPrompt())

            controller.apply(snapshot)

            XCTAssertEqual(text("sources.card.activity.status", in: controller), expected, failure ?? availability.rawValue)
            XCTAssertEqual(field("sources.card.activity.status", in: controller).textColor, color)
            XCTAssertEqual(text("sources.card.activity.today", in: controller), "1.5K")
            XCTAssertEqual(text("sources.card.activity.week", in: controller), "12K")
            XCTAssertEqual(text("sources.card.activity.tps", in: controller), "1.3")
            XCTAssertEqual(text("sources.card.account.status", in: controller), "可用")
        }
    }

    func testMissingAndRealZeroStayDistinctAndIncompleteCoverageOnlyHidesCache() {
        var snapshot = Self.snapshot
        snapshot.localActivity = LocalActivityObservation(
            availability: .fresh,
            failure: "sourcePartialTail",
            todayTokens: 0,
            weekTokens: 0,
            cacheHitRate: 0,
            tps: 0,
            coverageComplete: false
        )
        let controller = SourcesPageController(confirmations: SourcesPrompt())

        controller.apply(snapshot)

        XCTAssertEqual(text("sources.card.activity.today", in: controller), "0")
        XCTAssertEqual(text("sources.card.activity.week", in: controller), "0")
        XCTAssertEqual(text("sources.card.activity.cache", in: controller), DisplayCopy.emDash)
        XCTAssertEqual(text("sources.card.activity.tps", in: controller), "0.0")

        snapshot.localActivity = .unknown
        controller.apply(snapshot)
        XCTAssertEqual(text("sources.card.activity.today", in: controller), DisplayCopy.emDash)
        XCTAssertEqual(text("sources.card.activity.week", in: controller), DisplayCopy.emDash)
        XCTAssertEqual(text("sources.card.activity.cache", in: controller), DisplayCopy.emDash)
        XCTAssertEqual(text("sources.card.activity.tps", in: controller), DisplayCopy.emDash)
        XCTAssertNotEqual(text("sources.card.activity.tps", in: controller), "0.0")
    }

    func testAccountMissingWindowZeroUsageAndHistoricalResetRemainHonest() {
        var snapshot = Self.snapshot
        snapshot.preferences.dateFormat = .absolute
        snapshot.account = AccountObservation(
            availability: .fresh,
            failure: nil,
            planType: "Plus",
            windows: []
        )
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: snapshot.preferences)
        let controller = SourcesPageController(confirmations: SourcesPrompt())

        controller.apply(snapshot)
        XCTAssertEqual(text("sources.card.account.quota", in: controller), DisplayCopy.emDash)
        XCTAssertEqual(text("sources.card.account.reset", in: controller), DisplayCopy.emDash)

        snapshot.account.windows = [
            UsageWindowObservation(
                slot: .primary,
                usedPercent: 0,
                windowDurationMins: 300,
                resetsAt: Int(DisplayFrameFixtures.composedAt.timeIntervalSince1970) + 3_600
            )
        ]
        controller.apply(snapshot)
        XCTAssertEqual(text("sources.card.account.quota", in: controller), "100% 剩余")
        XCTAssertEqual(text("sources.card.account.reset", in: controller), "重置 2024/1/1 09:00")

        snapshot.account.availability = .fresh
        snapshot.account.failure = "rateLimitUnavailable"
        controller.apply(snapshot)
        XCTAssertEqual(text("sources.card.account.reset", in: controller), "重置 2024/1/1 09:00")

        snapshot.account.availability = .stale
        snapshot.account.failure = nil
        controller.apply(snapshot)
        XCTAssertEqual(text("sources.card.account.reset", in: controller), "重置 2024/1/1 09:00")
    }

    func testActionsSubmitOnlyTheirNarrowAuthorizedCommands() throws {
        let prompt = SourcesPrompt()
        let controller = SourcesPageController(confirmations: prompt)
        var commands: [RuntimeCommand] = []
        controller.submit = { commands.append($0) }

        try XCTUnwrap(find("sources.action.refreshSources", in: controller.rootView) as? NSButton)
            .performClick(nil)
        XCTAssertEqual(commands, [.refreshSources])
        XCTAssertFalse(
            try XCTUnwrap(
                try XCTUnwrap(find("sources.action.refreshSources", in: controller.rootView))
                    .accessibilityHelp()
            ).isEmpty
        )

        try XCTUnwrap(find("sources.action.rebuildLocal", in: controller.rootView) as? NSButton)
            .performClick(nil)
        XCTAssertEqual(commands, [.refreshSources], "取消确认不得提交重建")
        prompt.rebuild = true
        try XCTUnwrap(find("sources.action.rebuildLocal", in: controller.rootView) as? NSButton)
            .performClick(nil)
        XCTAssertEqual(commands, [.refreshSources, .rebuildLocalMetrics])
    }

    func testMainWindowHostsAndSynchronizesSourcesController() throws {
        var snapshot = Self.snapshot
        snapshot.account = DisplayFrameFixtures.typicalAccount()
        snapshot.localActivity = DisplayFrameFixtures.typicalLocal()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.sources)

        XCTAssertEqual(
            (controller.view(withIdentifier: "section.sources.title") as? NSTextField)?.stringValue,
            "账户与本机活动"
        )
        snapshot.account.failure = "authRequired"
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "sources.card.account.status") as? NSTextField)?.stringValue,
            "请在 Codex 登录"
        )
    }

    func testMainWindowKeepsSourcesCardsWithinInitialVisibleContentWidth() throws {
        let controller = MainWindowController(snapshot: Self.snapshot)
        controller.selectSection(.sources)

        let window = try XCTUnwrap(controller.hostedWindow)
        let contentView = try XCTUnwrap(window.contentView)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertEqual(contentView.bounds.width, 1_168, accuracy: 1)
        let scroll = try XCTUnwrap(controller.view(withIdentifier: "sources.scroll") as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        document.layoutSubtreeIfNeeded()
        let account = try XCTUnwrap(controller.view(withIdentifier: "sources.card.account"))
        let local = try XCTUnwrap(controller.view(withIdentifier: "sources.card.activity"))
        let visibleBounds = scroll.contentView.bounds
        let accountRect = account.convert(account.bounds, to: scroll.contentView)
        let localRect = local.convert(local.bounds, to: scroll.contentView)

        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertFalse(scroll.hasHorizontalScroller)
        XCTAssertEqual(document.frame.width, visibleBounds.width, accuracy: 1)
        XCTAssertEqual(accountRect.width, localRect.width, accuracy: 1)
        XCTAssertGreaterThan(accountRect.width, 300)
        XCTAssertLessThan(accountRect.width, 500)
        for rect in [accountRect, localRect] {
            XCTAssertGreaterThanOrEqual(rect.minX, visibleBounds.minX)
            XCTAssertLessThanOrEqual(rect.maxX, visibleBounds.maxX)
        }
    }

    func testMainWindowForwardsBothSourcesCommandsThroughItsSubmitClosure() throws {
        let prompt = SourcesPrompt()
        prompt.rebuild = true
        let controller = MainWindowController(snapshot: Self.snapshot, confirmations: prompt)
        controller.selectSection(.sources)
        var commands: [RuntimeCommand] = []
        controller.submit = { commands.append($0) }

        try XCTUnwrap(
            controller.view(withIdentifier: "sources.action.refreshSources") as? NSButton
        ).performClick(nil)
        try XCTUnwrap(
            controller.view(withIdentifier: "sources.action.rebuildLocal") as? NSButton
        ).performClick(nil)

        XCTAssertEqual(commands, [.refreshSources, .rebuildLocalMetrics])
    }

    private func text(_ identifier: String, in controller: SourcesPageController) -> String {
        field(identifier, in: controller).stringValue
    }

    private func field(_ identifier: String, in controller: SourcesPageController) -> NSTextField {
        guard let field = find(identifier, in: controller.rootView) as? NSTextField else {
            XCTFail("Missing text field \(identifier)")
            return NSTextField()
        }
        return field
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

    private static var snapshot: RuntimeSnapshot {
        RuntimeSnapshot(
            statusSummary: "— · Local activity unknown",
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false
        )
    }
}

@MainActor
private final class SourcesPrompt: ConfirmationPrompting {
    var rebuild = false
    func confirmUnbindDisplay() -> Bool { false }
    func confirmRebuildLocalMetrics() -> Bool { rebuild }
    func confirmResetUsageInkData() -> Bool { false }
    func requestWakeupPinValue(current: UInt8) -> UInt8? { nil }
    func confirmWakeupPinChange(from old: UInt8, to new: UInt8) -> Bool { false }
}
