import AppKit
import XCTest
@testable import UsageInk

@MainActor
final class DisplayPageControllerTests: XCTestCase {
    func testPageUsesGroupedSurfacesAndKeepsStableIdentifiers() throws {
        let controller = DisplayPageController(confirmations: DisplayPagePrompt())
        controller.apply(scanningSnapshot())

        for identifier in [
            "display.regular", "display.scroll", "section.display.title", "display.headline",
            "display.scan.status", "display.card.facts", "display.fact.boundName",
            "display.fact.device", "display.fact.panelTrust", "display.card.preview",
            "display.epd.preview", "display.notice.ramOnly", "display.card.candidates",
            "display.candidates", "display.candidate.9abc", "display.card.actions",
            "display.action.primary", "display.action.findAndBind", "display.action.unbind",
            "display.action.wakeup", "display.action.diagnostics",
        ] {
            let view = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
            XCTAssertEqual(view.accessibilityIdentifier(), identifier)
            XCTAssertFalse((view.accessibilityLabel() ?? "").isEmpty, identifier)
        }

        for identifier in [
            "display.card.facts", "display.card.candidates", "display.card.actions",
        ] {
            let card = try XCTUnwrap(find(identifier, in: controller.rootView), identifier)
            XCTAssertTrue(card is NativeGroupedSurface, identifier)
            XCTAssertNotNil(find("\(identifier).body", in: card), identifier)
        }

        let previewCard = try XCTUnwrap(find("display.card.preview", in: controller.rootView))
        let preview = try XCTUnwrap(find("display.epd.preview", in: controller.rootView))
        XCTAssertFalse(previewCard is NativeGroupedSurface)
        XCTAssertTrue(previewCard.isOpaque)
        XCTAssertIdentical(preview.superview, previewCard)
        XCTAssertNil(enclosingGroupedSurface(from: preview))
        XCTAssertNil(find("display.card.preview.body", in: controller.rootView))

        XCTAssertEqual(text("section.display.title", in: controller), "显示器")
        XCTAssertEqual(text("display.headline", in: controller), "正在扫描")
        XCTAssertEqual(text("display.scan.status", in: controller), "请选择要绑定的显示器。")
        XCTAssertEqual(
            text("display.fact.device", in: controller),
            "EPD-nRF5 · 4.2 英寸 · 400×300 · UC8176 BWR"
        )
        XCTAssertEqual(
            (find("display.action.primary", in: controller.rootView) as? NSButton)?.title,
            "Find and Bind"
        )
        XCTAssertTrue(containsGlassOrBlur(controller.rootView) == false)
    }

    func testFindAndBindStaysInPageAndCandidateClickSubmitsBindCommand() throws {
        let controller = DisplayPageController(confirmations: DisplayPagePrompt())
        var commands: [RuntimeCommand] = []
        controller.submit = { commands.append($0) }
        let candidate = Self.deskCandidate
        controller.apply(scanningSnapshot(candidates: [candidate]))

        try XCTUnwrap(find("display.action.primary", in: controller.rootView) as? NSButton)
            .performClick(nil)
        let button = try XCTUnwrap(find("display.candidate.9abc", in: controller.rootView) as? NSButton)
        XCTAssertEqual(button.title, "Desk Ink · RSSI -47 · 9ABC")
        XCTAssertFalse(button.title.contains(candidate.identifier.uuidString))
        button.performClick(nil)

        XCTAssertEqual(commands, [.findAndBindDisplay, .bindDisplay(candidate.identifier)])
        XCTAssertFalse(button.isEnabled)
        XCTAssertFalse(
            try XCTUnwrap(find("display.action.primary", in: controller.rootView) as? NSButton).isEnabled
        )
    }

    func testReadyStateShowsTrustedFactsPreviewAndRefreshWithoutChangingConfirmation() throws {
        let prompt = DisplayPagePrompt()
        prompt.unbind = true
        prompt.requestedPin = 12
        prompt.confirmWakeup = true
        let controller = DisplayPageController(confirmations: prompt)
        var commands: [RuntimeCommand] = []
        controller.submit = { commands.append($0) }
        controller.apply(readySnapshot())

        XCTAssertEqual(text("display.headline", in: controller), "已绑定 · Ready")
        XCTAssertEqual(text("display.fact.boundName", in: controller), "Bound Display: Desk Ink")
        XCTAssertEqual(text("display.fact.panelTrust", in: controller), "Panel Trust assumed")
        let preview = try XCTUnwrap(find("display.epd.preview", in: controller.rootView) as? NSImageView)
        XCTAssertEqual(preview.image?.size, NSSize(width: 400, height: 300))
        XCTAssertEqual(
            preview.accessibilityLabel(),
            EPDPreviewRenderer.accessibilityLabel(for: DisplayFrameFixtures.input())
        )
        XCTAssertTrue(find("display.card.candidates", in: controller.rootView)?.isHidden ?? false)

        let refresh = try XCTUnwrap(find("display.action.primary", in: controller.rootView) as? NSButton)
        XCTAssertEqual(refresh.title, "Refresh Now")
        refresh.performClick(nil)
        try XCTUnwrap(find("display.action.wakeup", in: controller.rootView) as? NSButton).performClick(nil)
        try XCTUnwrap(find("display.action.unbind", in: controller.rootView) as? NSButton).performClick(nil)
        XCTAssertEqual(prompt.unbindRequests, 1)
        XCTAssertEqual(prompt.requestedCurrentPin, WakeupPin.disabled)
        XCTAssertEqual(prompt.confirmedFrom, WakeupPin.disabled)
        XCTAssertEqual(prompt.confirmedTo, 12)
        XCTAssertEqual(commands, [
            .refreshNow,
            .configureWakeupPin(
                WakeupPinWriteRequest(pin: 12, sessionGeneration: 9, configDigest: Data([0x01, 0x02]))
            ),
            .unbindDisplay,
        ])
    }

    func testCancelledUnbindAndInvalidWakeupNeverSubmit() throws {
        let snapshot = readySnapshot()
        let cancelled = DisplayPagePrompt()
        let cancelledController = DisplayPageController(confirmations: cancelled)
        var cancelledCommands: [RuntimeCommand] = []
        cancelledController.submit = { cancelledCommands.append($0) }
        cancelledController.apply(snapshot)
        try XCTUnwrap(find("display.action.unbind", in: cancelledController.rootView) as? NSButton)
            .performClick(nil)
        try XCTUnwrap(find("display.action.wakeup", in: cancelledController.rootView) as? NSButton)
            .performClick(nil)
        XCTAssertEqual(cancelled.unbindRequests, 1)
        XCTAssertEqual(cancelledCommands, [])

        let invalid = DisplayPagePrompt()
        invalid.requestedPin = 32
        invalid.confirmWakeup = true
        let invalidController = DisplayPageController(confirmations: invalid)
        var invalidCommands: [RuntimeCommand] = []
        invalidController.submit = { invalidCommands.append($0) }
        invalidController.apply(snapshot)
        try XCTUnwrap(find("display.action.wakeup", in: invalidController.rootView) as? NSButton)
            .performClick(nil)
        XCTAssertEqual(invalidCommands, [])
        XCTAssertNil(invalid.confirmedTo)
    }

    func testFirmwareIncompatibleAttemptLocksOnlyThatCandidateUntilObservedActiveLink() throws {
        let candidateA = BindCandidate(
            identifier: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEE0001")!,
            advertisedName: "EPD A",
            rssi: -47
        )
        let candidateB = BindCandidate(
            identifier: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEE0002")!,
            advertisedName: "EPD B",
            rssi: -48
        )
        let controller = DisplayPageController(confirmations: DisplayPagePrompt())
        var commands: [RuntimeCommand] = []
        controller.submit = { commands.append($0) }
        var snapshot = scanningSnapshot(candidates: [candidateA, candidateB])
        controller.apply(snapshot)

        try XCTUnwrap(find("display.candidate.0001", in: controller.rootView) as? NSButton)
            .performClick(nil)
        snapshot.bleLink = .discovering
        controller.apply(snapshot)
        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = .firmwareIncompatible
        controller.apply(snapshot)

        XCTAssertEqual(text("display.headline", in: controller), "显示器固件不兼容")
        XCTAssertFalse(
            try XCTUnwrap(find("display.candidate.0001", in: controller.rootView) as? NSButton).isEnabled
        )
        let retryB = try XCTUnwrap(find("display.candidate.0002", in: controller.rootView) as? NSButton)
        XCTAssertTrue(retryB.isEnabled)
        retryB.performClick(nil)
        controller.apply(snapshot)
        XCTAssertEqual(commands, [.bindDisplay(candidateA.identifier), .bindDisplay(candidateB.identifier)])
        XCTAssertFalse(
            try XCTUnwrap(find("display.candidate.0002", in: controller.rootView) as? NSButton).isEnabled
        )
    }

    func testUnavailableBluetoothAndRefreshStatesKeepLegalActionsAndAttentionTone() throws {
        let controller = DisplayPageController(confirmations: DisplayPagePrompt())
        var snapshot = readySnapshot()
        snapshot.lastBLEClassification = .bluetoothUnauthorized
        controller.apply(snapshot)
        XCTAssertEqual(text("display.headline", in: controller), "已绑定 · Ready")
        XCTAssertEqual(
            (find("display.scan.status", in: controller.rootView) as? NSTextField)?.textColor,
            .systemOrange
        )
        XCTAssertEqual(
            (find("display.action.primary", in: controller.rootView) as? NSButton)?.title,
            "Refresh Now"
        )

        snapshot.bleLink = .unavailable
        controller.apply(snapshot)
        var opened = 0
        controller.openBluetoothSettings = { opened += 1 }
        let primary = try XCTUnwrap(find("display.action.primary", in: controller.rootView) as? NSButton)
        XCTAssertEqual(primary.title, "打开系统蓝牙设置")
        primary.performClick(nil)
        XCTAssertEqual(opened, 1)

        snapshot.bleLink = .ready
        snapshot.lastBLEClassification = nil
        snapshot.isRefreshActive = true
        controller.apply(snapshot)
        XCTAssertEqual(text("display.headline", in: controller), "正在刷新")
        XCTAssertEqual(text("display.scan.status", in: controller), "正在写入完整电子纸帧…")
        XCTAssertFalse(primary.isEnabled)
        XCTAssertTrue(try XCTUnwrap(find("display.action.unbind", in: controller.rootView)).isHidden)
        XCTAssertTrue(try XCTUnwrap(find("display.action.wakeup", in: controller.rootView)).isHidden)
    }

    func testPreviewUsesOpaqueMatteAndContentColumnStaysCappedAndSingle() throws {
        let longName = String(repeating: "墨", count: 64)
        let candidates = (1...12).map { index in
            BindCandidate(
                identifier: UUID(uuidString: String(format: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEE%04X", index))!,
                advertisedName: index == 1 ? longName : "EPD \(index)",
                rssi: -40 - index
            )
        }
        let controller = DisplayPageController(confirmations: DisplayPagePrompt())
        controller.apply(scanningSnapshot(candidates: candidates))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 820),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        window.contentView = controller.rootView

        let scroll = try XCTUnwrap(find("display.scroll", in: controller.rootView) as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let preview = try XCTUnwrap(find("display.epd.preview", in: controller.rootView) as? NSImageView)
        let previewCard = try XCTUnwrap(find("display.card.preview", in: controller.rootView))
        let facts = try XCTUnwrap(find("display.card.facts", in: controller.rootView) as? NativeGroupedSurface)
        XCTAssertIdentical(preview.superview, previewCard)
        XCTAssertFalse(previewCard is NativeGroupedSurface)
        XCTAssertTrue(previewCard.isOpaque)
        XCTAssertNil(enclosingGroupedSurface(from: preview))
        XCTAssertNil(enclosingGroupedSurface(from: previewCard))
        XCTAssertFalse(containsGlassOrBlur(previewCard))
        XCTAssertFalse(containsGlassOrBlur(preview))
        XCTAssertFalse(containsGlassOrBlur(controller.rootView))

        let candidatesCard = try XCTUnwrap(find("display.card.candidates", in: controller.rootView))
        let actionsCard = try XCTUnwrap(find("display.card.actions", in: controller.rootView))
        for width in [1080, 1168, 1440] as [CGFloat] {
            window.setContentSize(NSSize(width: width, height: 820))
            window.layoutIfNeeded()
            controller.rootView.layoutSubtreeIfNeeded()

            XCTAssertTrue(scroll.hasVerticalScroller)
            XCTAssertFalse(scroll.hasHorizontalScroller)
            XCTAssertGreaterThan(document.bounds.height, scroll.contentView.bounds.height, "width=\(width)")

            let factsFrame = facts.convert(facts.bounds, to: document)
            let previewFrame = preview.convert(preview.bounds, to: document)
            let previewCardFrame = previewCard.convert(previewCard.bounds, to: document)
            let candidatesFrame = candidatesCard.convert(candidatesCard.bounds, to: document)
            let actionsFrame = actionsCard.convert(actionsCard.bounds, to: document)
            XCTAssertLessThanOrEqual(factsFrame.width, 720, "width=\(width)")
            XCTAssertEqual(factsFrame.width, 720, accuracy: 1, "width=\(width)")
            XCTAssertEqual(factsFrame.midX, document.bounds.midX, accuracy: 1, "width=\(width)")
            XCTAssertGreaterThanOrEqual(factsFrame.minX, 28, "width=\(width)")
            XCTAssertGreaterThanOrEqual(document.bounds.maxX - factsFrame.maxX, 28, "width=\(width)")
            XCTAssertEqual(previewFrame.width, 400, accuracy: 0.5, "width=\(width)")
            XCTAssertEqual(previewFrame.height, 300, accuracy: 0.5, "width=\(width)")
            XCTAssertEqual(previewFrame.width / previewFrame.height, 4.0 / 3.0, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(previewFrame.minX, factsFrame.minX, "width=\(width)")
            XCTAssertLessThanOrEqual(previewFrame.maxX, factsFrame.maxX, "width=\(width)")
            XCTAssertLessThanOrEqual(previewCardFrame.maxX, document.bounds.maxX, "width=\(width)")
            XCTAssertFalse(factsFrame.intersects(previewCardFrame), "width=\(width)")
            XCTAssertFalse(previewCardFrame.intersects(candidatesFrame), "width=\(width)")
            XCTAssertFalse(candidatesFrame.intersects(actionsFrame), "width=\(width)")
            XCTAssertGreaterThan(factsFrame.midY, previewCardFrame.midY, "width=\(width)")
            XCTAssertGreaterThan(previewCardFrame.midY, candidatesFrame.midY, "width=\(width)")
            XCTAssertGreaterThan(candidatesFrame.midY, actionsFrame.midY, "width=\(width)")
            XCTAssertEqual(candidatesFrame.minX, factsFrame.minX, accuracy: 1, "width=\(width)")
            XCTAssertEqual(actionsFrame.minX, factsFrame.minX, accuracy: 1, "width=\(width)")
        }

        let button = try XCTUnwrap(find("display.candidate.0001", in: controller.rootView) as? NSButton)
        XCTAssertTrue(button.title.contains("…"))
        XCTAssertFalse(button.title.contains(longName))
        XCTAssertEqual(button.toolTip, "\(longName) · RSSI -41 · 0001")
        XCTAssertEqual(button.frame.width, 480, accuracy: 0.001)
        XCTAssertFalse(containsGlassOrBlur(facts))
        XCTAssertFalse(containsGlassOrBlur(previewCard))
    }

    private func text(_ identifier: String, in controller: DisplayPageController) -> String {
        (find(identifier, in: controller.rootView) as? NSTextField)?.stringValue ?? ""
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

    private func enclosingGroupedSurface(from view: NSView) -> NativeGroupedSurface? {
        var current: NSView? = view
        while let node = current {
            if let surface = node as? NativeGroupedSurface {
                return surface
            }
            current = node.superview
        }
        return nil
    }

    private func containsGlassOrBlur(_ view: NSView) -> Bool {
        let glass: AnyClass? = NSClassFromString("NSGlassEffectView")
        if let glass, view.isKind(of: glass) { return true }
        if view is NSVisualEffectView { return true }
        if view.layer?.backgroundFilters?.isEmpty == false { return true }
        if view.layer?.filters?.isEmpty == false { return true }
        return view.subviews.contains(where: containsGlassOrBlur)
    }

    private func scanningSnapshot(candidates: [BindCandidate] = [deskCandidate]) -> RuntimeSnapshot {
        var snapshot = RuntimeSnapshot(
            statusSummary: "—",
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false
        )
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = candidates
        return snapshot
    }

    private func readySnapshot() -> RuntimeSnapshot {
        var snapshot = RuntimeSnapshot(
            statusSummary: "—",
            binding: .bound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: true
        )
        snapshot.bleLink = .ready
        snapshot.panelTrust = .assumed
        snapshot.boundDisplayName = "Desk Ink"
        snapshot.previewInput = DisplayFrameFixtures.input()
        snapshot.wakeupConfiguration = ReadyWakeupConfiguration(
            pin: WakeupPin.disabled,
            sessionGeneration: 9,
            configDigest: Data([0x01, 0x02])
        )
        return snapshot
    }

    private static let deskCandidate = BindCandidate(
        identifier: UUID(uuidString: "12345678-1234-1234-1234-123456789ABC")!,
        advertisedName: "Desk Ink",
        rssi: -47
    )
}

@MainActor
private final class DisplayPagePrompt: ConfirmationPrompting {
    var unbind = false
    var requestedPin: UInt8?
    var confirmWakeup = false
    private(set) var unbindRequests = 0
    private(set) var requestedCurrentPin: UInt8?
    private(set) var confirmedFrom: UInt8?
    private(set) var confirmedTo: UInt8?

    func confirmUnbindDisplay() -> Bool {
        unbindRequests += 1
        return unbind
    }

    func confirmRebuildLocalMetrics() -> Bool { false }
    func confirmResetUsageInkData() -> Bool { false }

    func requestWakeupPinValue(current: UInt8) -> UInt8? {
        requestedCurrentPin = current
        return requestedPin
    }

    func confirmWakeupPinChange(from old: UInt8, to new: UInt8) -> Bool {
        confirmedFrom = old
        confirmedTo = new
        return confirmWakeup
    }
}
