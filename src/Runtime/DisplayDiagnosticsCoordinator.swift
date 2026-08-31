import Foundation

enum DisplayDiagnosticsInspectionMode: Sendable, Equatable {
    case raw
    case rle
}

enum DisplayDiagnosticsInspectionCheck: Sendable, Equatable {
    case msbLeft
    case blackPolarity
    case redPolarity
}

struct DisplayDiagnosticsInspection: Sendable, Equatable {
    var runID: DisplayDiagnosticsRunID
    var mode: DisplayDiagnosticsInspectionMode
    var msbLeft: Bool
    var blackPolarity: Bool
    var redPolarity: Bool

    var result: DisplayDiagnosticsInspectionResult {
        DisplayDiagnosticsInspectionResult(
            msbLeft: msbLeft,
            blackPolarity: blackPolarity,
            redPolarity: redPolarity
        )
    }

    var failedChecks: [DisplayDiagnosticsInspectionCheck] {
        var checks: [DisplayDiagnosticsInspectionCheck] = []
        if !msbLeft {
            checks.append(.msbLeft)
        }
        if !blackPolarity {
            checks.append(.blackPolarity)
        }
        if !redPolarity {
            checks.append(.redPolarity)
        }
        return checks
    }
}

struct DisplayDiagnosticsInspectionResult: Sendable, Equatable {
    var msbLeft: Bool
    var blackPolarity: Bool
    var redPolarity: Bool
}

struct DisplayDiagnosticsRunID: Sendable, Equatable, Hashable {
    var rawValue: UUID

    init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

struct DisplayDiagnosticsRunToken: Sendable, Equatable {
    var runID: DisplayDiagnosticsRunID
    var sessionGeneration: UInt64
}

enum DisplayDiagnosticsRLEAvailability: Sendable, Equatable {
    case required
    case unsupported
}

enum DisplayDiagnosticsTransportOutcome: Sendable, Equatable {
    case notRun
    case passed
    case failed(BLEClassification)
}

enum DisplayDiagnosticsRLEOutcome: Sendable, Equatable {
    case notChecked
    case required
    case unsupported
    case notBeneficial
    case passed
    case failed(BLEClassification)
}

enum DisplayDiagnosticsRecoveryOutcome: Sendable, Equatable {
    case notRun
    case passed
    case failed(BLEClassification)
}

enum DisplayDiagnosticsUnavailableReason: Sendable, Equatable {
    case notBound
    case notReady
    case busy
    case sleeping
    case recoveringAfterCancellation
    case ble(BLEClassification)
}

struct DisplayDiagnosticsEvidence: Sendable, Equatable {
    var rawTransport: DisplayDiagnosticsTransportOutcome = .notRun
    var rawInspection: DisplayDiagnosticsInspectionResult?
    var rle: DisplayDiagnosticsRLEOutcome = .notChecked
    var rleInspection: DisplayDiagnosticsInspectionResult?
    var recovery: DisplayDiagnosticsRecoveryOutcome = .notRun
    var postRecoveryRawTransport: DisplayDiagnosticsTransportOutcome = .notRun
}

struct DisplayDiagnosticsRun: Sendable, Equatable {
    var token: DisplayDiagnosticsRunToken
    var evidence: DisplayDiagnosticsEvidence

    var runID: DisplayDiagnosticsRunID {
        token.runID
    }

    var sessionGeneration: UInt64 {
        token.sessionGeneration
    }
}

enum DisplayDiagnosticsRLEReview: Sendable, Equatable {
    case inspectionRequired(DisplayDiagnosticsRun)
    case unsupported(DisplayDiagnosticsRun)

    var run: DisplayDiagnosticsRun {
        switch self {
        case .inspectionRequired(let run), .unsupported(let run):
            return run
        }
    }
}

enum DisplayDiagnosticsRecoveryPhase: Sendable, Equatable {
    case recovering
    case postRecoveryRaw
}

enum DisplayDiagnosticsOperation: Sendable, Equatable {
    case raw
    case rle
    case recovery
    case postRecoveryRaw
}

enum DisplayDiagnosticsFailure: Sendable, Equatable {
    case rleNotBeneficial
    case transport(operation: DisplayDiagnosticsOperation, classification: BLEClassification)
    case inspection(
        mode: DisplayDiagnosticsInspectionMode,
        failedChecks: [DisplayDiagnosticsInspectionCheck]
    )
}

enum DisplayDiagnosticsState: Sendable, Equatable {
    case intro(DisplayDiagnosticsReadiness)
    case rawRunning(DisplayDiagnosticsRun)
    case rawReview(DisplayDiagnosticsRun)
    case rleRunning(DisplayDiagnosticsRun)
    case rleReview(DisplayDiagnosticsRLEReview)
    case recoveryRunning(DisplayDiagnosticsRun, phase: DisplayDiagnosticsRecoveryPhase)
    case pass(DisplayDiagnosticsEvidence)
    case fail(failure: DisplayDiagnosticsFailure, evidence: DisplayDiagnosticsEvidence)

    var runID: DisplayDiagnosticsRunID? {
        switch self {
        case .rawRunning(let run), .rawReview(let run), .rleRunning(let run),
             .recoveryRunning(let run, _):
            return run.runID
        case .rleReview(let review):
            return review.run.runID
        case .intro, .pass, .fail:
            return nil
        }
    }
}

enum DisplayDiagnosticsIntent: Sendable, Equatable {
    case start
    case submitInspection(DisplayDiagnosticsInspection)
    case continueAfterUnsupportedRLE(runID: DisplayDiagnosticsRunID)
    case cancel(runID: DisplayDiagnosticsRunID)
    case dismiss
}

enum DisplayDiagnosticsReadiness: Sendable, Equatable {
    case ready(sessionGeneration: UInt64)
    case unavailable(DisplayDiagnosticsUnavailableReason)
}

enum DisplayDiagnosticsEvent: Sendable, Equatable {
    case readinessChanged(DisplayDiagnosticsReadiness)
    case rawTransportPassed(
        token: DisplayDiagnosticsRunToken,
        rleAvailability: DisplayDiagnosticsRLEAvailability
    )
    case rawTransportFailed(token: DisplayDiagnosticsRunToken, classification: BLEClassification)
    case rleTransportPassed(token: DisplayDiagnosticsRunToken)
    case rleTransportFailed(token: DisplayDiagnosticsRunToken, classification: BLEClassification)
    case rleNotBeneficial(token: DisplayDiagnosticsRunToken)
    case recoveryReady(token: DisplayDiagnosticsRunToken, newSessionGeneration: UInt64)
    case recoveryFailed(token: DisplayDiagnosticsRunToken, classification: BLEClassification)
    case postRecoveryRawPassed(token: DisplayDiagnosticsRunToken)
    case postRecoveryRawFailed(token: DisplayDiagnosticsRunToken, classification: BLEClassification)
}

enum DisplayDiagnosticsAction: Sendable, Equatable {
    case startRaw(DisplayDiagnosticsRunToken)
    case startRLE(DisplayDiagnosticsRunToken)
    case startRecovery(DisplayDiagnosticsRunToken)
    case startPostRecoveryRaw(DisplayDiagnosticsRunToken)
    case cancel(DisplayDiagnosticsRunToken)
}

struct DisplayDiagnosticsCoordinator: Sendable, Equatable {
    private(set) var state: DisplayDiagnosticsState
    private var readiness: DisplayDiagnosticsReadiness

    init(readiness: DisplayDiagnosticsReadiness = .unavailable(.notReady)) {
        self.readiness = readiness
        state = .intro(readiness)
    }

    mutating func send(_ intent: DisplayDiagnosticsIntent) -> [DisplayDiagnosticsAction] {
        switch intent {
        case .start:
            return start()
        case .submitInspection(let inspection):
            return submit(inspection)
        case .continueAfterUnsupportedRLE(let runID):
            return continueAfterUnsupportedRLE(runID: runID)
        case .cancel(let runID):
            return cancel(runID: runID)
        case .dismiss:
            switch state {
            case .pass, .fail:
                state = .intro(readiness)
            case .intro, .rawRunning, .rawReview, .rleRunning, .rleReview, .recoveryRunning:
                break
            }
            return []
        }
    }

    mutating func receive(_ event: DisplayDiagnosticsEvent) -> [DisplayDiagnosticsAction] {
        switch event {
        case .readinessChanged(let next):
            readiness = next
            if case .intro = state {
                state = .intro(next)
            }
            return []

        case .rawTransportPassed(let token, let rleAvailability):
            guard case .rawRunning(var run) = state, run.token == token else {
                return []
            }
            run.evidence.rawTransport = .passed
            switch rleAvailability {
            case .required:
                run.evidence.rle = .required
            case .unsupported:
                run.evidence.rle = .unsupported
            }
            state = .rawReview(run)
            return []

        case .rawTransportFailed(let token, let classification):
            guard case .rawRunning(var run) = state, run.token == token else {
                return []
            }
            run.evidence.rawTransport = .failed(classification)
            fail(
                run,
                reason: .transport(operation: .raw, classification: classification)
            )
            return []

        case .rleTransportPassed(let token):
            guard case .rleRunning(var run) = state, run.token == token else {
                return []
            }
            run.evidence.rle = .passed
            state = .rleReview(.inspectionRequired(run))
            return []

        case .rleTransportFailed(let token, let classification):
            guard case .rleRunning(var run) = state, run.token == token else {
                return []
            }
            run.evidence.rle = .failed(classification)
            fail(
                run,
                reason: .transport(operation: .rle, classification: classification)
            )
            return []

        case .rleNotBeneficial(let token):
            guard case .rleRunning(var run) = state, run.token == token else {
                return []
            }
            run.evidence.rle = .notBeneficial
            fail(run, reason: .rleNotBeneficial)
            return []

        case .recoveryReady(let token, let newSessionGeneration):
            guard case .recoveryRunning(var run, phase: .recovering) = state,
                  run.token == token,
                  newSessionGeneration > token.sessionGeneration else {
                return []
            }
            run.token.sessionGeneration = newSessionGeneration
            run.evidence.recovery = .passed
            state = .recoveryRunning(run, phase: .postRecoveryRaw)
            return [.startPostRecoveryRaw(run.token)]

        case .recoveryFailed(let token, let classification):
            guard case .recoveryRunning(var run, phase: .recovering) = state,
                  run.token == token else {
                return []
            }
            run.evidence.recovery = .failed(classification)
            fail(
                run,
                reason: .transport(operation: .recovery, classification: classification)
            )
            return []

        case .postRecoveryRawPassed(let token):
            guard case .recoveryRunning(var run, phase: .postRecoveryRaw) = state,
                  run.token == token else {
                return []
            }
            run.evidence.postRecoveryRawTransport = .passed
            state = .pass(run.evidence)
            return []

        case .postRecoveryRawFailed(let token, let classification):
            guard case .recoveryRunning(var run, phase: .postRecoveryRaw) = state,
                  run.token == token else {
                return []
            }
            run.evidence.postRecoveryRawTransport = .failed(classification)
            fail(
                run,
                reason: .transport(operation: .postRecoveryRaw, classification: classification)
            )
            return []
        }
    }

    private mutating func start() -> [DisplayDiagnosticsAction] {
        guard case .intro(.ready(let sessionGeneration)) = state else {
            return []
        }
        let run = DisplayDiagnosticsRun(
            token: DisplayDiagnosticsRunToken(
                runID: DisplayDiagnosticsRunID(),
                sessionGeneration: sessionGeneration
            ),
            evidence: DisplayDiagnosticsEvidence()
        )
        state = .rawRunning(run)
        return [.startRaw(run.token)]
    }

    private mutating func submit(
        _ inspection: DisplayDiagnosticsInspection
    ) -> [DisplayDiagnosticsAction] {
        switch state {
        case .rawReview(var run):
            guard inspection.runID == run.runID, inspection.mode == .raw else {
                return []
            }
            run.evidence.rawInspection = inspection.result
            guard inspection.failedChecks.isEmpty else {
                fail(
                    run,
                    reason: .inspection(mode: .raw, failedChecks: inspection.failedChecks)
                )
                return []
            }
            switch run.evidence.rle {
            case .required:
                state = .rleRunning(run)
                return [.startRLE(run.token)]
            case .unsupported:
                state = .rleReview(.unsupported(run))
                return []
            case .notChecked, .notBeneficial, .passed, .failed:
                return []
            }

        case .rleReview(.inspectionRequired(var run)):
            guard inspection.runID == run.runID, inspection.mode == .rle else {
                return []
            }
            run.evidence.rleInspection = inspection.result
            guard inspection.failedChecks.isEmpty else {
                fail(
                    run,
                    reason: .inspection(mode: .rle, failedChecks: inspection.failedChecks)
                )
                return []
            }
            state = .recoveryRunning(run, phase: .recovering)
            return [.startRecovery(run.token)]

        case .intro, .rawRunning, .rleRunning, .rleReview(.unsupported),
             .recoveryRunning, .pass, .fail:
            return []
        }
    }

    private mutating func continueAfterUnsupportedRLE(
        runID: DisplayDiagnosticsRunID
    ) -> [DisplayDiagnosticsAction] {
        guard case .rleReview(.unsupported(let run)) = state, run.runID == runID else {
            return []
        }
        state = .recoveryRunning(run, phase: .recovering)
        return [.startRecovery(run.token)]
    }

    private mutating func cancel(runID: DisplayDiagnosticsRunID) -> [DisplayDiagnosticsAction] {
        let run: DisplayDiagnosticsRun
        switch state {
        case .rawRunning(let active), .rawReview(let active), .rleRunning(let active),
             .recoveryRunning(let active, _):
            run = active
        case .rleReview(let review):
            run = review.run
        case .intro, .pass, .fail:
            return []
        }
        guard run.runID == runID else {
            return []
        }
        readiness = .unavailable(.recoveringAfterCancellation)
        state = .intro(readiness)
        return [.cancel(run.token)]
    }

    private mutating func fail(
        _ run: DisplayDiagnosticsRun,
        reason: DisplayDiagnosticsFailure
    ) {
        state = .fail(failure: reason, evidence: run.evidence)
    }

}
