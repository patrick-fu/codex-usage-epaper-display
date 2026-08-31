import XCTest
@testable import UsageInk

final class DisplayDiagnosticsCoordinatorTests: XCTestCase {
    func testIntroReadinessUpdatesAndUnavailableStartIsRejected() throws {
        var coordinator = DisplayDiagnosticsCoordinator()
        XCTAssertEqual(coordinator.state, .intro(.unavailable(.notReady)))
        XCTAssertEqual(coordinator.send(.start), [])
        XCTAssertEqual(coordinator.state, .intro(.unavailable(.notReady)))

        XCTAssertEqual(
            coordinator.receive(.readinessChanged(.unavailable(.busy))),
            []
        )
        XCTAssertEqual(coordinator.state, .intro(.unavailable(.busy)))
        XCTAssertEqual(coordinator.send(.start), [])
        XCTAssertEqual(coordinator.state, .intro(.unavailable(.busy)))

        XCTAssertEqual(
            coordinator.receive(.readinessChanged(.ready(sessionGeneration: 7))),
            []
        )
        XCTAssertEqual(coordinator.state, .intro(.ready(sessionGeneration: 7)))
        let actions = coordinator.send(.start)
        let token = try XCTUnwrap(rawRunningToken(coordinator.state))
        XCTAssertEqual(token.sessionGeneration, 7)
        XCTAssertEqual(actions, [.startRaw(token)])
    }

    func testRawTransportPassEntersReviewAndDoesNotClaimPass() throws {
        var coordinator = try started()
        let token = try XCTUnwrap(rawRunningToken(coordinator.state))

        XCTAssertEqual(
            coordinator.receive(.rawTransportPassed(token: token, rleAvailability: .required)),
            []
        )
        guard case .rawReview(let run) = coordinator.state else {
            return XCTFail("transport pass must stop for manual review")
        }
        XCTAssertEqual(run.evidence.rawTransport, .passed)
        XCTAssertEqual(run.evidence.rle, .required)
        XCTAssertNil(run.evidence.rawInspection)
    }

    func testRawTransportFailureEntersFailWithBoundedClassification() throws {
        var coordinator = try started()
        let token = try XCTUnwrap(rawRunningToken(coordinator.state))

        XCTAssertEqual(
            coordinator.receive(.rawTransportFailed(token: token, classification: .planeTimeout)),
            []
        )
        guard case .fail(let failure, let evidence) = coordinator.state else {
            return XCTFail("expected raw failure")
        }
        XCTAssertEqual(
            failure,
            .transport(operation: .raw, classification: .planeTimeout)
        )
        XCTAssertEqual(evidence.rawTransport, .failed(.planeTimeout))
    }

    func testEveryRawInspectionFailureEntersFail() throws {
        for failedCheck in inspectionChecks {
            var coordinator = try rawReview(rleAvailability: .required)
            let runID = try XCTUnwrap(coordinator.state.runID)
            let inspection = inspection(runID: runID, mode: .raw, failing: failedCheck)

            XCTAssertEqual(coordinator.send(.submitInspection(inspection)), [])
            guard case .fail(let failure, let evidence) = coordinator.state else {
                XCTFail("expected \(failedCheck) to fail RAW inspection")
                continue
            }
            XCTAssertEqual(
                failure,
                .inspection(mode: .raw, failedChecks: [failedCheck])
            )
            XCTAssertEqual(evidence.rawInspection, inspection.result)
        }
    }

    func testRawInspectionPassStartsRequiredRLE() throws {
        var coordinator = try rawReview(rleAvailability: .required)
        let runID = try XCTUnwrap(coordinator.state.runID)
        let inspection = passingInspection(runID: runID, mode: .raw)

        let actions = coordinator.send(.submitInspection(inspection))
        guard case .rleRunning(let run) = coordinator.state else {
            return XCTFail("expected required RLE transfer")
        }
        XCTAssertEqual(run.evidence.rawInspection, inspection.result)
        XCTAssertEqual(actions, [.startRLE(run.token)])
    }

    func testUnsupportedRLERequiresExplicitCurrentRunContinuation() throws {
        var coordinator = try rawReview(rleAvailability: .unsupported)
        let runID = try XCTUnwrap(coordinator.state.runID)

        XCTAssertEqual(
            coordinator.send(.submitInspection(passingInspection(runID: runID, mode: .raw))),
            []
        )
        guard case .rleReview(.unsupported(let run)) = coordinator.state else {
            return XCTFail("expected typed unsupported RLE review")
        }
        XCTAssertEqual(run.evidence.rle, .unsupported)

        XCTAssertEqual(
            coordinator.send(.continueAfterUnsupportedRLE(runID: anotherRunID(than: runID))),
            []
        )
        XCTAssertEqual(coordinator.state, .rleReview(.unsupported(run)))

        XCTAssertEqual(
            coordinator.send(.continueAfterUnsupportedRLE(runID: runID)),
            [.startRecovery(run.token)]
        )
        XCTAssertEqual(
            coordinator.state,
            .recoveryRunning(run, phase: .recovering)
        )
    }

    func testRLETransportPassEntersInspectionReviewAndDoesNotClaimPass() throws {
        var coordinator = try rleRunning()
        let token = try XCTUnwrap(rleRunningToken(coordinator.state))

        XCTAssertEqual(coordinator.receive(.rleTransportPassed(token: token)), [])
        guard case .rleReview(.inspectionRequired(let run)) = coordinator.state else {
            return XCTFail("RLE transport pass must stop for manual review")
        }
        XCTAssertEqual(run.evidence.rle, .passed)
        XCTAssertNil(run.evidence.rleInspection)
    }

    func testAdvertisedRLEFailureDoesNotFallBackToRaw() throws {
        var coordinator = try rleRunning()
        let token = try XCTUnwrap(rleRunningToken(coordinator.state))

        XCTAssertEqual(
            coordinator.receive(.rleTransportFailed(token: token, classification: .refreshTimeout)),
            []
        )
        guard case .fail(let failure, let evidence) = coordinator.state else {
            return XCTFail("required RLE failure must fail diagnostics")
        }
        XCTAssertEqual(
            failure,
            .transport(operation: .rle, classification: .refreshTimeout)
        )
        XCTAssertEqual(evidence.rle, .failed(.refreshTimeout))
        XCTAssertEqual(evidence.postRecoveryRawTransport, .notRun)
    }

    func testRequiredRLENotBeneficialFailsWithoutBLEClassificationAndRejectsStaleToken() throws {
        var coordinator = try rleRunning()
        let token = try XCTUnwrap(rleRunningToken(coordinator.state))
        let staleToken = DisplayDiagnosticsRunToken(
            runID: anotherRunID(than: token.runID),
            sessionGeneration: token.sessionGeneration
        )
        let before = coordinator.state

        XCTAssertEqual(coordinator.receive(.rleNotBeneficial(token: staleToken)), [])
        XCTAssertEqual(coordinator.state, before)
        XCTAssertEqual(coordinator.receive(.rleNotBeneficial(token: token)), [])

        guard case .fail(let failure, let evidence) = coordinator.state else {
            return XCTFail("required RLE not beneficial must fail diagnostics")
        }
        XCTAssertEqual(failure, .rleNotBeneficial)
        XCTAssertEqual(evidence.rle, .notBeneficial)
        XCTAssertEqual(evidence.postRecoveryRawTransport, .notRun)
    }

    func testEveryRLEInspectionFailureEntersFail() throws {
        for failedCheck in inspectionChecks {
            var coordinator = try rleReview()
            let runID = try XCTUnwrap(coordinator.state.runID)
            let inspection = inspection(runID: runID, mode: .rle, failing: failedCheck)

            XCTAssertEqual(coordinator.send(.submitInspection(inspection)), [])
            guard case .fail(let failure, let evidence) = coordinator.state else {
                XCTFail("expected \(failedCheck) to fail RLE inspection")
                continue
            }
            XCTAssertEqual(
                failure,
                .inspection(mode: .rle, failedChecks: [failedCheck])
            )
            XCTAssertEqual(evidence.rleInspection, inspection.result)
        }
    }

    func testRequiredRLEPathPassesOnlyAfterRecoveryAndPostRecoveryRaw() throws {
        var coordinator = try rleReview()
        let runID = try XCTUnwrap(coordinator.state.runID)
        let recoveryActions = coordinator.send(
            .submitInspection(passingInspection(runID: runID, mode: .rle))
        )
        guard case .recoveryRunning(let recoveringRun, phase: .recovering) = coordinator.state else {
            return XCTFail("expected recovery")
        }
        XCTAssertEqual(recoveryActions, [.startRecovery(recoveringRun.token)])

        let postRawActions = coordinator.receive(
            .recoveryReady(token: recoveringRun.token, newSessionGeneration: 12)
        )
        guard case .recoveryRunning(let postRawRun, phase: .postRecoveryRaw) = coordinator.state else {
            return XCTFail("recovery alone must not pass diagnostics")
        }
        XCTAssertEqual(postRawRun.sessionGeneration, 12)
        XCTAssertEqual(postRawRun.evidence.recovery, .passed)
        XCTAssertEqual(postRawActions, [.startPostRecoveryRaw(postRawRun.token)])

        XCTAssertEqual(
            coordinator.receive(.postRecoveryRawPassed(token: postRawRun.token)),
            []
        )
        guard case .pass(let evidence) = coordinator.state else {
            return XCTFail("expected pass after post-recovery RAW")
        }
        XCTAssertEqual(evidence.rawTransport, .passed)
        XCTAssertEqual(evidence.rle, .passed)
        XCTAssertEqual(evidence.recovery, .passed)
        XCTAssertEqual(evidence.postRecoveryRawTransport, .passed)
        XCTAssertNotNil(evidence.rawInspection)
        XCTAssertNotNil(evidence.rleInspection)
    }

    func testRecoveryRejectsSameGenerationAndOldSessionCallbacks() throws {
        var coordinator = try recoveryRunningUnsupportedRLE()
        guard case .recoveryRunning(let recoveringRun, phase: .recovering) = coordinator.state else {
            return XCTFail("expected recovery")
        }

        XCTAssertEqual(
            coordinator.receive(
                .recoveryReady(
                    token: recoveringRun.token,
                    newSessionGeneration: recoveringRun.sessionGeneration
                )
            ),
            []
        )
        XCTAssertEqual(
            coordinator.state,
            .recoveryRunning(recoveringRun, phase: .recovering)
        )

        XCTAssertEqual(
            coordinator.receive(
                .recoveryReady(
                    token: recoveringRun.token,
                    newSessionGeneration: recoveringRun.sessionGeneration &+ 1
                )
            ),
            [.startPostRecoveryRaw(
                DisplayDiagnosticsRunToken(
                    runID: recoveringRun.runID,
                    sessionGeneration: recoveringRun.sessionGeneration &+ 1
                )
            )]
        )
        guard case .recoveryRunning(let postRawRun, phase: .postRecoveryRaw) = coordinator.state else {
            return XCTFail("expected post-recovery RAW")
        }

        XCTAssertEqual(
            coordinator.receive(.postRecoveryRawPassed(token: recoveringRun.token)),
            []
        )
        XCTAssertEqual(
            coordinator.state,
            .recoveryRunning(postRawRun, phase: .postRecoveryRaw)
        )
        XCTAssertEqual(
            coordinator.receive(.postRecoveryRawPassed(token: postRawRun.token)),
            []
        )
        guard case .pass = coordinator.state else {
            return XCTFail("expected current session callback to pass")
        }
    }

    func testPostRecoveryRawFailureRetainsTypedEvidence() throws {
        var coordinator = try recoveryRunningUnsupportedRLE()
        guard case .recoveryRunning(let recoveringRun, phase: .recovering) = coordinator.state else {
            return XCTFail("expected recovery")
        }
        _ = coordinator.receive(
            .recoveryReady(token: recoveringRun.token, newSessionGeneration: 20)
        )
        guard case .recoveryRunning(let postRawRun, phase: .postRecoveryRaw) = coordinator.state else {
            return XCTFail("expected post-recovery RAW")
        }

        XCTAssertEqual(
            coordinator.receive(
                .postRecoveryRawFailed(token: postRawRun.token, classification: .disconnected)
            ),
            []
        )
        guard case .fail(let failure, let evidence) = coordinator.state else {
            return XCTFail("expected post-recovery failure")
        }
        XCTAssertEqual(
            failure,
            .transport(operation: .postRecoveryRaw, classification: .disconnected)
        )
        XCTAssertEqual(evidence.rle, .unsupported)
        XCTAssertEqual(evidence.recovery, .passed)
        XCTAssertEqual(evidence.postRecoveryRawTransport, .failed(.disconnected))
    }

    func testRecoveryFailureRetainsTypedEvidenceAndCannotStartPostRecoveryRaw() throws {
        var coordinator = try recoveryRunningUnsupportedRLE()
        guard case .recoveryRunning(let run, phase: .recovering) = coordinator.state else {
            return XCTFail("expected recovery")
        }

        XCTAssertEqual(
            coordinator.receive(
                .recoveryFailed(token: run.token, classification: .retryExhausted)
            ),
            []
        )
        guard case .fail(let failure, let evidence) = coordinator.state else {
            return XCTFail("expected recovery failure")
        }
        XCTAssertEqual(
            failure,
            .transport(operation: .recovery, classification: .retryExhausted)
        )
        XCTAssertEqual(evidence.recovery, .failed(.retryExhausted))
        XCTAssertEqual(evidence.postRecoveryRawTransport, .notRun)
    }

    func testStaleIntentAndOutOfOrderEventAreNoOps() throws {
        var coordinator = try rawReview(rleAvailability: .required)
        let runID = try XCTUnwrap(coordinator.state.runID)
        let before = coordinator.state

        XCTAssertEqual(
            coordinator.send(
                .submitInspection(passingInspection(runID: runID, mode: .rle))
            ),
            []
        )
        XCTAssertEqual(coordinator.state, before)
        XCTAssertEqual(
            coordinator.send(
                .submitInspection(
                    passingInspection(runID: anotherRunID(than: runID), mode: .raw)
                )
            ),
            []
        )
        XCTAssertEqual(coordinator.state, before)

        let token = try XCTUnwrap(rawReviewToken(coordinator.state))
        XCTAssertEqual(coordinator.receive(.rleTransportPassed(token: token)), [])
        XCTAssertEqual(coordinator.state, before)
    }

    func testCancelInvalidatesOldRunAndNewStartUsesAnotherRunID() throws {
        var coordinator = try started(sessionGeneration: 3)
        let oldToken = try XCTUnwrap(rawRunningToken(coordinator.state))

        XCTAssertEqual(
            coordinator.send(.cancel(runID: anotherRunID(than: oldToken.runID))),
            []
        )
        XCTAssertEqual(coordinator.state.runID, oldToken.runID)
        XCTAssertEqual(
            coordinator.send(.cancel(runID: oldToken.runID)),
            [.cancel(oldToken)]
        )
        XCTAssertEqual(
            coordinator.state,
            .intro(.unavailable(.recoveringAfterCancellation))
        )
        XCTAssertEqual(
            coordinator.receive(
                .rawTransportPassed(token: oldToken, rleAvailability: .required)
            ),
            []
        )
        XCTAssertEqual(
            coordinator.state,
            .intro(.unavailable(.recoveringAfterCancellation))
        )

        XCTAssertEqual(coordinator.send(.start), [])
        XCTAssertEqual(
            coordinator.receive(.readinessChanged(.ready(sessionGeneration: 3))),
            []
        )
        let startActions = coordinator.send(.start)
        let newToken = try XCTUnwrap(rawRunningToken(coordinator.state))
        XCTAssertEqual(
            startActions,
            [.startRaw(newToken)]
        )
        XCTAssertNotEqual(newToken.runID, oldToken.runID)
        XCTAssertEqual(
            coordinator.receive(
                .rawTransportPassed(token: oldToken, rleAvailability: .required)
            ),
            []
        )
        XCTAssertEqual(rawRunningToken(coordinator.state), newToken)
    }

    func testDismissClearsTerminalEvidenceBeforeAnotherRun() throws {
        var coordinator = try started()
        let oldToken = try XCTUnwrap(rawRunningToken(coordinator.state))
        _ = coordinator.receive(
            .rawTransportFailed(token: oldToken, classification: .planeTimeout)
        )
        guard case .fail = coordinator.state else {
            return XCTFail("expected terminal failure")
        }

        XCTAssertEqual(coordinator.send(.dismiss), [])
        XCTAssertEqual(coordinator.state, .intro(.ready(sessionGeneration: 10)))
        XCTAssertEqual(
            coordinator.receive(.readinessChanged(.ready(sessionGeneration: 30))),
            []
        )
        let startActions = coordinator.send(.start)
        let newToken = try XCTUnwrap(rawRunningToken(coordinator.state))
        XCTAssertEqual(
            startActions,
            [.startRaw(newToken)]
        )
        XCTAssertEqual(newToken.sessionGeneration, 30)
        XCTAssertNotEqual(newToken.runID, oldToken.runID)
        XCTAssertEqual(
            coordinator.receive(
                .rawTransportPassed(token: oldToken, rleAvailability: .unsupported)
            ),
            []
        )
        XCTAssertEqual(coordinator.state.runID, newToken.runID)
    }
}

private let inspectionChecks: [DisplayDiagnosticsInspectionCheck] = [
    .msbLeft,
    .blackPolarity,
    .redPolarity,
]

private func anotherRunID(
    than runID: DisplayDiagnosticsRunID
) -> DisplayDiagnosticsRunID {
    let first = DisplayDiagnosticsRunID(
        rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    )
    if first != runID {
        return first
    }
    return DisplayDiagnosticsRunID(
        rawValue: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    )
}

private func started(
    sessionGeneration: UInt64 = 10
) throws -> DisplayDiagnosticsCoordinator {
    var coordinator = DisplayDiagnosticsCoordinator()
    _ = coordinator.receive(.readinessChanged(.ready(sessionGeneration: sessionGeneration)))
    let actions = coordinator.send(.start)
    let token = try XCTUnwrap(rawRunningToken(coordinator.state))
    XCTAssertEqual(actions, [.startRaw(token)])
    return coordinator
}

private func rawReview(
    rleAvailability: DisplayDiagnosticsRLEAvailability
) throws -> DisplayDiagnosticsCoordinator {
    var coordinator = try started()
    let token = try XCTUnwrap(rawRunningToken(coordinator.state))
    _ = coordinator.receive(
        .rawTransportPassed(token: token, rleAvailability: rleAvailability)
    )
    guard case .rawReview = coordinator.state else {
        throw DisplayDiagnosticsTestError.unexpectedState
    }
    return coordinator
}

private func rleRunning() throws -> DisplayDiagnosticsCoordinator {
    var coordinator = try rawReview(rleAvailability: .required)
    let runID = try XCTUnwrap(coordinator.state.runID)
    _ = coordinator.send(.submitInspection(passingInspection(runID: runID, mode: .raw)))
    guard case .rleRunning = coordinator.state else {
        throw DisplayDiagnosticsTestError.unexpectedState
    }
    return coordinator
}

private func rleReview() throws -> DisplayDiagnosticsCoordinator {
    var coordinator = try rleRunning()
    let token = try XCTUnwrap(rleRunningToken(coordinator.state))
    _ = coordinator.receive(.rleTransportPassed(token: token))
    guard case .rleReview(.inspectionRequired) = coordinator.state else {
        throw DisplayDiagnosticsTestError.unexpectedState
    }
    return coordinator
}

private func recoveryRunningUnsupportedRLE() throws -> DisplayDiagnosticsCoordinator {
    var coordinator = try rawReview(rleAvailability: .unsupported)
    let runID = try XCTUnwrap(coordinator.state.runID)
    _ = coordinator.send(.submitInspection(passingInspection(runID: runID, mode: .raw)))
    _ = coordinator.send(.continueAfterUnsupportedRLE(runID: runID))
    guard case .recoveryRunning(_, phase: .recovering) = coordinator.state else {
        throw DisplayDiagnosticsTestError.unexpectedState
    }
    return coordinator
}

private func passingInspection(
    runID: DisplayDiagnosticsRunID,
    mode: DisplayDiagnosticsInspectionMode
) -> DisplayDiagnosticsInspection {
    DisplayDiagnosticsInspection(
        runID: runID,
        mode: mode,
        msbLeft: true,
        blackPolarity: true,
        redPolarity: true
    )
}

private func inspection(
    runID: DisplayDiagnosticsRunID,
    mode: DisplayDiagnosticsInspectionMode,
    failing check: DisplayDiagnosticsInspectionCheck
) -> DisplayDiagnosticsInspection {
    DisplayDiagnosticsInspection(
        runID: runID,
        mode: mode,
        msbLeft: check != .msbLeft,
        blackPolarity: check != .blackPolarity,
        redPolarity: check != .redPolarity
    )
}

private func rawRunningToken(
    _ state: DisplayDiagnosticsState
) -> DisplayDiagnosticsRunToken? {
    guard case .rawRunning(let run) = state else {
        return nil
    }
    return run.token
}

private func rawReviewToken(
    _ state: DisplayDiagnosticsState
) -> DisplayDiagnosticsRunToken? {
    guard case .rawReview(let run) = state else {
        return nil
    }
    return run.token
}

private func rleRunningToken(
    _ state: DisplayDiagnosticsState
) -> DisplayDiagnosticsRunToken? {
    guard case .rleRunning(let run) = state else {
        return nil
    }
    return run.token
}

private enum DisplayDiagnosticsTestError: Error {
    case unexpectedState
}
