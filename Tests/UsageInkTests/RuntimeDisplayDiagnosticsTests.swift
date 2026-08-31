import XCTest
@testable import UsageInk

final class RuntimeDisplayDiagnosticsTests: XCTestCase {
    func testRecoveryReadyCannotStealPostRecoveryRawAndDeferredRefreshIsCoalesced() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: true)
        harness.startAndFinishInitialRefresh()
        let persistedBeforeDiagnostics = try harness.loadedState()
        let ordinaryBaseline = harness.link.ordinaryTransferCount

        harness.runtime.submit(.displayDiagnostics(.start))
        let raw = try harness.waitForDiagnosticRequest(stage: .raw)
        let chart = DisplayDiagnosticsChart.generate()
        XCTAssertEqual(raw.blackPlane, chart.blackPlane)
        XCTAssertEqual(raw.redPlane, chart.redPlane)

        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline)

        harness.link.completeDiagnostic(raw)
        let rawRun = try harness.waitForRun { state in
            guard case .rawReview(let run) = state else { return nil }
            return run
        }
        harness.runtime.submit(
            .displayDiagnostics(
                .submitInspection(
                    DisplayDiagnosticsInspection(
                        runID: rawRun.runID,
                        mode: .raw,
                        msbLeft: true,
                        blackPolarity: true,
                        redPolarity: true
                    )
                )
            )
        )
        let rle = try harness.waitForDiagnosticRequest(stage: .rle)
        harness.link.completeDiagnostic(rle)
        let rleRun = try harness.waitForRun { state in
            guard case .rleReview(.inspectionRequired(let run)) = state else { return nil }
            return run
        }
        harness.runtime.submit(
            .displayDiagnostics(
                .submitInspection(
                    DisplayDiagnosticsInspection(
                        runID: rleRun.runID,
                        mode: .rle,
                        msbLeft: true,
                        blackPolarity: true,
                        redPolarity: true
                    )
                )
            )
        )
        let recovery = try harness.waitForRecoveryRequest()

        harness.link.completeRecovery(recovery, newGeneration: recovery.sessionGeneration + 1)
        let postRecoveryRaw = try harness.waitForDiagnosticRequest(stage: .postRecoveryRaw)
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline)
        XCTAssertEqual(harness.snapshot?.panelTrust, .invalid)
        let persistedDuringDiagnostics = try harness.loadedState()
        XCTAssertEqual(persistedDuringDiagnostics.setupDone, persistedBeforeDiagnostics.setupDone)
        XCTAssertEqual(
            persistedDuringDiagnostics.refreshRecord,
            persistedBeforeDiagnostics.refreshRecord
        )

        harness.link.completeDiagnostic(postRecoveryRaw)
        harness.waitUntil {
            guard case .pass = harness.snapshot?.displayDiagnostics else { return false }
            return harness.link.ordinaryTransferCount == ordinaryBaseline + 1
        }
        harness.link.completeOrdinaryRefresh()
        harness.waitUntil { harness.snapshot?.isRefreshActive == false }
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline + 1)
    }

    func testCancelInvalidatesOldCallbackAndRecoversBeforeReleasingRefresh() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: false)
        harness.startAndFinishInitialRefresh()
        let ordinaryBaseline = harness.link.ordinaryTransferCount

        harness.runtime.submit(.displayDiagnostics(.start))
        let raw = try harness.waitForDiagnosticRequest(stage: .raw)
        harness.runtime.submit(.displayDiagnostics(.cancel(runID: raw.runID)))
        harness.waitUntil {
            harness.snapshot?.displayDiagnostics
                == .intro(.unavailable(.recoveringAfterCancellation))
        }
        XCTAssertEqual(harness.link.cancelCount, 1)
        XCTAssertEqual(harness.link.recoverCount, 1)
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline)

        harness.link.completeDiagnostic(raw)
        harness.waitUntil {
            harness.snapshot?.displayDiagnostics
                == .intro(.unavailable(.recoveringAfterCancellation))
        }
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline)

        harness.link.emitReady(generation: raw.sessionGeneration + 1)
        harness.waitUntil {
            harness.link.ordinaryTransferCount == ordinaryBaseline + 1
        }
        harness.link.completeOrdinaryRefresh()
        harness.waitUntil {
            guard case .intro(.ready) = harness.snapshot?.displayDiagnostics else {
                return false
            }
            return harness.snapshot?.isRefreshActive == false
        }
        guard case .intro(.ready(let generation)) = harness.snapshot?.displayDiagnostics else {
            return XCTFail("cancel recovery must publish fresh readiness")
        }
        XCTAssertEqual(generation, raw.sessionGeneration + 1)
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline + 1)
    }

    func testImmediateDiagnosticStartRejectionBecomesTypedFailure() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: false)
        harness.startAndFinishInitialRefresh()
        let ordinaryBaseline = harness.link.ordinaryTransferCount
        harness.link.nextDiagnosticStartResult = .invalidCapacity

        harness.runtime.submit(.displayDiagnostics(.start))
        harness.waitUntil {
            guard case .fail(let failure, _) = harness.snapshot?.displayDiagnostics else {
                return false
            }
            return failure == .transport(operation: .raw, classification: .mtuInvalid)
        }
        XCTAssertEqual(harness.snapshot?.panelTrust, .assumed)
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline)
    }

    func testTransportFailureRestoresProductFrameExactlyOnce() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: false)
        harness.startAndFinishInitialRefresh()
        let ordinaryBaseline = harness.link.ordinaryTransferCount

        harness.runtime.submit(.displayDiagnostics(.start))
        let raw = try harness.waitForDiagnosticRequest(stage: .raw)
        XCTAssertEqual(harness.snapshot?.panelTrust, .invalid)
        harness.link.failDiagnostic(raw, classification: .planeTimeout)

        harness.waitUntil {
            guard case .fail = harness.snapshot?.displayDiagnostics else { return false }
            return harness.link.ordinaryTransferCount == ordinaryBaseline + 1
        }
        harness.link.completeOrdinaryRefresh()
        harness.waitUntil { harness.snapshot?.isRefreshActive == false }
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline + 1)
    }

    func testRawRetryFreshCapabilityCanDropAdvertisedRLE() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: true)
        harness.startAndFinishInitialRefresh()

        harness.runtime.submit(.displayDiagnostics(.start))
        let raw = try harness.waitForDiagnosticRequest(stage: .raw)
        harness.link.completeDiagnostic(raw, rleAdvertised: false)
        let run = try harness.waitForRun { state in
            guard case .rawReview(let run) = state else { return nil }
            return run
        }
        XCTAssertEqual(run.evidence.rle, .unsupported)

        harness.submitPassingInspection(runID: run.runID, mode: .raw)
        harness.waitUntil {
            guard case .rleReview(.unsupported) = harness.snapshot?.displayDiagnostics else {
                return false
            }
            return true
        }
        XCTAssertFalse(harness.link.diagnosticRequests.contains { $0.stage == .rle })
    }

    func testRawRetryFreshCapabilityCanGainAdvertisedRLE() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: false)
        harness.startAndFinishInitialRefresh()

        harness.runtime.submit(.displayDiagnostics(.start))
        let raw = try harness.waitForDiagnosticRequest(stage: .raw)
        harness.link.completeDiagnostic(raw, rleAdvertised: true)
        let run = try harness.waitForRun { state in
            guard case .rawReview(let run) = state else { return nil }
            return run
        }
        XCTAssertEqual(run.evidence.rle, .required)

        harness.submitPassingInspection(runID: run.runID, mode: .raw)
        _ = try harness.waitForDiagnosticRequest(stage: .rle)
    }

    func testUnavailableTeardownDefersRestoreUntilFutureReady() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: false)
        harness.startAndFinishInitialRefresh()
        let ordinaryBaseline = harness.link.ordinaryTransferCount

        harness.runtime.submit(.displayDiagnostics(.start))
        let raw = try harness.waitForDiagnosticRequest(stage: .raw)
        harness.link.failDiagnosticForUnavailableTeardown(raw)
        harness.waitUntil {
            harness.snapshot?.displayDiagnostics
                == .fail(
                    failure: .transport(
                        operation: .raw,
                        classification: .bluetoothUnavailable
                    ),
                    evidence: DisplayDiagnosticsEvidence(
                        rawTransport: .failed(.bluetoothUnavailable)
                    )
                )
        }
        XCTAssertEqual(harness.link.ordinaryCountDuringTeardown, ordinaryBaseline)
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline)
        XCTAssertEqual(harness.snapshot?.isRefreshActive, true)

        harness.link.emitReady(generation: raw.sessionGeneration + 1)
        harness.waitUntil {
            harness.link.ordinaryTransferCount == ordinaryBaseline + 1
        }
    }

    func testCancelRecoveryExhaustionReleasesGateAndKeepsRestorePending() throws {
        let harness = try DiagnosticsRuntimeHarness(rleEnabled: false)
        harness.startAndFinishInitialRefresh()
        let ordinaryBaseline = harness.link.ordinaryTransferCount

        harness.runtime.submit(.displayDiagnostics(.start))
        let raw = try harness.waitForDiagnosticRequest(stage: .raw)
        harness.runtime.submit(.displayDiagnostics(.cancel(runID: raw.runID)))
        harness.waitUntil {
            harness.snapshot?.displayDiagnostics
                == .intro(.unavailable(.recoveringAfterCancellation))
        }

        harness.link.emitUnreachable(.retryExhausted)
        harness.waitUntil {
            harness.snapshot?.displayDiagnostics
                == .intro(.unavailable(.ble(.retryExhausted)))
        }
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline)
        XCTAssertEqual(harness.snapshot?.isRefreshActive, true)

        harness.link.emitReady(generation: raw.sessionGeneration + 1)
        harness.waitUntil {
            harness.link.ordinaryTransferCount == ordinaryBaseline + 1
        }
        harness.link.completeOrdinaryRefresh()
        harness.waitUntil { harness.snapshot?.isRefreshActive == false }
        XCTAssertEqual(harness.link.ordinaryTransferCount, ordinaryBaseline + 1)
    }
}

private final class DiagnosticsRuntimeHarness {
    let root: URL
    let store: PersistenceStore
    let link = RuntimeDiagnosticsLink()
    let probe = RuntimeDiagnosticsSnapshotProbe()
    let runtime: UsageInkRuntime

    var snapshot: RuntimeSnapshot? { probe.snapshot }

    init(rleEnabled: Bool) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("usageink-runtime-diagnostics-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = PersistenceStore(root: root)
        var state = ProductState.default
        state.boundDisplay = BoundDisplayRecord(
            identifier: link.identifier.uuidString,
            displayName: "UsageInk-Test"
        )
        state.preferences.modules = DisplayModules(
            title: false,
            plan: false,
            quota: false,
            today: false,
            weekTokens: false,
            cache: false,
            tps: false,
            updated: false,
            status: false
        )
        try store.save(state)
        link.rleEnabled = rleEnabled
        let link = self.link
        let probe = self.probe
        runtime = UsageInkRuntime(
            language: .english,
            store: store,
            makeLink: { queue in
                link.queue = queue
                return link
            },
            makeCodex: { _ in .disabled() }
        ) { snapshot in
            probe.consume(snapshot)
        }
    }

    func startAndFinishInitialRefresh() {
        runtime.start()
        waitUntil { self.link.ordinaryTransferCount == 1 }
        link.completeOrdinaryRefresh()
        waitUntil {
            guard case .intro(.ready) = self.snapshot?.displayDiagnostics else { return false }
            return self.snapshot?.panelTrust == .assumed
                && self.snapshot?.isRefreshActive == false
        }
    }

    func waitForDiagnosticRequest(stage: DisplayDiagnosticStage) throws -> DisplayDiagnosticTransferRequest {
        waitUntil { self.link.diagnosticRequests.contains { $0.stage == stage } }
        return try XCTUnwrap(link.diagnosticRequests.last { $0.stage == stage })
    }

    func waitForRecoveryRequest() throws -> DisplayDiagnosticRecoveryRequest {
        waitUntil { !self.link.recoveryRequests.isEmpty }
        return try XCTUnwrap(link.recoveryRequests.last)
    }

    func waitForRun(
        _ extract: @escaping (DisplayDiagnosticsState) -> DisplayDiagnosticsRun?
    ) throws -> DisplayDiagnosticsRun {
        waitUntil {
            guard let state = self.snapshot?.displayDiagnostics else { return false }
            return extract(state) != nil
        }
        return try XCTUnwrap(snapshot.flatMap { extract($0.displayDiagnostics) })
    }

    func submitPassingInspection(
        runID: DisplayDiagnosticsRunID,
        mode: DisplayDiagnosticsInspectionMode
    ) {
        runtime.submit(
            .displayDiagnostics(
                .submitInspection(
                    DisplayDiagnosticsInspection(
                        runID: runID,
                        mode: mode,
                        msbLeft: true,
                        blackPolarity: true,
                        redPolarity: true
                    )
                )
            )
        )
    }

    func loadedState() throws -> ProductState {
        guard case .loaded(let state) = store.load() else {
            throw RuntimeDiagnosticsTestError.stateNotLoaded
        }
        return state
    }

    func waitUntil(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @escaping () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("condition not met", file: file, line: line)
    }
}

private enum RuntimeDiagnosticsTestError: Error {
    case stateNotLoaded
}

private final class RuntimeDiagnosticsSnapshotProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var value: RuntimeSnapshot?

    var snapshot: RuntimeSnapshot? {
        lock.withLock { value }
    }

    func consume(_ snapshot: RuntimeSnapshot) {
        lock.withLock { value = snapshot }
    }
}

private final class RuntimeDiagnosticsLink: DisplayLinkControlling, @unchecked Sendable {
    weak var delegate: DisplayLinkDelegate?
    weak var diagnosticsDelegate: DisplayDiagnosticsTransportDelegate?
    var queue: DispatchQueue?
    let identifier = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
    var rleEnabled = false
    var nextDiagnosticStartResult: DisplayDiagnosticTransferStartResult = .accepted

    private let lock = NSLock()
    private var ordinaryTransfers = 0
    private var diagnosticValues: [DisplayDiagnosticTransferRequest] = []
    private var recoveryValues: [DisplayDiagnosticRecoveryRequest] = []
    private var cancellations = 0
    private var recoveries = 0
    private var ordinaryDuringTeardown: Int?

    var ordinaryTransferCount: Int { lock.withLock { ordinaryTransfers } }
    var diagnosticRequests: [DisplayDiagnosticTransferRequest] { lock.withLock { diagnosticValues } }
    var recoveryRequests: [DisplayDiagnosticRecoveryRequest] { lock.withLock { recoveryValues } }
    var cancelCount: Int { lock.withLock { cancellations } }
    var recoverCount: Int { lock.withLock { recoveries } }
    var ordinaryCountDuringTeardown: Int? { lock.withLock { ordinaryDuringTeardown } }

    func attach() {
        delegate?.displayLinkDidChangeAvailability(.poweredOn)
        emitReadyOnCurrentQueue(generation: 1)
    }

    func confirmBoundIdentity(_ identifier: UUID?) {}
    func startBindScan() {}
    func bind(identifier: UUID) {}

    func recover(identifier: UUID, resetBudget: Bool) {
        lock.withLock { recoveries += 1 }
    }

    func unbind() {}

    func cancelWork() {
        lock.withLock { cancellations += 1 }
        delegate?.displayLinkDidUpdateLink(.disconnected)
    }

    func writeWakeupPin(
        _ pin: UInt8,
        sessionGeneration: UInt64,
        configDigest: Data
    ) -> Bool { false }

    func transferDisplayFrame(
        blackPlane: Data,
        redPlane: Data,
        sessionGeneration: UInt64
    ) -> Bool {
        lock.withLock { ordinaryTransfers += 1 }
        return true
    }

    func transferDiagnosticFrame(
        _ request: DisplayDiagnosticTransferRequest
    ) -> DisplayDiagnosticTransferStartResult {
        lock.withLock { diagnosticValues.append(request) }
        return nextDiagnosticStartResult
    }

    func probeDiagnosticRecovery(
        _ request: DisplayDiagnosticRecoveryRequest
    ) -> DisplayDiagnosticRecoveryStartResult {
        lock.withLock { recoveryValues.append(request) }
        delegate?.displayLinkDidUpdateLink(.disconnected)
        return .accepted
    }

    func noteHostWillSleep() {}

    func completeOrdinaryRefresh() {
        queue?.async { [weak self] in self?.delegate?.displayLinkDidCompleteRefresh() }
    }

    func completeDiagnostic(
        _ request: DisplayDiagnosticTransferRequest,
        rleAdvertised: Bool? = nil
    ) {
        queue?.async { [weak self] in
            guard let self else { return }
            diagnosticsDelegate?.displayLinkDidFinishDiagnosticTransfer(
                DisplayDiagnosticTransferResult(
                    runID: request.runID,
                    stage: request.stage,
                    sessionGeneration: request.sessionGeneration,
                    outcome: .completed(
                        encoding: request.stage.requiredEncoding,
                        rleAdvertised: rleAdvertised ?? self.rleEnabled
                    )
                )
            )
        }
    }

    func failDiagnostic(
        _ request: DisplayDiagnosticTransferRequest,
        classification: BLEClassification
    ) {
        queue?.async { [weak self] in
            self?.diagnosticsDelegate?.displayLinkDidFinishDiagnosticTransfer(
                DisplayDiagnosticTransferResult(
                    runID: request.runID,
                    stage: request.stage,
                    sessionGeneration: request.sessionGeneration,
                    outcome: .failed(.transport(classification))
                )
            )
        }
    }

    func failDiagnosticForUnavailableTeardown(
        _ request: DisplayDiagnosticTransferRequest
    ) {
        queue?.async { [weak self] in
            guard let self else { return }
            diagnosticsDelegate?.displayLinkDidFinishDiagnosticTransfer(
                DisplayDiagnosticTransferResult(
                    runID: request.runID,
                    stage: request.stage,
                    sessionGeneration: request.sessionGeneration,
                    outcome: .failed(.transport(.bluetoothUnavailable))
                )
            )
            lock.withLock { ordinaryDuringTeardown = ordinaryTransfers }
            delegate?.displayLinkDidClassify(.bluetoothUnavailable)
            delegate?.displayLinkDidUpdateLink(.unavailable)
            delegate?.displayLinkDidChangeAvailability(.unavailable)
            delegate?.displayLinkDidDisconnect()
        }
    }

    func completeRecovery(
        _ request: DisplayDiagnosticRecoveryRequest,
        newGeneration: UInt64
    ) {
        queue?.async { [weak self] in
            guard let self else { return }
            emitReadyOnCurrentQueue(generation: newGeneration)
            diagnosticsDelegate?.displayLinkDidFinishDiagnosticRecovery(
                DisplayDiagnosticRecoveryResult(
                    runID: request.runID,
                    sessionGeneration: request.sessionGeneration,
                    outcome: .ready(newSessionGeneration: newGeneration)
                )
            )
        }
    }

    func emitReady(generation: UInt64) {
        queue?.async { [weak self] in self?.emitReadyOnCurrentQueue(generation: generation) }
    }

    func emitUnreachable(_ classification: BLEClassification) {
        queue?.async { [weak self] in
            self?.delegate?.displayLinkDidClassify(classification)
            self?.delegate?.displayLinkDidUpdateLink(.unreachable)
        }
    }

    private func emitReadyOnCurrentQueue(generation: UInt64) {
        delegate?.displayLinkDidUpdateLink(.ready)
        delegate?.displayLinkDidBecomeReady(
            ReadyBLESession(
                identifier: identifier,
                advertisedName: "UsageInk-Test",
                config: EPDConfig(data: Data(repeating: 0, count: 13))!,
                mtu: 185,
                rleEnabled: rleEnabled,
                timeUnixSeconds: nil,
                generation: generation
            )
        )
    }
}
