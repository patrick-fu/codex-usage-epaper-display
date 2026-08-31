import Foundation

private enum RadioWriteOperation {
    case initialize
    case setConfig(EPDConfig)
    case planeFlush
    case refreshOpcode
    case retryInitialize
}

private struct DiagnosticTransferIdentity {
    var runID: DisplayDiagnosticsRunID
    var stage: DisplayDiagnosticStage
    var sessionGeneration: UInt64
}

private enum TransferOwner {
    case refresh
    case diagnostics(DiagnosticTransferIdentity)
}

private struct TransferSession {
    var generation: UInt64
    var owner: TransferOwner
    var encodingPolicy: ImageEncodingPolicy
    var encoding: ImageEncoding
    var black: Data
    var red: Data
    var chunks: [PlannedImageChunk]
    var index: Int
    var retryUsed: Bool
    var awaitingRetryHandshake: Bool
    var retryInitAcked: Bool
    var retryFreshMTU: Bool
    var waitingForCredit: Bool
    var observing: Bool
}

private struct DiagnosticRecoverySession {
    var request: DisplayDiagnosticRecoveryRequest
    var confirmedIdentifier: UUID
}

private struct InFlightWrite {
    var operationID: UInt64
    var operation: RadioWriteOperation
}

final class ReadySessionCoordinator: DisplayLinkControlling, RadioTransportDelegate {
    weak var delegate: DisplayLinkDelegate?
    weak var diagnosticsDelegate: DisplayDiagnosticsTransportDelegate?
    private let radio: RadioTransport
    private let clock: DisplayClock
    private var availability: RadioAvailability = .unknown
    private var link: BLELinkState = .unbound
    private var candidates: [UUID: BindCandidate] = [:]
    private var confirmedIdentity: UUID?
    private var activeIdentifier: UUID?
    private var advertisedNames: [UUID: String] = [:]
    private var sawConfig = false
    private var initGateOpen = false
    private var initGeneration = 0
    private var currentConfig: EPDConfig?
    private var rleEnabled = false
    private var timeUnixSeconds: Int?
    private var sessionGeneration: UInt64 = 0
    private var firmwareMTU = 0
    private var nextWriteOperationID: UInt64 = 0
    private var inFlightWrites: [InFlightWrite] = []
    private var transfer: TransferSession?
    private var inFlightIsRefresh = false
    private var recoveryActive = false
    private var recoveryExhausted = false
    private var recoveryAttemptsUsed = 0
    private var handlingFailure = false
    private var pendingRecovery: (identifier: UUID, resetBudget: Bool)?
    private var diagnosticRecovery: DiagnosticRecoverySession?

    static let recoveryAttemptLimit = 5
    static let recoveryInitialDelay: TimeInterval = 2
    static let recoveryRetryDelays: [TimeInterval] = [5, 15, 45, 90]

    init(radio: RadioTransport, clock: DisplayClock) {
        self.radio = radio
        self.clock = clock
        radio.delegate = self
    }

    func attach() {
        radio.start()
    }

    func confirmBoundIdentity(_ identifier: UUID?) {
        confirmedIdentity = identifier
        if identifier != nil, link == .unbound || link == .disconnected {
            emitLink(.disconnected)
        } else if identifier == nil, link == .disconnected {
            emitLink(.unbound)
        }
    }

    func startBindScan() {
        guard confirmedIdentity == nil else {
            return
        }
        guard availability == .poweredOn else {
            classify(availability == .unauthorized ? .bluetoothUnauthorized : .bluetoothUnavailable)
            return
        }
        cancelTimers()
        candidates.removeAll()
        emitCandidates()
        emitLink(.scanning)
        radio.scan(service: DisplayLinkUUIDs.service)
        clock.schedule(id: "scan", after: 15) { [weak self] in
            self?.handleScanTimeout()
        }
    }

    func bind(identifier: UUID) {
        if let confirmedIdentity, confirmedIdentity != identifier {
            return
        }
        startConnect(identifier: identifier)
    }

    func recover(identifier: UUID, resetBudget: Bool = false) {
        guard confirmedIdentity == identifier else {
            return
        }
        guard availability == .poweredOn else {
            pendingRecovery = (identifier, resetBudget)
            return
        }
        pendingRecovery = nil
        if link == .ready {
            return
        }
        if recoveryActive {
            return
        }
        if recoveryExhausted, !resetBudget {
            return
        }
        startRecoveryBudget(identifier: identifier)
    }

    func unbind() {
        confirmedIdentity = nil
        abortRecoveryBudget()
        cancelWork()
        emitLink(.unbound)
    }

    func writeWakeupPin(_ pin: UInt8, sessionGeneration: UInt64, configDigest: Data) -> Bool {
        guard link == .ready,
              self.sessionGeneration == sessionGeneration,
              let identifier = activeIdentifier,
              let current = currentConfig,
              current.digest == configDigest,
              let next = current.replacingWakeupPin(pin),
              next.differsOnlyByWakeupPin(from: current),
              transfer == nil,
              !hasInFlightSetConfig
        else {
            return false
        }
        var payload = Data([DisplayLinkUUIDs.setConfigOpcode])
        payload.append(contentsOf: next.bytes)
        issueWrite(identifier: identifier, data: payload, operation: .setConfig(next))
        return true
    }

    func transferDisplayFrame(blackPlane: Data, redPlane: Data, sessionGeneration: UInt64) -> Bool {
        guard availability == .poweredOn,
              !handlingFailure,
              link == .ready,
              self.sessionGeneration == sessionGeneration,
              activeIdentifier != nil,
              transfer == nil else {
            return false
        }
        guard firmwareMTU > 0 else {
            fail(.mtuInvalid)
            return false
        }
        let planning = startImageTransfer(
            blackPlane: blackPlane,
            redPlane: redPlane,
            sessionGeneration: sessionGeneration,
            owner: .refresh,
            encodingPolicy: .adaptive,
            retryUsed: false
        )
        if case .success = planning {
            return true
        }
        if case .failure(.invalidChunkCapacity) = planning {
            fail(.mtuInvalid)
        }
        return false
    }

    func transferDiagnosticFrame(
        _ request: DisplayDiagnosticTransferRequest
    ) -> DisplayDiagnosticTransferStartResult {
        guard availability == .poweredOn,
              !handlingFailure,
              link == .ready,
              activeIdentifier != nil else {
            return .notReady
        }
        guard sessionGeneration == request.sessionGeneration else {
            return .staleGeneration
        }
        guard transfer == nil, diagnosticRecovery == nil else {
            return .busy
        }
        guard request.blackPlane.count == PlaneEncoder.planeByteCount,
              request.redPlane.count == PlaneEncoder.planeByteCount else {
            return .invalidPlanes
        }
        if request.stage.requiredEncoding == .rle, !rleEnabled {
            return .unsupportedRLE
        }
        guard firmwareMTU > 0 else {
            return .notReady
        }
        let identity = DiagnosticTransferIdentity(
            runID: request.runID,
            stage: request.stage,
            sessionGeneration: request.sessionGeneration
        )
        let planning = startImageTransfer(
            blackPlane: request.blackPlane,
            redPlane: request.redPlane,
            sessionGeneration: request.sessionGeneration,
            owner: .diagnostics(identity),
            encodingPolicy: request.stage.encodingPolicy,
            retryUsed: false
        )
        switch planning {
        case .success:
            return .accepted
        case .failure(.invalidPlaneSize):
            return .invalidPlanes
        case .failure(.invalidChunkCapacity):
            return .invalidCapacity
        case .failure(.requiredRLEUnsupported):
            return .unsupportedRLE
        case .failure(.requiredRLENotBeneficial):
            return .rleNotBeneficial
        }
    }

    func probeDiagnosticRecovery(
        _ request: DisplayDiagnosticRecoveryRequest
    ) -> DisplayDiagnosticRecoveryStartResult {
        guard availability == .poweredOn,
              !handlingFailure,
              link == .ready,
              let identifier = activeIdentifier else {
            return .notReady
        }
        guard sessionGeneration == request.sessionGeneration else {
            return .staleGeneration
        }
        guard transfer == nil, diagnosticRecovery == nil, !recoveryActive else {
            return .busy
        }
        guard confirmedIdentity == identifier else {
            return .identityUnconfirmed
        }
        diagnosticRecovery = DiagnosticRecoverySession(
            request: request,
            confirmedIdentifier: identifier
        )
        startRecoveryBudget(identifier: identifier)
        return .accepted
    }

    func noteHostWillSleep() {
        abortRecoveryBudget()
        failLiveSession(classification: .disconnected, linkState: idleLink())
    }

    func cancelWork() {
        invalidateDiagnosticCallbacks()
        abortRecoveryBudget()
        cancelTimers()
        radio.stopScan()
        if let activeIdentifier {
            radio.cancelConnection(identifier: activeIdentifier)
        }
        resetSession()
        if confirmedIdentity != nil {
            emitLink(link == .unavailable ? .unavailable : .disconnected)
        } else if availability == .unauthorized || availability == .unavailable {
            emitLink(.unavailable)
        } else {
            emitLink(.unbound)
        }
    }

    func radioDidChangeAvailability(_ availability: RadioAvailability) {
        let previous = self.availability
        self.availability = availability
        switch availability {
        case .unknown:
            break
        case .unauthorized:
            abortRecoveryBudget()
            failLiveSession(classification: .bluetoothUnauthorized, linkState: .unavailable)
        case .unavailable:
            abortRecoveryBudget()
            failLiveSession(classification: .bluetoothUnavailable, linkState: .unavailable)
        case .poweredOn:
            if recoveryActive {
                if link == .unavailable {
                    emitLink(.disconnected)
                }
            } else if link == .unavailable || previous != .poweredOn {
                emitLink(idleLink())
            }
            if let pending = pendingRecovery, confirmedIdentity == pending.identifier {
                recover(identifier: pending.identifier, resetBudget: pending.resetBudget)
            }
        }
        delegate?.displayLinkDidChangeAvailability(availability)
    }

    func radioDidDiscover(identifier: UUID, name: String?, rssi: Int) {
        advertisedNames[identifier] = name ?? advertisedNames[identifier]
        candidates[identifier] = BindCandidate(
            identifier: identifier,
            advertisedName: advertisedNames[identifier],
            rssi: rssi
        )
        emitCandidates()
        if recoveryActive, link == .scanning, identifier == confirmedIdentity {
            clock.cancel(id: "scan")
            radio.stopScan()
            startConnect(identifier: identifier)
        }
    }

    func radioDidConnect(identifier: UUID) {
        guard activeIdentifier == identifier, link == .connecting else {
            return
        }
        clock.cancel(id: "connect")
        emitLink(.discovering)
        radio.discoverServices(identifier: identifier, uuids: [DisplayLinkUUIDs.service])
    }

    func radioDidFailToConnect(identifier: UUID) {
        guard activeIdentifier == identifier else {
            return
        }
        fail(.connectFailed)
    }

    func radioDidDisconnect(identifier: UUID) {
        guard !handlingFailure else {
            return
        }
        guard activeIdentifier == identifier || confirmedIdentity == identifier else {
            return
        }
        if link == .ready || activeIdentifier == identifier {
            fail(.disconnected)
        }
    }

    func radioIsReadyToSendWriteWithoutResponse(identifier: UUID) {
        guard activeIdentifier == identifier, transfer?.waitingForCredit == true else {
            return
        }
        pumpTransfer()
    }

    func radioDidDiscoverServices(identifier: UUID, services: [UUID]) {
        guard activeIdentifier == identifier, link == .discovering else {
            return
        }
        guard services.contains(DisplayLinkUUIDs.service) else {
            fail(.serviceMissing)
            return
        }
        radio.discoverCharacteristics(
            identifier: identifier,
            service: DisplayLinkUUIDs.service,
            uuids: [DisplayLinkUUIDs.data, DisplayLinkUUIDs.version]
        )
    }

    func radioDidDiscoverCharacteristics(
        identifier: UUID,
        service: UUID,
        characteristics: [RadioCharacteristic]
    ) {
        guard activeIdentifier == identifier, link == .discovering, service == DisplayLinkUUIDs.service else {
            return
        }
        guard let data = characteristics.first(where: { $0.uuid == DisplayLinkUUIDs.data }),
              data.isValidDataCharacteristic else {
            fail(.characteristicMissing)
            return
        }
        let version = characteristics.first(where: { $0.uuid == DisplayLinkUUIDs.version })
        if let version, version.canRead {
            radio.read(identifier: identifier, characteristic: DisplayLinkUUIDs.version)
        } else {
            handleFirmware(DisplayLinkUUIDs.missingFirmware, identifier: identifier)
        }
    }

    func radioDidUpdateNotificationState(
        identifier: UUID,
        characteristic: UUID,
        enabled: Bool,
        failed: Bool
    ) {
        guard activeIdentifier == identifier, link == .subscribing, characteristic == DisplayLinkUUIDs.data else {
            return
        }
        if failed || !enabled {
            fail(.subscribeFailed)
            return
        }
        emitLink(.awaitingConfig)
        clock.schedule(id: "config", after: 5) { [weak self] in
            self?.fail(.configTimeout)
        }
    }

    func radioDidUpdateValue(identifier: UUID, characteristic: UUID, value: Data) {
        guard activeIdentifier == identifier else {
            return
        }
        if characteristic == DisplayLinkUUIDs.version {
            let firmware = value.count == 1 ? value[0] : DisplayLinkUUIDs.missingFirmware
            handleFirmware(firmware, identifier: identifier)
            return
        }
        guard characteristic == DisplayLinkUUIDs.data else {
            return
        }
        if link == .awaitingConfig {
            handleConfig(value)
            return
        }
        if link == .initializing {
            handleMTUText(value)
            return
        }
        if link == .ready, !hasInFlightSetConfig, let config = EPDConfig(data: value) {
            currentConfig = config
            delegate?.displayLinkDidUpdateReadyConfig(config)
        }
    }

    func radioDidWrite(identifier: UUID, characteristic: UUID, failed: Bool, type: RadioWriteType) {
        guard activeIdentifier == identifier, type == .withResponse else {
            return
        }
        guard let completed = dequeueMatchingWithResponseWrite() else {
            return
        }
        switch completed {
        case .initialize:
            if link == .initializing, failed {
                fail(.initTimeout)
            }
        case .setConfig(let written):
            guard link == .ready else {
                return
            }
            if failed {
                delegate?.displayLinkDidFinishConfigWrite(succeeded: false)
                return
            }
            currentConfig = written
            delegate?.displayLinkDidUpdateReadyConfig(written)
            delegate?.displayLinkDidFinishConfigWrite(succeeded: true)
        case .planeFlush:
            if failed {
                handleStillConnectedTransportFailure(isRefresh: false)
                return
            }
            startPlaneTimer()
            pumpTransfer()
        case .refreshOpcode:
            if failed {
                handleStillConnectedTransportFailure(isRefresh: true)
                return
            }
            beginObservation()
        case .retryInitialize:
            if failed {
                fail(.initTimeout)
                return
            }
            guard var work = transfer, work.awaitingRetryHandshake else {
                return
            }
            work.retryInitAcked = true
            transfer = work
            _ = completeRetryWhenReady()
        }
    }

    private func startConnect(identifier: UUID) {
        guard availability == .poweredOn else {
            classify(availability == .unauthorized ? .bluetoothUnauthorized : .bluetoothUnavailable)
            return
        }
        cancelTimers()
        radio.stopScan()
        if let activeIdentifier, activeIdentifier != identifier {
            radio.cancelConnection(identifier: activeIdentifier)
        }
        resetSessionFlags()
        activeIdentifier = identifier
        emitLink(.connecting)
        clock.schedule(id: "connect", after: 10) { [weak self] in
            self?.fail(.connectFailed)
        }
        radio.connect(identifier: identifier)
    }

    private func handleFirmware(_ firmware: UInt8, identifier: UUID) {
        guard activeIdentifier == identifier, link == .discovering else {
            return
        }
        if firmware < DisplayLinkUUIDs.compatibleFirmware {
            fail(.firmwareIncompatible)
            return
        }
        emitLink(.subscribing)
        radio.setNotify(identifier: identifier, characteristic: DisplayLinkUUIDs.data, enabled: true)
    }

    private func handleConfig(_ value: Data) {
        if sawConfig {
            return
        }
        sawConfig = true
        guard let config = EPDConfig(data: value) else {
            fail(.callbackAmbiguous)
            return
        }
        clock.cancel(id: "config")
        currentConfig = config
        rleEnabled = false
        timeUnixSeconds = nil
        emitLink(.initializing)
        initGeneration += 1
        initGateOpen = true
        clock.schedule(id: "init", after: 5) { [weak self] in
            self?.fail(.initTimeout)
        }
        issueWrite(
            identifier: activeIdentifier!,
            data: Data([DisplayLinkUUIDs.initOpcode]),
            operation: .initialize
        )
    }

    private func handleMTUText(_ value: Data) {
        guard initGateOpen, initGeneration > 0 else {
            return
        }
        guard let text = String(data: value, encoding: .utf8) else {
            return
        }
        if text.contains("rle=1") {
            rleEnabled = true
        } else if text.contains("rle=") {
            rleEnabled = false
        }
        if let time = parseTaggedInt(text, tag: "t=") {
            timeUnixSeconds = time
        }
        guard let mtu = parseTaggedInt(text, tag: "mtu=") else {
            return
        }
        if mtu == DisplayLinkUUIDs.appleDefaultMTU {
            fail(.mtuInvalid)
            return
        }
        firmwareMTU = mtu
        if var work = transfer, work.awaitingRetryHandshake {
            work.retryFreshMTU = true
            transfer = work
            _ = completeRetryWhenReady()
            return
        }
        clock.cancel(id: "init")
        clock.cancel(id: "connect")
        clock.cancel(id: "config")
        clock.cancel(id: "scan")
        guard let identifier = activeIdentifier, let config = currentConfig else {
            fail(.unknown)
            return
        }
        initGateOpen = false
        sessionGeneration += 1
        recoveryActive = false
        recoveryExhausted = false
        recoveryAttemptsUsed = 0
        emitLink(.ready)
        delegate?.displayLinkDidBecomeReady(
            ReadyBLESession(
                identifier: identifier,
                advertisedName: advertisedNames[identifier] ?? candidates[identifier]?.advertisedName,
                config: config,
                mtu: mtu,
                rleEnabled: rleEnabled,
                timeUnixSeconds: timeUnixSeconds,
                generation: sessionGeneration
            )
        )
        completeDiagnosticRecoveryIfReady(identifier: identifier)
    }

    private func handleScanTimeout() {
        radio.stopScan()
        guard link == .scanning else {
            return
        }
        if recoveryActive {
            fail(.boundDisplayNotFound)
            return
        }
        if confirmedIdentity != nil {
            classify(.boundDisplayNotFound)
            emitLink(.disconnected)
            return
        }
        if candidates.isEmpty {
            classify(.boundDisplayNotFound)
        }
        emitLink(.unbound)
    }

    private func fail(_ classification: BLEClassification) {
        if handlingFailure {
            return
        }
        handlingFailure = true
        let continueRecovery = recoveryActive && !recoveryExhausted
        let identifier = activeIdentifier
        cancelTimers()
        radio.stopScan()
        if let identifier {
            radio.cancelConnection(identifier: identifier)
        }
        classify(classification)
        if continueRecovery {
            emitLink(.disconnected)
            failTransfer(classification)
            resetSession()
            delegate?.displayLinkDidDisconnect()
            scheduleNextRecoveryAttemptOrExhaust()
            handlingFailure = false
            return
        }
        failDiagnosticRecovery(classification)
        emitLink(idleLink())
        failTransfer(classification)
        resetSession()
        if identifier != nil
            || classification == .disconnected
            || classification == .bluetoothUnavailable
            || classification == .bluetoothUnauthorized {
            delegate?.displayLinkDidDisconnect()
        }
        handlingFailure = false
    }

    private func failLiveSession(classification: BLEClassification, linkState: BLELinkState) {
        handlingFailure = true
        failTransfer(classification)
        failDiagnosticRecovery(classification)
        cancelTimers()
        radio.stopScan()
        if let activeIdentifier {
            radio.cancelConnection(identifier: activeIdentifier)
        }
        resetSession()
        candidates.removeAll()
        emitCandidates()
        classify(classification)
        emitLink(linkState)
        delegate?.displayLinkDidDisconnect()
        handlingFailure = false
    }

    private func abortRecoveryBudget() {
        recoveryActive = false
        recoveryExhausted = false
        recoveryAttemptsUsed = 0
        pendingRecovery = nil
        clock.cancel(id: "recovery")
    }

    private func startRecoveryBudget(identifier: UUID) {
        handlingFailure = true
        cancelTimers()
        radio.stopScan()
        if let activeIdentifier {
            radio.cancelConnection(identifier: activeIdentifier)
        }
        resetSession()
        handlingFailure = false
        recoveryAttemptsUsed = 0
        recoveryExhausted = false
        recoveryActive = true
        emitLink(.disconnected)
        clock.schedule(id: "recovery", after: Self.recoveryInitialDelay) { [weak self] in
            self?.beginRecoveryAttempt()
        }
        _ = identifier
    }

    private func beginRecoveryAttempt() {
        guard recoveryActive, !recoveryExhausted, let identifier = confirmedIdentity else {
            return
        }
        guard availability == .poweredOn else {
            fail(.bluetoothUnavailable)
            return
        }
        cancelTimers()
        radio.stopScan()
        resetSession()
        activeIdentifier = identifier
        emitLink(.scanning)
        radio.scan(service: DisplayLinkUUIDs.service)
        clock.schedule(id: "scan", after: 15) { [weak self] in
            self?.handleScanTimeout()
        }
    }

    private func scheduleNextRecoveryAttemptOrExhaust() {
        recoveryAttemptsUsed += 1
        if recoveryAttemptsUsed >= Self.recoveryAttemptLimit {
            recoveryActive = false
            recoveryExhausted = true
            classify(.retryExhausted)
            emitLink(.unreachable)
            failDiagnosticRecovery(.retryExhausted)
            return
        }
        let delay = Self.recoveryRetryDelays[recoveryAttemptsUsed - 1]
        clock.schedule(id: "recovery", after: delay) { [weak self] in
            self?.beginRecoveryAttempt()
        }
    }

    private func idleLink() -> BLELinkState {
        confirmedIdentity == nil ? .unbound : .disconnected
    }

    private func resetSession() {
        activeIdentifier = nil
        resetSessionFlags()
    }

    private func resetSessionFlags() {
        sawConfig = false
        initGateOpen = false
        currentConfig = nil
        rleEnabled = false
        timeUnixSeconds = nil
        firmwareMTU = 0
        transfer = nil
        inFlightWrites.removeAll()
        inFlightIsRefresh = false
    }

    private func pumpTransfer() {
        guard var work = transfer, !work.observing, let identifier = activeIdentifier else {
            return
        }
        work.waitingForCredit = false
        while work.index < work.chunks.count {
            let chunk = work.chunks[work.index]
            if !chunk.withResponse && !radio.canSendWriteWithoutResponse(identifier: identifier) {
                work.waitingForCredit = true
                transfer = work
                return
            }
            work.index += 1
            transfer = work
            if chunk.withResponse {
                inFlightIsRefresh = chunk.isRefresh
                issueWrite(
                    identifier: identifier,
                    data: chunk.packet,
                    operation: chunk.isRefresh ? .refreshOpcode : .planeFlush
                )
                return
            }
            radio.write(
                identifier: identifier,
                characteristic: DisplayLinkUUIDs.data,
                data: chunk.packet,
                type: .withoutResponse
            )
        }
        transfer = work
    }

    private func startPlaneTimer() {
        clock.cancel(id: "plane")
        clock.schedule(id: "plane", after: 30) { [weak self] in
            self?.handlePlaneTimeout()
        }
    }

    private func handlePlaneTimeout() {
        handleStillConnectedTransportFailure(isRefresh: inFlightIsRefresh)
    }

    private func handleStillConnectedTransportFailure(isRefresh: Bool) {
        guard transfer != nil else {
            return
        }
        if beginSameSessionRetry(isRefresh: isRefresh) {
            return
        }
        fail(isRefresh ? .refreshTimeout : .planeTimeout)
    }

    private func beginSameSessionRetry(isRefresh: Bool) -> Bool {
        guard var work = transfer, !work.retryUsed, !work.observing, let identifier = activeIdentifier else {
            return false
        }
        work.retryUsed = true
        work.index = 0
        work.awaitingRetryHandshake = true
        work.retryInitAcked = false
        work.retryFreshMTU = false
        work.waitingForCredit = false
        work.observing = false
        transfer = work
        inFlightWrites.removeAll()
        clock.cancel(id: "plane")
        clock.cancel(id: "observation")
        rleEnabled = false
        timeUnixSeconds = nil
        initGeneration += 1
        initGateOpen = true
        emitLink(.initializing)
        classify(isRefresh ? .refreshTimeout : .planeTimeout)
        clock.schedule(id: "init", after: 5) { [weak self] in
            self?.fail(.initTimeout)
        }
        issueWrite(
            identifier: identifier,
            data: Data([DisplayLinkUUIDs.initOpcode]),
            operation: .retryInitialize
        )
        return true
    }

    private func completeRetryWhenReady() -> Bool {
        guard var work = transfer,
              work.awaitingRetryHandshake,
              work.retryInitAcked,
              work.retryFreshMTU,
              let identifier = activeIdentifier else {
            return false
        }
        initGateOpen = false
        clock.cancel(id: "init")
        let capacity = currentChunkCapacity(identifier: identifier)
        if capacity < 1 {
            fail(.mtuInvalid)
            return true
        }
        let planning = ImageTransferPlanner.plan(
            black: work.black,
            red: work.red,
            rleAdvertised: rleEnabled,
            chunkCapacity: capacity,
            policy: work.encodingPolicy
        )
        guard case let .success(planned) = planning else {
            if case let .failure(failure) = planning {
                failTransferPlanning(failure)
            }
            emitLink(.ready)
            return true
        }
        work.chunks = planned.chunks
        work.encoding = planned.encoding
        work.index = 0
        work.awaitingRetryHandshake = false
        transfer = work
        emitLink(.ready)
        startPlaneTimer()
        pumpTransfer()
        return true
    }

    private func currentChunkCapacity(identifier: UUID) -> Int {
        ImageTransferPlanner.negotiatedCapacity(
            firmwareMTU: firmwareMTU,
            withoutResponseLimit: radio.maximumWriteValueLength(identifier: identifier, type: .withoutResponse),
            withResponseLimit: radio.maximumWriteValueLength(identifier: identifier, type: .withResponse)
        )
    }

    private func startImageTransfer(
        blackPlane: Data,
        redPlane: Data,
        sessionGeneration: UInt64,
        owner: TransferOwner,
        encodingPolicy: ImageEncodingPolicy,
        retryUsed: Bool
    ) -> ImageTransferPlanningResult {
        let identifier = activeIdentifier!
        let capacity = currentChunkCapacity(identifier: identifier)
        if capacity < 1 {
            return .failure(.invalidChunkCapacity)
        }
        let planning = ImageTransferPlanner.plan(
            black: blackPlane,
            red: redPlane,
            rleAdvertised: rleEnabled,
            chunkCapacity: capacity,
            policy: encodingPolicy
        )
        guard case let .success(planned) = planning else {
            return planning
        }
        transfer = TransferSession(
            generation: sessionGeneration,
            owner: owner,
            encodingPolicy: encodingPolicy,
            encoding: planned.encoding,
            black: blackPlane,
            red: redPlane,
            chunks: planned.chunks,
            index: 0,
            retryUsed: retryUsed,
            awaitingRetryHandshake: false,
            retryInitAcked: false,
            retryFreshMTU: false,
            waitingForCredit: false,
            observing: false
        )
        startPlaneTimer()
        pumpTransfer()
        return planning
    }

    private func beginObservation() {
        guard var work = transfer else {
            return
        }
        clock.cancel(id: "plane")
        clock.cancel(id: "init")
        clock.cancel(id: "connect")
        work.observing = true
        transfer = work
        clock.schedule(id: "observation", after: 15) { [weak self] in
            self?.completeRefresh()
        }
    }

    private func completeRefresh() {
        guard let work = transfer, work.observing else {
            return
        }
        transfer = nil
        switch work.owner {
        case .refresh:
            delegate?.displayLinkDidCompleteRefresh()
        case .diagnostics(let identity):
            diagnosticsDelegate?.displayLinkDidFinishDiagnosticTransfer(
                diagnosticTransferResult(
                    identity: identity,
                    outcome: .completed(
                        encoding: work.encoding,
                        rleAdvertised: rleEnabled
                    )
                )
            )
        }
    }

    private func failTransfer(_ classification: BLEClassification) {
        guard let work = transfer else {
            return
        }
        transfer = nil
        clock.cancel(id: "plane")
        clock.cancel(id: "observation")
        classify(classification)
        switch work.owner {
        case .refresh:
            delegate?.displayLinkDidFailRefresh(classification)
        case .diagnostics(let identity):
            diagnosticsDelegate?.displayLinkDidFinishDiagnosticTransfer(
                diagnosticTransferResult(
                    identity: identity,
                    outcome: .failed(.transport(classification))
                )
            )
        }
    }

    private func failTransferPlanning(_ planningFailure: ImageTransferPlanningFailure) {
        guard let work = transfer else {
            return
        }
        transfer = nil
        clock.cancel(id: "plane")
        clock.cancel(id: "observation")
        switch work.owner {
        case .refresh:
            let classification: BLEClassification = planningFailure == .invalidChunkCapacity ? .mtuInvalid : .unknown
            classify(classification)
            delegate?.displayLinkDidFailRefresh(classification)
        case .diagnostics(let identity):
            let failure: DisplayDiagnosticTransferFailure
            switch planningFailure {
            case .requiredRLEUnsupported:
                failure = .requiredRLEUnsupported
            case .requiredRLENotBeneficial:
                failure = .requiredRLENotBeneficial
            case .invalidPlaneSize, .invalidChunkCapacity:
                failure = .transport(.unknown)
            }
            diagnosticsDelegate?.displayLinkDidFinishDiagnosticTransfer(
                diagnosticTransferResult(identity: identity, outcome: .failed(failure))
            )
        }
    }

    private func diagnosticTransferResult(
        identity: DiagnosticTransferIdentity,
        outcome: DisplayDiagnosticTransferOutcome
    ) -> DisplayDiagnosticTransferResult {
        DisplayDiagnosticTransferResult(
            runID: identity.runID,
            stage: identity.stage,
            sessionGeneration: identity.sessionGeneration,
            outcome: outcome
        )
    }

    private func completeDiagnosticRecoveryIfReady(identifier: UUID) {
        guard let recovery = diagnosticRecovery,
              recovery.confirmedIdentifier == identifier,
              confirmedIdentity == identifier,
              sessionGeneration > recovery.request.sessionGeneration else {
            return
        }
        diagnosticRecovery = nil
        diagnosticsDelegate?.displayLinkDidFinishDiagnosticRecovery(
            DisplayDiagnosticRecoveryResult(
                runID: recovery.request.runID,
                sessionGeneration: recovery.request.sessionGeneration,
                outcome: .ready(newSessionGeneration: sessionGeneration)
            )
        )
    }

    private func failDiagnosticRecovery(_ classification: BLEClassification) {
        guard let recovery = diagnosticRecovery else {
            return
        }
        diagnosticRecovery = nil
        diagnosticsDelegate?.displayLinkDidFinishDiagnosticRecovery(
            DisplayDiagnosticRecoveryResult(
                runID: recovery.request.runID,
                sessionGeneration: recovery.request.sessionGeneration,
                outcome: .failed(classification)
            )
        )
    }

    private func invalidateDiagnosticCallbacks() {
        if case .diagnostics = transfer?.owner {
            transfer = nil
        }
        diagnosticRecovery = nil
    }

    private var hasInFlightSetConfig: Bool {
        inFlightWrites.contains { write in
            if case .setConfig = write.operation {
                return true
            }
            return false
        }
    }

    private func dequeueMatchingWithResponseWrite() -> RadioWriteOperation? {
        guard let index = inFlightWrites.firstIndex(where: { write in
            switch write.operation {
            case .initialize, .retryInitialize, .planeFlush, .refreshOpcode, .setConfig:
                return true
            }
        }) else {
            return nil
        }
        return inFlightWrites.remove(at: index).operation
    }

    private func issueWrite(identifier: UUID, data: Data, operation: RadioWriteOperation) {
        nextWriteOperationID += 1
        inFlightWrites.append(
            InFlightWrite(operationID: nextWriteOperationID, operation: operation)
        )
        radio.write(
            identifier: identifier,
            characteristic: DisplayLinkUUIDs.data,
            data: data,
            type: .withResponse
        )
    }

    private func cancelTimers() {
        for id in ["recovery", "scan", "connect", "config", "init", "plane", "observation"] {
            clock.cancel(id: id)
        }
    }

    private func emitLink(_ state: BLELinkState) {
        var state = state
        if confirmedIdentity != nil, state == .unbound {
            state = .disconnected
        }
        link = state
        delegate?.displayLinkDidUpdateLink(state)
    }

    private func emitCandidates() {
        let sorted = candidates.values.sorted { $0.identifier.uuidString < $1.identifier.uuidString }
        delegate?.displayLinkDidUpdateCandidates(sorted)
    }

    private func classify(_ classification: BLEClassification) {
        delegate?.displayLinkDidClassify(classification)
    }

    private func parseTaggedInt(_ text: String, tag: String) -> Int? {
        guard let range = text.range(of: tag) else {
            return nil
        }
        let remainder = text[range.upperBound...]
        var digits = ""
        for character in remainder {
            if character.isNumber || character == "-" {
                digits.append(character)
            } else if !digits.isEmpty {
                break
            }
        }
        return Int(digits)
    }
}
