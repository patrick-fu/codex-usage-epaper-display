import Foundation

protocol DisplayClock: AnyObject {
    func schedule(id: String, after: TimeInterval, _ body: @escaping () -> Void)
    func cancel(id: String)
    func cancelAll()
}

protocol DisplayLinkDelegate: AnyObject {
    func displayLinkDidChangeAvailability(_ availability: RadioAvailability)
    func displayLinkDidUpdateLink(_ state: BLELinkState)
    func displayLinkDidUpdateCandidates(_ candidates: [BindCandidate])
    func displayLinkDidClassify(_ classification: BLEClassification)
    func displayLinkDidBecomeReady(_ session: ReadyBLESession)
    func displayLinkDidDisconnect()
    func displayLinkDidUpdateReadyConfig(_ config: EPDConfig)
    func displayLinkDidFinishConfigWrite(succeeded: Bool)
    func displayLinkDidCompleteRefresh()
    func displayLinkDidFailRefresh(_ classification: BLEClassification)
}

extension DisplayLinkDelegate {
    func displayLinkDidCompleteRefresh() {}
    func displayLinkDidFailRefresh(_ classification: BLEClassification) {}
}

enum DisplayDiagnosticStage: Sendable, Equatable {
    case raw
    case rle
    case postRecoveryRaw

    var requiredEncoding: ImageEncoding {
        switch self {
        case .raw, .postRecoveryRaw:
            return .raw
        case .rle:
            return .rle
        }
    }

    var encodingPolicy: ImageEncodingPolicy {
        requiredEncoding == .raw ? .rawRequired : .rleRequired
    }
}

struct DisplayDiagnosticTransferRequest: Sendable, Equatable {
    var runID: DisplayDiagnosticsRunID
    var stage: DisplayDiagnosticStage
    var sessionGeneration: UInt64
    var blackPlane: Data
    var redPlane: Data
}

enum DisplayDiagnosticTransferStartResult: Sendable, Equatable {
    case accepted
    case busy
    case notReady
    case staleGeneration
    case unsupportedRLE
    case rleNotBeneficial
    case invalidPlanes
    case invalidCapacity
}

enum DisplayDiagnosticTransferFailure: Sendable, Equatable {
    case transport(BLEClassification)
    case requiredRLEUnsupported
    case requiredRLENotBeneficial
}

enum DisplayDiagnosticTransferOutcome: Sendable, Equatable {
    case completed(encoding: ImageEncoding, rleAdvertised: Bool)
    case failed(DisplayDiagnosticTransferFailure)
}

struct DisplayDiagnosticTransferResult: Sendable, Equatable {
    var runID: DisplayDiagnosticsRunID
    var stage: DisplayDiagnosticStage
    var sessionGeneration: UInt64
    var outcome: DisplayDiagnosticTransferOutcome
}

struct DisplayDiagnosticRecoveryRequest: Sendable, Equatable {
    var runID: DisplayDiagnosticsRunID
    var sessionGeneration: UInt64
}

enum DisplayDiagnosticRecoveryStartResult: Sendable, Equatable {
    case accepted
    case busy
    case notReady
    case staleGeneration
    case identityUnconfirmed
}

enum DisplayDiagnosticRecoveryOutcome: Sendable, Equatable {
    case ready(newSessionGeneration: UInt64)
    case failed(BLEClassification)
}

struct DisplayDiagnosticRecoveryResult: Sendable, Equatable {
    var runID: DisplayDiagnosticsRunID
    var sessionGeneration: UInt64
    var outcome: DisplayDiagnosticRecoveryOutcome
}

protocol DisplayDiagnosticsTransportDelegate: AnyObject {
    func displayLinkDidFinishDiagnosticTransfer(_ result: DisplayDiagnosticTransferResult)
    func displayLinkDidFinishDiagnosticRecovery(_ result: DisplayDiagnosticRecoveryResult)
}

protocol DisplayLinkControlling: AnyObject {
    var delegate: DisplayLinkDelegate? { get set }
    var diagnosticsDelegate: DisplayDiagnosticsTransportDelegate? { get set }
    func attach()
    func confirmBoundIdentity(_ identifier: UUID?)
    func startBindScan()
    func bind(identifier: UUID)
    func recover(identifier: UUID, resetBudget: Bool)
    func unbind()
    func cancelWork()
    func writeWakeupPin(_ pin: UInt8, sessionGeneration: UInt64, configDigest: Data) -> Bool
    func transferDisplayFrame(blackPlane: Data, redPlane: Data, sessionGeneration: UInt64) -> Bool
    func transferDiagnosticFrame(
        _ request: DisplayDiagnosticTransferRequest
    ) -> DisplayDiagnosticTransferStartResult
    func probeDiagnosticRecovery(
        _ request: DisplayDiagnosticRecoveryRequest
    ) -> DisplayDiagnosticRecoveryStartResult
    func noteHostWillSleep()
}

extension DisplayLinkControlling {
    var diagnosticsDelegate: DisplayDiagnosticsTransportDelegate? {
        get { nil }
        set {}
    }

    func transferDiagnosticFrame(
        _ request: DisplayDiagnosticTransferRequest
    ) -> DisplayDiagnosticTransferStartResult {
        _ = request
        return .notReady
    }

    func probeDiagnosticRecovery(
        _ request: DisplayDiagnosticRecoveryRequest
    ) -> DisplayDiagnosticRecoveryStartResult {
        _ = request
        return .notReady
    }
}

final class NullDisplayLink: DisplayLinkControlling {
    weak var delegate: DisplayLinkDelegate?
    weak var diagnosticsDelegate: DisplayDiagnosticsTransportDelegate?

    func attach() {}
    func confirmBoundIdentity(_ identifier: UUID?) {}
    func startBindScan() {}
    func bind(identifier: UUID) {}
    func recover(identifier: UUID, resetBudget: Bool) {}
    func unbind() {}
    func cancelWork() {}
    func writeWakeupPin(_ pin: UInt8, sessionGeneration: UInt64, configDigest: Data) -> Bool {
        false
    }

    func transferDisplayFrame(blackPlane: Data, redPlane: Data, sessionGeneration: UInt64) -> Bool {
        false
    }

    func noteHostWillSleep() {}
}
