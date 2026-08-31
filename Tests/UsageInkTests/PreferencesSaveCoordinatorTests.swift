import XCTest
@testable import UsageInk

@MainActor
final class PreferencesSaveCoordinatorTests: XCTestCase {
    func testSettingsSaveOccupiesGateUntilExactSnapshotAcknowledgesCandidate() {
        let coordinator = PreferencesSaveCoordinator()
        var commands: [RuntimeCommand] = []
        var receipt: UUID?
        coordinator.submitWithReceipt = { command, value in commands.append(command); receipt = value }
        let initial = snapshot(path: "/usr/bin/codex")
        coordinator.apply(initial)

        XCTAssertTrue(coordinator.requestSettingsPath("/opt/homebrew/bin/codex"))
        XCTAssertFalse(coordinator.canMutatePreferences)
        XCTAssertEqual(commands, [.savePreferences(preferences(path: "/opt/homebrew/bin/codex"))])

        coordinator.apply(initial)
        XCTAssertFalse(coordinator.canMutatePreferences, "an old snapshot must not acknowledge the save")

        var acknowledged = snapshot(path: "/opt/homebrew/bin/codex")
        acknowledged.preferenceMutationReceipt = mutationReceipt(receipt, operation: .savePreferences)
        coordinator.apply(acknowledged)
        XCTAssertTrue(coordinator.canMutatePreferences)
        XCTAssertEqual(coordinator.latestCommitted.customCodexPath, "/opt/homebrew/bin/codex")
    }

    func testContentStyleSavePreservesLatestCommittedCodexPath() {
        let coordinator = PreferencesSaveCoordinator()
        var commands: [RuntimeCommand] = []
        coordinator.submitWithReceipt = { command, _ in commands.append(command) }
        coordinator.apply(snapshot(path: "/custom/codex"))
        var layout = DisplayPreferences.default
        layout.displayStyle = .balanced
        layout.title = "DESK"
        layout.customCodexPath = "/stale/path"

        XCTAssertNotNil(coordinator.requestContentStyle(layout))

        var expected = layout
        expected.customCodexPath = "/custom/codex"
        XCTAssertEqual(commands, [.savePreferences(expected)])
    }

    func testSettingsThenContentStyleDoesNotLoseEitherMutation() {
        let coordinator = PreferencesSaveCoordinator()
        var commands: [RuntimeCommand] = []
        var receipt: UUID?
        coordinator.submitWithReceipt = { command, value in commands.append(command); receipt = value }
        coordinator.apply(snapshot(path: nil))
        XCTAssertTrue(coordinator.requestSettingsPath("/custom/codex"))
        var pathACK = snapshot(path: "/custom/codex")
        pathACK.preferenceMutationReceipt = mutationReceipt(receipt, operation: .savePreferences)
        coordinator.apply(pathACK)

        var layout = DisplayPreferences.default
        layout.title = "DESK"
        XCTAssertNotNil(coordinator.requestContentStyle(layout))

        XCTAssertEqual(commands.last, .savePreferences(preferences(path: "/custom/codex", title: "DESK")))
    }

    func testDisplayStyleAndResetPredictCandidatesBeforeSubmitting() {
        let coordinator = PreferencesSaveCoordinator()
        var commands: [RuntimeCommand] = []
        var receipt: UUID?
        coordinator.submitWithReceipt = { command, value in commands.append(command); receipt = value }
        coordinator.apply(snapshot(path: "/custom/codex"))

        XCTAssertTrue(coordinator.requestDisplayStyle(.activityFocus))
        XCTAssertEqual(commands, [.setDisplayStyle(.activityFocus)])
        XCTAssertFalse(coordinator.canMutatePreferences)
        var styleACK = snapshot(path: "/custom/codex", style: .activityFocus)
        styleACK.preferenceMutationReceipt = mutationReceipt(receipt, operation: .setDisplayStyle)
        coordinator.apply(styleACK)

        XCTAssertTrue(coordinator.requestReset())
        XCTAssertEqual(commands.last, .resetUsageInkData)
        coordinator.apply(snapshot(path: "/custom/codex", style: .activityFocus))
        XCTAssertFalse(coordinator.canMutatePreferences)
        coordinator.apply(snapshot(path: nil))
        XCTAssertFalse(coordinator.canMutatePreferences, "default-shaped old state is not a reset ACK")
        var resetAcknowledgement = snapshot(path: nil)
        resetAcknowledgement.showsFirstRunDisclosure = true
        resetAcknowledgement.shouldPresentSettingsOnLaunch = true
        resetAcknowledgement.preferenceMutationReceipt = mutationReceipt(receipt, operation: .reset)
        coordinator.apply(resetAcknowledgement)
        XCTAssertTrue(coordinator.canMutatePreferences)
        XCTAssertEqual(coordinator.latestCommitted, .default)
    }

    func testMatchingWriteFailureReleasesAllOwnersAndReadOnlyStillDisablesWrites() {
        let coordinator = PreferencesSaveCoordinator()
        var receipt: UUID?
        coordinator.submitWithReceipt = { _, value in receipt = value }
        coordinator.apply(snapshot(path: nil))
        XCTAssertTrue(coordinator.requestSettingsPath("/custom/codex"))
        var failed = snapshot(path: nil)
        failed.storageClassification = .stateWriteFailed
        failed.preferenceMutationReceipt = mutationReceipt(
            receipt,
            operation: .savePreferences,
            outcome: .failed
        )
        coordinator.apply(failed)
        XCTAssertTrue(coordinator.canRequestSettings)
        XCTAssertTrue(coordinator.canRequestContentStyle)
        XCTAssertTrue(coordinator.canRequestDisplayStyle)
        XCTAssertTrue(coordinator.canRequestReset)

        XCTAssertTrue(coordinator.requestSettingsPath("/custom/codex"))
        var readOnly = snapshot(path: nil)
        readOnly.isPersistenceWritable = false
        readOnly.storageClassification = .stateVersionUnsupported
        readOnly.preferenceMutationReceipt = mutationReceipt(
            receipt,
            operation: .savePreferences,
            outcome: .failed
        )
        coordinator.apply(readOnly)
        XCTAssertFalse(coordinator.canMutatePreferences)
        XCTAssertFalse(coordinator.requestSettingsPath("/another/codex"))
    }

    func testStrictReceiptIgnoresUnrelatedFailureThenMatchingFailureReleasesOnce() {
        let coordinator = PreferencesSaveCoordinator()
        var submissions: [(RuntimeCommand, UUID)] = []
        coordinator.submitWithReceipt = { submissions.append(($0, $1)) }
        coordinator.apply(snapshot(path: nil))
        XCTAssertTrue(coordinator.requestSettingsPath("/custom/codex"))

        var failed = snapshot(path: nil)
        failed.storageClassification = .stateWriteFailed
        XCTAssertNil(coordinator.apply(failed), "an unreceipted shared failure is unrelated")
        XCTAssertFalse(coordinator.canRequestSettings)
        XCTAssertFalse(coordinator.canRequestContentStyle)
        XCTAssertFalse(coordinator.canRequestDisplayStyle)
        XCTAssertFalse(coordinator.canRequestReset)

        failed.preferenceMutationReceipt = mutationReceipt(
            submissions[0].1,
            operation: .savePreferences,
            outcome: .failed
        )
        XCTAssertEqual(coordinator.apply(failed), .failed(.settings))
        XCTAssertTrue(coordinator.canRequestSettings)
        XCTAssertTrue(coordinator.canRequestContentStyle)
        XCTAssertTrue(coordinator.canRequestDisplayStyle)
        XCTAssertTrue(coordinator.canRequestReset)
        XCTAssertNil(coordinator.apply(failed), "a matching failure reports only on its edge")
    }

    func testStrictReceiptRejectsUnreceiptedExactAndFailsSafeOnMatchingWrongCandidate() {
        let coordinator = PreferencesSaveCoordinator()
        var receipt: UUID?
        coordinator.submitWithReceipt = { _, value in receipt = value }
        coordinator.apply(snapshot(path: nil))
        XCTAssertTrue(coordinator.requestSettingsPath("/retry/codex"))

        let oldExact = snapshot(path: "/retry/codex")
        XCTAssertNil(coordinator.apply(oldExact), "an exact but unreceipted old snapshot cannot ACK")

        var wrong = snapshot(path: "/retry/codex")
        wrong.preferences.title = "WRONG"
        wrong.preferences.displayStyle = .balanced
        wrong.displayStyle = .balanced
        wrong.preferenceMutationReceipt = mutationReceipt(receipt, operation: .savePreferences)
        XCTAssertEqual(coordinator.apply(wrong), .failed(.settings))
        XCTAssertTrue(coordinator.canRequestContentStyle)
        XCTAssertTrue(coordinator.canRequestDisplayStyle)
        XCTAssertTrue(coordinator.canRequestReset)
    }

    func testResetIsUnavailableWhenSnapshotAlreadyHasResetAcknowledgementShapeAndCurrentStyleIsNoOp() {
        let coordinator = PreferencesSaveCoordinator()
        var commands: [RuntimeCommand] = []
        coordinator.submitWithReceipt = { command, _ in commands.append(command) }
        var alreadyReset = snapshot(path: nil)
        alreadyReset.showsFirstRunDisclosure = true
        alreadyReset.shouldPresentSettingsOnLaunch = true
        coordinator.apply(alreadyReset)

        XCTAssertFalse(coordinator.canRequestReset)
        XCTAssertFalse(coordinator.requestReset())
        XCTAssertFalse(coordinator.requestDisplayStyle(.quotaFocus))
        XCTAssertEqual(commands, [])
        XCTAssertTrue(coordinator.canMutatePreferences)
    }

    func testTypedReceiptOutcomeOverridesSharedSnapshotClassification() {
        let coordinator = PreferencesSaveCoordinator()
        var receipt: UUID?
        coordinator.submitWithReceipt = { _, value in receipt = value }
        coordinator.apply(snapshot(path: nil))
        XCTAssertTrue(coordinator.requestSettingsPath("/committed/codex"))

        var committed = snapshot(path: "/committed/codex")
        committed.isPersistenceWritable = false
        committed.storageClassification = .stateWriteFailed
        committed.preferenceMutationReceipt = mutationReceipt(
            receipt,
            operation: .savePreferences,
            outcome: .committed
        )
        XCTAssertEqual(coordinator.apply(committed), .acknowledged(.settings))
        XCTAssertNil(coordinator.pendingKind)
        XCTAssertEqual(coordinator.latestCommitted.customCodexPath, "/committed/codex")

        let failedCoordinator = PreferencesSaveCoordinator()
        failedCoordinator.submitWithReceipt = { _, value in receipt = value }
        failedCoordinator.apply(snapshot(path: nil))
        XCTAssertTrue(failedCoordinator.requestSettingsPath("/failed/codex"))
        var failed = snapshot(path: "/failed/codex")
        failed.preferenceMutationReceipt = mutationReceipt(
            receipt,
            operation: .savePreferences,
            outcome: .failed
        )
        XCTAssertEqual(failedCoordinator.apply(failed), .failed(.settings))
        XCTAssertNil(failedCoordinator.pendingKind)
        XCTAssertTrue(failedCoordinator.canRequestContentStyle)
    }

    func testRequestRejectsWhenReceiptSubmissionSeamIsMissing() {
        let coordinator = PreferencesSaveCoordinator()
        coordinator.apply(snapshot(path: nil))

        XCTAssertFalse(coordinator.requestSettingsPath("/custom/codex"))
        XCTAssertNil(coordinator.pendingKind)
        XCTAssertTrue(coordinator.canRequestSettings)
    }

    private func snapshot(
        path: String?,
        style: DisplayStyle = .quotaFocus
    ) -> RuntimeSnapshot {
        RuntimeSnapshot(
            statusSummary: "—",
            binding: .unbound,
            displayStyle: style,
            hasReadyWakeupConfiguration: false,
            preferences: preferences(path: path, style: style)
        )
    }

    private func preferences(
        path: String?,
        style: DisplayStyle = .quotaFocus,
        title: String = DisplayPreferences.default.title
    ) -> DisplayPreferences {
        var value = DisplayPreferences.default
        value.customCodexPath = path
        value.displayStyle = style
        value.title = title
        return value
    }

    private func mutationReceipt(
        _ id: UUID?,
        operation: PreferenceMutationOperation,
        outcome: PreferenceMutationOutcome = .committed
    ) -> PreferenceMutationReceipt? {
        id.map { PreferenceMutationReceipt(id: $0, operation: operation, outcome: outcome) }
    }
}
