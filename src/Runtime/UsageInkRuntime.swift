import Foundation

enum RuntimeCommand: Sendable, Equatable {
    case refreshNow
    case refreshSources
    case hostWillSleep
    case hostDidWake
    case findAndBindDisplay
    case bindDisplay(UUID)
    case unbindDisplay
    case setDisplayStyle(DisplayStyle)
    case savePreferences(DisplayPreferences)
    case configureWakeupPin(WakeupPinWriteRequest)
    case rebuildLocalMetrics
    case resetUsageInkData
    case displayDiagnostics(DisplayDiagnosticsIntent)
}

enum PreferenceMutationOperation: Sendable, Equatable {
    case savePreferences
    case setDisplayStyle
    case reset
}

enum PreferenceMutationOutcome: Sendable, Equatable {
    case committed
    case failed
}

struct PreferenceMutationReceipt: Sendable, Equatable {
    let id: UUID
    let operation: PreferenceMutationOperation
    let outcome: PreferenceMutationOutcome
}

struct RuntimeSnapshot: Sendable, Equatable {
    var statusSummary: String
    var binding: BindingPresentation
    var displayStyle: DisplayStyle
    var hasReadyWakeupConfiguration: Bool
    var wakeupConfiguration: ReadyWakeupConfiguration? = nil
    var preferences: DisplayPreferences = .default
    var panelTrust: PanelTrust = .invalid
    var showsFirstRunDisclosure: Bool = false
    var shouldPresentSettingsOnLaunch: Bool = false
    var storageClassification: StorageClassification? = nil
    var isPersistenceWritable: Bool = true
    var bleLink: BLELinkState = .unbound
    var bindCandidates: [BindCandidate] = []
    var lastBLEClassification: BLEClassification? = nil
    var account: AccountObservation = .unknown
    var localActivity: LocalActivityObservation = .unknown
    var previewInput: DisplayFrameInput? = nil
    var isRefreshActive: Bool = false
    var boundDisplayName: String? = nil
    var inFlightDisplayStyle: DisplayStyle? = nil
    /// Ephemeral acknowledgement for an App-layer preference mutation. This is
    /// never persisted and is present only on the immediate post-command snapshot.
    var preferenceMutationReceipt: PreferenceMutationReceipt? = nil
    var displayDiagnostics: DisplayDiagnosticsState = .intro(.unavailable(.notReady))
}

enum LaunchRuntimeIsolation {
    static let syntheticEnvironmentKey = "USAGEINK_SYNTHETIC_RUNTIME"
    static let syntheticEnvironmentValue = "1"

    static var usesInertExternalSources: Bool {
        let env = ProcessInfo.processInfo.environment
        if env[syntheticEnvironmentKey] == syntheticEnvironmentValue {
            return true
        }
        return env["XCTestConfigurationFilePath"] != nil
    }
}

final class UsageInkRuntime: @unchecked Sendable, DisplayLinkDelegate, DisplayDiagnosticsTransportDelegate {
    static let queueLabel = "com.patrickfu.UsageInk.runtime"

    private let queue: DispatchQueue
    private let snapshotHandler: @Sendable (RuntimeSnapshot) -> Void
    private let formatter: StatusSummaryFormatter
    private let store: PersistenceStore
    private let activityStore: ActivityStore
    private let codexHome: URL
    private let now: @Sendable () -> Date
    private let previewNow: @Sendable () -> Date
    private let clock: DisplayClock
    private let timeZone: TimeZone
    private let link: DisplayLinkControlling
    private var productState: ProductState = .default
    private var binding: BindingPresentation = .unbound
    private var readySession: ReadyBLESession?
    private var wakeupConsent: WakeupPinWriteRequest?
    private var localActivity: LocalActivityObservation = .unknown
    private var panelTrust: PanelTrust = .invalid
    private var showsFirstRunDisclosure = true
    private var shouldPresentSettingsOnLaunch = true
    private var storageClassification: StorageClassification?
    private var isPersistenceWritable = true
    private var bleLink: BLELinkState = .unbound
    private var bindCandidates: [BindCandidate] = []
    private var lastBLEClassification: BLEClassification?
    private var bluetoothBecameUnavailable = false
    private var compositionSession = DisplayCompositionSession()
    private var diagnosticsCoordinator = DisplayDiagnosticsCoordinator()
    private var diagnosticsDeferredRefresh = false
    private var diagnosticsNeedsProductRestore = false
    private var diagnosticsCancellationRecovery = false
    private var diagnosticsRestoreDeferredForTeardown = false
    private var diagnosticsTeardownReleaseScheduled = false

    private static let diagnosticsPlanes = DisplayDiagnosticsChart.generate()

    var persistenceRoot: URL {
        store.root
    }

    private let codex: CodexPollingDependencies
    private var accountObservation: AccountObservation = .unknown
    private var pollRunning = false
    private var manualRefreshPending = false
    private var automaticRefreshPending = false
    private var transferActive = false
    private var inFlightManualRequest = false
    private var queuedManualAfterTransfer = false
    private var queuedAutomaticAfterTransfer = false
    private var pollAttempted = false
    private var pollTerminal = false
    private var pollGeneration: UInt64 = 0
    private var pollDeadline: Date?
    private var sleeping = false
    private var joinedScheduledPoll = false
    private var pendingDurableSave = false
    private var recoveryBudgetActive = false
    private var ignoreDisplayCallbacks = false

    private static let pollTimerID = "runtime.poll"
    private static let freshnessTimerID = "runtime.freshness"
    private static let durableSaveTimerID = "runtime.durableSave"
    private static let freshnessPersistRetry: TimeInterval = 5

    init(
        language: ResolvedInterfaceLanguage = .resolveSystem(),
        store: PersistenceStore = PersistenceStore(),
        activityStore: ActivityStore? = nil,
        codexHome: URL? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        previewNow: @escaping @Sendable () -> Date = { Date() },
        clock: DisplayClock? = nil,
        timeZone: TimeZone = .current,
        makeLink: ((DispatchQueue) -> DisplayLinkControlling)? = nil,
        makeCodex: ((DispatchQueue) -> CodexPollingDependencies)? = nil,
        snapshotHandler: @escaping @Sendable (RuntimeSnapshot) -> Void
    ) {
        ActivityLocation.installTestHostIsolationIfNeeded()
        self.queue = DispatchQueue(label: Self.queueLabel, qos: .userInitiated)
        self.formatter = StatusSummaryFormatter(language: language)
        self.store = store
        self.activityStore = activityStore ?? ActivityStore(root: store.root)
        self.codexHome = codexHome ?? ActivityLocation.resolvedCodexHome()
        self.now = now
        self.previewNow = previewNow
        self.timeZone = timeZone
        self.snapshotHandler = snapshotHandler
        self.clock = clock ?? DispatchDisplayClock(queue: queue)
        self.link = makeLink?(queue) ?? NullDisplayLink()
        if let makeCodex {
            self.codex = makeCodex(queue)
        } else if LaunchRuntimeIsolation.usesInertExternalSources {
            self.codex = .disabled()
        } else {
            self.codex = .live(queue: queue)
        }
        self.link.delegate = self
        self.link.diagnosticsDelegate = self
    }

    func start() {
        queue.async { [self] in
            applyLoad(store.load())
            resetDisplayDiagnostics(readiness: displayDiagnosticsReadiness)
            panelTrust = .invalid
            clearReadySession()
            lastBLEClassification = nil
            bindCandidates = []
            bluetoothBecameUnavailable = false
            refreshLocalActivity(forceScan: false)
            if activityStore.didRebuildDerivedDatabase {
                refreshLocalActivity(forceScan: true)
                if !showsFirstRunDisclosure {
                    persistLocalSourceRecord(record(from: localActivity, at: now()))
                }
            }
            if let classification = activityStore.lastStorageClassification,
               localActivity.todayTokens == nil {
                storageClassification = classification
            }
            if accountObservation.availability == .stale,
               productState.account.availability != .stale {
                var candidate = productState
                candidate.account.availability = .stale
                persistAccount(candidate)
            }
            link.confirmBoundIdentity(persistedBindingIdentifier)
            link.attach()
            scheduleFreshnessCheck()
            if persistedBindingIdentifier != nil {
                automaticRefreshPending = true
                if needsPollForEnabledSources {
                    startPoll()
                } else {
                    resetPollDeadline(from: now())
                    ensureRecovery()
                    processRefreshRequest()
                }
            } else if needsPollForEnabledSources {
                startPoll()
            } else {
                resetPollDeadline(from: now())
            }
            publish()
        }
    }

    func submit(_ command: RuntimeCommand, preferenceMutationID: UUID? = nil) {
        queue.async { [self] in
            dispatchPrecondition(condition: .onQueue(queue))
            let result = handle(command)
            let receipt = preferenceMutationID.flatMap { id in
                result.map { PreferenceMutationReceipt(id: id, operation: $0.0, outcome: $0.1) }
            }
            publish(preferenceMutationReceipt: receipt)
        }
    }

    func displayLinkDidChangeAvailability(_ availability: RadioAvailability) {
        dispatchPrecondition(condition: .onQueue(queue))
        switch availability {
        case .unauthorized, .unavailable:
            bluetoothBecameUnavailable = true
            recoveryBudgetActive = false
            clearReadySession()
            if !displayDiagnosticsBlocksOrdinaryRefresh {
                panelTrust = .invalid
            }
            finishFailedDiagnosticsCancellationRecoveryIfNeeded(deferRestore: true)
            scheduleDiagnosticsRestoreAfterTeardownIfNeeded()
        case .poweredOn:
            let recoveredFromUnavailable = bluetoothBecameUnavailable
            if recoveredFromUnavailable, persistedBindingIdentifier != nil {
                automaticRefreshPending = true
            }
            bluetoothBecameUnavailable = false
            if persistedBindingIdentifier != nil, hasRefreshRequest {
                ensureRecovery(resetBudget: recoveredFromUnavailable)
            }
        case .unknown:
            break
        }
        updateDisplayDiagnosticsReadiness()
        publish()
    }

    func displayLinkDidUpdateLink(_ state: BLELinkState) {
        dispatchPrecondition(condition: .onQueue(queue))
        bleLink = state
        switch state {
        case .disconnected, .unbound:
            clearReadySession()
        case .unavailable:
            clearReadySession()
            scheduleDiagnosticsRestoreAfterTeardownIfNeeded()
        case .unreachable:
            clearReadySession()
            recoveryBudgetActive = false
            finishFailedDiagnosticsCancellationRecoveryIfNeeded()
        case .ready:
            recoveryBudgetActive = false
        case .scanning, .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
            break
        }
        if state == .ready {
            processRefreshRequest()
        }
        updateDisplayDiagnosticsReadiness()
        publish()
    }

    func displayLinkDidUpdateCandidates(_ candidates: [BindCandidate]) {
        dispatchPrecondition(condition: .onQueue(queue))
        bindCandidates = candidates
        publish()
    }

    func displayLinkDidClassify(_ classification: BLEClassification) {
        dispatchPrecondition(condition: .onQueue(queue))
        lastBLEClassification = classification
        switch classification {
        case .planeTimeout, .refreshTimeout, .mtuInvalid, .initTimeout,
             .disconnected, .callbackAmbiguous, .retryExhausted:
            if !displayDiagnosticsBlocksOrdinaryRefresh {
                panelTrust = .invalid
            }
        default:
            break
        }
        updateDisplayDiagnosticsReadiness()
        publish()
    }

    func displayLinkDidBecomeReady(_ session: ReadyBLESession) {
        dispatchPrecondition(condition: .onQueue(queue))
        let isFirstUsableBinding = persistedBindingIdentifier == nil
        let record = BoundDisplayRecord(
            identifier: session.identifier.uuidString,
            displayName: ProductState.sanitizedDisplayName(session.advertisedName)
        )
        var candidate = productState
        candidate.boundDisplay = record
        do {
            try store.save(candidate)
            productState = candidate
            showsFirstRunDisclosure = false
            shouldPresentSettingsOnLaunch = false
            storageClassification = nil
            isPersistenceWritable = true
            binding = .bound
            bleLink = .ready
            readySession = session
            wakeupConsent = nil
            lastBLEClassification = nil
            bindCandidates = []
            if !displayDiagnosticsBlocksOrdinaryRefresh {
                panelTrust = .invalid
            }
            recoveryBudgetActive = false
            ignoreDisplayCallbacks = false
            link.confirmBoundIdentity(session.identifier)
            // A first usable binding owns an initial full frame, even with degraded data.
            automaticRefreshPending = true
            if isFirstUsableBinding, !pollRunning {
                startPoll()
            }
            processRefreshRequest()
        } catch PersistenceError.readOnlyUnsupportedSchema {
            rejectReadySession()
            applyLoad(store.load())
            isPersistenceWritable = false
            storageClassification = .stateVersionUnsupported
        } catch {
            rejectReadySession()
            applyLoad(store.load())
            storageClassification = .stateWriteFailed
        }
        updateDisplayDiagnosticsReadiness()
        if diagnosticsCancellationRecovery {
            diagnosticsCancellationRecovery = false
            updateDisplayDiagnosticsReadiness()
            releaseDiagnosticsDeferredRefresh()
        }
        publish()
    }

    func displayLinkDidUpdateReadyConfig(_ config: EPDConfig) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard var session = readySession else {
            return
        }
        if session.config.digest != config.digest {
            wakeupConsent = nil
        }
        session.config = config
        readySession = session
        publish()
    }

    func displayLinkDidFinishConfigWrite(succeeded: Bool) {
        dispatchPrecondition(condition: .onQueue(queue))
        if wakeupConsent != nil {
            wakeupConsent = nil
        }
        _ = succeeded
        publish()
    }

    func displayLinkDidCompleteRefresh() {
        dispatchPrecondition(condition: .onQueue(queue))
        if ignoreDisplayCallbacks || productState.boundDisplay == nil {
            transferActive = false
            inFlightManualRequest = false
            queuedManualAfterTransfer = false
            queuedAutomaticAfterTransfer = false
            compositionSession = DisplayCompositionSession()
            panelTrust = .invalid
            publish()
            return
        }
        transferActive = false
        if inFlightManualRequest {
            manualRefreshPending = false
        } else {
            automaticRefreshPending = false
        }
        inFlightManualRequest = false
        panelTrust = .assumed
        if let fingerprint = compositionSession.inFlightFrame?.fingerprint {
            var candidate = productState
            candidate.setupDone = true
            candidate.refreshRecord.lastSucceededFingerprint = fingerprint
            candidate.refreshRecord.lastSuccessfulRefreshAt = Int(now().timeIntervalSince1970)
            persistRefreshSuccess(candidate)
        }
        let laterAutomatic = DisplayCompositionCoordinator.finishInFlight(session: &compositionSession)
        automaticRefreshPending = queuedAutomaticAfterTransfer || laterAutomatic != nil
        queuedAutomaticAfterTransfer = false
        if queuedManualAfterTransfer {
            queuedManualAfterTransfer = false
            requestManualRefresh(resetDeadline: false)
        } else {
            processRefreshRequest()
        }
        updateDisplayDiagnosticsReadiness()
        publish()
    }

    func displayLinkDidFailRefresh(_ classification: BLEClassification) {
        dispatchPrecondition(condition: .onQueue(queue))
        if ignoreDisplayCallbacks || productState.boundDisplay == nil {
            transferActive = false
            inFlightManualRequest = false
            queuedManualAfterTransfer = false
            queuedAutomaticAfterTransfer = false
            compositionSession = DisplayCompositionSession()
            panelTrust = .invalid
            publish()
            return
        }
        transferActive = false
        let wasManual = inFlightManualRequest
        if wasManual {
            manualRefreshPending = false
        }
        inFlightManualRequest = false
        panelTrust = .invalid
        lastBLEClassification = classification
        let laterAutomatic = DisplayCompositionCoordinator.finishInFlight(session: &compositionSession)
        automaticRefreshPending = queuedAutomaticAfterTransfer || laterAutomatic != nil || !wasManual
        queuedAutomaticAfterTransfer = false
        if queuedManualAfterTransfer {
            queuedManualAfterTransfer = false
            requestManualRefresh(resetDeadline: false)
        } else {
            processRefreshRequest()
        }
        updateDisplayDiagnosticsReadiness()
        publish()
    }

    func displayLinkDidDisconnect() {
        dispatchPrecondition(condition: .onQueue(queue))
        transferActive = false
        clearReadySession()
        if !displayDiagnosticsBlocksOrdinaryRefresh {
            panelTrust = .invalid
        }
        if ignoreDisplayCallbacks || productState.boundDisplay == nil {
            binding = .unbound
            bleLink = .unbound
            automaticRefreshPending = false
            recoveryBudgetActive = false
            updateDisplayDiagnosticsReadiness()
            publish()
            return
        }
        if binding == .bound, bleLink == .ready {
            bleLink = .disconnected
        }
        if persistedBindingIdentifier != nil {
            automaticRefreshPending = true
            if !sleeping, !recoveryBudgetActive {
                ensureRecovery()
            }
        }
        updateDisplayDiagnosticsReadiness()
        publish()
    }

    func displayLinkDidFinishDiagnosticTransfer(_ result: DisplayDiagnosticTransferResult) {
        dispatchPrecondition(condition: .onQueue(queue))
        let token = DisplayDiagnosticsRunToken(
            runID: result.runID,
            sessionGeneration: result.sessionGeneration
        )
        guard matchesActiveDiagnosticTransfer(stage: result.stage, token: token) else {
            publish()
            return
        }
        let event: DisplayDiagnosticsEvent
        switch result.outcome {
        case .completed(let encoding, let rleAdvertised):
            guard encoding == result.stage.requiredEncoding else {
                receiveDisplayDiagnostics(
                    diagnosticTransportFailure(
                        stage: result.stage,
                        token: token,
                        classification: .callbackAmbiguous
                    )
                )
                publish()
                return
            }
            switch result.stage {
            case .raw:
                guard readySession?.generation == result.sessionGeneration else {
                    event = .rawTransportFailed(
                        token: token,
                        classification: .callbackAmbiguous
                    )
                    break
                }
                event = .rawTransportPassed(
                    token: token,
                    rleAvailability: rleAdvertised ? .required : .unsupported
                )
            case .rle:
                event = .rleTransportPassed(token: token)
            case .postRecoveryRaw:
                event = .postRecoveryRawPassed(token: token)
            }
        case .failed(.transport(let classification)):
            deferDiagnosticsRestoreForTeardownIfNeeded(classification)
            event = diagnosticTransportFailure(
                stage: result.stage,
                token: token,
                classification: classification
            )
        case .failed(.requiredRLEUnsupported):
            event = diagnosticTransportFailure(
                stage: result.stage,
                token: token,
                classification: .callbackAmbiguous
            )
        case .failed(.requiredRLENotBeneficial):
            event = result.stage == .rle
                ? .rleNotBeneficial(token: token)
                : diagnosticTransportFailure(
                    stage: result.stage,
                    token: token,
                    classification: .callbackAmbiguous
                )
        }
        receiveDisplayDiagnostics(event)
        publish()
    }

    func displayLinkDidFinishDiagnosticRecovery(_ result: DisplayDiagnosticRecoveryResult) {
        dispatchPrecondition(condition: .onQueue(queue))
        let token = DisplayDiagnosticsRunToken(
            runID: result.runID,
            sessionGeneration: result.sessionGeneration
        )
        guard matchesActiveDiagnosticRecovery(token: token) else {
            publish()
            return
        }
        let event: DisplayDiagnosticsEvent
        switch result.outcome {
        case .ready(let newSessionGeneration):
            event = .recoveryReady(
                token: token,
                newSessionGeneration: newSessionGeneration
            )
        case .failed(let classification):
            deferDiagnosticsRestoreForTeardownIfNeeded(classification)
            event = .recoveryFailed(token: token, classification: classification)
        }
        receiveDisplayDiagnostics(event)
        publish()
    }

    private func handleDisplayDiagnostics(_ intent: DisplayDiagnosticsIntent) {
        dispatchPrecondition(condition: .onQueue(queue))
        if intent == .start {
            updateDisplayDiagnosticsReadiness()
        }
        let wasActive = displayDiagnosticsOwnsTransport
        let actions = diagnosticsCoordinator.send(intent)
        let enteredActiveState = displayDiagnosticsOwnsTransport
        executeDisplayDiagnostics(actions)
        if (wasActive || enteredActiveState),
           !displayDiagnosticsOwnsTransport,
           !diagnosticsCancellationRecovery {
            releaseDiagnosticsDeferredRefresh()
        } else if intent == .dismiss {
            releaseDiagnosticsDeferredRefresh()
        }
    }

    private func receiveDisplayDiagnostics(_ event: DisplayDiagnosticsEvent) {
        let wasActive = displayDiagnosticsOwnsTransport
        let actions = diagnosticsCoordinator.receive(event)
        executeDisplayDiagnostics(actions)
        if wasActive,
           !displayDiagnosticsOwnsTransport,
           !diagnosticsCancellationRecovery {
            releaseDiagnosticsDeferredRefresh()
        }
    }

    private func executeDisplayDiagnostics(_ actions: [DisplayDiagnosticsAction]) {
        for action in actions {
            switch action {
            case .startRaw(let token):
                startDiagnosticTransfer(stage: .raw, token: token)
            case .startRLE(let token):
                startDiagnosticTransfer(stage: .rle, token: token)
            case .startRecovery(let token):
                startDiagnosticRecovery(token)
            case .startPostRecoveryRaw(let token):
                startDiagnosticTransfer(stage: .postRecoveryRaw, token: token)
            case .cancel:
                cancelDisplayDiagnostics()
            }
        }
    }

    private func startDiagnosticTransfer(
        stage: DisplayDiagnosticStage,
        token: DisplayDiagnosticsRunToken
    ) {
        let result = link.transferDiagnosticFrame(
            DisplayDiagnosticTransferRequest(
                runID: token.runID,
                stage: stage,
                sessionGeneration: token.sessionGeneration,
                blackPlane: Self.diagnosticsPlanes.blackPlane,
                redPlane: Self.diagnosticsPlanes.redPlane
            )
        )
        let rejection: DisplayDiagnosticsEvent?
        switch result {
        case .accepted:
            rejection = nil
            if stage == .raw {
                panelTrust = .invalid
                diagnosticsNeedsProductRestore = true
            }
        case .rleNotBeneficial where stage == .rle:
            rejection = .rleNotBeneficial(token: token)
        case .invalidCapacity:
            rejection = diagnosticTransportFailure(
                stage: stage,
                token: token,
                classification: .mtuInvalid
            )
        case .notReady:
            rejection = diagnosticTransportFailure(
                stage: stage,
                token: token,
                classification: lastBLEClassification ?? .disconnected
            )
        case .busy, .staleGeneration, .unsupportedRLE, .rleNotBeneficial, .invalidPlanes:
            rejection = diagnosticTransportFailure(
                stage: stage,
                token: token,
                classification: .callbackAmbiguous
            )
        }
        if let rejection {
            receiveDisplayDiagnostics(rejection)
        }
    }

    private func startDiagnosticRecovery(_ token: DisplayDiagnosticsRunToken) {
        let result = link.probeDiagnosticRecovery(
            DisplayDiagnosticRecoveryRequest(
                runID: token.runID,
                sessionGeneration: token.sessionGeneration
            )
        )
        let classification: BLEClassification?
        switch result {
        case .accepted:
            classification = nil
        case .notReady:
            classification = lastBLEClassification ?? .disconnected
        case .busy, .staleGeneration, .identityUnconfirmed:
            classification = .callbackAmbiguous
        }
        if let classification {
            receiveDisplayDiagnostics(
                .recoveryFailed(token: token, classification: classification)
            )
        }
    }

    private func cancelDisplayDiagnostics() {
        diagnosticsCancellationRecovery = true
        link.cancelWork()
        guard !sleeping, let identifier = persistedBindingIdentifier else {
            diagnosticsCancellationRecovery = false
            updateDisplayDiagnosticsReadiness()
            releaseDiagnosticsDeferredRefresh()
            return
        }
        recoveryBudgetActive = true
        link.recover(identifier: identifier, resetBudget: true)
    }

    private func diagnosticTransportFailure(
        stage: DisplayDiagnosticStage,
        token: DisplayDiagnosticsRunToken,
        classification: BLEClassification
    ) -> DisplayDiagnosticsEvent {
        switch stage {
        case .raw:
            return .rawTransportFailed(token: token, classification: classification)
        case .rle:
            return .rleTransportFailed(token: token, classification: classification)
        case .postRecoveryRaw:
            return .postRecoveryRawFailed(token: token, classification: classification)
        }
    }

    private var displayDiagnosticsReadiness: DisplayDiagnosticsReadiness {
        if sleeping {
            return .unavailable(.sleeping)
        }
        guard persistedBindingIdentifier != nil else {
            return .unavailable(.notBound)
        }
        if diagnosticsCancellationRecovery {
            return .unavailable(.recoveringAfterCancellation)
        }
        if transferActive {
            return .unavailable(.busy)
        }
        guard bleLink == .ready, let session = readySession else {
            if (bleLink == .unavailable || bleLink == .unreachable),
               let classification = lastBLEClassification {
                return .unavailable(.ble(classification))
            }
            return .unavailable(.notReady)
        }
        return .ready(sessionGeneration: session.generation)
    }

    private var displayDiagnosticsOwnsTransport: Bool {
        switch diagnosticsCoordinator.state {
        case .rawRunning, .rawReview, .rleRunning, .rleReview, .recoveryRunning:
            return true
        case .intro, .pass, .fail:
            return false
        }
    }

    private var displayDiagnosticsBlocksOrdinaryRefresh: Bool {
        displayDiagnosticsOwnsTransport
            || diagnosticsCancellationRecovery
            || diagnosticsRestoreDeferredForTeardown
    }

    private func updateDisplayDiagnosticsReadiness() {
        _ = diagnosticsCoordinator.receive(
            .readinessChanged(displayDiagnosticsReadiness)
        )
    }

    private func resetDisplayDiagnostics(readiness: DisplayDiagnosticsReadiness) {
        diagnosticsCoordinator = DisplayDiagnosticsCoordinator(readiness: readiness)
        diagnosticsDeferredRefresh = false
        diagnosticsNeedsProductRestore = false
        diagnosticsCancellationRecovery = false
        diagnosticsRestoreDeferredForTeardown = false
        diagnosticsTeardownReleaseScheduled = false
    }

    private func releaseDiagnosticsDeferredRefresh() {
        guard diagnosticsDeferredRefresh || diagnosticsNeedsProductRestore else {
            return
        }
        let needsProductRestore = diagnosticsNeedsProductRestore
        diagnosticsDeferredRefresh = false
        diagnosticsNeedsProductRestore = false
        manualRefreshPending = manualRefreshPending || queuedManualAfterTransfer
        automaticRefreshPending = automaticRefreshPending || queuedAutomaticAfterTransfer
        queuedManualAfterTransfer = false
        queuedAutomaticAfterTransfer = false
        if manualRefreshPending {
            automaticRefreshPending = false
        } else if needsProductRestore {
            automaticRefreshPending = true
        }
        processRefreshRequest()
    }

    private func finishFailedDiagnosticsCancellationRecoveryIfNeeded(
        deferRestore: Bool = false
    ) {
        guard diagnosticsCancellationRecovery else {
            return
        }
        diagnosticsCancellationRecovery = false
        if deferRestore {
            diagnosticsRestoreDeferredForTeardown = true
        }
        updateDisplayDiagnosticsReadiness()
        releaseDiagnosticsDeferredRefresh()
    }

    private func deferDiagnosticsRestoreForTeardownIfNeeded(
        _ classification: BLEClassification
    ) {
        if classification == .bluetoothUnavailable
            || classification == .bluetoothUnauthorized {
            diagnosticsRestoreDeferredForTeardown = true
        }
    }

    private func scheduleDiagnosticsRestoreAfterTeardownIfNeeded() {
        guard diagnosticsRestoreDeferredForTeardown,
              !diagnosticsTeardownReleaseScheduled else {
            return
        }
        diagnosticsTeardownReleaseScheduled = true
        queue.async { [weak self] in
            guard let self, diagnosticsRestoreDeferredForTeardown else {
                return
            }
            diagnosticsTeardownReleaseScheduled = false
            diagnosticsRestoreDeferredForTeardown = false
            updateDisplayDiagnosticsReadiness()
            releaseDiagnosticsDeferredRefresh()
            publish()
        }
    }

    private func matchesActiveDiagnosticTransfer(
        stage: DisplayDiagnosticStage,
        token: DisplayDiagnosticsRunToken
    ) -> Bool {
        switch (stage, diagnosticsCoordinator.state) {
        case (.raw, .rawRunning(let run)):
            return run.token == token
        case (.rle, .rleRunning(let run)):
            return run.token == token
        case (.postRecoveryRaw, .recoveryRunning(let run, phase: .postRecoveryRaw)):
            return run.token == token
        default:
            return false
        }
    }

    private func matchesActiveDiagnosticRecovery(
        token: DisplayDiagnosticsRunToken
    ) -> Bool {
        guard case .recoveryRunning(let run, phase: .recovering) = diagnosticsCoordinator.state else {
            return false
        }
        return run.token == token
    }

    private func handle(
        _ command: RuntimeCommand
    ) -> (PreferenceMutationOperation, PreferenceMutationOutcome)? {
        switch command {
        case .refreshNow:
            requestManualRefresh()
        case .refreshSources:
            requestSourcesRefresh()
        case .hostWillSleep:
            handleHostWillSleep()
        case .hostDidWake:
            handleHostDidWake()
        case .rebuildLocalMetrics:
            rebuildLocalMetrics()
        case .findAndBindDisplay:
            guard persistedBindingIdentifier == nil else { return nil }
            link.startBindScan()
        case .bindDisplay(let identifier):
            if let bound = persistedBindingIdentifier, bound != identifier {
                return nil
            }
            link.bind(identifier: identifier)
        case .configureWakeupPin(let request):
            applyWakeupPinWrite(request)
        case .unbindDisplay:
            performUnbind()
        case .setDisplayStyle(let style):
            guard isPersistenceWritable else { return (.setDisplayStyle, .failed) }
            var candidate = productState
            candidate.preferences.displayStyle = style
            return (
                .setDisplayStyle,
                persistCandidate(candidate, enqueueConfiguration: true) ? .committed : .failed
            )
        case .savePreferences(let preferences):
            guard isPersistenceWritable else { return (.savePreferences, .failed) }
            var candidate = productState
            candidate.preferences = preferences
            return (
                .savePreferences,
                persistCandidate(candidate, enqueueConfiguration: true) ? .committed : .failed
            )
        case .resetUsageInkData:
            cancelPoll()
            abortInFlightDisplayWork()
            link.unbind()
            do {
                try activityStore.destroyDatabase()
                try store.reset()
                applyLoad(store.load())
                resetDisplayDiagnostics(readiness: displayDiagnosticsReadiness)
                localActivity = .unknown
                accountObservation = .unknown
                storageClassification = nil
                DiagnosticsLog.emit(
                    .reset,
                    canonicalState: .idle,
                    schemaVersion: .v1
                )
                scheduleFreshnessCheck()
                if needsPollForEnabledSources {
                    startPoll()
                } else {
                    resetPollDeadline(from: now())
                }
                return (.reset, .committed)
            } catch {
                applyLoad(store.load())
                storageClassification = .stateWriteFailed
                DiagnosticsLog.emit(
                    .reset,
                    failureClassification: .stateWriteFailed,
                    canonicalState: .failed
                )
                return (.reset, .failed)
            }
        case .displayDiagnostics(let intent):
            handleDisplayDiagnostics(intent)
        }
        return nil
    }

    private func performUnbind() {
        cancelPoll()
        abortInFlightDisplayWork()
        var candidate = productState
        candidate.boundDisplay = nil
        candidate.setupDone = false
        candidate.refreshRecord = .default
        productState = candidate
        binding = .unbound
        bleLink = .unbound
        lastBLEClassification = nil
        bindCandidates = []
        recoveryBudgetActive = false
        persistCandidate(candidate)
        link.unbind()
        resetDisplayDiagnostics(readiness: .unavailable(.notBound))
        DiagnosticsLog.emit(
            .unbind,
            canonicalState: .unbound,
            schemaVersion: .v1
        )
    }

    private func rejectReadySession() {
        link.cancelWork()
        resetDisplayDiagnostics(readiness: .unavailable(.notReady))
        binding = .unbound
        bleLink = .unbound
        clearReadySession()
        panelTrust = .invalid
        bluetoothBecameUnavailable = false
        recoveryBudgetActive = false
        link.confirmBoundIdentity(nil)
    }

    private func applyLoad(_ result: PersistenceLoadResult) {
        productState = result.state
        showsFirstRunDisclosure = result.showsFirstRunDisclosure
        shouldPresentSettingsOnLaunch = result.shouldPresentSettingsOnLaunch
        storageClassification = result.storageClassification
        isPersistenceWritable = result.isWritable
        clearReadySession()
        lastBLEClassification = nil
        bindCandidates = []
        panelTrust = .invalid
        if productState.boundDisplay != nil {
            binding = .bound
            bleLink = .disconnected
        } else {
            binding = .unbound
            bleLink = .unbound
        }
        accountObservation = AccountObservation(
            availability: staleIfNeeded(productState.account.availability, lastSuccess: productState.account.lastSuccessfulObservationAt),
            failure: productState.account.failure,
            planType: productState.account.planType,
            windows: productState.account.windows.map { window in
                UsageWindowObservation(
                    slot: UsageWindowSlot(rawValue: window.slot) ?? .primary,
                    usedPercent: window.usedPercent,
                    windowDurationMins: window.windowDurationMins,
                    resetsAt: window.resetsAt
                )
            }
        )
    }

    private var hasReadyWakeupConfiguration: Bool {
        bleLink == .ready && readySession != nil
    }

    private var publishedWakeupConfiguration: ReadyWakeupConfiguration? {
        guard hasReadyWakeupConfiguration, let session = readySession else {
            return nil
        }
        return ReadyWakeupConfiguration(
            pin: session.config.wakeupPin,
            sessionGeneration: session.generation,
            configDigest: session.config.digest
        )
    }

    private func clearReadySession() {
        readySession = nil
        wakeupConsent = nil
    }

    private func applyWakeupPinWrite(_ request: WakeupPinWriteRequest) {
        wakeupConsent = request
        guard WakeupPin.isAllowed(request.pin) else {
            wakeupConsent = nil
            return
        }
        guard bleLink == .ready,
              let session = readySession,
              session.generation == request.sessionGeneration,
              session.config.digest == request.configDigest
        else {
            wakeupConsent = nil
            return
        }
        let issued = link.writeWakeupPin(
            request.pin,
            sessionGeneration: request.sessionGeneration,
            configDigest: request.configDigest
        )
        if !issued {
            wakeupConsent = nil
        }
    }

    @discardableResult
    private func persistCandidate(
        _ candidate: ProductState,
        enqueueConfiguration: Bool = false
    ) -> Bool {
        do {
            try store.save(candidate)
            productState = candidate
            showsFirstRunDisclosure = false
            shouldPresentSettingsOnLaunch = false
            clearRecoverableStorageClassification()
            isPersistenceWritable = true
            if enqueueConfiguration {
                DisplayCompositionCoordinator.applyConfiguration(
                    session: &compositionSession,
                    preferences: productState.preferences,
                    fallbackInput: fallbackCompositionInput(preferences: productState.preferences)
                )
                automaticRefreshPending = true
                processRefreshRequest(allowAutomaticPoll: false)
            }
            return true
        } catch PersistenceError.readOnlyUnsupportedSchema {
            notePersistenceFailure(.readOnlyUnsupportedSchema)
            return false
        } catch {
            notePersistenceFailure(.writeFailed)
            return false
        }
    }

    private var persistedBindingIdentifier: UUID? {
        guard let raw = productState.boundDisplay?.identifier else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    private func publish(preferenceMutationReceipt: PreferenceMutationReceipt? = nil) {
        dispatchPrecondition(condition: .onQueue(queue))
        var snapshot = makeSnapshot()
        snapshot.preferenceMutationReceipt = preferenceMutationReceipt
        snapshotHandler(snapshot)
    }

    private func makeSnapshot() -> RuntimeSnapshot {
        let displayUnavailable = bleLink == .unavailable
            || bleLink == .unreachable
            || (lastBLEClassification?.showsDisplayUnavailable ?? false)
        return RuntimeSnapshot(
            statusSummary: formatter.summary(
                account: accountObservation,
                local: localActivity,
                displayUnavailable: displayUnavailable,
                bleLink: bleLink,
                classification: lastBLEClassification
            ),
            binding: binding,
            displayStyle: productState.preferences.displayStyle,
            hasReadyWakeupConfiguration: hasReadyWakeupConfiguration,
            wakeupConfiguration: publishedWakeupConfiguration,
            preferences: productState.preferences,
            panelTrust: panelTrust,
            showsFirstRunDisclosure: showsFirstRunDisclosure,
            shouldPresentSettingsOnLaunch: shouldPresentSettingsOnLaunch,
            storageClassification: storageClassification,
            isPersistenceWritable: isPersistenceWritable,
            bleLink: bleLink,
            bindCandidates: bindCandidates,
            lastBLEClassification: lastBLEClassification,
            account: accountObservation,
            localActivity: localActivity,
            previewInput: fallbackCompositionInput(
                preferences: productState.preferences,
                composedAt: previewNow()
            ),
            isRefreshActive: transferActive
                || manualRefreshPending
                || automaticRefreshPending
                || inFlightManualRequest
                || queuedManualAfterTransfer
                || queuedAutomaticAfterTransfer,
            boundDisplayName: productState.boundDisplay?.displayName,
            inFlightDisplayStyle: compositionSession.inFlightInput?.preferences.displayStyle,
            displayDiagnostics: diagnosticsCoordinator.state
        )
    }

    var inFlightFrame: DisplayFrame? {
        queue.sync { compositionSession.inFlightFrame }
    }

    var pendingAutomaticInput: DisplayFrameInput? {
        queue.sync { compositionSession.pendingAutomatic }
    }

    func beginInFlightComposition(_ input: DisplayFrameInput) throws -> DisplayFrame {
        var frame: DisplayFrame?
        var caught: Error?
        queue.sync {
            do {
                frame = try DisplayCompositionCoordinator.beginInFlight(
                    session: &compositionSession,
                    input: input
                )
            } catch {
                caught = error
            }
        }
        if let caught {
            throw caught
        }
        return try unwrapFrame(frame)
    }

    func finishInFlightComposition() -> DisplayFrameInput? {
        queue.sync {
            DisplayCompositionCoordinator.finishInFlight(session: &compositionSession)
        }
    }

    private func unwrapFrame(_ frame: DisplayFrame?) throws -> DisplayFrame {
        guard let frame else {
            throw DisplayCompositionMissingFrame()
        }
        return frame
    }

    private func fallbackCompositionInput(
        preferences: DisplayPreferences,
        composedAt: Date? = nil
    ) -> DisplayFrameInput {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return DisplayFrameInput(
            preferences: preferences,
            account: accountObservation,
            localActivity: localActivity,
            composedAt: composedAt ?? now(),
            calendar: calendar,
            timeZone: timeZone,
            preferredLanguages: Locale.preferredLanguages
        )
    }

    private func requestManualRefresh(resetDeadline: Bool = true) {
        dispatchPrecondition(condition: .onQueue(queue))
        if resetDeadline {
            resetPollDeadline(from: now())
        }
        if transferActive {
            queuedManualAfterTransfer = true
            return
        }
        manualRefreshPending = true
        if persistedBindingIdentifier != nil, bleLink != .ready {
            ensureRecovery(resetBudget: true)
        }
        if pollRunning {
            return
        }
        pollAttempted = false
        pollTerminal = false
        startPoll(resetDeadline: false)
        processRefreshRequest()
    }

    private func requestSourcesRefresh() {
        dispatchPrecondition(condition: .onQueue(queue))
        resetPollDeadline(from: now())
        startPoll(resetDeadline: false)
    }

    private var hasRefreshRequest: Bool {
        manualRefreshPending || automaticRefreshPending
    }

    private var accountEnabled: Bool {
        productState.preferences.modules.plan || productState.preferences.modules.quota
    }

    private var localEnabled: Bool {
        let modules = productState.preferences.modules
        return modules.today || modules.weekTokens || modules.cache || modules.tps
    }

    private var needsPollForEnabledSources: Bool {
        (accountEnabled && accountObservation.availability != .fresh)
            || (localEnabled && localActivity.availability != .fresh)
    }

    private func processRefreshRequest(allowAutomaticPoll: Bool = true) {
        dispatchPrecondition(condition: .onQueue(queue))
        if displayDiagnosticsBlocksOrdinaryRefresh {
            diagnosticsDeferredRefresh = diagnosticsDeferredRefresh || hasRefreshRequest
            return
        }
        guard hasRefreshRequest, !transferActive, !sleeping else {
            return
        }
        if manualRefreshPending && !pollTerminal {
            startPoll(resetDeadline: false)
            return
        }
        if allowAutomaticPoll, needsPollForEnabledSources, !pollAttempted {
            startPoll()
            return
        }
        guard !pollRunning else {
            return
        }
        guard persistedBindingIdentifier != nil else {
            return
        }
        do {
            compositionSession.pendingAutomatic = nil
            let frame = try DisplayCompositionCoordinator.beginInFlight(
                session: &compositionSession,
                input: fallbackCompositionInput(preferences: productState.preferences)
            )
            if !manualRefreshPending,
               panelTrust == .assumed,
               productState.refreshRecord.lastSucceededFingerprint == frame.fingerprint {
                _ = DisplayCompositionCoordinator.finishInFlight(session: &compositionSession)
                automaticRefreshPending = false
                return
            }
            startTransferIfNeeded()
        } catch {
            return
        }
    }

    private func startTransferIfNeeded() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !displayDiagnosticsBlocksOrdinaryRefresh else {
            diagnosticsDeferredRefresh = diagnosticsDeferredRefresh || hasRefreshRequest
            return
        }
        guard hasRefreshRequest, !transferActive else {
            return
        }
        guard let frame = compositionSession.inFlightFrame,
              bleLink == .ready,
              let session = readySession else {
            return
        }
        inFlightManualRequest = manualRefreshPending
        transferActive = link.transferDisplayFrame(
            blackPlane: frame.blackPlane,
            redPlane: frame.redPlane,
            sessionGeneration: session.generation
        )
        updateDisplayDiagnosticsReadiness()
        if !transferActive, persistedBindingIdentifier != nil {
            ensureRecovery(resetBudget: false)
        }
    }

    private func persistRefreshSuccess(_ candidate: ProductState) {
        do {
            try store.save(candidate)
            productState = candidate
            clearRecoverableStorageClassification()
            isPersistenceWritable = true
        } catch PersistenceError.readOnlyUnsupportedSchema {
            notePersistenceFailure(.readOnlyUnsupportedSchema)
        } catch {
            notePersistenceFailure(.writeFailed)
        }
    }

    private func startPoll(resetDeadline: Bool = true) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !sleeping else {
            return
        }
        if pollRunning {
            return
        }
        let start = now()
        if resetDeadline {
            resetPollDeadline(from: start)
        }
        pollAttempted = true
        pollTerminal = false
        pollRunning = true
        let generation = pollGeneration
        refreshLocalActivity(forceScan: true)
        guard codex.isEnabled else {
            finishPoll(generation: generation)
            return
        }
        let explicitPath = productState.preferences.customCodexPath
        let appVersion = codex.appVersion
        codex.probeQueue.async { [self] in
            let resolved = self.codex.resolve(explicitPath)
            self.queue.async {
                self.handleResolvedBinary(resolved, appVersion: appVersion, generation: generation)
            }
        }
    }

    private func handleResolvedBinary(
        _ resolved: Result<CodexResolvedBinary, CodexFailure>,
        appVersion: String,
        generation: UInt64
    ) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard pollRunning, generation == pollGeneration else {
            return
        }
        switch resolved {
        case .failure(let failure):
            applyAccountFailure(failure)
            finishPoll(generation: generation)
            publish()
        case .success(let binary):
            codex.poll(binary.path, appVersion) { [weak self] result in
                guard let self else {
                    return
                }
                self.queue.async {
                    guard generation == self.pollGeneration, self.pollRunning else {
                        return
                    }
                    switch result {
                    case .success(let snapshot):
                        self.applyAccountSuccess(snapshot)
                    case .failure(let failure):
                        self.applyAccountFailure(failure)
                    }
                    self.finishPoll(generation: generation)
                    self.publish()
                }
            }
        }
    }

    private func finishPoll(generation: UInt64) {
        guard generation == pollGeneration else {
            return
        }
        let missedScheduled = joinedScheduledPoll
        joinedScheduledPoll = false
        pollRunning = false
        pollTerminal = true
        scheduleFreshnessCheck()
        if hasRefreshRequest {
            if persistedBindingIdentifier != nil {
                ensureRecovery()
            }
            processRefreshRequest()
        }
        guard !sleeping else {
            return
        }
        if missedScheduled {
            if let deadline = pollDeadline, deadline <= now() {
                automaticRefreshPending = true
                pollAttempted = false
                pollTerminal = false
                startPoll()
                processRefreshRequest()
            } else {
                schedulePollTimer()
            }
        }
    }

    private func resetPollDeadline(from start: Date) {
        pollDeadline = start.addingTimeInterval(15 * 60)
        schedulePollTimer()
    }

    private func schedulePollTimer() {
        guard !sleeping, let deadline = pollDeadline else {
            return
        }
        clock.schedule(id: Self.pollTimerID, after: max(0, deadline.timeIntervalSince(now()))) { [weak self] in
            self?.queue.async {
                guard let self, !self.sleeping else { return }
                if self.transferActive {
                    self.queuedAutomaticAfterTransfer = true
                } else {
                    self.automaticRefreshPending = true
                }
                self.pollAttempted = false
                self.pollTerminal = false
                if self.persistedBindingIdentifier != nil, self.bleLink != .ready {
                    self.ensureRecovery(resetBudget: true)
                }
                if self.pollRunning {
                    self.joinedScheduledPoll = true
                } else {
                    self.startPoll()
                }
                self.processRefreshRequest()
                self.publish()
            }
        }
    }

    private func scheduleFreshnessCheck() {
        clock.cancel(id: Self.freshnessTimerID)
        guard !sleeping else { return }
        let timestamp = now()
        var dates: [Date] = []
        if accountEnabled,
           productState.account.availability == .fresh,
           let success = productState.account.lastSuccessfulObservationAt {
            dates.append(Date(timeIntervalSince1970: TimeInterval(success + 20 * 60)))
        }
        if localEnabled,
           productState.localActivity.availability == .fresh,
           let success = productState.localActivity.lastSuccessfulObservationAt {
            dates.append(Date(timeIntervalSince1970: TimeInterval(success + 20 * 60)))
        }
        guard let next = dates.min() else { return }
        clock.schedule(id: Self.freshnessTimerID, after: max(0, next.timeIntervalSince(timestamp))) { [weak self] in
            self?.queue.async {
                guard let self, !self.sleeping else { return }
                self.refreshFreshness()
                self.publish()
            }
        }
    }

    private func refreshFreshness() {
        let oldAccount = accountObservation.availability
        let oldLocal = localActivity.availability
        let accountAvailability = staleIfNeeded(
            productState.account.availability,
            lastSuccess: productState.account.lastSuccessfulObservationAt
        )
        if accountAvailability != productState.account.availability {
            accountObservation.availability = accountAvailability
            var candidate = productState
            candidate.account.availability = accountAvailability
            persistAccount(candidate)
        }
        refreshLocalActivity(forceScan: false)
        if localActivity.availability == .stale,
           productState.localActivity.availability != .stale {
            persistLocalSourceRecord(
                LocalActivitySourceRecord(
                    lastSuccessfulObservationAt: productState.localActivity.lastSuccessfulObservationAt,
                    availability: .stale,
                    failure: productState.localActivity.failure
                )
            )
        }
        if oldAccount == .fresh && accountObservation.availability == .stale
            || oldLocal == .fresh && localActivity.availability == .stale {
            if transferActive {
                queuedAutomaticAfterTransfer = true
            } else {
                automaticRefreshPending = true
            }
            pollAttempted = false
            pollTerminal = false
            startPoll()
            processRefreshRequest()
        }
        scheduleFreshnessCheck()
    }

    private func ensureRecovery(resetBudget: Bool = false) {
        guard !sleeping,
              hasRefreshRequest,
              let identifier = persistedBindingIdentifier
        else { return }
        switch bleLink {
        case .ready:
            return
        case .scanning, .connecting, .discovering, .subscribing, .awaitingConfig, .initializing:
            return
        case .unreachable, .unavailable:
            if !resetBudget {
                return
            }
        case .disconnected, .unbound:
            if recoveryBudgetActive {
                return
            }
        }
        recoveryBudgetActive = true
        link.recover(identifier: identifier, resetBudget: resetBudget)
    }

    private func applyAccountSuccess(_ snapshot: CodexUsageSnapshot) {
        let observedAt = Int(now().timeIntervalSince1970)
        accountObservation = AccountObservation(
            availability: .fresh,
            failure: nil,
            planType: snapshot.planType,
            windows: snapshot.windows
        )
        var candidate = productState
        candidate.account.lastSuccessfulObservationAt = observedAt
        candidate.account.availability = .fresh
        candidate.account.failure = nil
        candidate.account.planType = snapshot.planType
        candidate.account.windows = snapshot.windows.compactMap { window in
            guard let resetsAt = window.resetsAt else {
                return nil
            }
            return UsageWindowRecord(
                slot: window.slot.rawValue,
                usedPercent: window.usedPercent,
                windowDurationMins: window.windowDurationMins,
                resetsAt: resetsAt
            )
        }
        persistAccount(candidate)
    }

    private func applyAccountFailure(_ failure: CodexFailure) {
        let availability: PersistedAvailability
        switch failure {
        case .authRequired:
            availability = .authRequired
        default:
            availability = .unavailable
        }
        accountObservation.availability = availability
        accountObservation.failure = failure.rawValue
        var candidate = productState
        candidate.account.availability = availability
        candidate.account.failure = failure.rawValue
        persistAccount(candidate)
    }

    @discardableResult
    private func persistAccount(_ candidate: ProductState) -> Bool {
        persistState(candidate)
    }

    @discardableResult
    private func persistState(_ candidate: ProductState) -> Bool {
        productState = candidate
        guard isPersistenceWritable else {
            pendingDurableSave = false
            clock.cancel(id: Self.durableSaveTimerID)
            return false
        }
        do {
            try store.save(candidate)
            pendingDurableSave = false
            clearRecoverableStorageClassification()
            isPersistenceWritable = true
            clock.cancel(id: Self.durableSaveTimerID)
            return true
        } catch PersistenceError.readOnlyUnsupportedSchema {
            pendingDurableSave = false
            clock.cancel(id: Self.durableSaveTimerID)
            notePersistenceFailure(.readOnlyUnsupportedSchema)
            return false
        } catch {
            pendingDurableSave = true
            notePersistenceFailure(.writeFailed)
            scheduleDurableSaveRetry()
            return false
        }
    }

    private func scheduleDurableSaveRetry() {
        guard pendingDurableSave else {
            return
        }
        clock.schedule(id: Self.durableSaveTimerID, after: Self.freshnessPersistRetry) { [weak self] in
            self?.queue.async {
                self?.retryDurableSave()
            }
        }
    }

    private func retryDurableSave() {
        guard pendingDurableSave else {
            return
        }
        persistState(productState)
        publish()
    }

    private func staleIfNeeded(_ availability: PersistedAvailability, lastSuccess: Int?) -> PersistedAvailability {
        guard availability == .fresh, let lastSuccess else {
            return availability
        }
        let age = now().timeIntervalSince1970 - TimeInterval(lastSuccess)
        if age >= 20 * 60 {
            return .stale
        }
        return availability
    }

    private func rebuildLocalMetrics() {
        do {
            try activityStore.rebuildDatabase()
            persistLocalSourceRecord(.default)
            refreshLocalActivity(forceScan: true)
            enqueueAutomaticRefreshAfterRebuild()
            DiagnosticsLog.emit(
                .rebuild,
                canonicalState: .rebuilt,
                schemaVersion: .v1
            )
        } catch {
            localActivity = LocalActivityObservation(
                availability: .unavailable,
                failure: "unknown",
                todayTokens: nil,
                weekTokens: nil,
                cacheHitRate: nil,
                tps: nil,
                coverageComplete: false
            )
            persistLocalSourceRecord(.default)
            storageClassification = activityStore.lastStorageClassification ?? .databaseOpenFailed
            refreshLocalActivity(forceScan: true)
            DiagnosticsLog.emit(
                .rebuild,
                failureClassification: activityStore.lastStorageClassification ?? .databaseOpenFailed,
                canonicalState: .failed
            )
        }
    }

    private func enqueueAutomaticRefreshAfterRebuild() {
        guard persistedBindingIdentifier != nil else {
            return
        }
        if transferActive {
            queuedAutomaticAfterTransfer = true
            return
        }
        automaticRefreshPending = true
        processRefreshRequest(allowAutomaticPoll: false)
    }

    private func cancelPoll() {
        clock.cancel(id: Self.pollTimerID)
        clock.cancel(id: Self.freshnessTimerID)
        clock.cancel(id: Self.durableSaveTimerID)
        codex.cancel()
        pollGeneration &+= 1
        pollRunning = false
        pollTerminal = false
        pollAttempted = false
        joinedScheduledPoll = false
        pendingDurableSave = false
    }

    private func abortInFlightDisplayWork() {
        ignoreDisplayCallbacks = true
        transferActive = false
        inFlightManualRequest = false
        queuedManualAfterTransfer = false
        queuedAutomaticAfterTransfer = false
        automaticRefreshPending = false
        manualRefreshPending = false
        compositionSession = DisplayCompositionSession()
        panelTrust = .invalid
        clearReadySession()
        resetDisplayDiagnostics(readiness: .unavailable(.notReady))
    }

    private func refreshLocalActivity(forceScan: Bool) {
        let timestamp = now()
        var calendar = LocalActivityMetrics.isoCalendar(timeZone: timeZone)
        calendar.timeZone = timeZone
        let rehydrated = activityStore.rehydrate(
            now: timestamp,
            calendar: calendar,
            timeZone: timeZone,
            tpsWindowMinutes: productState.preferences.tpsWindowMinutes,
            lastSuccessfulObservationAt: productState.localActivity.lastSuccessfulObservationAt,
            persistedAvailability: productState.localActivity.availability,
            persistedFailure: productState.localActivity.failure
        )
        localActivity = rehydrated
        if !forceScan,
           rehydrated.availability == .stale,
           productState.localActivity.availability != .stale {
            persistLocalSourceRecord(
                LocalActivitySourceRecord(
                    lastSuccessfulObservationAt: productState.localActivity.lastSuccessfulObservationAt,
                    availability: .stale,
                    failure: productState.localActivity.failure
                )
            )
        }
        if forceScan {
            localActivity = activityStore.ingest(
                codexHome: codexHome,
                pollStart: timestamp,
                now: timestamp,
                calendar: calendar,
                timeZone: timeZone,
                tpsWindowMinutes: productState.preferences.tpsWindowMinutes,
                prior: rehydrated
            )
            if !showsFirstRunDisclosure {
                persistLocalSourceRecord(record(from: localActivity, at: timestamp))
            }
        }
    }

    private func record(from observation: LocalActivityObservation, at timestamp: Date) -> LocalActivitySourceRecord {
        LocalActivitySourceRecord.capturing(
            observation: observation,
            at: timestamp,
            prior: productState.localActivity
        )
    }

    @discardableResult
    private func persistLocalSourceRecord(_ record: LocalActivitySourceRecord) -> Bool {
        var candidate = productState
        candidate.localActivity = record
        return persistState(candidate)
    }

    private func handleHostWillSleep() {
        dispatchPrecondition(condition: .onQueue(queue))
        sleeping = true
        resetDisplayDiagnostics(readiness: .unavailable(.sleeping))
        clock.cancel(id: Self.pollTimerID)
        clock.cancel(id: Self.freshnessTimerID)
        codex.cancel()
        pollGeneration &+= 1
        pollRunning = false
        pollTerminal = false
        joinedScheduledPoll = false
        if !hasRefreshRequest {
            automaticRefreshPending = persistedBindingIdentifier != nil
        }
        transferActive = false
        panelTrust = .invalid
        clearReadySession()
        recoveryBudgetActive = false
        link.noteHostWillSleep()
    }

    private func handleHostDidWake() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard sleeping else { return }
        sleeping = false
        updateDisplayDiagnosticsReadiness()
        automaticRefreshPending = automaticRefreshPending || persistedBindingIdentifier != nil
        let overdue = pollDeadline.map { $0 <= now() } ?? false
        pollAttempted = false
        pollTerminal = false
        if overdue || needsPollForEnabledSources {
            startPoll()
        } else {
            schedulePollTimer()
            scheduleFreshnessCheck()
        }
        ensureRecovery(resetBudget: true)
        processRefreshRequest()
    }

    private func clearRecoverableStorageClassification() {
        switch storageClassification {
        case .stateCorrupt, .stateVersionUnsupported:
            return
        default:
            storageClassification = nil
        }
    }

    private func notePersistenceFailure(_ error: PersistenceError) {
        switch error {
        case .readOnlyUnsupportedSchema:
            isPersistenceWritable = false
            storageClassification = .stateVersionUnsupported
        default:
            storageClassification = .stateWriteFailed
        }
    }
}

struct DisplayCompositionMissingFrame: Error {}
