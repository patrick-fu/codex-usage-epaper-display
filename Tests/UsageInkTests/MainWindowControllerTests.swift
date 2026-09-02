import AppKit
import XCTest
@testable import UsageInk

@MainActor
final class MainWindowControllerTests: XCTestCase {
    func testUnknownLaunchShowsLoadingUntilFirstRealSnapshot() throws {
        let controller = MainWindowController(snapshot: nil)

        XCTAssertEqual(
            (controller.view(withIdentifier: "overview.card.account.status") as? NSTextField)?.stringValue,
            "加载中"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "overview.card.display.status") as? NSTextField)?.stringValue,
            "加载中"
        )
        let preview = try XCTUnwrap(
            controller.view(withIdentifier: "overview.epd.preview") as? NSImageView
        )
        XCTAssertNil(preview.image)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "overview.epd.loading")).isHidden
        )
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "overview.action.primary") as? NSButton).isEnabled
        )

        var bound = Self.unknownSnapshot
        bound.binding = .bound
        bound.bleLink = .ready
        bound.panelTrust = .assumed
        bound.previewInput = DisplayFrameFixtures.input()
        controller.apply(bound)

        XCTAssertEqual(
            (controller.view(withIdentifier: "overview.card.display.status") as? NSTextField)?.stringValue,
            "Ready"
        )
        XCTAssertNotNil(preview.image)
        XCTAssertTrue(
            try XCTUnwrap(controller.view(withIdentifier: "overview.epd.loading")).isHidden
        )
    }

    func testFirstRunDisclosureIsPresentedInsideTheMainWindowSettingsSection() throws {
        let controller = MainWindowController(snapshot: nil)
        let firstWindow = try XCTUnwrap(controller.hostedWindow)
        defer { firstWindow.orderOut(nil) }
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.shouldPresentSettingsOnLaunch = true
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        controller.apply(snapshot)

        XCTAssertEqual(controller.selectedSection, .settings)
        XCTAssertTrue(controller.hostedWindow === firstWindow)
        let firstRunTitle = try XCTUnwrap(
            controller.view(withIdentifier: "settings.firstRun.title") as? NSTextField
        )
        XCTAssertEqual(firstRunTitle.stringValue, "UsageInk 如何处理数据")
        XCTAssertEqual(firstRunTitle.accessibilityIdentifier(), "settings.firstRun.title")
        XCTAssertFalse(firstRunTitle.accessibilityLabel()?.isEmpty ?? true)
        let firstRunSummary = try XCTUnwrap(
            controller.view(withIdentifier: "settings.firstRun.summary") as? NSTextField
        )
        XCTAssertEqual(firstRunSummary.accessibilityIdentifier(), "settings.firstRun.summary")
        XCTAssertFalse(firstRunSummary.accessibilityLabel()?.isEmpty ?? true)
        let windowContent = try XCTUnwrap(controller.hostedWindow?.contentView)
        XCTAssertEqual(Self.count(identifier: "settings.firstRun.title", in: windowContent), 1)
        XCTAssertEqual(Self.count(identifier: "section.settings.title", in: windowContent), 1)
        XCTAssertEqual(
            (controller.view(withIdentifier: "section.settings.title") as? NSTextField)?.stringValue,
            "运行时与本地状态"
        )
        for identifier in [
            "settings.firstRun.localRead",
            "settings.firstRun.localStorage",
            "settings.firstRun.publicOutput",
        ] {
            XCTAssertNotNil(controller.view(withIdentifier: identifier))
        }
        XCTAssertTrue(controller.view(withIdentifier: "settings.firstRun.blocks") is NativeGroupedSurface)
        XCTAssertTrue(controller.view(withIdentifier: "settings.firstRun.disclosure") is NativeGroupedSurface)
        let disclosure = try XCTUnwrap(
            controller.view(withIdentifier: "settings.firstRunDisclosure") as? NSTextView
        )
        XCTAssertEqual(disclosure.string, FirstRunDisclosure.bilingualText)
        XCTAssertFalse(disclosure.isEditable)
        XCTAssertFalse(
            try XCTUnwrap(
                controller.view(withIdentifier: "settings.firstRunDisclosure.scroll") as? NSScrollView
            ).isHidden
        )
        let continueButton = try XCTUnwrap(
            controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton
        )
        XCTAssertEqual(continueButton.title, "继续：查找 EPD-nRF5")
        continueButton.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertTrue(firstWindow.isVisible)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])
    }

    func testUnboundPrimaryActionShowsScanCandidatesAndBindsTheSelectedDisplay() throws {
        let candidate = BindCandidate(
            identifier: UUID(uuidString: "12345678-1234-1234-1234-123456789ABC")!,
            advertisedName: "Desk Ink",
            rssi: -47
        )
        var snapshot = Self.unknownSnapshot
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidate]
        let controller = MainWindowController(snapshot: snapshot)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        let primary = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.primary") as? NSButton
        )
        XCTAssertEqual(primary.title, "Find and Bind Display")
        primary.performClick(nil)

        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.scan.status") as? NSTextField)?.stringValue,
            "请选择要绑定的显示器。"
        )
        let button = try XCTUnwrap(
            controller.view(
                withIdentifier: "display.candidate.9abc"
            ) as? NSButton
        )
        XCTAssertTrue(button.title.contains("Desk Ink"))
        button.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .bindDisplay(candidate.identifier)])
    }

    func testPrimaryActionReflectsConnectionAndUnavailableStates() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .connecting
        let controller = MainWindowController(snapshot: snapshot)
        let primary = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.primary") as? NSButton
        )
        XCTAssertEqual(primary.title, "查看连接状态")
        primary.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .display)

        controller.selectSection(.overview)
        snapshot.bleLink = .unreachable
        controller.apply(snapshot)
        XCTAssertEqual(primary.title, "Display Diagnostics")
        primary.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .diagnostics)
    }

    func testDiagnosticsPageReceivesHiddenSnapshotsAndSubmitsTypedRuntimeIntent() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.displayDiagnostics = .intro(.unavailable(.notReady))
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        XCTAssertEqual(controller.selectedSection, .overview)
        snapshot.displayDiagnostics = .intro(.ready(sessionGeneration: 41))
        controller.apply(snapshot)
        XCTAssertEqual(controller.selectedSection, .overview)

        controller.showDisplayDiagnostics()

        XCTAssertEqual(controller.selectedSection, .diagnostics)
        XCTAssertNotNil(controller.view(withIdentifier: "diagnostics.card.scope"))
        XCTAssertNil(controller.view(withIdentifier: "section.message.diagnostics"))
        let primary = try XCTUnwrap(
            controller.view(withIdentifier: "diagnostics.action.primary") as? NSButton
        )
        XCTAssertTrue(primary.isEnabled, "hidden snapshots must be applied before navigation")
        XCTAssertEqual(primary.accessibilityIdentifier(), "diagnostics.action.primary")
        XCTAssertFalse(primary.accessibilityHelp()?.isEmpty ?? true)

        primary.performClick(nil)

        XCTAssertEqual(box.commands, [.displayDiagnostics(.start)])
    }

    func testAboutUsesTheMainWindowPageAndDisclosureFocusesInsideThatPage() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        defer { window.orderOut(nil) }
        controller.showWindow(nil)

        controller.showAbout()

        XCTAssertEqual(controller.selectedSection, .about)
        XCTAssertTrue(controller.hostedWindow === window)
        XCTAssertNotNil(controller.view(withIdentifier: "about.card.product"))
        XCTAssertNil(controller.view(withIdentifier: "section.message.about"))
        let action = try XCTUnwrap(
            controller.view(withIdentifier: "about.action.disclosure") as? NSButton
        )
        let disclosure = try XCTUnwrap(
            controller.view(withIdentifier: "about.disclosure.privacy") as? NSTextField
        )
        XCTAssertEqual(action.accessibilityIdentifier(), "about.action.disclosure")

        action.performClick(nil)

        XCTAssertEqual(controller.selectedSection, .about)
        XCTAssertTrue(
            window.firstResponder === disclosure
                || disclosure.currentEditor() === window.firstResponder
                || disclosure.isAccessibilityFocused()
        )
    }

    func testRegularDisplayReadyStateShowsTrustedFactsPreviewAndLegalActions() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.panelTrust = .assumed
        snapshot.hasReadyWakeupConfiguration = true
        snapshot.wakeupConfiguration = ReadyWakeupConfiguration(
            pin: WakeupPin.disabled,
            sessionGeneration: 9,
            configDigest: Data([0x01, 0x02])
        )
        snapshot.boundDisplayName = "Desk Ink"
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.display)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        XCTAssertEqual(
            (controller.view(withIdentifier: "display.headline") as? NSTextField)?.stringValue,
            "已绑定 · Ready"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.fact.device") as? NSTextField)?.stringValue,
            "EPD-nRF5 · 4.2 英寸 · 400×300 · UC8176 BWR"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.fact.boundName") as? NSTextField)?.stringValue,
            "Bound Display: Desk Ink"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.fact.panelTrust") as? NSTextField)?.stringValue,
            "Panel Trust assumed"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.epd.preview") as? NSImageView)?.image?.size,
            NSSize(width: 400, height: 300)
        )
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.notice.ramOnly")).isHidden)
        let refresh = try XCTUnwrap(controller.view(withIdentifier: "display.action.primary") as? NSButton)
        XCTAssertEqual(refresh.title, "Refresh Now")
        XCTAssertTrue(refresh.isEnabled)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.unbind")).isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.wakeup")).isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.diagnostics")).isHidden)
        for (identifier, label) in [
            ("display.action.primary", "Refresh Now"),
            ("display.action.unbind", "Unbind…"),
            ("display.action.wakeup", "配置唤醒引脚…"),
            ("display.action.diagnostics", "显示器诊断"),
            ("display.epd.preview", EPDPreviewRenderer.accessibilityLabel(for: snapshot.previewInput!)),
        ] {
            let control = try XCTUnwrap(controller.view(withIdentifier: identifier) as? NSView)
            XCTAssertEqual(control.accessibilityIdentifier(), identifier)
            XCTAssertEqual(control.accessibilityLabel(), label)
        }

        refresh.performClick(nil)
        XCTAssertEqual(box.commands, [.refreshNow])

        snapshot.lastBLEClassification = .bluetoothUnauthorized
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.headline") as? NSTextField)?.stringValue,
            "已绑定 · Ready"
        )
        XCTAssertEqual(refresh.title, "Refresh Now")
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.wakeup")).isHidden)
    }

    func testRegularDisplayMissingPreviewStartsWithAccurateAccessibilityLabel() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        controller.selectSection(.display)
        let preview = try XCTUnwrap(
            controller.view(withIdentifier: "display.epd.preview") as? NSImageView
        )
        XCTAssertNil(preview.image)
        XCTAssertEqual(preview.accessibilityLabel(), "预览不可用")
    }

    func testRegularDisplayScanningAndFailureStatesExposeOnlyLegalActions() throws {
        let candidate = BindCandidate(
            identifier: UUID(uuidString: "12345678-1234-1234-1234-123456789ABC")!,
            advertisedName: "Desk Ink",
            rssi: -47
        )
        var snapshot = Self.unknownSnapshot
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidate]
        let prompt = ScriptedMainWindowPrompt()
        let controller = MainWindowController(snapshot: snapshot, confirmations: prompt)
        controller.selectSection(.display)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        let primary = try XCTUnwrap(controller.view(withIdentifier: "display.action.primary") as? NSButton)
        XCTAssertEqual(primary.title, "Find and Bind")
        XCTAssertTrue(primary.isEnabled)
        primary.performClick(nil)
        let candidateButton = try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.9abc") as? NSButton
        )
        XCTAssertEqual(candidateButton.title, "Desk Ink · RSSI -47 · 9ABC")
        XCTAssertFalse(candidateButton.title.contains(candidate.identifier.uuidString))
        candidateButton.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .bindDisplay(candidate.identifier)])

        snapshot.binding = .bound
        snapshot.bleLink = .connecting
        snapshot.bindCandidates = []
        controller.apply(snapshot)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "display.action.unbind")).isHidden)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "display.action.wakeup")).isHidden)
        XCTAssertFalse(primary.isEnabled)

        snapshot.bleLink = .unavailable
        snapshot.lastBLEClassification = .bluetoothUnauthorized
        controller.apply(snapshot)
        var openCount = 0
        controller.openBluetoothSettings = { openCount += 1 }
        XCTAssertEqual(primary.title, "打开系统蓝牙设置")
        primary.performClick(nil)
        XCTAssertEqual(openCount, 1)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.unbind")).isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.diagnostics")).isHidden)
    }

    func testRegularDisplayUnbindAndWakeupUseExistingTwoStepConfirmationCommands() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.hasReadyWakeupConfiguration = true
        snapshot.wakeupConfiguration = ReadyWakeupConfiguration(
            pin: WakeupPin.disabled,
            sessionGeneration: 4,
            configDigest: Data([0xA1])
        )
        let prompt = ScriptedMainWindowPrompt()
        prompt.unbind = true
        prompt.requestedPin = 12
        prompt.confirmWakeup = true
        let controller = MainWindowController(snapshot: snapshot, confirmations: prompt)
        controller.selectSection(.display)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        try XCTUnwrap(controller.view(withIdentifier: "display.action.wakeup") as? NSButton).performClick(nil)
        try XCTUnwrap(controller.view(withIdentifier: "display.action.unbind") as? NSButton).performClick(nil)

        XCTAssertEqual(prompt.requestedCurrentPin, WakeupPin.disabled)
        XCTAssertEqual(prompt.confirmedFrom, WakeupPin.disabled)
        XCTAssertEqual(prompt.confirmedTo, 12)
        XCTAssertEqual(box.commands, [
            .configureWakeupPin(
                WakeupPinWriteRequest(pin: 12, sessionGeneration: 4, configDigest: Data([0xA1]))
            ),
            .unbindDisplay,
        ])
    }

    func testRegularDisplayCancelledAndInvalidDestructiveActionsDoNotSubmitCommands() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.hasReadyWakeupConfiguration = true
        snapshot.wakeupConfiguration = ReadyWakeupConfiguration(
            pin: WakeupPin.disabled,
            sessionGeneration: 4,
            configDigest: Data([0xA1])
        )

        let cancelledUnbind = ScriptedMainWindowPrompt()
        cancelledUnbind.requestedPin = nil
        let cancelledUnbindController = MainWindowController(snapshot: snapshot, confirmations: cancelledUnbind)
        cancelledUnbindController.selectSection(.display)
        let cancelledUnbindCommands = CommandBox()
        cancelledUnbindController.submit = { cancelledUnbindCommands.commands.append($0) }
        try XCTUnwrap(
            cancelledUnbindController.view(withIdentifier: "display.action.unbind") as? NSButton
        ).performClick(nil)
        try XCTUnwrap(
            cancelledUnbindController.view(withIdentifier: "display.action.wakeup") as? NSButton
        ).performClick(nil)
        XCTAssertEqual(cancelledUnbindCommands.commands, [])

        let invalidPin = ScriptedMainWindowPrompt()
        invalidPin.requestedPin = 32
        invalidPin.confirmWakeup = true
        let invalidPinController = MainWindowController(snapshot: snapshot, confirmations: invalidPin)
        invalidPinController.selectSection(.display)
        let invalidPinCommands = CommandBox()
        invalidPinController.submit = { invalidPinCommands.commands.append($0) }
        try XCTUnwrap(
            invalidPinController.view(withIdentifier: "display.action.wakeup") as? NSButton
        ).performClick(nil)
        XCTAssertEqual(invalidPinCommands.commands, [])
        XCTAssertNil(invalidPin.confirmedTo)

        let cancelledConfirmation = ScriptedMainWindowPrompt()
        cancelledConfirmation.requestedPin = 12
        let cancelledConfirmationController = MainWindowController(
            snapshot: snapshot,
            confirmations: cancelledConfirmation
        )
        cancelledConfirmationController.selectSection(.display)
        let cancelledConfirmationCommands = CommandBox()
        cancelledConfirmationController.submit = { cancelledConfirmationCommands.commands.append($0) }
        try XCTUnwrap(
            cancelledConfirmationController.view(withIdentifier: "display.action.wakeup") as? NSButton
        ).performClick(nil)
        XCTAssertEqual(cancelledConfirmationCommands.commands, [])
        XCTAssertEqual(cancelledConfirmation.confirmedFrom, WakeupPin.disabled)
        XCTAssertEqual(cancelledConfirmation.confirmedTo, 12)
    }

    func testRegularDisplayUnbindLocksActionsUntilTheBindingStateAdvances() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.hasReadyWakeupConfiguration = true
        snapshot.wakeupConfiguration = ReadyWakeupConfiguration(
            pin: WakeupPin.disabled,
            sessionGeneration: 4,
            configDigest: Data([0xA1])
        )
        let prompt = ScriptedMainWindowPrompt()
        prompt.unbind = true
        prompt.requestedPin = 12
        prompt.confirmWakeup = true
        let controller = MainWindowController(snapshot: snapshot, confirmations: prompt)
        controller.selectSection(.display)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        let unbind = try XCTUnwrap(controller.view(withIdentifier: "display.action.unbind") as? NSButton)
        let wakeup = try XCTUnwrap(controller.view(withIdentifier: "display.action.wakeup") as? NSButton)
        let primary = try XCTUnwrap(controller.view(withIdentifier: "display.action.primary") as? NSButton)
        unbind.performClick(nil)
        wakeup.performClick(nil)

        XCTAssertEqual(box.commands, [.unbindDisplay])
        XCTAssertFalse(unbind.isEnabled)
        XCTAssertFalse(wakeup.isEnabled)
        XCTAssertFalse(primary.isEnabled)

        snapshot.previewInput = DisplayFrameFixtures.input(
            composedAt: Date(timeIntervalSince1970: 1)
        )
        controller.apply(snapshot)
        XCTAssertFalse(unbind.isEnabled)
        XCTAssertFalse(wakeup.isEnabled)
        XCTAssertFalse(primary.isEnabled)

        snapshot.binding = .unbound
        snapshot.bleLink = .unbound
        controller.apply(snapshot)
        XCTAssertTrue(try XCTUnwrap(
            controller.view(withIdentifier: "display.action.primary") as? NSButton
        ).isEnabled)
    }

    func testRegularDisplayTracksEachFirmwareIncompatibleBindingAttempt() throws {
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
        var snapshot = Self.unknownSnapshot
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidateA, candidateB]
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.display)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        let buttonA = try XCTUnwrap(controller.view(withIdentifier: "display.candidate.0001") as? NSButton)
        buttonA.performClick(nil)

        snapshot.bleLink = .discovering
        controller.apply(snapshot)
        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = .firmwareIncompatible
        controller.apply(snapshot)
        XCTAssertFalse(try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0001") as? NSButton
        ).isEnabled)
        var retryButtonB = try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        )
        XCTAssertTrue(retryButtonB.isEnabled)

        retryButtonB.performClick(nil)
        // A stale terminal snapshot from the previous attempt must not
        // unlock or attribute firmware incompatibility to B.
        controller.apply(snapshot)
        XCTAssertEqual(box.commands, [.bindDisplay(candidateA.identifier), .bindDisplay(candidateB.identifier)])
        XCTAssertFalse(try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        ).isEnabled)

        snapshot.bleLink = .discovering
        controller.apply(snapshot)
        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = .connectFailed
        controller.apply(snapshot)
        XCTAssertTrue(try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        ).isEnabled)

        retryButtonB = try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        )
        retryButtonB.performClick(nil)
        snapshot.bleLink = .discovering
        controller.apply(snapshot)
        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = .firmwareIncompatible
        controller.apply(snapshot)
        XCTAssertFalse(try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0001") as? NSButton
        ).isEnabled)
        XCTAssertFalse(try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        ).isEnabled)
    }

    func testRegularDisplayCandidateLockIgnoresUnrelatedUnboundSnapshots() throws {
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
        var snapshot = Self.unknownSnapshot
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidateA, candidateB]
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.display)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        try XCTUnwrap(controller.view(withIdentifier: "display.candidate.0001") as? NSButton)
            .performClick(nil)
        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = nil
        controller.apply(snapshot)

        let candidateBButton = try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        )
        XCTAssertFalse(candidateBButton.isEnabled)
        candidateBButton.performClick(nil)
        XCTAssertEqual(box.commands, [.bindDisplay(candidateA.identifier)])
    }

    func testRegularDisplayImmediateUnavailableFailureAcknowledgesCandidateAttempt() throws {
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
        var snapshot = Self.unknownSnapshot
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidateA, candidateB]
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.display)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        try XCTUnwrap(controller.view(withIdentifier: "display.candidate.0001") as? NSButton)
            .performClick(nil)
        controller.apply(snapshot) // same stale scanning snapshot remains locked
        XCTAssertFalse(try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        ).isEnabled)

        snapshot.bleLink = .unavailable
        snapshot.lastBLEClassification = .bluetoothUnauthorized
        controller.apply(snapshot)
        let retry = try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.0002") as? NSButton
        )
        XCTAssertTrue(retry.isEnabled)
        retry.performClick(nil)
        XCTAssertEqual(box.commands, [.bindDisplay(candidateA.identifier), .bindDisplay(candidateB.identifier)])
    }

    func testRegularDisplayCandidateListScrollsAndTruncatesLongNamesAtMinimumWindow() throws {
        let longName = String(repeating: "墨", count: 64)
        let candidates = (1...12).map { index in
            BindCandidate(
                identifier: UUID(uuidString: String(format: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEE%04X", index))!,
                advertisedName: index == 1 ? longName : "EPD \(index)",
                rssi: -40 - index
            )
        }
        var snapshot = Self.unknownSnapshot
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = candidates
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.display)
        let window = try XCTUnwrap(controller.hostedWindow)
        window.setContentSize(window.contentMinSize)
        window.contentView?.layoutSubtreeIfNeeded()

        let scroll = try XCTUnwrap(controller.view(withIdentifier: "display.scroll") as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let button = try XCTUnwrap(controller.view(withIdentifier: "display.candidate.0001") as? NSButton)
        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertGreaterThan(document.bounds.height, scroll.contentView.bounds.height)
        XCTAssertTrue(button.title.contains("…"))
        XCTAssertFalse(button.title.contains(longName))
        XCTAssertEqual(button.toolTip, "\(longName) · RSSI -41 · 0001")
        XCTAssertEqual(button.frame.width, 480, accuracy: 0.001)
    }

    func testRegularDisplayRefreshRecoveryAndFirmwareIncompatibleStatesDisableConflicts() throws {
        let candidate = BindCandidate(
            identifier: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEE119D")!,
            advertisedName: "Old EPD",
            rssi: -72
        )
        var snapshot = Self.unknownSnapshot
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidate]
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.display)
        let candidateButton = try XCTUnwrap(
            controller.view(withIdentifier: "display.candidate.119d") as? NSButton
        )
        candidateButton.performClick(nil)
        snapshot.bleLink = .discovering
        controller.apply(snapshot)
        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = .firmwareIncompatible
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.headline") as? NSTextField)?.stringValue,
            "显示器固件不兼容"
        )
        XCTAssertFalse(
            try XCTUnwrap(
                controller.view(withIdentifier: "display.candidate.119d")
                    as? NSButton
            ).isEnabled
        )

        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.bindCandidates = []
        snapshot.lastBLEClassification = nil
        snapshot.isRefreshActive = true
        snapshot.hasReadyWakeupConfiguration = true
        snapshot.wakeupConfiguration = ReadyWakeupConfiguration(
            pin: 12,
            sessionGeneration: 1,
            configDigest: Data([0x01])
        )
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.headline") as? NSTextField)?.stringValue,
            "正在刷新"
        )
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.primary") as? NSButton).isEnabled)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "display.action.unbind")).isHidden)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "display.action.wakeup")).isHidden)

        snapshot.bleLink = .disconnected
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.headline") as? NSTextField)?.stringValue,
            "正在重连"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.scan.status") as? NSTextField)?.stringValue,
            "正在重新连接 Bound Display…"
        )
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.unbind")).isHidden)

        snapshot.isRefreshActive = false
        snapshot.bleLink = .unreachable
        snapshot.lastBLEClassification = .retryExhausted
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.headline") as? NSTextField)?.stringValue,
            "显示器不可用"
        )
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "display.action.diagnostics")).isHidden)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "display.action.wakeup")).isHidden)
    }

    func testReadyRefreshTrustAndDisconnectStatesDriveHonestPrimaryActions() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.panelTrust = .invalid
        let controller = MainWindowController(snapshot: snapshot)
        let primary = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.primary") as? NSButton
        )
        assertCard(controller, identifier: "overview.card.display", text: "待刷新", color: .systemOrange)
        XCTAssertEqual(primary.title, "Refresh Now")

        snapshot.isRefreshActive = true
        controller.apply(snapshot)
        assertCard(controller, identifier: "overview.card.display", text: "正在刷新", color: .systemBlue)
        XCTAssertEqual(primary.title, "正在刷新")
        XCTAssertFalse(primary.isEnabled)

        snapshot.isRefreshActive = false
        snapshot.panelTrust = .assumed
        controller.apply(snapshot)
        assertCard(controller, identifier: "overview.card.display", text: "Ready", color: .systemGreen)

        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        snapshot.bleLink = .disconnected
        snapshot.panelTrust = .invalid
        controller.apply(snapshot)
        XCTAssertEqual(primary.title, "继续重连")
        primary.performClick(nil)
        XCTAssertEqual(box.commands, [.refreshNow])
    }

    func testFailuresRouteToNonDestructiveSectionsAndBLEClassificationIsProminent() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .unreachable
        snapshot.lastBLEClassification = .connectFailed
        let controller = MainWindowController(snapshot: snapshot)
        assertCard(controller, identifier: "overview.card.display", text: "显示器连接失败", color: .systemRed)
        controller.selectSection(.display)
        XCTAssertEqual(
            (controller.view(withIdentifier: "display.scan.status") as? NSTextField)?.stringValue,
            "显示器连接失败"
        )

        controller.selectSection(.overview)
        snapshot.lastBLEClassification = nil
        snapshot.account.failure = "authRequired"
        controller.apply(snapshot)
        let primary = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.primary") as? NSButton
        )
        XCTAssertEqual(primary.title, "查看数据来源")
        primary.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .sources)

        controller.selectSection(.overview)
        snapshot.account.failure = nil
        snapshot.storageClassification = .stateWriteFailed
        controller.apply(snapshot)
        XCTAssertEqual(primary.title, "查看存储设置")
        primary.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .settings)
    }

    func testUnboundSourceFailureStillPrioritizesFindAndBind() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.account.failure = "authRequired"
        snapshot.localActivity.failure = "sourceUnreadable"
        let controller = MainWindowController(snapshot: snapshot)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        let primary = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.primary") as? NSButton
        )

        XCTAssertEqual(primary.title, "Find and Bind Display")
        primary.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])
    }

    func testBluetoothFailureOffersSettingsWithoutOpeningItDuringRendering() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .unavailable
        snapshot.lastBLEClassification = .bluetoothUnauthorized
        let controller = MainWindowController(snapshot: snapshot)
        var openCount = 0
        controller.openBluetoothSettings = { openCount += 1 }
        let primary = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.primary") as? NSButton
        )

        XCTAssertEqual(primary.title, "打开蓝牙设置")
        XCTAssertTrue(primary.isEnabled)
        XCTAssertEqual(openCount, 0)
        primary.performClick(nil)
        XCTAssertEqual(openCount, 1)
    }

    func testFreshFailuresNeverRenderAsHealthySources() {
        var snapshot = Self.unknownSnapshot
        snapshot.account = AccountObservation(
            availability: .fresh,
            failure: "rateLimitUnavailable",
            planType: nil,
            windows: []
        )
        snapshot.localActivity = LocalActivityObservation(
            availability: .fresh,
            failure: "sourceUnreadable",
            todayTokens: 100,
            weekTokens: 200,
            cacheHitRate: nil,
            tps: nil,
            coverageComplete: false
        )
        let controller = MainWindowController(snapshot: snapshot)

        assertCard(controller, identifier: "overview.card.account", text: "限额暂不可用", color: .systemRed)
        assertCard(controller, identifier: "overview.card.activity", text: "本机来源不可读", color: .systemRed)
    }

    func testPreviewUsesComposerPlanesForRedThresholdAndEveryDisplayStyle() throws {
        var preferences = DisplayPreferences.default
        preferences.redAccent = .threshold
        preferences.redThreshold = 80
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: preferences)
        let controller = MainWindowController(snapshot: snapshot)
        let preview = try XCTUnwrap(
            controller.view(withIdentifier: "overview.epd.preview") as? NSImageView
        )
        let quotaImage = try XCTUnwrap(preview.image)
        XCTAssertEqual(quotaImage.size, NSSize(width: 400, height: 300))
        XCTAssertGreaterThan(try inkPixelCount(in: quotaImage, color: .red), 0)
        let quotaData = try XCTUnwrap(quotaImage.tiffRepresentation)

        preferences.displayStyle = .balanced
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: preferences)
        controller.apply(snapshot)
        let balancedData = try XCTUnwrap(preview.image?.tiffRepresentation)
        XCTAssertNotEqual(balancedData, quotaData)

        preferences.displayStyle = .activityFocus
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: preferences)
        controller.apply(snapshot)
        let activityData = try XCTUnwrap(preview.image?.tiffRepresentation)
        XCTAssertNotEqual(activityData, quotaData)
        XCTAssertNotEqual(activityData, balancedData)
        XCTAssertNil(controller.view(withIdentifier: "overview.epd.quota.value"))
    }

    func testMinimumWindowKeepsPreviewInsideOverviewAndTitlesAreSectionScoped() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        window.setContentSize(window.contentMinSize)
        window.contentView?.layoutSubtreeIfNeeded()
        let preview = try XCTUnwrap(controller.view(withIdentifier: "overview.epd"))
        let overview = try XCTUnwrap(controller.view(withIdentifier: "section.overview"))
        XCTAssertLessThanOrEqual(preview.frame.maxX, overview.bounds.maxX)
        XCTAssertLessThanOrEqual(preview.frame.maxY, overview.bounds.maxY)
        XCTAssertEqual(preview.frame.width / preview.frame.height, 4.0 / 3.0, accuracy: 0.001)
        XCTAssertNil(controller.view(withIdentifier: "section.title"))

        for section in MainWindowSection.allCases {
            controller.selectSection(section)
            let identifier = "section.\(section.rawValue).title"
            let expectedTitle: String
            switch section {
            case .about: expectedTitle = "UsageInk"
            case .sources: expectedTitle = "账户与本机活动"
            case .settings: expectedTitle = "运行时与本地状态"
            default: expectedTitle = section.title
            }
            XCTAssertEqual((controller.view(withIdentifier: identifier) as? NSTextField)?.stringValue, expectedTitle)
        }
    }

    func testStatusCardsResolveDynamicColorInDarkAppearance() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        let health = try XCTUnwrap(controller.view(withIdentifier: "overview.health") as? NativeGroupedSurface)
        let body = try XCTUnwrap(controller.view(withIdentifier: "overview.health.body"))
        window.appearance = NSAppearance(named: .aqua)
        health.viewDidChangeEffectiveAppearance()
        health.layoutSubtreeIfNeeded()
        let aquaBackground = try XCTUnwrap(body.layer?.backgroundColor)
        window.appearance = NSAppearance(named: .darkAqua)
        health.viewDidChangeEffectiveAppearance()
        health.layoutSubtreeIfNeeded()
        let darkBackground = try XCTUnwrap(body.layer?.backgroundColor)
        XCTAssertNotEqual(aquaBackground, darkBackground)
        XCTAssertEqual(window.backgroundColor, .windowBackgroundColor)
    }

    func testOverviewAndOnboardingInfoLayersUseGroupedInsetSurfaces() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let health = try XCTUnwrap(controller.view(withIdentifier: "overview.health") as? NativeGroupedSurface)
        XCTAssertEqual(health.accessibilityIdentifier(), "overview.health")
        XCTAssertEqual(health.accessibilityRole(), .group)
        XCTAssertNotNil(controller.view(withIdentifier: "overview.health.body"))
        XCTAssertFalse(controller.view(withIdentifier: "overview.epd") is NativeGroupedSurface)
        for identifier in ["overview.card.account", "overview.card.activity", "overview.card.display"] {
            let row = try XCTUnwrap(controller.view(withIdentifier: identifier), identifier)
            XCTAssertFalse(row is NativeGroupedSurface, identifier)
            XCTAssertTrue(Self.enclosingGroupedSurface(from: row) === health, identifier)
            XCTAssertNotNil(controller.view(withIdentifier: "\(identifier).status"), identifier)
            XCTAssertNotNil(controller.view(withIdentifier: "\(identifier).icon"), identifier)
        }
        XCTAssertFalse(Self.ancestryContainsGlass(from: health))
        XCTAssertFalse(Self.ancestryContainsGlass(from: try XCTUnwrap(controller.view(withIdentifier: "overview.epd"))))

        controller.selectSection(.settings)
        XCTAssertTrue(controller.view(withIdentifier: "settings.firstRun.blocks") is NativeGroupedSurface)
        XCTAssertTrue(controller.view(withIdentifier: "settings.firstRun.disclosure") is NativeGroupedSurface)
        let scroll = try XCTUnwrap(
            controller.view(withIdentifier: "settings.firstRunDisclosure.scroll") as? NSScrollView
        )
        XCTAssertEqual(scroll.borderType, .noBorder)
        XCTAssertFalse(scroll.drawsBackground)
        XCTAssertNotNil(Self.enclosingGroupedSurface(from: scroll))

        controller.selectSection(.display)
        XCTAssertTrue(controller.view(withIdentifier: "onboarding.bind.devices") is NativeGroupedSurface)
        XCTAssertTrue(controller.view(withIdentifier: "onboarding.bind.candidates") is NSStackView)

        controller.selectSection(.contentStyle)
        XCTAssertTrue(controller.view(withIdentifier: "onboarding.style.cards") is NativeGroupedSurface)
        XCTAssertTrue(controller.view(withIdentifier: "onboarding.result.summary") is NativeGroupedSurface)
        XCTAssertTrue(controller.view(withIdentifier: "onboarding.result.failure.summary") is NativeGroupedSurface)
        for identifier in [
            "onboarding.style.balanced",
            "onboarding.style.quotaFocus",
            "onboarding.style.activityFocus",
        ] {
            let button = try XCTUnwrap(controller.view(withIdentifier: identifier) as? NSButton, identifier)
            XCTAssertNotNil(Self.enclosingGroupedSurface(from: button), identifier)
        }
    }

    func testSidebarNavigationReusesTheMainWindowAndChangesSections() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        XCTAssertEqual(controller.selectedSection, .overview)
        let firstWindow = try XCTUnwrap(controller.hostedWindow)

        let displayButton = try XCTUnwrap(
            controller.view(withIdentifier: "sidebar.display") as? NSButton
        )
        displayButton.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertEqual(
            (controller.view(withIdentifier: "section.display.title") as? NSTextField)?.stringValue,
            "显示器"
        )
        XCTAssertTrue(controller.hostedWindow === firstWindow)

        let overviewButton = try XCTUnwrap(
            controller.view(withIdentifier: "sidebar.overview") as? NSButton
        )
        overviewButton.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .overview)
        XCTAssertEqual((controller.view(withIdentifier: "section.overview.title") as? NSTextField)?.stringValue, "概览")
        XCTAssertTrue(controller.hostedWindow?.firstResponder === overviewButton)
        XCTAssertEqual(overviewButton.state, .on)
        XCTAssertTrue(overviewButton.isAccessibilitySelected())
        XCTAssertEqual(displayButton.state, .off)
        XCTAssertFalse(displayButton.isAccessibilitySelected())
    }

    func testAccessibilityIdentifiersAndDynamicEPDLabelExposeHonestContent() throws {
        var preferences = DisplayPreferences.default
        preferences.title = "Patrick 的完整 UsageInk 标题"
        let account = AccountObservation(
            availability: .fresh,
            failure: nil,
            planType: "Plus",
            windows: [
                UsageWindowObservation(slot: .primary, usedPercent: 42, windowDurationMins: 300, resetsAt: nil),
            ]
        )
        let local = LocalActivityObservation(
            availability: .fresh,
            failure: nil,
            todayTokens: 48_600,
            weekTokens: 281_000,
            cacheHitRate: nil,
            tps: nil,
            coverageComplete: true
        )
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.panelTrust = .assumed
        snapshot.previewInput = DisplayFrameFixtures.input(
            preferences: preferences,
            account: account,
            local: local
        )
        let controller = MainWindowController(snapshot: snapshot)
        let preview = try XCTUnwrap(
            controller.view(withIdentifier: "overview.epd.preview") as? NSImageView
        )
        let label = try XCTUnwrap(preview.accessibilityLabel())
        XCTAssertTrue(label.contains(preferences.title))
        XCTAssertTrue(label.contains("58% left"))
        XCTAssertTrue(label.contains("48.6K"))
        XCTAssertTrue(label.contains("281K"))
        XCTAssertTrue(label.contains("Display connected"))

        let diagnostics = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.diagnostics") as? NSButton
        )
        let sources = try XCTUnwrap(
            controller.view(withIdentifier: "overview.action.sources") as? NSButton
        )
        XCTAssertEqual(diagnostics.accessibilityIdentifier(), "overview.action.diagnostics")
        XCTAssertEqual(sources.accessibilityIdentifier(), "overview.action.sources")
    }

    func testEPDAccessibilityLabelOmitsDisabledModulesAndUsesStructuralTitleFallback() throws {
        var preferences = DisplayPreferences.default
        preferences.title = "隐藏的原始标题"
        preferences.language = .english
        preferences.modules.title = false
        preferences.modules.plan = false
        preferences.modules.quota = false
        preferences.modules.today = false
        preferences.modules.weekTokens = false
        preferences.modules.cache = true
        preferences.modules.updated = false
        preferences.modules.status = false
        var snapshot = Self.unknownSnapshot
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: preferences)
        let controller = MainWindowController(snapshot: snapshot)
        let preview = try XCTUnwrap(
            controller.view(withIdentifier: "overview.epd.preview") as? NSImageView
        )

        let label = try XCTUnwrap(preview.accessibilityLabel())
        XCTAssertTrue(label.contains("USAGE"))
        XCTAssertTrue(label.contains("Cache hit rate 26%"))
        XCTAssertFalse(label.contains(preferences.title))
        XCTAssertFalse(label.contains("Plus"))
        XCTAssertFalse(label.contains("58% left"))
        XCTAssertFalse(label.contains("48.6K"))
        XCTAssertFalse(label.contains("281K"))
        XCTAssertFalse(label.contains("Updated"))
        XCTAssertFalse(label.contains("Display connected"))
    }

    func testSidebarContainsTheExactHighFidelityItemsInOrder() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let sidebar = try XCTUnwrap(controller.view(withIdentifier: "main.sidebar") as? NSStackView)
        let titles = sidebar.arrangedSubviews.compactMap { $0 as? NSButton }.map(\.title)
        XCTAssertEqual(titles, [
            "概览", "显示器", "内容与样式", "数据来源", "设置", "显示器诊断", "关于",
        ])
    }

    func testMainWindowUsesSplitViewUnifiedToolbarAndNativeSearchItem() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        XCTAssertEqual(window.contentMinSize, NSSize(width: 1080, height: 820))
        XCTAssertGreaterThanOrEqual(window.minSize.width, 1080)
        XCTAssertGreaterThanOrEqual(window.minSize.height, 820)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, NSSize(width: 1168, height: 820))
        XCTAssertEqual(window.toolbarStyle, .unified)
        let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
        XCTAssertEqual(split.splitViewItems.count, 2)
        XCTAssertEqual(split.splitViewItems[0].behavior, .sidebar)
        XCTAssertEqual(split.splitViewItems[1].behavior, .default)
        XCTAssertEqual(split.splitViewItems[0].minimumThickness, 180)
        XCTAssertEqual(split.splitViewItems[0].maximumThickness, 280)
        let surface = try XCTUnwrap(controller.view(withIdentifier: "main.sidebar.surface"))
        if #available(macOS 26.0, *) {
            XCTAssertFalse(surface is NSVisualEffectView)
        } else {
            let effect = try XCTUnwrap(surface as? NSVisualEffectView)
            XCTAssertEqual(effect.material, .sidebar)
            XCTAssertEqual(effect.blendingMode, .behindWindow)
        }
        let searchItem = try XCTUnwrap(
            window.toolbar?.items.first { $0.itemIdentifier.rawValue == "main.search" } as? NSSearchToolbarItem
        )
        XCTAssertEqual(searchItem.searchField.identifier?.rawValue, "main.search")
        XCTAssertEqual(
            (controller.view(withIdentifier: "main.search") as? NSSearchField)?.identifier?.rawValue,
            "main.search"
        )
        XCTAssertNotNil(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "main.refresh" })
        XCTAssertFalse(Self.ancestryContainsGlass(from: try XCTUnwrap(controller.view(withIdentifier: "overview.epd"))))
        XCTAssertFalse(Self.ancestryContainsGlass(from: try XCTUnwrap(controller.view(withIdentifier: "section.overview"))))
    }

    func testSidebarSurfaceDoesNotCoverSplitViewGlassOnMacOS26() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let surface = try XCTUnwrap(controller.view(withIdentifier: "main.sidebar.surface"))
        if #available(macOS 26.0, *) {
            XCTAssertFalse(surface is NSVisualEffectView)
        } else {
            let effect = try XCTUnwrap(surface as? NSVisualEffectView)
            XCTAssertEqual(effect.material, .sidebar)
        }
    }

    func testSidebarSelectionUsesNativeStateAndStretchesWithSidebarWidth() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        layoutMainWindow(window, width: 1168)
        let sidebar = try XCTUnwrap(controller.view(withIdentifier: "main.sidebar") as? NSStackView)
        let overview = try XCTUnwrap(controller.view(withIdentifier: "sidebar.overview") as? NSButton)
        let display = try XCTUnwrap(controller.view(withIdentifier: "sidebar.display") as? NSButton)
        XCTAssertEqual(overview.bezelStyle, .recessed)
        XCTAssertTrue(overview.isBordered)
        XCTAssertFalse(display.isBordered)
        XCTAssertEqual(overview.state, .on)
        XCTAssertTrue(overview.isAccessibilitySelected())
        XCTAssertEqual(display.state, .off)
        XCTAssertFalse(display.isAccessibilitySelected())
        XCTAssertEqual(overview.frame.width, sidebar.bounds.width, accuracy: 1)
        XCTAssertGreaterThan(overview.frame.width, 160)
        XCTAssertEqual(overview.frame.height, 28, accuracy: 1)
        XCTAssertEqual(display.frame.height, 28, accuracy: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        overview.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(overview.state, .on)
        XCTAssertTrue(overview.isAccessibilitySelected())
        display.performClick(nil)
        XCTAssertEqual(display.state, .on)
        XCTAssertTrue(display.isBordered)
        XCTAssertTrue(display.isAccessibilitySelected())
        XCTAssertEqual(overview.state, .off)
        XCTAssertFalse(overview.isBordered)
        XCTAssertFalse(overview.isAccessibilitySelected())
    }

    func testProgrammaticSelectSectionDoesNotStealFirstResponder() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        let search = try XCTUnwrap(controller.view(withIdentifier: "main.search") as? NSSearchField)
        XCTAssertTrue(window.makeFirstResponder(search))
        let before = window.firstResponder
        controller.selectSection(.display)
        XCTAssertTrue(window.firstResponder === before)
        XCTAssertEqual(controller.selectedSection, .display)
        let display = try XCTUnwrap(controller.view(withIdentifier: "sidebar.display") as? NSButton)
        XCTAssertEqual(display.state, .on)
        XCTAssertTrue(display.isAccessibilitySelected())
        display.performClick(nil)
        XCTAssertTrue(window.firstResponder === display)
    }

    func testOverviewFirstRunAndOnboardingColumnsCapAt720At1440() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let paneWidthAt1440: CGFloat = 1_440 - 220

        controller.selectSection(.overview)
        let overview = try XCTUnwrap(controller.view(withIdentifier: "section.overview"))
        layoutReadingHost(overview, width: paneWidthAt1440)
        let health = try XCTUnwrap(controller.view(withIdentifier: "overview.health"))
        assertReadingColumn(health, in: overview, expectedWidth: 720)

        controller.selectSection(.settings)
        let settings = try XCTUnwrap(controller.view(withIdentifier: "section.settings"))
        layoutReadingHost(settings, width: paneWidthAt1440)
        let firstRun = try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun"))
        assertReadingColumn(firstRun, in: settings, expectedWidth: 720)

        controller.selectSection(.display)
        let display = try XCTUnwrap(controller.view(withIdentifier: "section.display"))
        layoutReadingHost(display, width: paneWidthAt1440)
        let bind = try XCTUnwrap(controller.view(withIdentifier: "display.onboarding"))
        assertReadingColumn(bind, in: display, expectedWidth: 720)

        controller.selectSection(.contentStyle)
        let contentStyle = try XCTUnwrap(controller.view(withIdentifier: "section.contentStyle"))
        layoutReadingHost(contentStyle, width: paneWidthAt1440)
        let onboarding = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.onboarding"))
        let result = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.result"))
        assertReadingColumn(onboarding, in: contentStyle, expectedWidth: 720)
        assertReadingColumn(result, in: contentStyle, expectedWidth: 720)

        layoutReadingHost(overview, width: 1_080 - 220)
        controller.selectSection(.overview)
        layoutReadingHost(overview, width: 1_080 - 220)
        let compactHealth = try XCTUnwrap(controller.view(withIdentifier: "overview.health"))
        let compactFrame = compactHealth.convert(compactHealth.bounds, to: overview)
        XCTAssertLessThanOrEqual(compactFrame.width, 720.5)
        XCTAssertGreaterThanOrEqual(compactFrame.minX, overview.bounds.minX + 28)
        XCTAssertLessThanOrEqual(compactFrame.maxX, overview.bounds.maxX - 28)
        let preview = try XCTUnwrap(controller.view(withIdentifier: "overview.epd"))
        XCTAssertLessThanOrEqual(preview.convert(preview.bounds, to: overview).maxX, overview.bounds.maxX)
    }

    func testToolbarRefreshSubmitsRefreshNowWithoutChangingSection() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        let refresh = try XCTUnwrap(
            controller.hostedWindow?.toolbar?.items.first { $0.itemIdentifier.rawValue == "main.refresh" }
        )
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(refresh.action), to: refresh.target, from: refresh))
        XCTAssertEqual(box.commands, [.refreshNow])
        XCTAssertEqual(controller.selectedSection, .overview)
    }

    func testSidebarSearchFiltersByTitleAndEquivalentTermsWithoutUnloadingOrCommands() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        let sidebar = try XCTUnwrap(controller.view(withIdentifier: "main.sidebar") as? NSStackView)
        try applySearch("firmware", on: controller)
        XCTAssertEqual(visibleSidebarTitles(in: sidebar), ["显示器诊断"])
        try applySearch("固件", on: controller)
        XCTAssertEqual(visibleSidebarTitles(in: sidebar), ["显示器诊断"])
        XCTAssertEqual(sidebar.arrangedSubviews.count, 7)
        XCTAssertNotNil(controller.view(withIdentifier: "sidebar.overview") as? NSButton)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "sidebar.overview")).isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "sidebar.diagnostics")).isHidden)
        try applySearch("Codex Account", on: controller)
        XCTAssertEqual(visibleSidebarTitles(in: sidebar), ["概览", "数据来源"])
        try applySearch("Find and Bind", on: controller)
        XCTAssertEqual(visibleSidebarTitles(in: sidebar), ["显示器"])
        XCTAssertEqual(box.commands, [])
        XCTAssertEqual(controller.selectedSection, .overview)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "main.search.empty")).isHidden)
    }

    func testSidebarSearchZeroMatchShowsEmptyStateAndKeepsNodes() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        let sidebar = try XCTUnwrap(controller.view(withIdentifier: "main.sidebar") as? NSStackView)
        try applySearch("no-such-usageink-page", on: controller)
        XCTAssertEqual(visibleSidebarTitles(in: sidebar), [])
        XCTAssertEqual(sidebar.arrangedSubviews.compactMap { $0 as? NSButton }.map(\.title), [
            "概览", "显示器", "内容与样式", "数据来源", "设置", "显示器诊断", "关于",
        ])
        let empty = try XCTUnwrap(controller.view(withIdentifier: "main.search.empty") as? NSTextField)
        XCTAssertFalse(empty.isHidden)
        XCTAssertEqual(empty.stringValue, "无匹配页面")
        XCTAssertNotNil(controller.view(withIdentifier: "overview.card.account"))
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "section.overview")).isHidden)
        XCTAssertEqual(box.commands, [])
        try applySearch("", on: controller)
        XCTAssertEqual(visibleSidebarTitles(in: sidebar), [
            "概览", "显示器", "内容与样式", "数据来源", "设置", "显示器诊断", "关于",
        ])
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "main.search.empty")).isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "section.overview")).isHidden)
        XCTAssertEqual(controller.selectedSection, .overview)
    }

    func testReadySnapshotRendersHealthyOverviewAndHonestEPDValues() throws {
        var account = AccountObservation(
            availability: .fresh,
            failure: nil,
            planType: "Plus",
            windows: [
                UsageWindowObservation(slot: .primary, usedPercent: 42, windowDurationMins: 300, resetsAt: nil)
            ]
        )
        account.windows = [
            UsageWindowObservation(slot: .primary, usedPercent: 42, windowDurationMins: 300, resetsAt: nil)
        ]
        let local = LocalActivityObservation(
            availability: .fresh,
            failure: nil,
            todayTokens: 48_600,
            weekTokens: 281_000,
            cacheHitRate: nil,
            tps: nil,
            coverageComplete: true
        )
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.panelTrust = .assumed
        snapshot.account = account
        snapshot.localActivity = local
        snapshot.previewInput = DisplayFrameFixtures.input(
            preferences: snapshot.preferences,
            account: account,
            local: local
        )
        let controller = MainWindowController(snapshot: snapshot)

        assertCard(controller, identifier: "overview.card.account", text: "可用", color: .systemGreen)
        assertCard(controller, identifier: "overview.card.activity", text: "可读", color: .systemGreen)
        assertCard(controller, identifier: "overview.card.display", text: "Ready", color: .systemGreen)

        let preview = try XCTUnwrap(
            controller.view(withIdentifier: "overview.epd.preview") as? NSImageView
        )
        XCTAssertEqual(preview.image?.size, NSSize(width: 400, height: 300))
        XCTAssertGreaterThan(try inkPixelCount(in: XCTUnwrap(preview.image), color: .black), 0)
    }

    func testUnavailableAndNullSnapshotsUseFailureStatesAndEmDashValues() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .unreachable
        snapshot.account.availability = .unavailable
        snapshot.account.failure = "authRequired"
        snapshot.localActivity.availability = .unavailable
        let controller = MainWindowController(snapshot: snapshot)

        assertCard(controller, identifier: "overview.card.account", text: "请在 Codex 登录", color: .systemRed)
        assertCard(controller, identifier: "overview.card.activity", text: "不可用", color: .systemRed)
        assertCard(controller, identifier: "overview.card.display", text: "不可用", color: .systemRed)
        XCTAssertNil((controller.view(withIdentifier: "overview.epd.preview") as? NSImageView)?.image)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "overview.epd.loading")).isHidden)
    }

    func testRefreshActionSubmitsTypedRuntimeCommand() {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        let controller = MainWindowController(snapshot: snapshot)
        let box = CommandBox()
        controller.submit = { command in
            box.command = command
        }
        let refresh = controller.view(withIdentifier: "overview.action.primary") as? NSButton
        refresh?.performClick(nil)
        XCTAssertEqual(box.command, .refreshNow)
    }

    func testRegularContentStyleDraftPreviewAndDiscardStayRAMOnly() throws {
        var preferences = DisplayPreferences.default
        preferences.customCodexPath = "/opt/codex"
        var snapshot = Self.unknownSnapshot
        snapshot.preferences = preferences
        snapshot.displayStyle = preferences.displayStyle
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: preferences)
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        let style = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.style") as? NSPopUpButton)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        let preview = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.epd.preview") as? NSImageView)
        let originalPreview = try XCTUnwrap(preview.image?.tiffRepresentation)
        XCTAssertEqual(style.itemTitles, ["Balanced", "Quota Focus", "Activity Focus"])
        XCTAssertEqual(style.titleOfSelectedItem, "Quota Focus")
        XCTAssertEqual(title.stringValue, "CODEX USAGE")
        XCTAssertNil(controller.view(withIdentifier: "contentStyle.customCodexPath"))
        let stepper = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.redThreshold.stepper") as? NSStepper
        )
        XCTAssertEqual(stepper.minValue, 50)
        XCTAssertEqual(stepper.maxValue, 100)
        XCTAssertEqual(stepper.increment, 5)
        XCTAssertEqual(
            ["title", "plan", "quota", "today", "weekTokens", "cache", "tps", "updated", "status"].filter {
                controller.view(withIdentifier: "contentStyle.module.\($0)") == nil
            },
            []
        )
        for (identifier, label) in [
            ("contentStyle.style", "显示样式"),
            ("contentStyle.title", "显示标题，最多 24 个字符"),
            ("contentStyle.quotaOrder", "配额显示顺序"),
            ("contentStyle.tpsWindow", "TPS 统计窗口，分钟"),
            ("contentStyle.dateFormat", "日期格式"),
            ("contentStyle.language", "界面语言"),
            ("contentStyle.redAccent", "红色强调规则"),
            ("contentStyle.redThreshold", "红色阈值，50 到 100，步进 5"),
        ] {
            let control = try XCTUnwrap(controller.view(withIdentifier: identifier) as? NSControl)
            XCTAssertEqual(control.accessibilityIdentifier(), identifier)
            XCTAssertEqual(control.accessibilityLabel(), label)
        }

        style.selectItem(at: 2)
        _ = style.sendAction(style.action, to: style.target)
        let activityPreview = try XCTUnwrap(preview.image?.tiffRepresentation)
        XCTAssertNotEqual(activityPreview, originalPreview)
        style.selectItem(at: 0)
        _ = style.sendAction(style.action, to: style.target)
        XCTAssertNotEqual(preview.image?.tiffRepresentation, activityPreview)
        title.stringValue = "LOCAL DRAFT"
        _ = title.sendAction(title.action, to: title.target)

        XCTAssertNotEqual(preview.image?.tiffRepresentation, originalPreview)
        XCTAssertEqual(box.commands, [], "编辑草稿不能直接发 RuntimeCommand")
        let discard = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.discard") as? NSButton)
        XCTAssertTrue(discard.isEnabled)
        discard.performClick(nil)
        XCTAssertEqual(style.titleOfSelectedItem, "Quota Focus")
        XCTAssertEqual(title.stringValue, "CODEX USAGE")
        XCTAssertEqual(preview.image?.tiffRepresentation, originalPreview)
        XCTAssertEqual(box.commands, [])
    }

    func testRegularPagePreviewAccessibilitySummariesReflectQuotaAndContentDraftModules() throws {
        var preferences = DisplayPreferences.default
        preferences.title = "COMMITTED TITLE"
        let account = AccountObservation(
            availability: .fresh,
            failure: nil,
            planType: "Plus",
            windows: [
                UsageWindowObservation(slot: .primary, usedPercent: 42, windowDurationMins: 300, resetsAt: nil),
            ]
        )
        var snapshot = Self.unknownSnapshot
        snapshot.preferences = preferences
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: preferences, account: account)
        let controller = MainWindowController(snapshot: snapshot)

        controller.selectSection(.display)
        let displayPreview = try XCTUnwrap(
            controller.view(withIdentifier: "display.epd.preview") as? NSImageView
        )
        XCTAssertTrue(try XCTUnwrap(displayPreview.accessibilityLabel()).contains("58% left"))

        controller.selectSection(.contentStyle)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        title.stringValue = "LOCAL DRAFT"
        _ = title.sendAction(title.action, to: title.target)
        let contentPreview = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.epd.preview") as? NSImageView
        )
        XCTAssertTrue(try XCTUnwrap(contentPreview.accessibilityLabel()).contains("LOCAL DRAFT"))

        let quota = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.module.quota") as? NSButton)
        quota.state = .off
        _ = quota.sendAction(quota.action, to: quota.target)
        let summary = try XCTUnwrap(contentPreview.accessibilityLabel())
        XCTAssertTrue(summary.contains("LOCAL DRAFT"))
        XCTAssertFalse(summary.contains("58% left"))
    }

    func testRegularContentStyleSaveBatchesAllPreferencesAndPreservesCustomPath() throws {
        var preferences = DisplayPreferences.default
        preferences.customCodexPath = "/opt/local/bin/codex"
        var snapshot = Self.unknownSnapshot
        snapshot.preferences = preferences
        snapshot.previewInput = DisplayFrameFixtures.input(preferences: preferences)
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)

        let style = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.style") as? NSPopUpButton)
        style.selectItem(at: 2)
        _ = style.sendAction(style.action, to: style.target)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        title.stringValue = "DESK USAGE"
        _ = title.sendAction(title.action, to: title.target)
        let moduleValues: [String: Bool] = [
            "title": false,
            "plan": false,
            "quota": false,
            "today": false,
            "weekTokens": false,
            "cache": true,
            "tps": true,
            "updated": false,
            "status": false,
        ]
        for (module, enabled) in moduleValues {
            let button = try XCTUnwrap(
                controller.view(withIdentifier: "contentStyle.module.\(module)") as? NSButton
            )
            button.state = enabled ? .on : .off
            _ = button.sendAction(button.action, to: button.target)
        }
        let tps = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.tpsWindow") as? NSPopUpButton)
        tps.selectItem(withTitle: "3")
        _ = tps.sendAction(tps.action, to: tps.target)
        let quotaOrder = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.quotaOrder") as? NSPopUpButton
        )
        quotaOrder.selectItem(withTitle: "Activity first")
        _ = quotaOrder.sendAction(quotaOrder.action, to: quotaOrder.target)
        let dateFormat = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.dateFormat") as? NSPopUpButton
        )
        dateFormat.selectItem(withTitle: "Absolute")
        _ = dateFormat.sendAction(dateFormat.action, to: dateFormat.target)
        let language = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.language") as? NSPopUpButton
        )
        language.selectItem(withTitle: "简体中文")
        _ = language.sendAction(language.action, to: language.target)
        let redAccent = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.redAccent") as? NSPopUpButton
        )
        redAccent.selectItem(withTitle: "Always")
        _ = redAccent.sendAction(redAccent.action, to: redAccent.target)
        let threshold = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.redThreshold") as? NSTextField
        )
        threshold.stringValue = "85"
        _ = threshold.sendAction(threshold.action, to: threshold.target)

        let save = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton)
        save.performClick(nil)
        save.performClick(nil)

        XCTAssertEqual(box.commands.count, 1)
        guard case .savePreferences(let saved) = box.commands.first else {
            return XCTFail("expected one savePreferences command")
        }
        XCTAssertEqual(saved.displayStyle, .activityFocus)
        XCTAssertEqual(saved.title, "DESK USAGE")
        XCTAssertEqual(
            saved.modules,
            DisplayModules(
                title: false,
                plan: false,
                quota: false,
                today: false,
                weekTokens: false,
                cache: true,
                tps: true,
                updated: false,
                status: false
            )
        )
        XCTAssertEqual(saved.tpsWindowMinutes, 3)
        XCTAssertEqual(saved.quotaOrder, .activityFirst)
        XCTAssertEqual(saved.dateFormat, .absolute)
        XCTAssertEqual(saved.language, .simplifiedChinese)
        XCTAssertEqual(saved.redAccent, .always)
        XCTAssertEqual(saved.redThreshold, 85)
        XCTAssertEqual(saved.customCodexPath, "/opt/local/bin/codex")
    }

    func testRegularContentStyleRejectsInvalidThresholdAndReadonlyDisablesEditingButAllowsDiscard() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        title.stringValue = "UNSAVED"
        _ = title.sendAction(title.action, to: title.target)
        let threshold = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.redThreshold") as? NSTextField
        )
        threshold.stringValue = "81"
        _ = threshold.sendAction(threshold.action, to: threshold.target)
        let save = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton)
        save.performClick(nil)

        XCTAssertEqual(box.commands, [])
        let validation = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.validation") as? NSTextField
        )
        XCTAssertFalse(validation.isHidden)
        XCTAssertTrue(validation.stringValue.contains("Validation failed"))
        XCTAssertTrue(validation.stringValue.contains("验证失败"))

        threshold.stringValue = "80"
        _ = threshold.sendAction(threshold.action, to: threshold.target)
        let tps = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.tpsWindow") as? NSPopUpButton)
        tps.addItem(withTitle: "5")
        tps.selectItem(withTitle: "5")
        _ = tps.sendAction(tps.action, to: tps.target)
        save.performClick(nil)
        XCTAssertEqual(box.commands, [], "无效 TPS 窗口不能发送保存命令")

        snapshot.isPersistenceWritable = false
        controller.apply(snapshot)
        for identifier in [
            "contentStyle.style", "contentStyle.title", "contentStyle.quotaOrder", "contentStyle.tpsWindow",
            "contentStyle.dateFormat", "contentStyle.language", "contentStyle.redAccent",
            "contentStyle.redThreshold", "contentStyle.redThreshold.stepper",
            "contentStyle.module.title", "contentStyle.module.plan", "contentStyle.module.quota",
            "contentStyle.module.today", "contentStyle.module.weekTokens", "contentStyle.module.cache",
            "contentStyle.module.tps", "contentStyle.module.updated", "contentStyle.module.status",
        ] {
            XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: identifier) as? NSControl).isEnabled, identifier)
        }
        XCTAssertFalse(save.isEnabled)
        let discard = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.discard") as? NSButton)
        XCTAssertTrue(discard.isEnabled)
        discard.performClick(nil)
        XCTAssertEqual(title.stringValue, "CODEX USAGE")
    }

    func testRegularContentStyleInvalidDraftAndMissingPreviewClearImageWithAccurateLabels() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let preview = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.epd.preview") as? NSImageView
        )
        XCTAssertNotNil(preview.image)

        let threshold = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.redThreshold") as? NSTextField
        )
        threshold.stringValue = "81"
        _ = threshold.sendAction(threshold.action, to: threshold.target)
        XCTAssertNil(preview.image)
        XCTAssertEqual(preview.accessibilityLabel(), "草稿无效")

        snapshot.previewInput = nil
        controller.apply(snapshot)
        XCTAssertNil(preview.image)
        XCTAssertEqual(preview.accessibilityLabel(), "预览不可用")
    }

    func testRegularContentStyleMergesExternalStyleAndHandlesPendingAckAndWriteFailure() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)
        let style = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.style") as? NSPopUpButton)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        let save = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton)

        title.stringValue = "KEEP DRAFT"
        _ = title.sendAction(title.action, to: title.target)
        snapshot.preferences.displayStyle = .balanced
        snapshot.displayStyle = .balanced
        controller.apply(snapshot)
        XCTAssertEqual(style.titleOfSelectedItem, "Balanced")
        XCTAssertEqual(title.stringValue, "KEEP DRAFT")

        style.selectItem(at: 2)
        _ = style.sendAction(style.action, to: style.target)
        save.performClick(nil)
        guard case .savePreferences(let pending) = box.commands.last else {
            return XCTFail("expected pending save")
        }
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "contentStyle.discard") as? NSButton).isEnabled
        )
        for identifier in Self.contentStyleEditableControlIdentifiers {
            XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: identifier) as? NSControl).isEnabled, identifier)
        }
        controller.apply(snapshot)
        XCTAssertEqual(style.titleOfSelectedItem, "Activity Focus")
        XCTAssertEqual(title.stringValue, "KEEP DRAFT")
        snapshot.preferences = pending
        snapshot.storageClassification = .stateWriteFailed
        controller.apply(box.tagged(snapshot))
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "contentStyle.discard") as? NSButton).isEnabled)
        for identifier in Self.contentStyleEditableControlIdentifiers {
            XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: identifier) as? NSControl).isEnabled, identifier)
        }

        title.stringValue = "RETRY DRAFT"
        _ = title.sendAction(title.action, to: title.target)
        save.performClick(nil)
        snapshot.storageClassification = .stateWriteFailed
        controller.apply(box.tagged(snapshot, outcome: .failed))
        XCTAssertEqual(title.stringValue, "RETRY DRAFT")
        XCTAssertTrue(save.isEnabled)
        for identifier in Self.contentStyleEditableControlIdentifiers {
            XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: identifier) as? NSControl).isEnabled, identifier)
        }
        let storage = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.storage") as? NSTextField)
        XCTAssertFalse(storage.isHidden)
        XCTAssertTrue(storage.stringValue.contains("could not save settings"))
        XCTAssertTrue(storage.stringValue.contains("无法保存设置"))
        let priorCount = box.commands.count
        save.performClick(nil)
        XCTAssertEqual(box.commands.count, priorCount + 1)
        guard case .savePreferences(let retried) = box.commands.last else {
            return XCTFail("expected retry save")
        }
        snapshot.preferences = retried
        snapshot.storageClassification = nil
        controller.apply(box.tagged(snapshot, outcome: .failed))
        XCTAssertEqual(title.stringValue, "RETRY DRAFT")
        XCTAssertTrue(save.isEnabled, "writeFailed 不能伪装成 pending ack，即使 snapshot 恰好等于 pending")
        title.stringValue = "AFTER FAILURE"
        _ = title.sendAction(title.action, to: title.target)
        controller.apply(snapshot)
        XCTAssertEqual(title.stringValue, "AFTER FAILURE")
        XCTAssertTrue(save.isEnabled)
    }

    func testRegularContentStyleFailedSaveStaysRetryableAfterClassificationClears() throws {
        var preferences = DisplayPreferences.default
        preferences.customCodexPath = "/initial/bin/codex"
        var snapshot = Self.unknownSnapshot
        snapshot.preferences = preferences
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)
        let style = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.style") as? NSPopUpButton)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        let save = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton)
        let discard = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.discard") as? NSButton)

        style.selectItem(at: 2)
        _ = style.sendAction(style.action, to: style.target)
        let quota = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.module.quota") as? NSButton)
        quota.state = .off
        _ = quota.sendAction(quota.action, to: quota.target)
        let cache = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.module.cache") as? NSButton)
        cache.state = .on
        _ = cache.sendAction(cache.action, to: cache.target)
        title.stringValue = "FAILED DRAFT"
        _ = title.sendAction(title.action, to: title.target)
        save.performClick(nil)
        guard case .savePreferences(let pending) = box.commands.last else {
            return XCTFail("expected pending save")
        }

        snapshot.storageClassification = .stateWriteFailed
        controller.apply(box.tagged(snapshot, outcome: .failed))
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(discard.isEnabled)
        XCTAssertTrue(title.isEnabled)
        XCTAssertEqual(title.stringValue, "FAILED DRAFT")
        XCTAssertEqual(style.titleOfSelectedItem, "Activity Focus")
        XCTAssertEqual(quota.state, .off)
        XCTAssertEqual(cache.state, .on)

        var latestPreferences = snapshot.preferences
        latestPreferences.customCodexPath = "/latest/bin/codex"
        snapshot.preferences = latestPreferences
        snapshot.storageClassification = nil
        controller.apply(snapshot)
        XCTAssertTrue(save.isEnabled, "clearing classification must not re-enter awaiting state")
        XCTAssertTrue(discard.isEnabled)
        XCTAssertTrue(title.isEnabled)
        XCTAssertEqual(title.stringValue, "FAILED DRAFT")
        XCTAssertEqual(style.titleOfSelectedItem, "Activity Focus")
        XCTAssertEqual(quota.state, .off)
        XCTAssertEqual(cache.state, .on)

        let priorCount = box.commands.count
        save.performClick(nil)
        XCTAssertEqual(box.commands.count, priorCount + 1)
        guard case .savePreferences(let retried) = box.commands.last else {
            return XCTFail("expected retry save")
        }
        XCTAssertEqual(retried.displayStyle, .activityFocus)
        XCTAssertEqual(retried.title, "FAILED DRAFT")
        XCTAssertEqual(retried.modules, pending.modules)
        XCTAssertEqual(retried.modules.quota, false)
        XCTAssertEqual(retried.modules.cache, true)
        XCTAssertEqual(retried.customCodexPath, "/latest/bin/codex")
        XCTAssertEqual(retried.title, pending.title)
    }

    func testRegularContentStyleFailedSaveReadonlyAllowsDiscardAndUnlocksAfterward() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)
        let style = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.style") as? NSPopUpButton)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        let save = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton)
        let discard = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.discard") as? NSButton)

        style.selectItem(at: 2)
        _ = style.sendAction(style.action, to: style.target)
        title.stringValue = "READONLY DRAFT"
        _ = title.sendAction(title.action, to: title.target)
        save.performClick(nil)
        XCTAssertEqual(box.commands.count, 1)

        snapshot.isPersistenceWritable = false
        snapshot.storageClassification = .stateVersionUnsupported
        controller.apply(box.tagged(snapshot, outcome: .failed))
        XCTAssertFalse(title.isEnabled)
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(discard.isEnabled)

        discard.performClick(nil)
        XCTAssertEqual(title.stringValue, "CODEX USAGE")
        XCTAssertTrue(discard.isEnabled, "只读状态下 Discard 仍可用")

        snapshot.isPersistenceWritable = true
        snapshot.storageClassification = nil
        controller.apply(snapshot)
        XCTAssertTrue(title.isEnabled)
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(discard.isEnabled)
    }

    func testRegularContentStyleSnapshotDoesNotDropInProgressTextEditing() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        controller.selectSection(.contentStyle)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        let threshold = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.redThreshold") as? NSTextField
        )
        let window = try XCTUnwrap(controller.hostedWindow)
        XCTAssertTrue(window.makeFirstResponder(title))
        let editor = try XCTUnwrap(window.fieldEditor(true, for: title) as? NSTextView)
        editor.string = "TYPING DRAFT"
        threshold.stringValue = "85"

        snapshot.preferences.displayStyle = .balanced
        snapshot.displayStyle = .balanced
        controller.apply(snapshot)

        XCTAssertEqual(editor.string, "TYPING DRAFT")
        XCTAssertEqual(threshold.stringValue, "85")
        XCTAssertEqual(
            (controller.view(withIdentifier: "contentStyle.style") as? NSPopUpButton)?.titleOfSelectedItem,
            "Balanced"
        )
    }

    func testRegularPagesFitMinimumWindowAndUseDynamicCardsInDarkAppearance() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.previewInput = DisplayFrameFixtures.input()
        let controller = MainWindowController(snapshot: snapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        window.setContentSize(window.contentMinSize)

        for (section, scrollIdentifier, cardIdentifier, previewIdentifier) in [
            (MainWindowSection.display, "display.scroll", "display.card.preview", "display.epd.preview"),
            (.contentStyle, "contentStyle.scroll", "contentStyle.card.preview", "contentStyle.epd.preview"),
        ] {
            controller.selectSection(section)
            window.contentView?.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(controller.view(withIdentifier: scrollIdentifier) as? NSScrollView)
            let document = try XCTUnwrap(scroll.documentView)
            let card = try XCTUnwrap(controller.view(withIdentifier: cardIdentifier))
            let preview = try XCTUnwrap(controller.view(withIdentifier: previewIdentifier) as? NSImageView)
            let cardFrame = card.convert(card.bounds, to: document)
            let previewFrame = preview.convert(preview.bounds, to: document)
            XCTAssertGreaterThan(cardFrame.width, 0, cardIdentifier)
            XCTAssertGreaterThan(previewFrame.width, 0, previewIdentifier)
            XCTAssertLessThanOrEqual(cardFrame.maxX, document.bounds.maxX, cardIdentifier)
            XCTAssertLessThanOrEqual(cardFrame.maxY, document.bounds.maxY, cardIdentifier)
            XCTAssertLessThanOrEqual(previewFrame.maxX, document.bounds.maxX, previewIdentifier)
            XCTAssertLessThanOrEqual(previewFrame.maxY, document.bounds.maxY, previewIdentifier)
            XCTAssertEqual(previewFrame.width / previewFrame.height, 4.0 / 3.0, accuracy: 0.001, previewIdentifier)
        }

        for (section, groupedIdentifier) in [
            (MainWindowSection.display, "display.card.facts"),
            (.contentStyle, "contentStyle.card.form"),
        ] {
            controller.selectSection(section)
            window.contentView?.layoutSubtreeIfNeeded()
            let grouped = try XCTUnwrap(
                controller.view(withIdentifier: groupedIdentifier) as? NativeGroupedSurface,
                groupedIdentifier
            )
            let body = try XCTUnwrap(
                controller.view(withIdentifier: "\(groupedIdentifier).body"),
                groupedIdentifier
            )
            window.appearance = NSAppearance(named: .aqua)
            grouped.viewDidChangeEffectiveAppearance()
            let aqua = try XCTUnwrap(body.layer?.backgroundColor, groupedIdentifier)
            window.appearance = NSAppearance(named: .darkAqua)
            grouped.viewDidChangeEffectiveAppearance()
            XCTAssertNotEqual(body.layer?.backgroundColor, aqua, groupedIdentifier)
        }
    }

    func testOnboardingMovesThroughBindStyleAndRefreshGatedSuccessInOneWindow() throws {
        let candidate = BindCandidate(
            identifier: UUID(uuidString: "12345678-1234-1234-1234-123456789ABC")!,
            advertisedName: "Desk Ink",
            rssi: -47
        )
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.shouldPresentSettingsOnLaunch = true
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidate]
        let controller = MainWindowController(snapshot: snapshot)
        let firstWindow = try XCTUnwrap(controller.hostedWindow)
        defer { firstWindow.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertTrue(controller.hostedWindow === firstWindow)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.bind.step") as? NSTextField)?.stringValue,
            "步骤 2/4"
        )

        let confirm = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.bind.confirm") as? NSButton
        )
        XCTAssertFalse(confirm.isEnabled)
        let select = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.bind.candidate.9abc") as? NSButton
        )
        XCTAssertTrue(select.title.contains("Desk Ink"))
        XCTAssertTrue(select.title.contains("RSSI -47"))
        XCTAssertTrue(select.title.contains("9ABC"))
        XCTAssertFalse(select.title.contains(candidate.identifier.uuidString))
        select.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])
        XCTAssertTrue(confirm.isEnabled)
        confirm.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .bindDisplay(candidate.identifier)])

        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.bindCandidates = []
        controller.apply(snapshot)
        XCTAssertEqual(controller.selectedSection, .contentStyle)
        XCTAssertTrue(controller.hostedWindow === firstWindow)
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.style.step") as? NSTextField)?.stringValue,
            "步骤 3/4"
        )
        let activity = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.activityFocus") as? NSButton
        )
        activity.performClick(nil)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.continue") as? NSButton)
            .performClick(nil)
        XCTAssertFalse(controller.canRequestReset, "awaitingStyleSave cannot interleave reset")
        XCTAssertFalse(controller.requestReset())
        XCTAssertEqual(
            box.commands,
            [.findAndBindDisplay, .bindDisplay(candidate.identifier), .setDisplayStyle(.activityFocus)]
        )

        snapshot.preferences.displayStyle = .activityFocus
        snapshot.displayStyle = .activityFocus
        controller.apply(snapshot)
        XCTAssertFalse(controller.canRequestReset, "awaitingRefresh cannot interleave reset")
        XCTAssertFalse(controller.requestReset())
        XCTAssertEqual(
            box.commands,
            [
                .findAndBindDisplay,
                .bindDisplay(candidate.identifier),
                .setDisplayStyle(.activityFocus),
                .refreshNow,
            ]
        )

        snapshot.panelTrust = .assumed
        snapshot.isRefreshActive = true
        snapshot.inFlightDisplayStyle = .quotaFocus
        controller.apply(snapshot)
        snapshot.isRefreshActive = false
        snapshot.inFlightDisplayStyle = nil
        controller.apply(snapshot)
        XCTAssertTrue(
            try XCTUnwrap(controller.view(withIdentifier: "contentStyle.result")).isHidden,
            "绑定时启动的旧样式刷新不得完成 onboarding"
        )
        snapshot.isRefreshActive = true
        snapshot.inFlightDisplayStyle = .activityFocus
        controller.apply(snapshot)
        snapshot.isRefreshActive = false
        snapshot.inFlightDisplayStyle = nil
        controller.apply(snapshot)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "contentStyle.result")).isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "onboarding.result.success")).isHidden)
        XCTAssertEqual(controller.selectedSection, .contentStyle)
        let overviewSidebar = try XCTUnwrap(
            controller.view(withIdentifier: "sidebar.overview") as? NSButton
        )
        XCTAssertEqual(overviewSidebar.state, .on, "步骤 4 只高亮概览，不能在 CTA 前切换实际内容")
        XCTAssertTrue(overviewSidebar.isAccessibilitySelected())
        XCTAssertEqual(
            (controller.view(withIdentifier: "sidebar.contentStyle") as? NSButton)?.state,
            .off
        )
        XCTAssertTrue(controller.hostedWindow === firstWindow)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.result.openOverview") as? NSButton)
            .performClick(nil)
        XCTAssertEqual(controller.selectedSection, .overview)
    }

    func testOnboardingStyleSaveFailureStaysVisibleAndRetryableWithoutRefreshing() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)
        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.previewInput = DisplayFrameFixtures.input()
        controller.apply(snapshot)

        let activity = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.activityFocus") as? NSButton
        )
        let continueButton = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.continue") as? NSButton
        )
        activity.performClick(nil)
        continueButton.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.activityFocus)])
        XCTAssertFalse(activity.isEnabled)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.back") as? NSButton).isEnabled
        )
        XCTAssertFalse(continueButton.isEnabled)
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.style.working") as? NSTextField)?.stringValue,
            "正在保存所选样式…"
        )

        snapshot.storageClassification = .stateWriteFailed
        controller.apply(snapshot)
        let error = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.error") as? NSTextField
        )
        XCTAssertFalse(error.isHidden)
        XCTAssertTrue(error.stringValue.contains("could not save settings"))
        XCTAssertTrue(error.stringValue.contains("无法保存设置"))
        XCTAssertEqual(activity.state, .on, "保存失败后必须保留本地 styleDraft")
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "contentStyle.onboarding")).isHidden
        )
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "contentStyle.result")).isHidden)
        XCTAssertEqual(continueButton.title, "重试保存并完成绑定")
        XCTAssertTrue(continueButton.isEnabled)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.activityFocus)])

        snapshot.storageClassification = nil
        controller.apply(snapshot)
        XCTAssertFalse(error.isHidden, "classification 清除不能自动丢失本次失败")
        XCTAssertTrue(error.stringValue.contains("无法保存设置"))
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.activityFocus)])

        continueButton.performClick(nil)
        XCTAssertEqual(
            box.commands,
            [.findAndBindDisplay, .setDisplayStyle(.activityFocus), .setDisplayStyle(.activityFocus)]
        )
        XCTAssertTrue(error.isHidden, "重新发起保存应清除旧失败提示")

        snapshot.preferences.displayStyle = .activityFocus
        snapshot.displayStyle = .activityFocus
        snapshot.isRefreshActive = true
        snapshot.inFlightDisplayStyle = .activityFocus
        snapshot.panelTrust = .assumed
        controller.apply(snapshot)
        XCTAssertEqual(
            box.commands,
            [
                .findAndBindDisplay,
                .setDisplayStyle(.activityFocus),
                .setDisplayStyle(.activityFocus),
                .refreshNow,
            ]
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.style.working") as? NSTextField)?.stringValue,
            "正在写入首个完整电子纸帧…"
        )
        XCTAssertFalse(activity.isEnabled)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.back") as? NSButton).isEnabled
        )
        XCTAssertFalse(continueButton.isEnabled)
        snapshot.storageClassification = .stateWriteFailed
        controller.apply(snapshot)
        XCTAssertTrue(error.isHidden, "进入首帧阶段后，存储分类不得倒灌为样式保存失败")
        XCTAssertEqual(box.commands.filter { $0 == .refreshNow }.count, 1)
        snapshot.isRefreshActive = false
        snapshot.inFlightDisplayStyle = nil
        controller.apply(snapshot)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "onboarding.result.success")).isHidden)
    }

    func testOnboardingStateWriteFailureCannotMasqueradeAsStyleSaveAck() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)
        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        controller.apply(snapshot)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.activityFocus") as? NSButton)
            .performClick(nil)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.continue") as? NSButton)
            .performClick(nil)

        snapshot.preferences.displayStyle = .activityFocus
        snapshot.storageClassification = .stateWriteFailed
        controller.apply(snapshot)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.activityFocus)])
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.error") as? NSTextField).isHidden
        )
        XCTAssertTrue(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.continue") as? NSButton).isEnabled
        )
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "contentStyle.result")).isHidden)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.balanced") as? NSButton)
            .performClick(nil)
        XCTAssertTrue(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.error") as? NSTextField).isHidden,
            "选择新样式应清除旧失败提示"
        )
    }

    func testOnboardingReadonlyStyleSaveReturnsToStyleWithVersionCopyAndNoRefresh() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)
        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        controller.apply(snapshot)
        let continueButton = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.continue") as? NSButton
        )
        continueButton.performClick(nil)

        snapshot.isPersistenceWritable = false
        snapshot.storageClassification = .stateVersionUnsupported
        controller.apply(snapshot)
        let error = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.error") as? NSTextField
        )
        XCTAssertFalse(error.isHidden)
        XCTAssertTrue(error.stringValue.contains("newer unsupported schema"))
        XCTAssertTrue(error.stringValue.contains("更新的不受支持的结构"))
        XCTAssertFalse(continueButton.isEnabled)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "contentStyle.onboarding")).isHidden
        )
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "contentStyle.result")).isHidden)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.quotaFocus)])
        continueButton.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.quotaFocus)])
    }

    func testPrivacyOnboardingBlocksSidebarBypassAndPublicFindUsesWizardTransition() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }

        let overview = try XCTUnwrap(controller.view(withIdentifier: "sidebar.overview") as? NSButton)
        XCTAssertFalse(overview.isEnabled)
        overview.performClick(nil)
        XCTAssertEqual(controller.selectedSection, .settings)

        controller.findAndBindDisplay()
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])
        XCTAssertNotNil(controller.view(withIdentifier: "onboarding.bind.step"))
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "sidebar.settings") as? NSButton).isEnabled)
    }

    func testReturningToBindWaitsForUnboundBeforeScanningAndDoesNotBounceOnOldReadySnapshot() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)

        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        controller.apply(snapshot)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.back") as? NSButton).performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .unbindDisplay])

        controller.apply(snapshot)
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .unbindDisplay])
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.rescan") as? NSButton).isEnabled
        )

        snapshot.binding = .unbound
        snapshot.bleLink = .scanning
        controller.apply(snapshot)
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .unbindDisplay, .findAndBindDisplay])
    }

    func testOnboardingStyleDisablesRefreshWithoutReadyWritableBindingAndFailsOnDisconnect() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)

        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.isPersistenceWritable = false
        controller.apply(snapshot)
        let continueButton = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.continue") as? NSButton
        )
        XCTAssertFalse(continueButton.isEnabled)
        continueButton.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])

        snapshot.isPersistenceWritable = true
        controller.apply(snapshot)
        XCTAssertTrue(continueButton.isEnabled)
        continueButton.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.quotaFocus)])
        XCTAssertFalse(continueButton.isEnabled)

        snapshot.bleLink = .disconnected
        snapshot.panelTrust = .invalid
        controller.apply(snapshot)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "onboarding.result.failure")).isHidden)
        XCTAssertTrue(
            try XCTUnwrap(controller.view(withIdentifier: "contentStyle.onboarding")).isHidden,
            "失联后不得永久停在正在写入状态"
        )
    }

    func testOnboardingBindSelectionWaitsForConfirmationAndSurfacesRecoveryStates() throws {
        let candidate = BindCandidate(
            identifier: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            advertisedName: "Shelf",
            rssi: -61
        )
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [candidate]
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)

        try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.candidate.eeee") as? NSButton)
            .performClick(nil)
        snapshot.bleLink = .connecting
        controller.apply(snapshot)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.candidate.eeee") as? NSButton)
                .isEnabled
        )
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.rescan") as? NSButton).isEnabled
        )

        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = .firmwareIncompatible
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.bind.status") as? NSTextField)?.stringValue,
            "显示器固件不兼容"
        )
        let incompatibleCandidate = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.bind.candidate.eeee") as? NSButton
        )
        XCTAssertFalse(incompatibleCandidate.isEnabled)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.confirm") as? NSButton).isEnabled
        )
        incompatibleCandidate.performClick(nil)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.confirm") as? NSButton).performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])
        let rescan = try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.rescan") as? NSButton)
        XCTAssertTrue(rescan.isEnabled)
        rescan.performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .findAndBindDisplay])
    }

    func testFirmwareIncompatibilityOnlyDisablesTheCandidateThatFailedValidation() throws {
        let incompatible = BindCandidate(
            identifier: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEE0001")!,
            advertisedName: "Old firmware",
            rssi: -64
        )
        let compatible = BindCandidate(
            identifier: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEE0002")!,
            advertisedName: "Current firmware",
            rssi: -48
        )
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [incompatible, compatible]
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)

        try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.candidate.0001") as? NSButton)
            .performClick(nil)
        snapshot.bleLink = .unbound
        snapshot.lastBLEClassification = .firmwareIncompatible
        controller.apply(snapshot)

        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.candidate.0001") as? NSButton)
                .isEnabled
        )
        let compatibleButton = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.bind.candidate.0002") as? NSButton
        )
        XCTAssertTrue(compatibleButton.isEnabled)
        compatibleButton.performClick(nil)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.confirm") as? NSButton).performClick(nil)
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .bindDisplay(compatible.identifier)])
    }

    func testOnboardingBindClearsSelectionWhenCandidatesChangeAndShowsEmptyBluetoothFailures() throws {
        let first = BindCandidate(
            identifier: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!,
            advertisedName: "First",
            rssi: -50
        )
        let second = BindCandidate(
            identifier: UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!,
            advertisedName: "Second",
            rssi: -55
        )
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        snapshot.bleLink = .scanning
        snapshot.bindCandidates = [first]
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.candidate.aaaa") as? NSButton)
            .performClick(nil)
        XCTAssertTrue(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.confirm") as? NSButton).isEnabled
        )

        snapshot.bindCandidates = [first, second]
        controller.apply(snapshot)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.bind.confirm") as? NSButton).isEnabled
        )

        snapshot.bindCandidates = []
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.bind.status") as? NSTextField)?.stringValue,
            "正在扫描显示器…"
        )
        snapshot.bleLink = .unavailable
        snapshot.lastBLEClassification = .bluetoothUnauthorized
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.bind.status") as? NSTextField)?.stringValue,
            "蓝牙未授权"
        )
    }

    func testOnboardingStylePreviewChangesLocallyAndFailureRestartsBinding() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)

        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.boundDisplayName = "Desk Ink"
        snapshot.previewInput = DisplayFrameFixtures.input()
        controller.apply(snapshot)
        let preview = try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.preview") as? NSImageView)
        let quota = try XCTUnwrap(preview.image?.tiffRepresentation)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.balanced") as? NSButton)
            .performClick(nil)
        XCTAssertNotEqual(preview.image?.tiffRepresentation, quota)
        XCTAssertEqual(box.commands, [.findAndBindDisplay])

        try XCTUnwrap(controller.view(withIdentifier: "onboarding.style.continue") as? NSButton)
            .performClick(nil)
        snapshot.preferences.displayStyle = .balanced
        snapshot.displayStyle = .balanced
        snapshot.isRefreshActive = true
        controller.apply(snapshot)
        snapshot.isRefreshActive = false
        snapshot.panelTrust = .invalid
        controller.apply(snapshot)
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "onboarding.result.failure")).isHidden
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.result.failure.boundDisplay") as? NSTextField)?.stringValue,
            "Bound Display: Desk Ink"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.result.failure.panelTrust") as? NSTextField)?.stringValue,
            "Panel Trust invalid"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.result.failure.epdResult") as? NSTextField)?.stringValue,
            "Initial frame not completed"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.result.failure.epdResult") as? NSTextField)?.accessibilityLabel(),
            "Initial frame not completed"
        )
        snapshot.bleLink = .disconnected
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.result.failure.epdResult") as? NSTextField)?.stringValue,
            "Display unavailable"
        )
        snapshot.binding = .unbound
        snapshot.bleLink = .unbound
        snapshot.boundDisplayName = nil
        controller.apply(snapshot)
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.result.failure.boundDisplay") as? NSTextField)?.stringValue,
            "Bound Display: 未建立"
        )
        XCTAssertEqual(
            (controller.view(withIdentifier: "onboarding.result.failure.epdResult") as? NSTextField)?.stringValue,
            "Display not bound"
        )
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.boundDisplayName = "Desk Ink"
        controller.apply(snapshot)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.result.retryBind") as? NSButton)
            .performClick(nil)
        XCTAssertEqual(controller.selectedSection, .display)
        XCTAssertEqual(
            box.commands,
            [.findAndBindDisplay, .setDisplayStyle(.balanced), .refreshNow, .unbindDisplay, .findAndBindDisplay]
        )
    }

    func testRegularSettingsIsMutuallyExclusiveWithFirstRunAndRoutesPathSaveThroughGlobalGate() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.preferences.customCodexPath = "/old/codex"
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        controller.selectSection(.settings)
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)

        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "settings.regular")).isHidden)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun")).isHidden)
        try XCTUnwrap(controller.view(withIdentifier: "settings.codex.mode.custom") as? NSButton)
            .performClick(nil)
        let path = try XCTUnwrap(
            controller.view(withIdentifier: "settings.customCodexPath") as? NSTextField
        )
        path.stringValue = "/new/codex"
        NSApp.sendAction(try XCTUnwrap(path.action), to: path.target, from: path)
        let save = try XCTUnwrap(controller.view(withIdentifier: "settings.action.save") as? NSButton)
        save.performClick(nil)
        var expected = snapshot.preferences
        expected.customCodexPath = "/new/codex"
        XCTAssertEqual(box.commands, [.savePreferences(expected)])
        XCTAssertFalse(controller.canMutatePreferences)

        controller.apply(snapshot)
        XCTAssertFalse(controller.canMutatePreferences)
        snapshot.preferences = expected
        snapshot.storageClassification = .stateWriteFailed
        controller.apply(box.tagged(snapshot))
        XCTAssertTrue(controller.canMutatePreferences)
        XCTAssertFalse(save.isEnabled, "authoritative committed receipt must settle the page pending state")
    }

    func testSettingsResetClearsBothRAMDraftsAndOldSnapshotDoesNotUnlockGate() throws {
        let prompt = ScriptedMainWindowPrompt()
        prompt.reset = true
        var snapshot = Self.unknownSnapshot
        snapshot.preferences.customCodexPath = "/old/codex"
        let controller = MainWindowController(snapshot: snapshot, confirmations: prompt)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)
        controller.selectSection(.contentStyle)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        title.stringValue = "DIRTY"
        NSApp.sendAction(try XCTUnwrap(title.action), to: title.target, from: title)

        controller.selectSection(.settings)
        try XCTUnwrap(controller.view(withIdentifier: "settings.action.reset") as? NSButton)
            .performClick(nil)

        XCTAssertEqual(box.commands, [.resetUsageInkData])
        XCTAssertFalse(controller.canMutatePreferences)
        XCTAssertEqual(title.stringValue, DisplayPreferences.default.title)
        controller.apply(snapshot)
        XCTAssertFalse(controller.canMutatePreferences)
        XCTAssertEqual(
            title.stringValue,
            DisplayPreferences.default.title,
            "old snapshot must not restore the cleared RAM draft"
        )
        snapshot.preferences = .default
        snapshot.showsFirstRunDisclosure = true
        snapshot.shouldPresentSettingsOnLaunch = true
        controller.apply(box.tagged(snapshot))
        XCTAssertFalse(controller.canMutatePreferences)
        XCTAssertTrue(controller.isOnboardingActive)
        XCTAssertEqual(controller.selectedSection, .settings)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun")).isHidden)
    }

    func testSettingsPageUsesTypedFailureEvenWhenSnapshotLooksHealthyAndExact() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.preferences.customCodexPath = "/old/codex"
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        controller.selectSection(.settings)
        let box = CommandBox()
        capturePreferenceMutations(from: controller, in: box)
        try XCTUnwrap(controller.view(withIdentifier: "settings.codex.mode.custom") as? NSButton)
            .performClick(nil)
        let path = try XCTUnwrap(
            controller.view(withIdentifier: "settings.customCodexPath") as? NSTextField
        )
        let save = try XCTUnwrap(
            controller.view(withIdentifier: "settings.action.save") as? NSButton
        )
        path.stringValue = "/retry/codex"
        NSApp.sendAction(try XCTUnwrap(path.action), to: path.target, from: path)
        save.performClick(nil)
        snapshot.preferences.customCodexPath = "/retry/codex"

        controller.apply(box.tagged(snapshot, outcome: .failed))

        XCTAssertEqual(path.stringValue, "/retry/codex")
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(controller.canRequestContentStyle)
    }

    func testResetFailureRestoresCommittedPreferencesInsteadOfLeavingDefaultDirtyDrafts() throws {
        let prompt = ScriptedMainWindowPrompt()
        prompt.reset = true
        var snapshot = Self.unknownSnapshot
        snapshot.preferences.title = "STORED"
        snapshot.preferences.customCodexPath = "/stored/codex"
        let controller = MainWindowController(snapshot: snapshot, confirmations: prompt)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)
        controller.selectSection(.settings)
        try XCTUnwrap(controller.view(withIdentifier: "settings.action.reset") as? NSButton)
            .performClick(nil)
        var failed = snapshot
        failed.storageClassification = .stateWriteFailed
        controller.apply(box.tagged(failed, outcome: .failed))

        XCTAssertTrue(controller.canMutatePreferences)
        XCTAssertTrue(controller.canRequestReset)
        controller.selectSection(.contentStyle)
        XCTAssertEqual(
            (controller.view(withIdentifier: "contentStyle.title") as? NSTextField)?.stringValue,
            "STORED"
        )
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton).isEnabled
        )
        controller.selectSection(.settings)
        XCTAssertEqual(
            (controller.view(withIdentifier: "settings.customCodexPath") as? NSTextField)?.stringValue,
            "/stored/codex"
        )
        XCTAssertFalse(
            try XCTUnwrap(controller.view(withIdentifier: "settings.action.save") as? NSButton).isEnabled
        )
    }

    func testOnboardingBlocksRegularSettingsAndDisplayStyleMutationSelectors() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)

        XCTAssertTrue(controller.isOnboardingActive)
        XCTAssertFalse(controller.requestDisplayStyle(.balanced))
        XCTAssertFalse(controller.canRequestReset)
        XCTAssertFalse(controller.requestReset(), "privacy already has the reset result shape")
        controller.showOverview()
        XCTAssertEqual(controller.selectedSection, .settings)
        controller.showDisplayDiagnostics()
        XCTAssertEqual(controller.selectedSection, .settings)
        controller.showAbout()
        XCTAssertEqual(controller.selectedSection, .settings)
        controller.selectSection(.overview)
        XCTAssertEqual(controller.selectedSection, .settings)
        controller.showSettings()
        XCTAssertEqual(controller.selectedSection, .settings)
        XCTAssertTrue(try XCTUnwrap(controller.view(withIdentifier: "settings.regular")).isHidden)
        XCTAssertFalse(try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun")).isHidden)
        XCTAssertEqual(box.commands, [])
    }

    func testStylePhaseResetFreezesOnboardingThenAcknowledgesToPrivacyOrRestoresOnFailure() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.showsFirstRunDisclosure = true
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)
        try XCTUnwrap(controller.view(withIdentifier: "settings.firstRun.continue") as? NSButton)
            .performClick(nil)
        snapshot.showsFirstRunDisclosure = false
        snapshot.binding = .bound
        snapshot.bleLink = .ready
        snapshot.previewInput = DisplayFrameFixtures.input()
        controller.apply(snapshot)
        let styleContinue = try XCTUnwrap(
            controller.view(withIdentifier: "onboarding.style.continue") as? NSButton
        )
        let regularTitle = try XCTUnwrap(
            controller.view(withIdentifier: "contentStyle.title") as? NSTextField
        )
        box.commands.removeAll()

        XCTAssertTrue(controller.requestReset())
        XCTAssertEqual(box.commands, [.resetUsageInkData])
        XCTAssertFalse(controller.canRequestFindAndBind)
        XCTAssertFalse(controller.canRequestRebuild)
        controller.findAndBindDisplay()
        XCTAssertFalse(controller.requestRebuild())
        XCTAssertEqual(box.commands, [.resetUsageInkData])
        XCTAssertEqual(controller.selectedSection, .settings)
        XCTAssertEqual(
            (controller.view(withIdentifier: "settings.firstRun.title") as? NSTextField)?.stringValue,
            "正在重置 UsageInk 数据"
        )
        XCTAssertFalse(regularTitle.isEnabled)
        XCTAssertFalse(
            try XCTUnwrap(
                controller.view(withIdentifier: "settings.customCodexPath") as? NSTextField
            ).isEnabled
        )
        styleContinue.performClick(nil)
        XCTAssertEqual(box.commands, [.resetUsageInkData])
        controller.apply(snapshot)
        XCTAssertEqual(controller.selectedSection, .settings)

        var failed = snapshot
        failed.storageClassification = .stateWriteFailed
        controller.apply(box.tagged(failed, outcome: .failed))
        XCTAssertEqual(controller.selectedSection, .contentStyle)
        XCTAssertTrue(controller.canRequestReset)
        XCTAssertTrue(regularTitle.isEnabled)
        XCTAssertTrue(styleContinue.isEnabled)
        controller.apply(box.tagged(failed, outcome: .failed))
        XCTAssertEqual(controller.selectedSection, .contentStyle)
        XCTAssertTrue(controller.requestReset())
        XCTAssertEqual(box.commands.last, .resetUsageInkData)

        var acknowledged = snapshot
        acknowledged.preferences = .default
        acknowledged.displayStyle = .quotaFocus
        acknowledged.binding = .unbound
        acknowledged.bleLink = .unbound
        acknowledged.showsFirstRunDisclosure = true
        acknowledged.shouldPresentSettingsOnLaunch = true
        controller.apply(box.tagged(acknowledged))
        XCTAssertTrue(controller.isOnboardingActive)
        XCTAssertEqual(controller.selectedSection, .settings)
        XCTAssertEqual(
            (controller.view(withIdentifier: "settings.firstRun.title") as? NSTextField)?.stringValue,
            "UsageInk 如何处理数据"
        )
    }

    func testSettingsRebuildAndResetRequirePromptsThenUseMainWindowRoutes() throws {
        let prompt = ScriptedMainWindowPrompt()
        let controller = MainWindowController(snapshot: Self.unknownSnapshot, confirmations: prompt)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)
        controller.selectSection(.settings)
        let rebuild = try XCTUnwrap(controller.view(withIdentifier: "settings.action.rebuild") as? NSButton)
        let reset = try XCTUnwrap(controller.view(withIdentifier: "settings.action.reset") as? NSButton)

        rebuild.performClick(nil)
        reset.performClick(nil)
        XCTAssertEqual(box.commands, [])
        prompt.rebuild = true
        prompt.reset = true
        rebuild.performClick(nil)
        reset.performClick(nil)
        XCTAssertEqual(box.commands, [.rebuildLocalMetrics, .resetUsageInkData])
    }

    func testContentStyleAndSettingsSavesRebaseAcrossBothOwnershipDirections() throws {
        var snapshot = Self.unknownSnapshot
        snapshot.preferences.customCodexPath = "/old/codex"
        let controller = MainWindowController(snapshot: snapshot)
        defer { controller.hostedWindow?.orderOut(nil) }
        let box = CommandBox()
        controller.submit = { box.commands.append($0) }
        capturePreferenceMutations(from: controller, in: box)

        controller.selectSection(.contentStyle)
        let title = try XCTUnwrap(controller.view(withIdentifier: "contentStyle.title") as? NSTextField)
        title.stringValue = "DESK"
        NSApp.sendAction(try XCTUnwrap(title.action), to: title.target, from: title)
        try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton).performClick(nil)
        var styled = snapshot.preferences
        styled.title = "DESK"
        XCTAssertEqual(box.commands, [.savePreferences(styled)])
        snapshot.preferences = styled
        controller.apply(box.tagged(snapshot))

        controller.selectSection(.settings)
        try XCTUnwrap(controller.view(withIdentifier: "settings.codex.mode.custom") as? NSButton)
            .performClick(nil)
        let path = try XCTUnwrap(
            controller.view(withIdentifier: "settings.customCodexPath") as? NSTextField
        )
        path.stringValue = "/new/codex"
        NSApp.sendAction(try XCTUnwrap(path.action), to: path.target, from: path)
        try XCTUnwrap(controller.view(withIdentifier: "settings.action.save") as? NSButton)
            .performClick(nil)
        styled.customCodexPath = "/new/codex"
        XCTAssertEqual(box.commands.last, .savePreferences(styled))

        snapshot.preferences = styled
        controller.apply(box.tagged(snapshot))
        controller.selectSection(.contentStyle)
        title.stringValue = "SECOND"
        NSApp.sendAction(try XCTUnwrap(title.action), to: title.target, from: title)
        try XCTUnwrap(controller.view(withIdentifier: "contentStyle.save") as? NSButton).performClick(nil)
        styled.title = "SECOND"
        XCTAssertEqual(box.commands.last, .savePreferences(styled))
    }

    private static var unknownSnapshot: RuntimeSnapshot {
        RuntimeSnapshot(
            statusSummary: "— · Local activity unknown",
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false
        )
    }

    private static let contentStyleEditableControlIdentifiers = [
        "contentStyle.style", "contentStyle.title", "contentStyle.quotaOrder", "contentStyle.tpsWindow",
        "contentStyle.dateFormat", "contentStyle.language", "contentStyle.redAccent",
        "contentStyle.redThreshold", "contentStyle.redThreshold.stepper",
        "contentStyle.module.title", "contentStyle.module.plan", "contentStyle.module.quota",
        "contentStyle.module.today", "contentStyle.module.weekTokens", "contentStyle.module.cache",
        "contentStyle.module.tps", "contentStyle.module.updated", "contentStyle.module.status",
    ]

    private func capturePreferenceMutations(
        from controller: MainWindowController,
        in box: CommandBox
    ) {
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
    }

    private func applySearch(_ query: String, on controller: MainWindowController) throws {
        let field = try XCTUnwrap(
            controller.hostedWindow?.toolbar?.items
                .compactMap { $0 as? NSSearchToolbarItem }
                .first { $0.itemIdentifier.rawValue == "main.search" }?
                .searchField
        )
        field.stringValue = query
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(field.action), to: field.target, from: field))
    }

    private func layoutMainWindow(_ window: NSWindow, width: CGFloat) {
        let size = NSSize(width: width, height: 820)
        window.setContentSize(size)
        window.contentView?.setFrameSize(size)
        window.contentView?.layoutSubtreeIfNeeded()
        if let split = window.contentViewController as? NSSplitViewController {
            split.view.setFrameSize(size)
            split.splitView.setPosition(220, ofDividerAt: 0)
            split.view.layoutSubtreeIfNeeded()
        }
    }

    private func layoutReadingHost(_ host: NSView, width: CGFloat) {
        host.frame = NSRect(x: 0, y: 0, width: width, height: 820)
        host.layoutSubtreeIfNeeded()
    }

    private func assertReadingColumn(_ column: NSView, in host: NSView, expectedWidth: CGFloat) {
        let frame = column.convert(column.bounds, to: host)
        XCTAssertEqual(frame.width, expectedWidth, accuracy: 0.5)
        XCTAssertEqual(frame.midX, host.bounds.midX, accuracy: 1)
        XCTAssertGreaterThanOrEqual(frame.minX, host.bounds.minX + 28)
        XCTAssertLessThanOrEqual(frame.maxX, host.bounds.maxX - 28)
    }

    private func visibleSidebarTitles(in sidebar: NSStackView) -> [String] {
        sidebar.arrangedSubviews.compactMap { view in
            guard let button = view as? NSButton, !button.isHidden else { return nil }
            return button.title
        }
    }

    private static func ancestryContainsGlass(from view: NSView) -> Bool {
        let glassClass = NSClassFromString("NSGlassEffectView")
        var current: NSView? = view
        while let node = current {
            if let glassClass, node.isKind(of: glassClass) {
                return true
            }
            current = node.superview
        }
        return false
    }

    private static func enclosingGroupedSurface(from view: NSView) -> NativeGroupedSurface? {
        var current: NSView? = view
        while let node = current {
            if let surface = node as? NativeGroupedSurface {
                return surface
            }
            current = node.superview
        }
        return nil
    }

    private static func count(identifier: String, in view: NSView) -> Int {
        var result = view.identifier?.rawValue == identifier ? 1 : 0
        for child in view.subviews {
            result += count(identifier: identifier, in: child)
        }
        return result
    }

    private func assertCard(
        _ controller: MainWindowController,
        identifier: String,
        text: String,
        color: NSColor
    ) {
        let status = controller.view(withIdentifier: "\(identifier).status") as? NSTextField
        XCTAssertEqual(status?.stringValue, text)
        XCTAssertEqual(status?.textColor, color)
        let icon = controller.view(withIdentifier: "\(identifier).icon") as? NSImageView
        XCTAssertEqual(icon?.contentTintColor, color)
    }

    private enum PreviewColor {
        case black
        case red
    }

    private func inkPixelCount(in image: NSImage, color: PreviewColor) throws -> Int {
        var proposed = NSRect(origin: .zero, size: image.size)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: &proposed, context: nil, hints: nil))
        let data = try XCTUnwrap(cgImage.dataProvider?.data)
        let bytes = CFDataGetBytePtr(data)!
        var count = 0
        for y in 0..<cgImage.height {
            for x in 0..<cgImage.width {
                let offset = y * cgImage.bytesPerRow + x * 4
                let red = bytes[offset]
                let green = bytes[offset + 1]
                let blue = bytes[offset + 2]
                switch color {
                case .black where red < 60 && green < 60 && blue < 60:
                    count += 1
                case .red where red > 140 && green < 80 && blue < 80:
                    count += 1
                default:
                    break
                }
            }
        }
        return count
    }
}

@MainActor
private final class CommandBox: @unchecked Sendable {
    var command: RuntimeCommand?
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
private final class ScriptedMainWindowPrompt: ConfirmationPrompting {
    var unbind = false
    var rebuild = false
    var reset = false
    var requestedPin: UInt8?
    var confirmWakeup = false
    private(set) var requestedCurrentPin: UInt8?
    private(set) var confirmedFrom: UInt8?
    private(set) var confirmedTo: UInt8?

    func confirmUnbindDisplay() -> Bool { unbind }
    func confirmRebuildLocalMetrics() -> Bool { rebuild }
    func confirmResetUsageInkData() -> Bool { reset }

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
