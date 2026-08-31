import XCTest
@testable import UsageInk

final class DisplayDiagnosticsTransportTests: XCTestCase {
    private let desk = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
    private let runID = DisplayDiagnosticsRunID(
        rawValue: UUID(uuidString: "34A9A47A-B6A2-4F7B-BCC5-BD93446BA920")!
    )

    func testDiagnosticRawTransferKeepsTypedIdentityAndDoesNotCompleteOrdinaryRefresh() throws {
        let harness = DiagnosticsTransportHarness()
        bindReady(harness, rle: true)
        let session = try XCTUnwrap(harness.session)

        let start = harness.coordinator.transferDiagnosticFrame(
            request(
                stage: .raw,
                generation: session.generation,
                black: 0x00,
                red: 0xFF
            )
        )

        XCTAssertEqual(start, .accepted)
        XCTAssertTrue(harness.transferResults.isEmpty)
        harness.clock.advance(15)
        XCTAssertEqual(
            harness.transferResults,
            [
                DisplayDiagnosticTransferResult(
                    runID: runID,
                    stage: .raw,
                    sessionGeneration: session.generation,
                    outcome: .completed(encoding: .raw, rleAdvertised: true)
                ),
            ]
        )
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0)
        XCTAssertTrue(harness.ordinaryRefreshFailures.isEmpty)
        assertAllowedDiagnosticOpcodes(harness.radio.writes)
        for write in harness.radio.writes where write.opcode == DisplayLinkUUIDs.writeImageOpcode {
            XCTAssertEqual(write.data[1] & DisplayLinkUUIDs.writeImageFlagRLE, 0)
        }
    }

    func testDiagnosticRLETransferUsesRequiredEncodingAndDoesNotMasqueradeAsRefresh() throws {
        let harness = DiagnosticsTransportHarness()
        bindReady(harness, rle: true)
        let session = try XCTUnwrap(harness.session)

        XCTAssertEqual(
            harness.coordinator.transferDiagnosticFrame(
                request(
                    stage: .rle,
                    generation: session.generation,
                    black: 0x00,
                    red: 0xFF
                )
            ),
            .accepted
        )
        XCTAssertTrue(
            harness.radio.writes.contains {
                $0.opcode == DisplayLinkUUIDs.writeImageOpcode
                    && $0.data[1] & DisplayLinkUUIDs.writeImageFlagRLE != 0
            }
        )
        harness.clock.advance(15)

        XCTAssertEqual(
            harness.transferResults.last?.outcome,
            .completed(encoding: .rle, rleAdvertised: true)
        )
        XCTAssertEqual(harness.transferResults.last?.runID, runID)
        XCTAssertEqual(harness.transferResults.last?.stage, .rle)
        XCTAssertEqual(harness.transferResults.last?.sessionGeneration, session.generation)
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0)
        XCTAssertTrue(harness.ordinaryRefreshFailures.isEmpty)
        assertAllowedDiagnosticOpcodes(harness.radio.writes)
    }

    func testRequiredRLERetryFailsWhenFreshHandshakeDropsRLEWithoutRawFallback() throws {
        let harness = DiagnosticsTransportHarness()
        harness.radio.maximumWriteWithoutResponse = 20
        harness.radio.maximumWriteWithResponse = 20
        bindReady(harness, rle: true)
        let session = try XCTUnwrap(harness.session)
        harness.radio.peripherals[desk]?.autoMTUText = nil
        harness.radio.holdWriteAcknowledgements = true

        XCTAssertEqual(
            harness.coordinator.transferDiagnosticFrame(
                request(
                    stage: .rle,
                    generation: session.generation,
                    black: 0x00,
                    red: 0xFF
                )
            ),
            .accepted
        )
        XCTAssertTrue(
            harness.radio.writes.contains {
                $0.opcode == DisplayLinkUUIDs.writeImageOpcode
                    && $0.data[1] & DisplayLinkUUIDs.writeImageFlagRLE != 0
            }
        )
        harness.radio.dropDeferredWriteAcknowledgements()
        let writesBeforeRetry = harness.radio.writes.count
        harness.clock.advance(30)
        XCTAssertEqual(harness.radio.writes.last?.data, Data([DisplayLinkUUIDs.initOpcode]))
        harness.radio.acknowledgeNextWrite()
        harness.radio.holdWriteAcknowledgements = false
        harness.radio.emitValue(
            identifier: desk,
            characteristic: DisplayLinkUUIDs.data,
            value: Data("mtu=185 rle=0".utf8)
        )

        XCTAssertEqual(harness.transferResults.count, 1)
        XCTAssertEqual(harness.transferResults[0].outcome, .failed(.requiredRLEUnsupported))
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0)
        XCTAssertTrue(harness.ordinaryRefreshFailures.isEmpty)
        let retryWrites = harness.radio.writes.dropFirst(writesBeforeRetry)
        XCTAssertEqual(retryWrites.map(\.data), [Data([DisplayLinkUUIDs.initOpcode])])
        XCTAssertFalse(
            retryWrites.contains {
                $0.opcode == DisplayLinkUUIDs.writeImageOpcode
                    && $0.data[1] & DisplayLinkUUIDs.writeImageFlagRLE == 0
            }
        )
        assertAllowedDiagnosticOpcodes(harness.radio.writes)
    }

    func testRequiredRLERetryReportsNotBeneficialWithoutSendingFallbackPackets() throws {
        let harness = DiagnosticsTransportHarness()
        bindReady(harness, rle: true)
        let session = try XCTUnwrap(harness.session)
        harness.radio.peripherals[desk]?.autoMTUText = nil
        harness.radio.holdWriteAcknowledgements = true
        let initiallyBeneficial = Data((0..<PlaneEncoder.planeByteCount).map { index in
            let offset = index % 24
            return offset < 4 ? 0 : UInt8((offset - 3) & 0x7F)
        })
        let request = DisplayDiagnosticTransferRequest(
            runID: runID,
            stage: .rle,
            sessionGeneration: session.generation,
            blackPlane: initiallyBeneficial,
            redPlane: initiallyBeneficial
        )

        XCTAssertEqual(harness.coordinator.transferDiagnosticFrame(request), .accepted)
        harness.radio.maximumWriteWithoutResponse = 22
        harness.radio.maximumWriteWithResponse = 22
        harness.radio.dropDeferredWriteAcknowledgements()
        let writesBeforeRetry = harness.radio.writes.count
        harness.clock.advance(30)
        XCTAssertEqual(harness.radio.writes.last?.data, Data([DisplayLinkUUIDs.initOpcode]))
        harness.radio.acknowledgeNextWrite()
        harness.radio.holdWriteAcknowledgements = false
        harness.radio.emitValue(
            identifier: desk,
            characteristic: DisplayLinkUUIDs.data,
            value: Data("mtu=185 rle=1".utf8)
        )

        XCTAssertEqual(harness.transferResults.count, 1)
        XCTAssertEqual(harness.transferResults[0].outcome, .failed(.requiredRLENotBeneficial))
        XCTAssertEqual(
            harness.radio.writes.dropFirst(writesBeforeRetry).map(\.data),
            [Data([DisplayLinkUUIDs.initOpcode])]
        )
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0)
        XCTAssertTrue(harness.ordinaryRefreshFailures.isEmpty)
        XCTAssertEqual(harness.link, .ready)
        assertAllowedDiagnosticOpcodes(harness.radio.writes)
    }

    func testRawRetryCompletionReportsFreshRLEDisabledAfterCapabilityFlip() throws {
        try assertRawRetryCapability(initialRLE: true, freshRLE: false)
    }

    func testRawRetryCompletionReportsFreshRLEEnabledAfterCapabilityFlip() throws {
        try assertRawRetryCapability(initialRLE: false, freshRLE: true)
    }

    func testDiagnosticStartRejectionsAreTypedAndDoNotWrite() throws {
        let harness = DiagnosticsTransportHarness()
        let beforeReady = request(stage: .raw, generation: 1, black: 0, red: 0xFF)
        XCTAssertEqual(harness.coordinator.transferDiagnosticFrame(beforeReady), .notReady)

        bindReady(harness, rle: false)
        let session = try XCTUnwrap(harness.session)
        let baseline = harness.radio.writes.count
        XCTAssertEqual(
            harness.coordinator.transferDiagnosticFrame(
                request(stage: .raw, generation: session.generation + 1, black: 0, red: 0xFF)
            ),
            .staleGeneration
        )
        XCTAssertEqual(
            harness.coordinator.transferDiagnosticFrame(
                request(stage: .rle, generation: session.generation, black: 0, red: 0xFF)
            ),
            .unsupportedRLE
        )
        var invalid = request(
            stage: .raw,
            generation: session.generation,
            black: 0,
            red: 0xFF
        )
        invalid.blackPlane = Data([0])
        XCTAssertEqual(harness.coordinator.transferDiagnosticFrame(invalid), .invalidPlanes)
        XCTAssertEqual(harness.radio.writes.count, baseline)
        XCTAssertTrue(harness.transferResults.isEmpty)

        let accepted = request(
            stage: .raw,
            generation: session.generation,
            black: 0,
            red: 0xFF
        )
        XCTAssertEqual(harness.coordinator.transferDiagnosticFrame(accepted), .accepted)
        let writesDuringTransfer = harness.radio.writes.count
        XCTAssertEqual(harness.coordinator.transferDiagnosticFrame(accepted), .busy)
        XCTAssertEqual(harness.radio.writes.count, writesDuringTransfer)
        harness.coordinator.cancelWork()
    }

    func testDiagnosticInvalidCapacityIsTypedAndCannotCompleteAsOrdinaryRefresh() throws {
        let harness = DiagnosticsTransportHarness()
        bindReady(harness, rle: false)
        let session = try XCTUnwrap(harness.session)
        harness.radio.maximumWriteWithoutResponse = 2
        harness.radio.maximumWriteWithResponse = 2

        XCTAssertEqual(
            harness.coordinator.transferDiagnosticFrame(
                request(
                    stage: .raw,
                    generation: session.generation,
                    black: 0,
                    red: 0xFF
                )
            ),
            .invalidCapacity
        )
        XCTAssertTrue(harness.transferResults.isEmpty)
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0)
        XCTAssertTrue(harness.ordinaryRefreshFailures.isEmpty)
        XCTAssertEqual(harness.link, .ready)
    }

    func testRequiredRLENotBeneficialIsTypedAndWritesNoDiagnosticPackets() throws {
        let harness = DiagnosticsTransportHarness()
        harness.radio.maximumWriteWithoutResponse = 22
        harness.radio.maximumWriteWithResponse = 22
        bindReady(harness, rle: true)
        let session = try XCTUnwrap(harness.session)
        let baselineWrites = harness.radio.writes.count
        let noisy = Data((0..<PlaneEncoder.planeByteCount).map { index in
            UInt8(index & 0x7F == 0 ? 0x01 : UInt8(index & 0x7F))
        })
        let request = DisplayDiagnosticTransferRequest(
            runID: runID,
            stage: .rle,
            sessionGeneration: session.generation,
            blackPlane: noisy,
            redPlane: Data(noisy.reversed())
        )

        XCTAssertEqual(harness.coordinator.transferDiagnosticFrame(request), .rleNotBeneficial)
        XCTAssertEqual(harness.radio.writes.count, baselineWrites)
        XCTAssertTrue(harness.transferResults.isEmpty)
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0)
        XCTAssertTrue(harness.ordinaryRefreshFailures.isEmpty)
        XCTAssertEqual(harness.link, .ready)
    }

    func testRecoveryProbeRequiresConfirmedIdentityAndCompletesOnlyAfterNewReadyGeneration() throws {
        let harness = DiagnosticsTransportHarness()
        bindReady(harness, rle: true)
        let first = try XCTUnwrap(harness.session)
        let recovery = DisplayDiagnosticRecoveryRequest(
            runID: runID,
            sessionGeneration: first.generation
        )
        let baselineWrites = harness.radio.writes.count
        let baselineConnects = harness.radio.connectCount

        XCTAssertEqual(harness.coordinator.probeDiagnosticRecovery(recovery), .identityUnconfirmed)
        XCTAssertEqual(harness.radio.writes.count, baselineWrites)
        XCTAssertEqual(harness.radio.connectCount, baselineConnects)
        harness.coordinator.confirmBoundIdentity(desk)
        XCTAssertEqual(harness.coordinator.probeDiagnosticRecovery(recovery), .accepted)
        XCTAssertTrue(harness.recoveryResults.isEmpty)
        XCTAssertNotEqual(harness.link, .ready)

        harness.clock.advance(2)
        let second = try XCTUnwrap(harness.session)
        XCTAssertGreaterThan(second.generation, first.generation)
        XCTAssertEqual(second.identifier, desk)
        XCTAssertEqual(
            harness.recoveryResults,
            [
                DisplayDiagnosticRecoveryResult(
                    runID: runID,
                    sessionGeneration: first.generation,
                    outcome: .ready(newSessionGeneration: second.generation)
                ),
            ]
        )
        XCTAssertEqual(
            harness.coordinator.transferDiagnosticFrame(
                request(
                    stage: .postRecoveryRaw,
                    generation: second.generation,
                    black: 0xAA,
                    red: 0x55
                )
            ),
            .accepted
        )
        for write in harness.radio.writes.dropFirst(baselineWrites)
            where write.opcode == DisplayLinkUUIDs.writeImageOpcode {
            XCTAssertEqual(write.data[1] & DisplayLinkUUIDs.writeImageFlagRLE, 0)
        }
        harness.clock.advance(15)
        XCTAssertEqual(
            harness.transferResults.last?.outcome,
            .completed(encoding: .raw, rleAdvertised: true)
        )
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0)
        assertAllowedDiagnosticOpcodes(harness.radio.writes)
    }

    func testCancelInvalidatesPendingDiagnosticTransferAndRecoveryCallbacks() throws {
        let transferHarness = DiagnosticsTransportHarness()
        bindReady(transferHarness, rle: false)
        let transferSession = try XCTUnwrap(transferHarness.session)
        XCTAssertEqual(
            transferHarness.coordinator.transferDiagnosticFrame(
                request(
                    stage: .raw,
                    generation: transferSession.generation,
                    black: 0,
                    red: 0xFF
                )
            ),
            .accepted
        )
        transferHarness.coordinator.cancelWork()
        transferHarness.clock.advance(60)
        XCTAssertTrue(transferHarness.transferResults.isEmpty)
        XCTAssertEqual(transferHarness.ordinaryRefreshCompletions, 0)

        let recoveryHarness = DiagnosticsTransportHarness()
        bindReady(recoveryHarness, rle: false)
        let recoverySession = try XCTUnwrap(recoveryHarness.session)
        recoveryHarness.coordinator.confirmBoundIdentity(desk)
        XCTAssertEqual(
            recoveryHarness.coordinator.probeDiagnosticRecovery(
                DisplayDiagnosticRecoveryRequest(
                    runID: runID,
                    sessionGeneration: recoverySession.generation
                )
            ),
            .accepted
        )
        let connectCount = recoveryHarness.radio.connectCount
        recoveryHarness.coordinator.cancelWork()
        recoveryHarness.clock.advance(120)
        XCTAssertTrue(recoveryHarness.recoveryResults.isEmpty)
        XCTAssertEqual(recoveryHarness.radio.connectCount, connectCount)

        recoveryHarness.coordinator.recover(identifier: desk, resetBudget: true)
        recoveryHarness.clock.advance(2)
        let restartedSession = try XCTUnwrap(recoveryHarness.session)
        XCTAssertGreaterThan(restartedSession.generation, recoverySession.generation)
        XCTAssertEqual(
            recoveryHarness.coordinator.probeDiagnosticRecovery(
                DisplayDiagnosticRecoveryRequest(
                    runID: DisplayDiagnosticsRunID(),
                    sessionGeneration: restartedSession.generation
                )
            ),
            .accepted
        )
        recoveryHarness.clock.advance(2)
        XCTAssertEqual(recoveryHarness.recoveryResults.count, 1)
        XCTAssertEqual(
            recoveryHarness.recoveryResults[0].outcome,
            .ready(newSessionGeneration: restartedSession.generation + 1)
        )
    }

    func testAvailabilityTeardownRejectsDiagnosticCallbackReentryAndClearsTransfer() throws {
        for (availability, classification) in [
            (RadioAvailability.unavailable, BLEClassification.bluetoothUnavailable),
            (.unauthorized, .bluetoothUnauthorized),
        ] {
            let harness = DiagnosticsTransportHarness()
            bindReady(harness, rle: false)
            let session = try XCTUnwrap(harness.session)
            let request = request(
                stage: .raw,
                generation: session.generation,
                black: 0,
                red: 0xFF
            )
            harness.reentrantRequest = request
            XCTAssertEqual(harness.coordinator.transferDiagnosticFrame(request), .accepted)
            let imageWritesBeforeTeardown = harness.radio.writes.filter {
                $0.opcode == DisplayLinkUUIDs.writeImageOpcode
            }.count

            harness.radio.setAvailability(availability)

            XCTAssertEqual(harness.transferResults.count, 1)
            XCTAssertEqual(harness.transferResults[0].outcome, .failed(.transport(classification)))
            XCTAssertEqual(harness.reentrantStartResults, [.notReady])
            XCTAssertEqual(harness.reentrantOrdinaryStartResults, [false])
            XCTAssertEqual(
                harness.radio.writes.filter { $0.opcode == DisplayLinkUUIDs.writeImageOpcode }.count,
                imageWritesBeforeTeardown
            )
            XCTAssertEqual(harness.link, .unavailable)
            harness.clock.advance(60)
            XCTAssertEqual(harness.transferResults.count, 1)

            harness.reentrantRequest = nil
            harness.radio.setAvailability(.poweredOn)
            harness.coordinator.startBindScan()
            harness.coordinator.bind(identifier: desk)
            let recovered = try XCTUnwrap(harness.session)
            XCTAssertGreaterThan(recovered.generation, session.generation)
            XCTAssertEqual(
                harness.coordinator.transferDiagnosticFrame(
                    self.request(
                        stage: .raw,
                        generation: recovered.generation,
                        black: 0,
                        red: 0xFF
                    )
                ),
                .accepted
            )
            harness.coordinator.cancelWork()
        }
    }

    private func assertRawRetryCapability(
        initialRLE: Bool,
        freshRLE: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let harness = DiagnosticsTransportHarness()
        harness.radio.maximumWriteWithoutResponse = 20
        harness.radio.maximumWriteWithResponse = 20
        bindReady(harness, rle: initialRLE)
        let session = try XCTUnwrap(harness.session)
        harness.radio.peripherals[desk]?.autoMTUText = nil
        harness.radio.holdWriteAcknowledgements = true
        let request = request(
            stage: .raw,
            generation: session.generation,
            black: 0,
            red: 0xFF
        )
        XCTAssertEqual(
            harness.coordinator.transferDiagnosticFrame(request),
            .accepted,
            file: file,
            line: line
        )
        harness.radio.dropDeferredWriteAcknowledgements()
        harness.clock.advance(30)
        XCTAssertEqual(
            harness.radio.writes.last?.data,
            Data([DisplayLinkUUIDs.initOpcode]),
            file: file,
            line: line
        )
        harness.radio.acknowledgeNextWrite()
        harness.radio.holdWriteAcknowledgements = false
        harness.radio.emitValue(
            identifier: desk,
            characteristic: DisplayLinkUUIDs.data,
            value: Data("mtu=185 rle=\(freshRLE ? 1 : 0)".utf8)
        )
        harness.clock.advance(15)

        XCTAssertEqual(
            harness.transferResults,
            [
                DisplayDiagnosticTransferResult(
                    runID: runID,
                    stage: .raw,
                    sessionGeneration: session.generation,
                    outcome: .completed(encoding: .raw, rleAdvertised: freshRLE)
                ),
            ],
            file: file,
            line: line
        )
        XCTAssertEqual(harness.ordinaryRefreshCompletions, 0, file: file, line: line)
        XCTAssertTrue(harness.ordinaryRefreshFailures.isEmpty, file: file, line: line)
        assertAllowedDiagnosticOpcodes(harness.radio.writes, file: file, line: line)
    }

    private func request(
        stage: DisplayDiagnosticStage,
        generation: UInt64,
        black: UInt8,
        red: UInt8
    ) -> DisplayDiagnosticTransferRequest {
        DisplayDiagnosticTransferRequest(
            runID: runID,
            stage: stage,
            sessionGeneration: generation,
            blackPlane: Data(repeating: black, count: PlaneEncoder.planeByteCount),
            redPlane: Data(repeating: red, count: PlaneEncoder.planeByteCount)
        )
    }

    private func bindReady(_ harness: DiagnosticsTransportHarness, rle: Bool) {
        var spec = FakePeripheralSpec()
        spec.autoMTUText = rle ? "mtu=185 rle=1" : "mtu=185 rle=0"
        harness.radio.peripherals[desk] = spec
        harness.coordinator.attach()
        harness.coordinator.startBindScan()
        harness.coordinator.bind(identifier: desk)
        XCTAssertEqual(harness.link, .ready)
    }

    private func assertAllowedDiagnosticOpcodes(
        _ writes: [BLEWriteRecord],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let allowed: Set<UInt8> = [
            DisplayLinkUUIDs.initOpcode,
            DisplayLinkUUIDs.writeImageOpcode,
            DisplayLinkUUIDs.refreshOpcode,
        ]
        for opcode in writes.compactMap(\.opcode) {
            XCTAssertTrue(allowed.contains(opcode), "unexpected opcode \(opcode)", file: file, line: line)
            XCTAssertFalse(DisplayLinkUUIDs.forbiddenOpcodes.contains(opcode), file: file, line: line)
        }
    }
}

private final class DiagnosticsTransportHarness: DisplayLinkDelegate, DisplayDiagnosticsTransportDelegate {
    let radio = FakeRadio()
    let clock = ManualDisplayClock()
    let coordinator: ReadySessionCoordinator
    var link: BLELinkState = .unbound
    var session: ReadyBLESession?
    var ordinaryRefreshCompletions = 0
    var ordinaryRefreshFailures: [BLEClassification] = []
    var transferResults: [DisplayDiagnosticTransferResult] = []
    var recoveryResults: [DisplayDiagnosticRecoveryResult] = []
    var reentrantRequest: DisplayDiagnosticTransferRequest?
    var reentrantStartResults: [DisplayDiagnosticTransferStartResult] = []
    var reentrantOrdinaryStartResults: [Bool] = []

    init() {
        coordinator = ReadySessionCoordinator(radio: radio, clock: clock)
        coordinator.delegate = self
        coordinator.diagnosticsDelegate = self
    }

    func displayLinkDidChangeAvailability(_ availability: RadioAvailability) {}
    func displayLinkDidUpdateLink(_ state: BLELinkState) { link = state }
    func displayLinkDidUpdateCandidates(_ candidates: [BindCandidate]) {}
    func displayLinkDidClassify(_ classification: BLEClassification) {}
    func displayLinkDidBecomeReady(_ session: ReadyBLESession) { self.session = session }
    func displayLinkDidDisconnect() {}
    func displayLinkDidUpdateReadyConfig(_ config: EPDConfig) { session?.config = config }
    func displayLinkDidFinishConfigWrite(succeeded: Bool) {}
    func displayLinkDidCompleteRefresh() { ordinaryRefreshCompletions += 1 }
    func displayLinkDidFailRefresh(_ classification: BLEClassification) {
        ordinaryRefreshFailures.append(classification)
    }

    func displayLinkDidFinishDiagnosticTransfer(_ result: DisplayDiagnosticTransferResult) {
        transferResults.append(result)
        if let reentrantRequest {
            reentrantStartResults.append(coordinator.transferDiagnosticFrame(reentrantRequest))
            reentrantOrdinaryStartResults.append(
                coordinator.transferDisplayFrame(
                    blackPlane: reentrantRequest.blackPlane,
                    redPlane: reentrantRequest.redPlane,
                    sessionGeneration: reentrantRequest.sessionGeneration
                )
            )
        }
    }

    func displayLinkDidFinishDiagnosticRecovery(_ result: DisplayDiagnosticRecoveryResult) {
        recoveryResults.append(result)
    }
}
