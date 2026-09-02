import AppKit
import XCTest
@testable import UsageInk

@MainActor
final class DiagnosticsPageControllerTests: XCTestCase {
    func testControllerInitializationBuildsAllInspectionRowsAfterAttachingThem() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.rawReview(Self.run(runID: 1)))

        XCTAssertNotNil(try view("diagnostics.inspection", in: controller))
        XCTAssertNotNil(try view("diagnostics.inspection.msbLeft", in: controller))
        XCTAssertNotNil(try view("diagnostics.inspection.blackPolarity", in: controller))
        XCTAssertNotNil(try view("diagnostics.inspection.redPolarity", in: controller))
        XCTAssertFalse(try view("diagnostics.inspection", in: controller).isHidden)
    }

    func testEightStatesRenderExactHeadlinesActionsAndLogs() throws {
        let run = Self.run(runID: 7)
        let states: [(DisplayDiagnosticsState, String, String, String, Bool, Bool)] = [
            (.intro(.ready(sessionGeneration: 3)), "显示器诊断", "等待开始。", "开始诊断", true, false),
            (.rawRunning(run), "原始平面测试运行中", "黑平面 → 红平面 → 0x05", "测试进行中", false, true),
            (.rawReview(run), "目视原始平面", "RAW 传输完成。", "提交目视检查", false, true),
            (.rleRunning(run), "RLE 测试运行中", "RLE 已 advertised。", "测试进行中", false, true),
            (.rleReview(.inspectionRequired(run)), "目视 RLE", "RLE 传输完成。", "提交目视检查", false, true),
            (.recoveryRunning(run, phase: .recovering), "连接恢复测试运行中", "正在重新发现", "测试进行中", false, true),
            (.pass(run.evidence), "诊断通过", "Result: pass\nEvidence: result only", "回到开头", true, false),
            (
                .fail(
                    failure: .transport(operation: .raw, classification: .planeTimeout),
                    evidence: run.evidence
                ),
                "诊断失败",
                "RAW 传输 · 显示器传输超时",
                "回到开头",
                true,
                false
            ),
        ]
        let controller = DiagnosticsPageController()

        for (state, headline, logFragment, primaryTitle, primaryEnabled, cancelVisible) in states {
            controller.apply(state)
            XCTAssertEqual(text("diagnostics.headline", in: controller), headline)
            XCTAssertTrue(textView("diagnostics.log", in: controller).string.contains(logFragment))
            let primary = try button("diagnostics.action.primary", in: controller)
            let cancel = try button("diagnostics.action.cancel", in: controller)
            XCTAssertEqual(primary.title, primaryTitle)
            XCTAssertEqual(primary.isEnabled, primaryEnabled)
            XCTAssertEqual(cancel.isHidden, !cancelVisible)
        }
    }

    func testRunningTransferCopyUsesBestEffortObservationWithoutClaimingConfirmation() {
        let controller = DiagnosticsPageController()
        let run = Self.run(runID: 8)
        let statesAndLogs: [(DisplayDiagnosticsState, String)] = [
            (
                .rawRunning(run),
                "RAW 原始平面测试\n黑平面 → 红平面 → 0x05\n完成写入后等待 15 秒无传输错误观察窗口结束；这不代表设备或像素确认。"
            ),
            (
                .rleRunning(run),
                "RLE 已 advertised。\n压缩黑平面 → 压缩红平面 → 0x05\n完成写入后等待 15 秒无传输错误观察窗口结束；这不代表设备或像素确认。"
            ),
            (
                .recoveryRunning(run, phase: .postRecoveryRaw),
                "连接已完整恢复。\n恢复后 RAW 黑平面 → 红平面 → 0x05\n完成写入后等待 15 秒无传输错误观察窗口结束；这不代表设备或像素确认。"
            ),
        ]

        for (state, expectedLog) in statesAndLogs {
            controller.apply(state)
            let rendered = textView("diagnostics.log", in: controller).string
            XCTAssertEqual(rendered, expectedLog)
            XCTAssertFalse(rendered.contains("等待显示器确认"))
        }
    }

    func testActionsEmitTypedIntentsWithoutOptimisticallyAdvancingState() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.intro(.ready(sessionGeneration: 3)))
        var intents: [DisplayDiagnosticsIntent] = []
        controller.submitIntent = { intents.append($0) }
        let primary = try button("diagnostics.action.primary", in: controller)

        primary.performClick(nil)

        XCTAssertEqual(intents, [.start])
        XCTAssertEqual(text("diagnostics.headline", in: controller), "显示器诊断")
        XCTAssertEqual(primary.title, "开始诊断")
        XCTAssertTrue(primary.isEnabled)

        let run = Self.run(runID: 22)
        controller.apply(.rawRunning(run))
        let cancel = try button("diagnostics.action.cancel", in: controller)
        cancel.performClick(nil)
        XCTAssertEqual(intents, [.start, .cancel(runID: Self.id(22))])
        XCTAssertEqual(text("diagnostics.headline", in: controller), "原始平面测试运行中")
        XCTAssertFalse(cancel.isHidden)
    }

    func testRLEThatIsNotShorterRendersFailedWithoutClaimingAWriteOrFallback() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.fail(
            failure: .rleNotBeneficial,
            evidence: Self.run(runID: 23).evidence
        ))

        let log = textView("diagnostics.log", in: controller).string
        XCTAssertEqual(text("diagnostics.headline", in: controller), "诊断失败")
        XCTAssertTrue(log.contains("RLE 最终 wire 不比 RAW 短，因此未发送；不满足诊断要求"))
        XCTAssertFalse(log.contains("fallback"))
        XCTAssertFalse(log.contains("已发送"))
        XCTAssertEqual(try button("diagnostics.action.primary", in: controller).title, "回到开头")
    }

    func testUnavailableIntroExplainsRuntimeReasonAndCannotStart() throws {
        let controller = DiagnosticsPageController()
        var intents: [DisplayDiagnosticsIntent] = []
        controller.submitIntent = { intents.append($0) }
        let primary = try button("diagnostics.action.primary", in: controller)

        controller.apply(.intro(.unavailable(.notBound)))

        XCTAssertEqual(text("diagnostics.headline", in: controller), "显示器诊断")
        XCTAssertTrue(textView("diagnostics.log", in: controller).string.contains("未绑定显示器"))
        XCTAssertEqual(primary.title, "开始诊断")
        XCTAssertFalse(primary.isEnabled)
        _ = NSApp.sendAction(try XCTUnwrap(primary.action), to: primary.target, from: primary)
        XCTAssertTrue(intents.isEmpty)
    }

    func testRawReviewRequiresThreeExplicitChecksAndSubmitsTheirTypedValues() throws {
        let controller = DiagnosticsPageController()
        let run = Self.run(runID: 31)
        var intents: [DisplayDiagnosticsIntent] = []
        controller.submitIntent = { intents.append($0) }
        controller.apply(.rawReview(run))
        let primary = try button("diagnostics.action.primary", in: controller)
        let msb = try segment("diagnostics.inspection.msbLeft", in: controller)
        let black = try segment("diagnostics.inspection.blackPolarity", in: controller)
        let red = try segment("diagnostics.inspection.redPolarity", in: controller)

        XCTAssertEqual(msb.selectedSegment, -1)
        XCTAssertEqual(black.selectedSegment, -1)
        XCTAssertEqual(red.selectedSegment, -1)
        XCTAssertFalse(primary.isEnabled)

        choose(0, in: msb)
        choose(1, in: black)
        XCTAssertFalse(primary.isEnabled)
        choose(0, in: red)
        XCTAssertTrue(primary.isEnabled)
        primary.performClick(nil)

        XCTAssertEqual(intents, [.submitInspection(DisplayDiagnosticsInspection(
            runID: Self.id(31),
            mode: .raw,
            msbLeft: true,
            blackPolarity: false,
            redPolarity: true
        ))])
        XCTAssertEqual(text("diagnostics.headline", in: controller), "目视原始平面")
    }

    func testChangingReviewRunOrModeClearsAllSelections() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.rawReview(Self.run(runID: 41)))
        let msb = try segment("diagnostics.inspection.msbLeft", in: controller)
        let black = try segment("diagnostics.inspection.blackPolarity", in: controller)
        let red = try segment("diagnostics.inspection.redPolarity", in: controller)
        choose(0, in: msb)
        choose(0, in: black)
        choose(0, in: red)
        XCTAssertTrue(try button("diagnostics.action.primary", in: controller).isEnabled)

        controller.apply(.rawReview(Self.run(runID: 42)))
        XCTAssertEqual([msb, black, red].map(\.selectedSegment), [-1, -1, -1])

        choose(0, in: msb)
        choose(0, in: black)
        choose(0, in: red)
        controller.apply(.rleReview(.inspectionRequired(Self.run(runID: 42))))
        XCTAssertEqual([msb, black, red].map(\.selectedSegment), [-1, -1, -1])
    }

    func testUnsupportedRLEStatesNoWriteHidesInspectionAndOnlyContinuesRecovery() throws {
        let controller = DiagnosticsPageController()
        let run = Self.run(runID: 51)
        var intents: [DisplayDiagnosticsIntent] = []
        controller.submitIntent = { intents.append($0) }

        controller.apply(.rleReview(.unsupported(run)))

        XCTAssertTrue(textView("diagnostics.log", in: controller).string.contains("未写入 RLE 平面"))
        XCTAssertTrue(find("diagnostics.inspection", in: controller.rootView)?.isHidden ?? true)
        let primary = try button("diagnostics.action.primary", in: controller)
        XCTAssertEqual(primary.title, "继续连接恢复测试")
        primary.performClick(nil)
        XCTAssertEqual(intents, [.continueAfterUnsupportedRLE(runID: Self.id(51))])
        XCTAssertEqual(text("diagnostics.headline", in: controller), "目视 RLE")
    }

    func testPassAndFailDismissWithoutProducingAResultIntent() throws {
        let controller = DiagnosticsPageController()
        let evidence = Self.run(runID: 61).evidence
        var intents: [DisplayDiagnosticsIntent] = []
        controller.submitIntent = { intents.append($0) }
        let primary = try button("diagnostics.action.primary", in: controller)

        controller.apply(.pass(evidence))
        primary.performClick(nil)
        controller.apply(.fail(
            failure: .transport(operation: .recovery, classification: .connectFailed),
            evidence: evidence
        ))
        primary.performClick(nil)

        XCTAssertEqual(intents, [.dismiss, .dismiss])
        XCTAssertEqual(text("diagnostics.headline", in: controller), "诊断失败")
    }

    func testApplyWhileHiddenIsTheOnlySourceOfReentryState() {
        let controller = DiagnosticsPageController()
        controller.rootView.isHidden = true
        controller.apply(.rawRunning(Self.run(runID: 71)))
        controller.apply(.recoveryRunning(Self.run(runID: 71), phase: .postRecoveryRaw))

        controller.rootView.isHidden = false

        XCTAssertEqual(text("diagnostics.headline", in: controller), "连接恢复测试运行中")
        XCTAssertTrue(textView("diagnostics.log", in: controller).string.contains("恢复后 RAW"))
    }

    func testSingleScrollLayoutFitsMinimumWindowAndUsesAdaptiveCards() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.rawReview(Self.run(runID: 81)))
        let layout = try attach(controller, width: 1_080)
        defer { layout.window.orderOut(nil) }
        let scroll = try XCTUnwrap(find("diagnostics.scroll", in: controller.rootView) as? NSScrollView)
        let logScroll = try XCTUnwrap(find("diagnostics.log.scroll", in: controller.rootView) as? NSScrollView)
        let document = layout.document

        XCTAssertFalse(scroll.hasHorizontalScroller)
        XCTAssertFalse(logScroll.hasHorizontalScroller)
        XCTAssertTrue(logScroll.hasVerticalScroller)
        XCTAssertEqual(document.frame.width, scroll.contentView.bounds.width, accuracy: 1)
        XCTAssertTrue(textView("diagnostics.log", in: controller).enclosingScrollView === logScroll)
        XCTAssertFalse(logScroll === scroll)
        try assertContentColumnFitsDocument(in: controller, document: document)
        try assertContentColumnCenteredAtMaxWidth(in: controller, document: document)

        let card = try view("diagnostics.card.scope", in: controller)
        let body = try view("diagnostics.card.scope.body", in: controller)
        layout.window.appearance = NSAppearance(named: .aqua)
        card.viewDidChangeEffectiveAppearance()
        let aqua = try XCTUnwrap(body.layer?.backgroundColor)
        layout.window.appearance = NSAppearance(named: .darkAqua)
        card.viewDidChangeEffectiveAppearance()
        let dark = try XCTUnwrap(body.layer?.backgroundColor)
        XCTAssertNotEqual(aqua, dark)
        body.effectiveAppearance.performAsCurrentDrawingAppearance {
            XCTAssertEqual(body.layer?.backgroundColor, NSColor.controlBackgroundColor.cgColor)
            XCTAssertEqual(body.layer?.borderColor, NSColor.separatorColor.cgColor)
        }
    }

    func testWideWindowCapsContentColumnWidthAndKeepsItCentered() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.rawReview(Self.run(runID: 83)))
        let layout = try attach(controller, width: 1_440)
        defer { layout.window.orderOut(nil) }
        let scroll = try XCTUnwrap(find("diagnostics.scroll", in: controller.rootView) as? NSScrollView)

        XCTAssertGreaterThan(layout.document.frame.width, 720)
        XCTAssertFalse(scroll.hasHorizontalScroller)
        try assertContentColumnFitsDocument(in: controller, document: layout.document)
        try assertContentColumnCenteredAtMaxWidth(in: controller, document: layout.document)
    }

    func testGroupedSurfacesKeepNativeLogInspectionAndOpaqueChrome() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.rawReview(Self.run(runID: 82)))

        for identifier in [
            "diagnostics.card.scope", "diagnostics.card.evidence",
            "diagnostics.card.log", "diagnostics.inspection",
        ] {
            let surface = try view(identifier, in: controller)
            XCTAssertTrue(surface is NativeGroupedSurface, identifier)
            XCTAssertNotNil(find("\(identifier).body", in: controller.rootView), identifier)
            XCTAssertFalse(containsGlassOrBlur(surface), identifier)
        }

        let log = textView("diagnostics.log", in: controller)
        XCTAssertFalse(log.isEditable)
        XCTAssertFalse(log.drawsBackground)
        XCTAssertEqual(log.textColor, NSColor.textColor)
        XCTAssertEqual(log.font, NSFont.monospacedSystemFont(ofSize: 12, weight: .regular))
        XCTAssertTrue(try view("diagnostics.inspection.msbLeft", in: controller) is NSSegmentedControl)
        XCTAssertTrue(try view("diagnostics.inspection.blackPolarity", in: controller) is NSSegmentedControl)
        XCTAssertTrue(try view("diagnostics.inspection.redPolarity", in: controller) is NSSegmentedControl)
        XCTAssertEqual(try button("diagnostics.action.primary", in: controller).bezelStyle, .rounded)
        XCTAssertEqual(try button("diagnostics.action.cancel", in: controller).bezelStyle, .rounded)
        XCTAssertFalse(containsGlassOrBlur(controller.rootView))

        XCTAssertTrue(text("diagnostics.fact.safety", in: controller).contains("不会更改 firmware、FDS 或 wakeup"))
    }

    func testAccessibilityContractHasStableIdentifiersLabelsAndHelp() throws {
        let controller = DiagnosticsPageController()
        controller.apply(.rawReview(Self.run(runID: 91)))
        for identifier in [
            "section.diagnostics",
            "diagnostics.scroll",
            "section.diagnostics.title",
            "diagnostics.headline",
            "diagnostics.lede",
            "diagnostics.card.scope",
            "diagnostics.card.evidence",
            "diagnostics.card.log",
            "diagnostics.fact.device",
            "diagnostics.fact.scope",
            "diagnostics.fact.safety",
            "diagnostics.fact.evidence",
            "diagnostics.log",
            "diagnostics.log.scroll",
            "diagnostics.inspection",
            "diagnostics.inspection.msbLeft",
            "diagnostics.inspection.blackPolarity",
            "diagnostics.inspection.redPolarity",
            "diagnostics.action.primary",
            "diagnostics.action.cancel",
        ] {
            let item = try view(identifier, in: controller)
            XCTAssertEqual(item.accessibilityIdentifier(), identifier)
            XCTAssertFalse(item.accessibilityLabel()?.isEmpty ?? true, identifier)
        }
        for identifier in [
            "diagnostics.inspection.msbLeft",
            "diagnostics.inspection.blackPolarity",
            "diagnostics.inspection.redPolarity",
            "diagnostics.action.primary",
            "diagnostics.action.cancel",
        ] {
            XCTAssertFalse(try view(identifier, in: controller).accessibilityHelp()?.isEmpty ?? true)
        }
    }

    func testDynamicHeadlineAndLedeAccessibilityLabelsFollowEachProjection() throws {
        let controller = DiagnosticsPageController()
        let headline = try view("diagnostics.headline", in: controller)
        let lede = try view("diagnostics.lede", in: controller)

        controller.apply(.rawRunning(Self.run(runID: 92)))
        XCTAssertEqual(headline.accessibilityLabel(), "原始平面测试运行中")
        XCTAssertEqual(
            lede.accessibilityLabel(),
            "不会更改固件、FDS 或唤醒引脚；只测试画面与连接恢复。"
        )

        controller.apply(.fail(
            failure: .rleNotBeneficial,
            evidence: Self.run(runID: 92).evidence
        ))
        XCTAssertEqual(headline.accessibilityLabel(), "诊断失败")
        XCTAssertEqual(
            lede.accessibilityLabel(),
            "不会更改固件、FDS 或唤醒引脚；只测试画面与连接恢复。"
        )
    }

    private func attach(
        _ controller: DiagnosticsPageController,
        width: CGFloat,
        height: CGFloat = 820
    ) throws -> (window: NSWindow, document: NSView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = controller.rootView
        controller.rootView.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(find("diagnostics.scroll", in: controller.rootView) as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        document.layoutSubtreeIfNeeded()
        return (window, document)
    }

    private func assertContentColumnFitsDocument(
        in controller: DiagnosticsPageController,
        document: NSView
    ) throws {
        for identifier in [
            "diagnostics.card.scope", "diagnostics.card.evidence",
            "diagnostics.card.log", "diagnostics.inspection", "diagnostics.log",
        ] {
            let item = try view(identifier, in: controller)
            let rect = item.convert(item.bounds, to: document)
            XCTAssertGreaterThanOrEqual(rect.minX, document.bounds.minX, identifier)
            XCTAssertLessThanOrEqual(rect.maxX, document.bounds.maxX, identifier)
        }
    }

    private func assertContentColumnCenteredAtMaxWidth(
        in controller: DiagnosticsPageController,
        document: NSView
    ) throws {
        let card = try view("diagnostics.card.scope", in: controller)
        let rect = card.convert(card.bounds, to: document)
        XCTAssertEqual(rect.width, 720, accuracy: 1)
        XCTAssertGreaterThanOrEqual(rect.minX - document.bounds.minX, 28)
        XCTAssertGreaterThanOrEqual(document.bounds.maxX - rect.maxX, 28)
        XCTAssertEqual(rect.midX, document.bounds.midX, accuracy: 1)
        for identifier in [
            "diagnostics.card.evidence", "diagnostics.card.log", "diagnostics.inspection",
        ] {
            let item = try view(identifier, in: controller)
            let itemRect = item.convert(item.bounds, to: document)
            XCTAssertEqual(itemRect.width, rect.width, accuracy: 1, identifier)
            XCTAssertEqual(itemRect.minX, rect.minX, accuracy: 1, identifier)
        }
    }

    private static func run(runID: UInt8) -> DisplayDiagnosticsRun {
        DisplayDiagnosticsRun(
            token: DisplayDiagnosticsRunToken(runID: id(runID), sessionGeneration: 3),
            evidence: DisplayDiagnosticsEvidence()
        )
    }

    private static func id(_ value: UInt8) -> DisplayDiagnosticsRunID {
        let suffix = String(format: "%012x", value)
        return DisplayDiagnosticsRunID(
            rawValue: UUID(uuidString: "00000000-0000-0000-0000-\(suffix)")!
        )
    }

    private func choose(_ value: Int, in control: NSSegmentedControl) {
        control.selectedSegment = value
        _ = control.sendAction(control.action, to: control.target)
    }

    private func text(_ identifier: String, in controller: DiagnosticsPageController) -> String {
        (find(identifier, in: controller.rootView) as? NSTextField)?.stringValue ?? ""
    }

    private func textView(_ identifier: String, in controller: DiagnosticsPageController) -> NSTextView {
        find(identifier, in: controller.rootView) as! NSTextView
    }

    private func button(_ identifier: String, in controller: DiagnosticsPageController) throws -> NSButton {
        try XCTUnwrap(find(identifier, in: controller.rootView) as? NSButton)
    }

    private func segment(
        _ identifier: String,
        in controller: DiagnosticsPageController
    ) throws -> NSSegmentedControl {
        try XCTUnwrap(find(identifier, in: controller.rootView) as? NSSegmentedControl)
    }

    private func view(_ identifier: String, in controller: DiagnosticsPageController) throws -> NSView {
        try XCTUnwrap(find(identifier, in: controller.rootView))
    }

    private func find(_ identifier: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == identifier || view.accessibilityIdentifier() == identifier {
            return view
        }
        if let stack = view as? NSStackView {
            for child in stack.arrangedSubviews {
                if let found = find(identifier, in: child) { return found }
            }
        }
        for child in view.subviews {
            if let found = find(identifier, in: child) { return found }
        }
        if let document = (view as? NSScrollView)?.documentView {
            return find(identifier, in: document)
        }
        return nil
    }

    private func containsGlassOrBlur(_ view: NSView) -> Bool {
        let glass = NSClassFromString("NSGlassEffectView")
        if let glass, view.isKind(of: glass) { return true }
        if view is NSVisualEffectView { return true }
        if let stack = view as? NSStackView {
            if stack.arrangedSubviews.contains(where: containsGlassOrBlur) { return true }
        }
        if view.subviews.contains(where: containsGlassOrBlur) { return true }
        if let document = (view as? NSScrollView)?.documentView {
            return containsGlassOrBlur(document)
        }
        return false
    }
}
