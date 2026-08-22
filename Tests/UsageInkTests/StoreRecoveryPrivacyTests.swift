import AppKit
import XCTest
@testable import UsageInk

final class StoreRecoveryPrivacyTests: XCTestCase {
    private let desk = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
    private let now = Date(timeIntervalSince1970: 1_787_356_800)

    override func setUp() {
        super.setUp()
        DiagnosticsLog.resetForTests()
    }

    override func tearDown() {
        DiagnosticsLog.resetForTests()
        super.tearDown()
    }

    func testUnbindClearsBindingTrustAndKeepsPreferencesAndActivity() throws {
        let harness = try RecoveryHarness(now: now)
        try seedActivity(harness, input: 5, output: 1)
        try seedState(harness) { state in
            state.preferences.displayStyle = .balanced
            state.preferences.title = "DESK BOARD"
            state.setupDone = true
            state.refreshRecord = RefreshRecord(
                lastSucceededFingerprint: "abc123",
                lastSuccessfulRefreshAt: 1_787_356_800
            )
            state.localActivity = LocalActivitySourceRecord(
                lastSuccessfulObservationAt: Int(now.timeIntervalSince1970),
                availability: .fresh,
                failure: nil
            )
        }

        waitStart(harness)
        XCTAssertEqual(harness.box.snapshot?.localActivity.todayTokens, 6)
        bindReady(harness)

        let unbound = waitFor(harness, "unbind") { $0.binding == .unbound && $0.bleLink == .unbound }
        harness.runtime.submit(.unbindDisplay)
        wait(for: [unbound], timeout: 1.0)

        XCTAssertEqual(harness.box.snapshot?.displayStyle, .balanced)
        XCTAssertEqual(harness.box.snapshot?.panelTrust, .invalid)
        XCTAssertFalse(harness.box.snapshot?.hasReadyWakeupConfiguration ?? true)
        XCTAssertEqual(harness.box.snapshot?.localActivity.todayTokens, 6)

        let state = try loadedState(harness)
        XCTAssertNil(state.boundDisplay)
        XCTAssertFalse(state.setupDone)
        XCTAssertNil(state.refreshRecord.lastSucceededFingerprint)
        XCTAssertNil(state.refreshRecord.lastSuccessfulRefreshAt)
        XCTAssertEqual(state.preferences.displayStyle, .balanced)
        XCTAssertEqual(state.preferences.title, "DESK BOARD")
        XCTAssertEqual(state.localActivity.availability, .fresh)
        XCTAssertEqual(try ActivityStore(root: harness.root).loadFactsForTests().first?.inputDelta, 5)
        assertNoForbiddenOpcodes(harness.radio.writes)
        assertNoWipeOpcode(harness)
        assertCodexHomeUntouched(harness)
    }

    func testRebuildReplacesOnlyDerivedActivity() throws {
        let harness = try RecoveryHarness(now: now)
        try seedActivity(harness, input: 3, output: 1)
        try seedState(harness) { state in
            state.preferences.displayStyle = .activityFocus
            state.boundDisplay = BoundDisplayRecord(identifier: desk.uuidString, displayName: "Desk")
            state.account.planType = "pro"
            state.account.availability = .fresh
            state.refreshRecord.lastSucceededFingerprint = "keep-fingerprint"
            state.localActivity = LocalActivitySourceRecord(
                lastSuccessfulObservationAt: Int(now.timeIntervalSince1970),
                availability: .fresh,
                failure: nil
            )
        }
        waitStart(harness)
        XCTAssertEqual(harness.box.snapshot?.localActivity.todayTokens, 4)

        try ActivityFixtures.writeRollout(
            home: harness.home,
            layer: .sessions,
            basename: ActivityFixtures.rolloutName(),
            lines: [ActivityFixtures.tokenLine(
                timestamp: "2026-08-22T00:00:00.000Z",
                input: 9,
                cached: 0,
                output: 3
            )]
        )

        let rebuilt = waitFor(harness, "rebuilt") { $0.localActivity.todayTokens == 12 }
        harness.runtime.submit(.rebuildLocalMetrics)
        wait(for: [rebuilt], timeout: 1.0)

        let state = try loadedState(harness)
        XCTAssertEqual(state.preferences.displayStyle, .activityFocus)
        XCTAssertEqual(state.boundDisplay?.identifier, desk.uuidString)
        XCTAssertEqual(state.account.planType, "pro")
        XCTAssertEqual(state.refreshRecord.lastSucceededFingerprint, "keep-fingerprint")
        XCTAssertEqual(state.localActivity.availability, .fresh)
        XCTAssertEqual(harness.box.snapshot?.localActivity.todayTokens, 12)
        XCTAssertEqual(try ActivityStore(root: harness.root).loadFactsForTests().first?.outputDelta, 3)
        assertCodexHomeUntouched(harness)
    }

    func testResetClearsBothStoresAndLeavesCodexAndFirmwareAlone() throws {
        let harness = try RecoveryHarness(now: now)
        try seedActivity(harness, input: 8, output: 2)
        try seedState(harness) { state in
            state.preferences.title = "KEEP UNTIL RESET"
            state.preferences.displayStyle = .balanced
            state.setupDone = true
            state.refreshRecord.lastSucceededFingerprint = "gone"
        }
        waitStart(harness)
        bindReady(harness)
        XCTAssertEqual(harness.box.snapshot?.binding, .bound)

        let reset = waitFor(harness, "reset") {
            $0.binding == .unbound && $0.showsFirstRunDisclosure && $0.preferences == .default
        }
        harness.runtime.submit(.resetUsageInkData)
        wait(for: [reset], timeout: 1.0)

        XCTAssertEqual(harness.box.snapshot?.panelTrust, .invalid)
        XCTAssertEqual(harness.box.snapshot?.binding, .unbound)
        XCTAssertEqual(harness.box.snapshot?.preferences, .default)
        XCTAssertNil(harness.box.snapshot?.storageClassification)
        switch PersistenceStore(root: harness.root).load() {
        case .missing:
            break
        case .loaded(let state):
            XCTAssertEqual(state.preferences, .default)
            XCTAssertNil(state.boundDisplay)
            XCTAssertFalse(state.setupDone)
            XCTAssertNil(state.refreshRecord.lastSucceededFingerprint)
        default:
            XCTFail("reset must load defaults")
        }
        assertNoWipeOpcode(harness)
        assertCodexHomeUntouched(harness)
        assertNoRenderArtifacts(harness.root)
        assertStoreOmitsSecrets(harness.root, customCodexPath: nil)
    }

    func testUnbindAndResetAbortInFlightTransferWithoutWipeOpcode() throws {
        let harness = try RecoveryHarness(now: now)
        try seedState(harness)
        waitStart(harness)
        bindReady(harness, settleRefresh: false)

        harness.radio.holdWriteAcknowledgements = true
        harness.runtime.submit(.refreshNow)
        waitUntil { harness.radio.writes.contains { $0.opcode == DisplayLinkUUIDs.writeImageOpcode } }
        let writesDuringTransfer = harness.radio.writes.count
        XCTAssertEqual(harness.box.snapshot?.panelTrust, .invalid)

        let unbound = waitFor(harness, "unbind-during-transfer") { $0.binding == .unbound }
        harness.runtime.submit(.unbindDisplay)
        wait(for: [unbound], timeout: 1.0)
        harness.radio.dropDeferredWriteAcknowledgements()
        harness.clock.advance(15)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(harness.box.snapshot?.panelTrust, .invalid)
        XCTAssertEqual(harness.box.snapshot?.binding, .unbound)
        XCTAssertFalse(harness.radio.writes.dropFirst(writesDuringTransfer).contains { $0.opcode == 0x99 })
        assertNoForbiddenOpcodes(harness.radio.writes)

        let second = try RecoveryHarness(now: now)
        try seedState(second)
        waitStart(second)
        bindReady(second, settleRefresh: false)
        second.radio.holdWriteAcknowledgements = true
        second.runtime.submit(.refreshNow)
        waitUntil { second.radio.writes.contains { $0.opcode == DisplayLinkUUIDs.writeImageOpcode } }
        let reset = waitFor(second, "reset-during-transfer") { $0.binding == .unbound && $0.showsFirstRunDisclosure }
        second.runtime.submit(.resetUsageInkData)
        wait(for: [reset], timeout: 1.0)
        second.radio.dropDeferredWriteAcknowledgements()
        second.clock.advance(15)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(second.box.snapshot?.panelTrust, .invalid)
        assertNoWipeOpcode(second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.root.appendingPathComponent("state.json").path))
    }

    func testCorruptJSONAndUnknownSchemaFollowBoundedRecovery() throws {
        let corrupt = try RecoveryHarness(now: now)
        try FileManager.default.createDirectory(at: corrupt.root, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: corrupt.root.appendingPathComponent("state.json"))
        waitStart(corrupt)
        XCTAssertEqual(corrupt.box.snapshot?.storageClassification, .stateCorrupt)
        XCTAssertEqual(corrupt.box.snapshot?.preferences, .default)
        XCTAssertTrue(corrupt.box.snapshot?.shouldPresentSettingsOnLaunch ?? false)
        let quarantine = corrupt.root.appendingPathComponent("state.json.quarantine")
        XCTAssertEqual(try String(contentsOf: quarantine, encoding: .utf8), "{")
        let attributes = try FileManager.default.attributesOfItem(atPath: quarantine.path)
        XCTAssertEqual(attributes[.posixPermissions] as? NSNumber, 0o600)

        let newer = try RecoveryHarness(now: now)
        try FileManager.default.createDirectory(at: newer.root, withIntermediateDirectories: true)
        let original = "{\"schemaVersion\":9,\"keep\":true}"
        let url = newer.root.appendingPathComponent("state.json")
        try Data(original.utf8).write(to: url)
        waitStart(newer)
        XCTAssertEqual(newer.box.snapshot?.storageClassification, .stateVersionUnsupported)
        XCTAssertFalse(newer.box.snapshot?.isPersistenceWritable ?? true)
        newer.runtime.submit(.savePreferences(.default))
        waitSettled()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
        let reset = waitFor(newer, "reset-unsupported") { $0.isPersistenceWritable && $0.showsFirstRunDisclosure }
        newer.runtime.submit(.resetUsageInkData)
        wait(for: [reset], timeout: 1.0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testSQLiteIntegrityFailureRebuildsOnlyDerivedData() throws {
        let harness = try RecoveryHarness(now: now)
        try seedActivity(harness, input: 7, output: 2)
        try seedState(harness) { state in
            state.preferences.title = "KEEP STATE"
            state.preferences.displayStyle = .balanced
            state.localActivity = LocalActivitySourceRecord(
                lastSuccessfulObservationAt: Int(now.timeIntervalSince1970),
                availability: .fresh,
                failure: nil
            )
        }
        try Data("not a database".utf8).write(to: harness.root.appendingPathComponent("activity.sqlite"))
        waitStart(harness)
        XCTAssertEqual(harness.box.snapshot?.preferences.title, "KEEP STATE")
        XCTAssertEqual(harness.box.snapshot?.localActivity.todayTokens, 9)
        let state = try loadedState(harness)
        XCTAssertEqual(state.preferences.title, "KEEP STATE")
        XCTAssertEqual(state.preferences.displayStyle, .balanced)
        XCTAssertEqual(harness.box.snapshot?.localActivity.availability, .fresh)
        XCTAssertEqual(try ActivityStore(root: harness.root).loadFactsForTests().first?.inputDelta, 7)
    }

    func testDiagnosticsAreAllowlistedAndStoresOmitSecrets() throws {
        let harness = try RecoveryHarness(now: now)
        let line = ActivityFixtures.tokenLine(
            timestamp: "2026-08-22T00:00:00.000Z",
            input: 4,
            output: 2
        ).replacingOccurrences(
            of: "\"type\":\"token_count\"",
            with: "\"type\":\"token_count\",\"email\":\"user@example.com\",\"prompt\":\"SECRET_PROMPT\",\"api_key\":\"sk-live-secret\""
        )
        try ActivityFixtures.writeRollout(
            home: harness.home,
            layer: .sessions,
            basename: ActivityFixtures.rolloutName(),
            lines: [line]
        )
        _ = ActivityFixtures.ingest(home: harness.home, root: harness.root, now: now)
        try seedState(harness) { state in
            state.account.planType = "pro"
            state.account.windows = [
                UsageWindowRecord(slot: "primary", usedPercent: 12, windowDurationMins: 300, resetsAt: 1_800_000_000)
            ]
        }
        waitStart(harness)
        bindReady(harness)
        assertStoreOmitsSecrets(harness.root, customCodexPath: nil)
        harness.runtime.submit(.unbindDisplay)
        waitUntil { harness.box.snapshot?.binding == .unbound }
        harness.runtime.submit(.rebuildLocalMetrics)
        waitSettled()
        harness.runtime.submit(.resetUsageInkData)
        waitUntil { harness.box.snapshot?.showsFirstRunDisclosure == true }

        XCTAssertFalse(DiagnosticsLog.recorded.isEmpty)
        for event in DiagnosticsLog.recorded {
            let lines = DiagnosticsLog.publicLines(for: event)
            XCTAssertFalse(lines.isEmpty)
            for line in lines {
                assertClosedDiagnosticsLine(line)
                for token in forbiddenTokens() {
                    XCTAssertFalse(line.contains(token), "log line \(line) leaked \(token)")
                }
                XCTAssertFalse(line.contains(ActivityFixtures.sourceKeyA))
                XCTAssertFalse(line.contains("/tmp/"))
                XCTAssertFalse(line.contains("/Users/"))
                XCTAssertFalse(line.contains("SECRET"))
                XCTAssertFalse(line.contains("secret-plan"))
                XCTAssertFalse(line.contains("usedPercent"))
            }
        }
        try assertDiagnosticsAPIHasNoArbitraryStringEntry()

        let sqlite = try Data(contentsOf: harness.home.appendingPathComponent("sessions/\(ActivityFixtures.rolloutName())"))
        XCTAssertTrue(String(decoding: sqlite, as: UTF8.self).contains("SECRET_PROMPT"))
        assertStoreOmitsSecrets(harness.root, customCodexPath: nil)
        assertNoRenderArtifacts(harness.root)
    }

    func testDiagnosticsPublicLinesUseClosedTypedFields() throws {
        let event = DiagnosticsEvent(
            category: .persistence,
            failureClassification: .databaseIntegrityFailed,
            canonicalState: .rebuildDerived,
            schemaVersion: .v1,
            fieldPresent: true,
            retryIndex: 2,
            firmwareVersion: 5,
            jsonrpcCode: -32600,
            rpcMethod: .accountRateLimitsRead,
            durationBucket: .oneToFiveSeconds
        )
        XCTAssertEqual(
            DiagnosticsLog.publicLines(for: event),
            [
                "persistence",
                "failureClassification=databaseIntegrityFailed",
                "canonicalState=rebuildDerived",
                "schemaVersion=1",
                "fieldPresent=true",
                "retryIndex=2",
                "firmwareVersion=5",
                "jsonrpcCode=-32600",
                "rpcMethod=account/rateLimits/read",
                "durationBucket=1sTo5s",
            ]
        )
        for line in DiagnosticsLog.publicLines(for: event) {
            assertClosedDiagnosticsLine(line)
            XCTAssertFalse(line.contains("/tmp/"))
            XCTAssertFalse(line.contains("/Users/"))
            XCTAssertFalse(line.contains("secret-plan"))
            XCTAssertFalse(line.contains("usedPercent"))
        }
        try assertDiagnosticsAPIHasNoArbitraryStringEntry()
    }

    func testActivityIntegrityFailureClassifiesAndRebuilds() throws {
        let home = try ActivityFixtures.makeHome()
        let root = try ActivityFixtures.makeStoreRoot()
        addTeardownBlock {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: root)
        }
        try ActivityFixtures.writeRollout(
            home: home,
            layer: .sessions,
            basename: ActivityFixtures.rolloutName(),
            lines: [ActivityFixtures.tokenLine(timestamp: "2026-08-22T00:00:00.000Z", input: 2, output: 2)]
        )
        DiagnosticsLog.resetForTests()
        var state = ProductState.default
        state.preferences.title = "KEEP STATE"
        try PersistenceStore(root: root).save(state)
        let store = ActivityStore(root: root)
        store.remainingIntegrityFailures = 1
        let observation = store.ingest(
            codexHome: home,
            pollStart: now,
            now: now,
            calendar: ActivityFixtures.calendar(timeZone: TimeZone(secondsFromGMT: 0)!),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            tpsWindowMinutes: 15,
            prior: .unknown
        )
        XCTAssertEqual(observation.todayTokens, 4)
        XCTAssertTrue(
            DiagnosticsLog.recorded.contains { event in
                event.category == .activity
                    && event.canonicalState == .rebuildDerived
                    && event.failureClassification == .databaseIntegrityFailed
            }
        )
        switch PersistenceStore(root: root).load() {
        case .loaded(let loaded):
            XCTAssertEqual(loaded.preferences.title, "KEEP STATE")
        default:
            XCTFail("product state must survive derived rebuild")
        }

        DiagnosticsLog.resetForTests()
        let failingRoot = try ActivityFixtures.makeStoreRoot()
        addTeardownBlock {
            try? FileManager.default.removeItem(at: failingRoot)
        }
        var failingState = ProductState.default
        failingState.preferences.title = "KEEP STATE"
        try PersistenceStore(root: failingRoot).save(failingState)
        let failing = ActivityStore(root: failingRoot)
        failing.remainingIntegrityFailures = 2
        let unavailable = failing.ingest(
            codexHome: home,
            pollStart: now,
            now: now,
            calendar: ActivityFixtures.calendar(timeZone: TimeZone(secondsFromGMT: 0)!),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            tpsWindowMinutes: 15,
            prior: .unknown
        )
        XCTAssertEqual(unavailable.availability, .unavailable)
        XCTAssertNil(unavailable.todayTokens)
        XCTAssertEqual(failing.lastStorageClassification, .databaseIntegrityFailed)
        XCTAssertTrue(failing.didRebuildDerivedDatabase)
        XCTAssertTrue(
            DiagnosticsLog.recorded.contains { event in
                event.category == .activity
                    && event.canonicalState == .rebuildDerived
                    && event.failureClassification == .databaseIntegrityFailed
            }
        )
        switch PersistenceStore(root: failingRoot).load() {
        case .loaded(let loaded):
            XCTAssertEqual(loaded.preferences.title, "KEEP STATE")
        default:
            XCTFail("product state must remain after derived integrity exhaustion")
        }
    }

    func testAboutAndReadmeDiscloseEnglishChineseAndBackupExclusion() throws {
        let about = AboutCopy.bilingual(version: "0.1.0")
        let disclosure = FirstRunDisclosure.bilingualText
        let readme = try String(
            contentsOf: RepoRoot.url().appendingPathComponent("README.md"),
            encoding: .utf8
        )
        XCTAssertTrue(about.hasPrefix("Version 0.1.0"))
        for text in [about, disclosure, readme] {
            let parts = text.components(separatedBy: "\n\n").filter { !$0.hasPrefix("Version ") }
            XCTAssertGreaterThanOrEqual(parts.count, 2, "missing bilingual split")
            let english = parts.first { $0.contains("UsageInk keeps only two local stores") } ?? parts[parts.count - 2]
            let chinese = parts.first { $0.contains("仅为当前 macOS 用户保留两个本地存储") } ?? parts[parts.count - 1]
            XCTAssertTrue(english.contains("state.json"))
            XCTAssertTrue(english.contains("activity.sqlite"))
            XCTAssertTrue(english.contains("sessions"))
            XCTAssertTrue(english.contains("archived_sessions"))
            XCTAssertTrue(english.contains("token_count"))
            XCTAssertTrue(english.contains("~/.codex"))
            XCTAssertTrue(english.contains("Unbind"))
            XCTAssertTrue(english.contains("telemetry"))
            XCTAssertTrue(english.contains("OpenAI"))
            XCTAssertTrue(english.contains("Backup exclusion is a request, not a Time Machine or backup guarantee"))
            XCTAssertFalse(english.contains("重建本机指标"))
            XCTAssertTrue(chinese.contains("state.json"))
            XCTAssertTrue(chinese.contains("activity.sqlite"))
            XCTAssertTrue(chinese.contains("sessions"))
            XCTAssertTrue(chinese.contains("archived_sessions"))
            XCTAssertTrue(chinese.contains("token_count"))
            XCTAssertTrue(chinese.contains("~/.codex"))
            XCTAssertTrue(chinese.contains("解除绑定"))
            XCTAssertTrue(chinese.contains("遥测"))
            XCTAssertTrue(chinese.contains("OpenAI"))
            XCTAssertTrue(chinese.contains("备份排除只是应用请求，不是对时间机器或其他备份产品的保证"))
            XCTAssertFalse(chinese.contains("Backup exclusion"))
        }
    }

    @MainActor
    func testDatabaseClassificationsDirectRebuildAndProductStateUsesReset() throws {
        for classification in [
            StorageClassification.databaseOpenFailed,
            .databaseIntegrityFailed,
            .databaseTransactionFailed,
        ] {
            let text = try XCTUnwrap(StorageStatusCopy.bilingual(for: classification))
            let parts = text.components(separatedBy: "\n\n")
            XCTAssertEqual(parts.count, 2, classification.rawValue)
            XCTAssertTrue(parts[0].contains("Rebuild Local Metrics"), classification.rawValue)
            XCTAssertFalse(parts[0].contains("Reset UsageInk Data"), classification.rawValue)
            XCTAssertTrue(parts[1].contains("重建本机指标"), classification.rawValue)
            XCTAssertFalse(parts[1].contains("重置 UsageInk 数据"), classification.rawValue)
        }
        let corrupt = try XCTUnwrap(StorageStatusCopy.bilingual(for: .stateCorrupt))
        XCTAssertTrue(corrupt.contains("Reset UsageInk Data"))
        XCTAssertTrue(corrupt.contains("重置 UsageInk 数据"))
        XCTAssertFalse(corrupt.contains("Rebuild Local Metrics"))
        XCTAssertFalse(corrupt.contains("重建本机指标"))
        let unsupported = try XCTUnwrap(StorageStatusCopy.bilingual(for: .stateVersionUnsupported))
        XCTAssertTrue(unsupported.contains("Reset UsageInk Data"))
        XCTAssertFalse(unsupported.contains("Rebuild Local Metrics"))

        let panel = SettingsPanelController()
        var snapshot = RuntimeSnapshot(
            statusSummary: "—",
            binding: .unbound,
            displayStyle: .quotaFocus,
            hasReadyWakeupConfiguration: false,
            storageClassification: .databaseIntegrityFailed
        )
        panel.apply(snapshot)
        XCTAssertTrue(panel.storageStatusText.contains("Rebuild Local Metrics"))
        XCTAssertTrue(panel.storageStatusText.contains("重建本机指标"))
        XCTAssertFalse(panel.storageStatusText.contains("Reset UsageInk Data"))
        XCTAssertFalse(panel.storageStatusText.contains("重置 UsageInk 数据"))
        snapshot.storageClassification = .stateCorrupt
        panel.apply(snapshot)
        XCTAssertTrue(panel.storageStatusText.contains("Reset UsageInk Data"))
        XCTAssertFalse(panel.storageStatusText.contains("Rebuild Local Metrics"))
    }

    func testUnbindDropsInFlightPollCompletion() throws {
        let pollEntered = DispatchSemaphore(value: 0)
        let releasePoll = DispatchSemaphore(value: 0)
        let harness = try RecoveryHarness(now: now) { queue in
            CodexPollingDependencies(
                isEnabled: true,
                appVersion: "0.1.0",
                now: Date.init,
                resolve: { _ in
                    .success(CodexResolvedBinary(path: "/tmp/fake-codex", version: .minimum))
                },
                poll: { _, _, completion in
                    DispatchQueue.global(qos: .userInitiated).async {
                        pollEntered.signal()
                        releasePoll.wait()
                        completion(
                            .success(
                                CodexUsageSnapshot(
                                    planType: "secret-plan",
                                    windows: [
                                        UsageWindowObservation(
                                            slot: .primary,
                                            usedPercent: 41,
                                            windowDurationMins: 300,
                                            resetsAt: 1_800_000_000
                                        )
                                    ]
                                )
                            )
                        )
                    }
                },
                probeQueue: queue
            )
        }
        try seedState(harness) { state in
            state.boundDisplay = BoundDisplayRecord(identifier: desk.uuidString, displayName: "Desk")
        }
        waitStart(harness)
        waitUntil { harness.box.snapshot?.binding == .bound }
        XCTAssertEqual(pollEntered.wait(timeout: .now() + 1.0), .success)
        harness.runtime.submit(.unbindDisplay)
        waitUntil { harness.box.snapshot?.binding == .unbound }
        releasePoll.signal()
        waitSettled()
        XCTAssertNotEqual(harness.box.snapshot?.account.planType, "secret-plan")
        XCTAssertFalse(harness.box.snapshot?.account.windows.contains { $0.usedPercent == 41 } ?? false)
        switch PersistenceStore(root: harness.root).load() {
        case .missing:
            break
        case .loaded(let state):
            XCTAssertNotEqual(state.account.planType, "secret-plan")
            XCTAssertFalse(state.account.windows.contains { $0.usedPercent == 41 })
        default:
            XCTFail("unbind must not persist the late Poll")
        }
    }

    func testUnbindDropsDisconnectRecoveryAndRefreshWriteback() throws {
        let harness = try RecoveryHarness(now: now)
        try seedState(harness)
        waitStart(harness)
        bindReady(harness, settleRefresh: false)
        let scansBefore = harness.radio.scanCount
        harness.radio.holdWriteAcknowledgements = true
        harness.runtime.submit(.refreshNow)
        waitUntil { harness.radio.writes.contains { $0.opcode == DisplayLinkUUIDs.writeImageOpcode } }
        let unbound = waitFor(harness, "unbind-transfer") { $0.binding == .unbound && $0.bleLink == .unbound }
        harness.runtime.submit(.unbindDisplay)
        wait(for: [unbound], timeout: 1.0)
        harness.radio.dropDeferredWriteAcknowledgements()
        harness.clock.advance(15)
        waitSettled()
        XCTAssertEqual(harness.box.snapshot?.binding, .unbound)
        XCTAssertEqual(harness.box.snapshot?.bleLink, .unbound)
        XCTAssertEqual(harness.box.snapshot?.panelTrust, .invalid)
        XCTAssertEqual(harness.radio.scanCount, scansBefore)
        let state = try loadedState(harness)
        XCTAssertNil(state.boundDisplay)
        XCTAssertFalse(state.setupDone)
        XCTAssertNil(state.refreshRecord.lastSucceededFingerprint)
        assertNoWipeOpcode(harness)
    }

    func testUnbindPersistFailureKeepsSessionUnboundAndDoesNotRecover() throws {
        let harness = try RecoveryHarness(now: now)
        try seedState(harness)
        waitStart(harness)
        bindReady(harness)
        harness.store.simulatedSaveError = .writeFailed
        let scansBefore = harness.radio.scanCount
        let unbound = waitFor(harness, "unbind-save-failed") { $0.binding == .unbound }
        harness.runtime.submit(.unbindDisplay)
        wait(for: [unbound], timeout: 1.0)
        waitSettled()
        XCTAssertEqual(harness.box.snapshot?.binding, .unbound)
        XCTAssertEqual(harness.box.snapshot?.bleLink, .unbound)
        XCTAssertEqual(harness.box.snapshot?.storageClassification, .stateWriteFailed)
        XCTAssertNotEqual(harness.box.snapshot?.bleLink, .scanning)
        XCTAssertEqual(harness.radio.scanCount, scansBefore)
        switch PersistenceStore(root: harness.root).load() {
        case .loaded(let state):
            XCTAssertEqual(state.boundDisplay?.identifier, desk.uuidString)
        default:
            XCTFail("durable binding remains when unbind persist fails")
        }
    }

    func testRestartAfterUnbindAndReset() throws {
        let harness = try RecoveryHarness(now: now)
        try seedActivity(harness, input: 1, output: 1)
        try seedState(harness) { state in
            state.preferences.displayStyle = .balanced
            state.boundDisplay = BoundDisplayRecord(identifier: desk.uuidString, displayName: "Desk")
            state.setupDone = true
        }
        waitStart(harness)
        let unbound = waitFor(harness, "unbind") { $0.binding == .unbound }
        harness.runtime.submit(.unbindDisplay)
        wait(for: [unbound], timeout: 1.0)

        let restarted = expectation(description: "restart-unbind")
        let secondBox = SnapshotProbe()
        let second = UsageInkRuntime(
            language: .english,
            store: PersistenceStore(root: harness.root),
            activityStore: ActivityStore(root: harness.root),
            codexHome: harness.home,
            now: { Date(timeIntervalSince1970: 1_787_356_800) },
            timeZone: TimeZone(secondsFromGMT: 0)!
        ) { snapshot in
            secondBox.consume(snapshot)
        }
        secondBox.match(restarted) { $0.binding == .unbound && $0.panelTrust == .invalid }
        second.start()
        wait(for: [restarted], timeout: 1.0)
        XCTAssertEqual(secondBox.snapshot?.displayStyle, .balanced)
        XCTAssertEqual(secondBox.snapshot?.localActivity.todayTokens, 2)
        XCTAssertFalse(secondBox.snapshot?.hasReadyWakeupConfiguration ?? true)

        let reset = waitFor(harness, "reset") { $0.showsFirstRunDisclosure }
        harness.runtime.submit(.resetUsageInkData)
        wait(for: [reset], timeout: 1.0)
        let thirdBox = SnapshotProbe()
        let thirdReady = expectation(description: "restart-reset")
        let third = UsageInkRuntime(
            language: .english,
            store: PersistenceStore(root: harness.root),
            activityStore: ActivityStore(root: harness.root),
            codexHome: harness.home,
            now: { Date(timeIntervalSince1970: 1_787_356_800) },
            timeZone: TimeZone(secondsFromGMT: 0)!
        ) { snapshot in
            thirdBox.consume(snapshot)
        }
        thirdBox.match(thirdReady) { $0.showsFirstRunDisclosure && $0.binding == .unbound }
        third.start()
        wait(for: [thirdReady], timeout: 1.0)
        XCTAssertEqual(thirdBox.snapshot?.preferences, .default)
        XCTAssertEqual(thirdBox.snapshot?.panelTrust, .invalid)
    }
}

@MainActor
final class DestructiveActionConfirmationTests: XCTestCase {
    func testMenuRequiresConfirmationBeforeUnbindRebuildAndReset() throws {
        let prompt = ScriptedDestructivePrompt()
        let controller = StatusItemController(
            settings: SettingsPanelController(),
            confirmations: prompt
        )
        let box = CommandBox()
        controller.submit = { box.command = $0 }
        controller.apply(
            RuntimeSnapshot(
                statusSummary: "ready",
                binding: .bound,
                displayStyle: .quotaFocus,
                hasReadyWakeupConfiguration: false
            )
        )
        let menu = try XCTUnwrap(controller.menu)

        prompt.unbind = false
        perform(menu, title: "Unbind Display…")
        XCTAssertNil(box.command)
        prompt.unbind = true
        perform(menu, title: "Unbind Display…")
        XCTAssertEqual(box.command, .unbindDisplay)

        box.command = nil
        prompt.rebuild = false
        perform(menu, title: "Rebuild Local Metrics…")
        XCTAssertNil(box.command)
        prompt.rebuild = true
        perform(menu, title: "Rebuild Local Metrics…")
        XCTAssertEqual(box.command, .rebuildLocalMetrics)

        box.command = nil
        prompt.reset = false
        perform(menu, title: "Reset UsageInk Data…")
        XCTAssertNil(box.command)
        prompt.reset = true
        perform(menu, title: "Reset UsageInk Data…")
        XCTAssertEqual(box.command, .resetUsageInkData)
    }

    private func perform(_ menu: NSMenu, title: String) {
        let index = menu.items.firstIndex(where: { $0.title == title })!
        menu.performActionForItem(at: index)
    }
}

@MainActor
private final class ScriptedDestructivePrompt: ConfirmationPrompting {
    var unbind = false
    var rebuild = false
    var reset = false

    func confirmUnbindDisplay() -> Bool { unbind }
    func confirmRebuildLocalMetrics() -> Bool { rebuild }
    func confirmResetUsageInkData() -> Bool { reset }
    func requestWakeupPinValue(current: UInt8) -> UInt8? { current }
    func confirmWakeupPinChange(from old: UInt8, to new: UInt8) -> Bool { false }
}

private final class CommandBox: @unchecked Sendable {
    var command: RuntimeCommand?
}

private final class RecoveryHarness {
    let root: URL
    let home: URL
    let store: PersistenceStore
    let radio = FakeRadio()
    let clock: ManualDisplayClock
    let box = SnapshotProbe()
    let runtime: UsageInkRuntime
    private let sentinel: URL

    init(
        now: Date,
        makeCodex: ((DispatchQueue) -> CodexPollingDependencies)? = nil
    ) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("usageink-recovery-\(UUID().uuidString)", isDirectory: true)
        home = try ActivityFixtures.makeHome()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sentinel = home.appendingPathComponent("auth.json")
        try Data("{\"token\":\"sk-live-secret\"}".utf8).write(to: sentinel)
        store = PersistenceStore(root: root)
        clock = ManualDisplayClock(origin: now)
        let radio = self.radio
        let clock = self.clock
        let box = self.box
        let store = self.store
        let home = self.home
        runtime = UsageInkRuntime(
            language: .english,
            store: store,
            activityStore: ActivityStore(root: root),
            codexHome: home,
            now: { clock.date },
            clock: clock,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            makeLink: { queue in
                radio.queue = queue
                clock.queue = queue
                return ReadySessionCoordinator(radio: radio, clock: clock)
            },
            makeCodex: makeCodex
        ) { snapshot in
            box.consume(snapshot)
        }
    }

    var sentinelContents: String {
        (try? String(contentsOf: sentinel, encoding: .utf8)) ?? ""
    }
}

private final class SnapshotProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _snapshot: RuntimeSnapshot?
    private var matcher: ((RuntimeSnapshot) -> Bool)?
    private var pending: XCTestExpectation?

    var snapshot: RuntimeSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return _snapshot
    }

    func match(_ expectation: XCTestExpectation, _ matcher: @escaping (RuntimeSnapshot) -> Bool) {
        lock.lock()
        pending = expectation
        self.matcher = matcher
        let current = _snapshot
        lock.unlock()
        if let current, matcher(current) {
            fulfill(expectation)
        }
    }

    func consume(_ snapshot: RuntimeSnapshot) {
        lock.lock()
        _snapshot = snapshot
        let matcher = self.matcher
        let pending = self.pending
        lock.unlock()
        if let pending, matcher?(snapshot) == true {
            fulfill(pending)
        }
    }

    private func fulfill(_ expectation: XCTestExpectation) {
        lock.lock()
        matcher = nil
        pending = nil
        lock.unlock()
        expectation.fulfill()
    }
}

extension StoreRecoveryPrivacyTests {
    fileprivate func seedActivity(_ harness: RecoveryHarness, input: Int, output: Int) throws {
        try ActivityFixtures.writeRollout(
            home: harness.home,
            layer: .sessions,
            basename: ActivityFixtures.rolloutName(),
            lines: [ActivityFixtures.tokenLine(
                timestamp: "2026-08-22T00:00:00.000Z",
                input: input,
                output: output
            )]
        )
        _ = ActivityFixtures.ingest(home: harness.home, root: harness.root, now: now)
    }

    fileprivate func seedState(_ harness: RecoveryHarness, mutate: (inout ProductState) -> Void = { _ in }) throws {
        var state = ProductState.default
        mutate(&state)
        try harness.store.save(state)
    }

    fileprivate func waitStart(_ harness: RecoveryHarness) {
        let started = waitFor(harness, "start") { _ in true }
        harness.runtime.start()
        wait(for: [started], timeout: 1.0)
    }

    fileprivate func bindReady(_ harness: RecoveryHarness, settleRefresh: Bool = true) {
        harness.radio.peripherals[desk] = FakePeripheralSpec(name: "UsageInk-Desk", rssi: -12)
        let scanning = waitFor(harness, "scan") { $0.bleLink == .scanning && !$0.bindCandidates.isEmpty }
        harness.runtime.submit(.findAndBindDisplay)
        wait(for: [scanning], timeout: 1.0)
        let ready = waitFor(harness, "ready") { $0.bleLink == .ready && $0.binding == .bound }
        harness.runtime.submit(.bindDisplay(desk))
        wait(for: [ready], timeout: 1.0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        if settleRefresh, harness.radio.writes.contains(where: { $0.opcode == DisplayLinkUUIDs.refreshOpcode }) {
            let assumed = waitFor(harness, "initial assumed") { $0.panelTrust == .assumed }
            harness.clock.advance(15)
            wait(for: [assumed], timeout: 1.0)
        }
    }

    fileprivate func waitFor(
        _ harness: RecoveryHarness,
        _ name: String,
        _ matcher: @escaping (RuntimeSnapshot) -> Bool
    ) -> XCTestExpectation {
        let exp = expectation(description: name)
        harness.box.match(exp, matcher)
        return exp
    }

    fileprivate func waitUntil(_ condition: @escaping () -> Bool) {
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("condition not met")
    }

    fileprivate func waitSettled() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    }

    fileprivate func loadedState(_ harness: RecoveryHarness) throws -> ProductState {
        switch PersistenceStore(root: harness.root).load() {
        case .loaded(let state):
            return state
        default:
            XCTFail("expected loaded state")
            return .default
        }
    }

    fileprivate func assertNoForbiddenOpcodes(_ writes: [BLEWriteRecord]) {
        for write in writes {
            if let opcode = write.opcode {
                XCTAssertFalse(DisplayLinkUUIDs.forbiddenOpcodes.contains(opcode), "forbidden opcode \(opcode)")
            }
        }
    }

    fileprivate func assertNoWipeOpcode(_ harness: RecoveryHarness) {
        XCTAssertFalse(harness.radio.writes.contains { $0.opcode == 0x99 })
        XCTAssertFalse(harness.radio.writes.contains { DisplayLinkUUIDs.forbiddenOpcodes.contains($0.opcode ?? 255) })
    }

    fileprivate func assertCodexHomeUntouched(_ harness: RecoveryHarness) {
        XCTAssertEqual(harness.sentinelContents, "{\"token\":\"sk-live-secret\"}")
        XCTAssertTrue(FileManager.default.fileExists(atPath: harness.home.appendingPathComponent("sessions").path))
    }

    fileprivate func assertNoRenderArtifacts(_ root: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names {
            XCTAssertFalse(name.hasSuffix(".png"), name)
            XCTAssertFalse(name.hasSuffix(".rle"), name)
            XCTAssertFalse(name.contains("plane"), name)
        }
    }

    fileprivate func assertDiagnosticsAPIHasNoArbitraryStringEntry() throws {
        let diagnostics = try String(
            contentsOf: RepoRoot.url().appendingPathComponent("src/Persistence/DiagnosticsLog.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(diagnostics.contains("[DiagnosticsField"))
        XCTAssertFalse(diagnostics.contains("[String:"))
        XCTAssertFalse(diagnostics.contains("fields: ["))
        XCTAssertTrue(diagnostics.contains("failureClassification: StorageClassification?"))
        XCTAssertTrue(diagnostics.contains("canonicalState: DiagnosticsCanonicalState?"))
        XCTAssertTrue(diagnostics.contains("rpcMethod: DiagnosticsRPCMethod?"))
        let emitStart = try XCTUnwrap(diagnostics.range(of: "static func emit("))
        let emitRest = diagnostics[emitStart.lowerBound...]
        let emitEnd = try XCTUnwrap(emitRest.range(of: ") {"))
        let signature = String(emitRest[..<emitEnd.lowerBound])
        XCTAssertFalse(signature.contains("String"), signature)
    }

    fileprivate func assertClosedDiagnosticsLine(_ line: String, file: StaticString = #filePath, lineNumber: UInt = #line) {
        let patterns = [
            "^(persistence|activity|unbind|rebuild|reset)$",
            "^failureClassification=(stateCorrupt|stateVersionUnsupported|stateWriteFailed|databaseOpenFailed|databaseIntegrityFailed|databaseTransactionFailed|migrationFailed|unknown)$",
            "^canonicalState=(quarantined|readOnly|cleared|idle|failed|unbound|rebuilt|rebuildDerived)$",
            "^schemaVersion=(1|unsupported)$",
            "^fieldPresent=(true|false)$",
            "^retryIndex=\\d{1,3}$",
            "^firmwareVersion=\\d{1,3}$",
            "^jsonrpcCode=-?\\d+$",
            "^rpcMethod=(initialize|initialized|account/read|account/rateLimits/read)$",
            "^durationBucket=(under1s|1sTo5s|5sTo10s|10sTo30s|over30s)$",
        ]
        let matched = patterns.contains { pattern in
            line.range(of: pattern, options: .regularExpression) != nil
        }
        XCTAssertTrue(matched, "unexpected diagnostics line \(line)", file: file, line: lineNumber)
    }

    fileprivate func forbiddenTokens() -> [String] {
        [
            "user@example.com",
            "SECRET_PROMPT",
            "sk-live-secret",
            ActivityFixtures.uuidA,
            "rollout-",
            "prompt",
        ]
    }

    fileprivate func assertStoreOmitsSecrets(_ root: URL, customCodexPath: String?) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names {
            let url = root.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { continue }
            let text = String(decoding: data, as: UTF8.self)
            for token in forbiddenTokens() {
                XCTAssertFalse(text.contains(token), "\(name) leaked \(token)")
            }
            if name.contains("sqlite") {
                XCTAssertFalse(text.contains(ActivityFixtures.uuidA), name)
                XCTAssertFalse(text.contains("rollout-"), name)
                if let customCodexPath {
                    XCTAssertFalse(text.contains(customCodexPath), name)
                }
            }
            if name == "state.json" {
                XCTAssertFalse(text.contains(ActivityFixtures.sourceKeyA))
                if let customCodexPath {
                    XCTAssertTrue(text.contains(customCodexPath))
                }
            }
        }
    }
}
