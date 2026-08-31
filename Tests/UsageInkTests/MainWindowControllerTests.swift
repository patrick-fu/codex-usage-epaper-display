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
        XCTAssertEqual(
            (controller.view(withIdentifier: "section.settings.title") as? NSTextField)?.stringValue,
            "UsageInk 如何处理数据"
        )
        for identifier in [
            "settings.firstRun.localRead",
            "settings.firstRun.localStorage",
            "settings.firstRun.publicOutput",
        ] {
            XCTAssertNotNil(controller.view(withIdentifier: identifier))
        }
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
                withIdentifier: "display.candidate.12345678-1234-1234-1234-123456789abc"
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
            XCTAssertEqual((controller.view(withIdentifier: identifier) as? NSTextField)?.stringValue, section.title)
        }
    }

    func testStatusCardsResolveDynamicColorInDarkAppearance() throws {
        let controller = MainWindowController(snapshot: Self.unknownSnapshot)
        let window = try XCTUnwrap(controller.hostedWindow)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView?.viewDidChangeEffectiveAppearance()
        let card = try XCTUnwrap(controller.view(withIdentifier: "overview.card.account"))
        let aquaBackground = try XCTUnwrap(card.layer?.backgroundColor)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView?.viewDidChangeEffectiveAppearance()
        let darkBackground = try XCTUnwrap(card.layer?.backgroundColor)
        XCTAssertNotEqual(aquaBackground, darkBackground)
        XCTAssertEqual(window.backgroundColor, .windowBackgroundColor)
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
        XCTAssertEqual(
            box.commands,
            [.findAndBindDisplay, .bindDisplay(candidate.identifier), .setDisplayStyle(.activityFocus), .refreshNow]
        )

        snapshot.displayStyle = .activityFocus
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
        XCTAssertEqual(
            (controller.view(withIdentifier: "sidebar.overview") as? NSButton)?.contentTintColor,
            .controlAccentColor,
            "步骤 4 只高亮概览，不能在 CTA 前切换实际内容"
        )
        XCTAssertTrue(controller.hostedWindow === firstWindow)
        try XCTUnwrap(controller.view(withIdentifier: "onboarding.result.openOverview") as? NSButton)
            .performClick(nil)
        XCTAssertEqual(controller.selectedSection, .overview)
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
        XCTAssertEqual(box.commands, [.findAndBindDisplay, .setDisplayStyle(.quotaFocus), .refreshNow])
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

    private static var unknownSnapshot: RuntimeSnapshot {
        RuntimeSnapshot(
            statusSummary: "— · Local activity unknown",
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false
        )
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
}
